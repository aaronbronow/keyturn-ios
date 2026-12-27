import CryptoKit
import Foundation
import P256K
import Security

public protocol SeedVault: Sendable {
    func loadSeed() -> Data?
    func saveSeed(_ seed: Data)
}

public final class InMemorySeedVault: SeedVault, @unchecked Sendable {
    private let lock = NSLock()
    private var seed: Data?

    public init(seed: Data? = nil) {
        self.seed = seed
    }

    public func loadSeed() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return seed
    }

    public func saveSeed(_ seed: Data) {
        lock.lock()
        defer { lock.unlock() }
        self.seed = seed
    }
}

/// Keychain-backed 32-byte master seed vault (device-only, never synced to iCloud).
public final class KeychainSeedVault: SeedVault, @unchecked Sendable {
    private let service: String
    private let account: String

    public init(
        service: String = "com.packablock.keyturn.master",
        account: String = "device_seed_v1"
    ) {
        self.service = service
        self.account = account
    }

    public func loadSeed() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data, data.count == 32 else {
            return nil
        }
        return data
    }

    public func saveSeed(_ seed: Data) {
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: seed,
        ]
        SecItemAdd(addQuery as CFDictionary, nil)
    }
}

public struct DeviceIdentity: Equatable, Sendable {
    public let ed25519PublicKeyBase64: String
    public let ed25519PublicKeyLabel: String
    public let nostrPubkeyHex: String
    public let nostrNpub: String
}

/// Dual-key device identity manager deriving both Ed25519 (yaml-chain block signatures)
/// and secp256k1 (Nostr npub / NIP-44 Bunker Relay transport) from one protected master seed.
public final class DeviceKeyManager: @unchecked Sendable {
    private let vault: SeedVault
    private let lock = NSLock()

    public init(vault: SeedVault = KeychainSeedVault()) {
        self.vault = vault
    }

    private func getOrCreateMasterSeed() -> Data {
        lock.lock()
        defer { lock.unlock() }
        if let existing = vault.loadSeed(), existing.count == 32 {
            return existing
        }
        var fresh = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, 32, &fresh)
        let data = Data(fresh)
        vault.saveSeed(data)
        return data
    }

    private func hkdfDerive32(seed: Data, info: String) -> Data {
        let inputKey = SymmetricKey(data: seed)
        let salt = Data("keyturn-v1".utf8)
        let infoData = Data(info.utf8)
        let derived = HKDF<CryptoKit.SHA256>.deriveKey(
            inputKeyMaterial: inputKey,
            salt: salt,
            info: infoData,
            outputByteCount: 32
        )
        return derived.withUnsafeBytes { Data($0) }
    }

    private func ed25519PrivateKey() -> Curve25519.Signing.PrivateKey {
        let keyBytes = hkdfDerive32(seed: getOrCreateMasterSeed(), info: "keyturn:ed25519:v1")
        return try! Curve25519.Signing.PrivateKey(rawRepresentation: keyBytes)
    }

    public func nostrPrivateKeyBytes() -> Data {
        hkdfDerive32(seed: getOrCreateMasterSeed(), info: "keyturn:nostr:secp256k1:v1")
    }

    public func getIdentity() -> DeviceIdentity {
        let edPub = ed25519PrivateKey().publicKey.rawRepresentation
        let edB64 = edPub.base64EncodedString()

        let nostrPriv = nostrPrivateKeyBytes()
        let xOnly: Data
        if let key = try? P256K.Schnorr.PrivateKey(dataRepresentation: nostrPriv) {
            xOnly = key.xonly.dataRepresentation
        } else {
            xOnly = Data(CryptoKit.SHA256.hash(data: nostrPriv))
        }
        let hex = xOnly.hexString
        let npub = Bech32Encoder.encode(hrp: "npub", data: xOnly)
        return DeviceIdentity(
            ed25519PublicKeyBase64: edB64,
            ed25519PublicKeyLabel: "ed25519:\(edB64)",
            nostrPubkeyHex: hex,
            nostrNpub: npub
        )
    }

    public func signEd25519(message: Data) -> Data {
        (try? ed25519PrivateKey().signature(for: message)) ?? Data()
    }

    public func signEd25519Base64(message: String) -> String {
        signEd25519(message: Data(message.utf8)).base64EncodedString()
    }

    public static func verifyEd25519(publicKey: Data, message: Data, signature: Data) -> Bool {
        guard let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey) else {
            return false
        }
        return pub.isValidSignature(signature, for: message)
    }

    public func signNostrEventHash(_ msgHash32: Data) throws -> Data {
        let privBytes = nostrPrivateKeyBytes()
        let key = try P256K.Schnorr.PrivateKey(dataRepresentation: privBytes)
        let sig = try key.signature(message: msgHash32)
        return sig.dataRepresentation
    }
}

public enum Bech32Encoder {
    private static let charset = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l")

    public static func encode(hrp: String, data: Data) -> String {
        let words = convertBits(Array(data), from: 8, to: 5, pad: true)
        let checksum = createChecksum(hrp: hrp, data: words)
        let combined = words + checksum
        var out = hrp + "1"
        for b in combined {
            out.append(charset[Int(b)])
        }
        return out
    }

    private static func polymod(_ values: [Int]) -> Int {
        let gen = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]
        var chk = 1
        for v in values {
            let b = chk >> 25
            chk = ((chk & 0x1ffffff) << 5) ^ v
            for i in 0..<5 {
                if ((b >> i) & 1) != 0 {
                    chk ^= gen[i]
                }
            }
        }
        return chk
    }

    private static func hrpExpand(_ hrp: String) -> [Int] {
        let bytes = Array(hrp.utf8)
        var ret = [Int]()
        for b in bytes { ret.append(Int(b) >> 5) }
        ret.append(0)
        for b in bytes { ret.append(Int(b) & 31) }
        return ret
    }

    private static func createChecksum(hrp: String, data: [Int]) -> [Int] {
        let values = hrpExpand(hrp) + data + [0, 0, 0, 0, 0, 0]
        let mod = polymod(values) ^ 1
        return (0..<6).map { (mod >> (5 * (5 - $0))) & 31 }
    }

    private static func convertBits(_ data: [UInt8], from: Int, to: Int, pad: Bool) -> [Int] {
        var acc = 0
        var bits = 0
        var ret = [Int]()
        let maxv = (1 << to) - 1
        for value in data {
            acc = (acc << from) | Int(value)
            bits += from
            while bits >= to {
                bits -= to
                ret.append((acc >> bits) & maxv)
            }
        }
        if pad && bits > 0 {
            ret.append((acc << (to - bits)) & maxv)
        }
        return ret
    }
}

public extension Data {
    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }

    init?(hexString: String) {
        let clean = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count % 2 == 0 else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let byte = UInt8(clean[idx..<next], radix: 16) else { return nil }
            bytes.append(byte)
            idx = next
        }
        self = Data(bytes)
    }
}
