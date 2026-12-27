import CryptoKit
import Foundation

public enum OtpAlgorithm: String, Codable, Sendable {
    case sha1 = "SHA1"
    case sha256 = "SHA256"
    case sha512 = "SHA512"
}

public struct KeyturnPhoneCode: Equatable, Sendable {
    public let raw10: String
    public let pretty: String
    public let led: String

    public init(raw10: String, pretty: String, led: String) {
        self.raw10 = raw10
        self.pretty = pretty
        self.led = led
    }
}

public enum TotpEngine {
    public static let defaultStepSeconds: Int64 = 30
    public static let prefixModulus = 10_000

    private static let base32Alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
    private static let base32Lookup: [Character: Int] = {
        var map = [Character: Int]()
        for (i, ch) in base32Alphabet.enumerated() {
            map[ch] = i
        }
        return map
    }()

    private static let coprimes10000: [Int] = (1..<prefixModulus).filter { $0 % 2 != 0 && $0 % 5 != 0 }

    public static func timeStep(epochSeconds: Int64, periodSeconds: Int64 = defaultStepSeconds) -> Int64 {
        let p = max(1, periodSeconds)
        return Int64(floor(Double(epochSeconds) / Double(p)))
    }

    public static func remainingSeconds(epochSeconds: Int64, periodSeconds: Int64 = defaultStepSeconds) -> Int {
        let p = max(1, periodSeconds)
        let mod = ((epochSeconds % p) + p) % p
        return Int(p - mod)
    }

    public static func generateBase32Secret(byteLength: Int = 20) -> String {
        var bytes = [UInt8](repeating: 0, count: byteLength)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteLength, &bytes)
        return encodeBase32(Data(bytes))
    }

    public static func totpCode(
        secret: Data,
        step: Int64,
        digits: Int = 6,
        algorithm: OtpAlgorithm = .sha1
    ) -> String {
        var bigEndianStep = step.bigEndian
        let msg = Data(bytes: &bigEndianStep, count: MemoryLayout<Int64>.size)
        let key = SymmetricKey(data: secret)

        let sum: [UInt8]
        switch algorithm {
        case .sha1:
            sum = Array(HMAC<Insecure.SHA1>.authenticationCode(for: msg, using: key))
        case .sha256:
            sum = Array(HMAC<SHA256>.authenticationCode(for: msg, using: key))
        case .sha512:
            sum = Array(HMAC<SHA512>.authenticationCode(for: msg, using: key))
        }

        let offset = Int(sum[sum.count - 1] & 0x0f)
        let binary =
            ((UInt32(sum[offset]) & 0x7f) << 24) |
            ((UInt32(sum[offset + 1]) & 0xff) << 16) |
            ((UInt32(sum[offset + 2]) & 0xff) << 8) |
            (UInt32(sum[offset + 3]) & 0xff)

        var mod: UInt32 = 1
        for _ in 0..<digits { mod *= 10 }
        let code = binary % mod
        return String(format: "%0\(digits)u", code)
    }

    public static func totpCodeFromBase32(
        base32Secret: String,
        epochSeconds: Int64,
        periodSeconds: Int64 = defaultStepSeconds,
        digits: Int = 6,
        algorithm: OtpAlgorithm = .sha1
    ) -> String {
        guard let secret = try? decodeBase32(base32Secret) else {
            return String(repeating: "-", count: digits)
        }
        return totpCode(
            secret: secret,
            step: timeStep(epochSeconds: epochSeconds, periodSeconds: periodSeconds),
            digits: digits,
            algorithm: algorithm
        )
    }

    /// Derives deterministic per-step affine bijection parameters (a, b) mod 10000,
    /// matching keyturn-web/internal/twoperson/totp.go PrefixParams.
    public static func prefixParams(epochKey: String, step: Int64) -> (Int, Int) {
        let key = SymmetricKey(data: Data(epochKey.utf8))
        let msg = Data("prefix:\(step)".utf8)
        let sum = Array(HMAC<SHA256>.authenticationCode(for: msg, using: key))

        let u0 = readUInt32BE(sum, offset: 0)
        let u1 = readUInt32BE(sum, offset: 4)
        let a = coprimes10000[Int(u0 % UInt64(coprimes10000.count))]
        let b = Int(u1 % UInt64(prefixModulus))
        return (a, b)
    }

    public static func maskSlot(epochKey: String, slot: Int, step: Int64) -> Int {
        let (a, b) = prefixParams(epochKey: epochKey, step: step)
        return floorMod(a * slot + b, prefixModulus)
    }

    public static func unmaskSlot(epochKey: String, shown: Int, step: Int64) -> Int {
        let (a, b) = prefixParams(epochKey: epochKey, step: step)
        let inv = modInv(a, prefixModulus)
        let diff = floorMod(shown - b, prefixModulus)
        return floorMod(diff * inv, prefixModulus)
    }

    public static func formatPhone10(prefix4: Int, totp6: String) -> KeyturnPhoneCode {
        let raw = String(format: "%04d", prefix4) + totp6
        guard raw.count == 10 else {
            return KeyturnPhoneCode(raw10: raw, pretty: raw, led: raw)
        }
        let chars = Array(raw)
        let a = String(chars[0..<3])
        let b = String(chars[3..<6])
        let c = String(chars[6..<10])
        return KeyturnPhoneCode(
            raw10: raw,
            pretty: "(\(a)) \(b)-\(c)",
            led: "\(a)-\(b)-\(c)"
        )
    }

    public static func keyturnCode(
        base32Secret: String,
        epochKey: String,
        slot: Int,
        epochSeconds: Int64,
        periodSeconds: Int64 = defaultStepSeconds
    ) -> KeyturnPhoneCode {
        let step = timeStep(epochSeconds: epochSeconds, periodSeconds: periodSeconds)
        guard let secret = try? decodeBase32(base32Secret) else {
            return KeyturnPhoneCode(raw10: "----------", pretty: "(---) -------", led: "----------")
        }
        let totp6 = totpCode(secret: secret, step: step, digits: 6, algorithm: .sha1)
        let prefix4 = maskSlot(epochKey: epochKey, slot: slot, step: step)
        return formatPhone10(prefix4: prefix4, totp6: totp6)
    }

    public enum Base32Error: LocalizedError {
        case invalidCharacter(Character)
        public var errorDescription: String? {
            switch self {
            case .invalidCharacter(let ch): return "Invalid Base32 character: \(ch)"
            }
        }
    }

    public static func decodeBase32(_ input: String) throws -> Data {
        let clean = input.uppercased().filter { $0 != "=" && !$0.isWhitespace && $0 != "-" }
        if clean.isEmpty { return Data() }
        var out = [UInt8]()
        out.reserveCapacity((clean.count * 5) / 8)
        var buffer = 0
        var bitsLeft = 0
        for ch in clean {
            guard let val = base32Lookup[ch] else {
                throw Base32Error.invalidCharacter(ch)
            }
            buffer = (buffer << 5) | val
            bitsLeft += 5
            if bitsLeft >= 8 {
                bitsLeft -= 8
                out.append(UInt8((buffer >> bitsLeft) & 0xff))
            }
        }
        return Data(out)
    }

    public static func encodeBase32(_ data: Data) -> String {
        if data.isEmpty { return "" }
        var result = ""
        result.reserveCapacity((data.count * 8 + 4) / 5)
        var buffer = 0
        var bitsLeft = 0
        for byte in data {
            buffer = (buffer << 8) | Int(byte)
            bitsLeft += 8
            while bitsLeft >= 5 {
                bitsLeft -= 5
                result.append(base32Alphabet[(buffer >> bitsLeft) & 0x1f])
            }
        }
        if bitsLeft > 0 {
            result.append(base32Alphabet[(buffer << (5 - bitsLeft)) & 0x1f])
        }
        return result
    }

    private static func readUInt32BE(_ bytes: [UInt8], offset: Int) -> UInt64 {
        (UInt64(bytes[offset]) << 24) |
            (UInt64(bytes[offset + 1]) << 16) |
            (UInt64(bytes[offset + 2]) << 8) |
            UInt64(bytes[offset + 3])
    }

    private static func floorMod(_ x: Int, _ m: Int) -> Int {
        ((x % m) + m) % m
    }

    private static func modInv(_ a: Int, _ m: Int) -> Int {
        var t = 0
        var newT = 1
        var r = m
        var newR = a
        while newR != 0 {
            let q = r / newR
            (t, newT) = (newT, t - q * newT)
            (r, newR) = (newR, r - q * newR)
        }
        if t < 0 { t += m }
        return t
    }
}
