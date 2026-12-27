import CryptoKit
import Foundation
import P256K

/// NIP-44 v2 end-to-end encryption over secp256k1 ECDH + HKDF-SHA256 + ChaCha20 + HMAC-SHA256.
/// Used for encrypted payloads over the aicomputer Bunker Relay (wss://bunker-ai.bronow.net).
public enum Nip44Cipher {
    private static let version2: UInt8 = 2
    private static let saltV2 = Data("nip44-v2".utf8)

    public enum CipherError: LocalizedError {
        case invalidKey(String)
        case invalidPayload(String)

        public var errorDescription: String? {
            switch self {
            case .invalidKey(let msg): return msg
            case .invalidPayload(let msg): return msg
            }
        }
    }

    public static func getConversationKey(privKey32: Data, peerPubKeyHex64: String) throws -> Data {
        guard let peerX = Data(hexString: peerPubKeyHex64), peerX.count == 32 else {
            throw CipherError.invalidKey("Peer x-only pubkey must be 32 bytes")
        }
        var compressed = Data([0x02])
        compressed.append(peerX)

        let priv = try P256K.KeyAgreement.PrivateKey(dataRepresentation: privKey32)
        let pub = try P256K.KeyAgreement.PublicKey(dataRepresentation: compressed, format: .compressed)
        let shared = try priv.sharedSecretFromKeyAgreement(with: pub, format: .compressed)
        let sharedBytes = shared.byteArray
        // secp256k1 compressed point is 33 bytes (0x02/0x03 || 32-byte X coordinate)
        let sharedX = sharedBytes.count == 33 ? Data(sharedBytes[1..<33]) : Data(sharedBytes.prefix(32))
        return hmacSha256(key: saltV2, data: sharedX)
    }

    public static func encrypt(
        plaintext: String,
        conversationKey32: Data,
        nonce32: Data? = nil
    ) throws -> String {
        let plainBytes = Data(plaintext.utf8)
        guard !plainBytes.isEmpty && plainBytes.count <= 65_535 else {
            throw CipherError.invalidPayload("Plaintext length out of NIP-44 bounds")
        }
        let nonce: Data
        if let provided = nonce32 {
            guard provided.count == 32 else { throw CipherError.invalidPayload("Nonce must be 32 bytes") }
            nonce = provided
        } else {
            var buf = [UInt8](repeating: 0, count: 32)
            _ = SecRandomCopyBytes(kSecRandomDefault, 32, &buf)
            nonce = Data(buf)
        }

        let (chachaKey, chachaNonce, hmacKey) = deriveMessageKeys(conversationKey: conversationKey32, nonce32: nonce)
        let padded = pad(plainBytes)
        let ciphertext = chacha20XOR(key32: chachaKey, nonce12: chachaNonce, input: padded)
        var macInput = Data(nonce)
        macInput.append(ciphertext)
        let mac = hmacSha256(key: hmacKey, data: macInput)

        var payload = Data([version2])
        payload.append(nonce)
        payload.append(ciphertext)
        payload.append(mac)
        return payload.base64EncodedString()
    }

    public static func decrypt(payloadBase64: String, conversationKey32: Data) throws -> String {
        guard !payloadBase64.hasPrefix("#") else {
            throw CipherError.invalidPayload("Unsupported NIP-44 version prefix")
        }
        guard let raw = Data(base64Encoded: payloadBase64), raw.count >= 99 else {
            throw CipherError.invalidPayload("NIP-44 payload too short")
        }
        guard raw[raw.startIndex] == version2 else {
            throw CipherError.invalidPayload("Unsupported NIP-44 version")
        }

        let nonce = Data(raw[1..<33])
        let ciphertext = Data(raw[33..<(raw.count - 32)])
        let providedMac = Data(raw[(raw.count - 32)...])

        let (chachaKey, chachaNonce, hmacKey) = deriveMessageKeys(conversationKey: conversationKey32, nonce32: nonce)
        var macInput = Data(nonce)
        macInput.append(ciphertext)
        let expectedMac = hmacSha256(key: hmacKey, data: macInput)
        guard constantTimeEqual(providedMac, expectedMac) else {
            throw CipherError.invalidPayload("Invalid NIP-44 MAC")
        }

        let padded = chacha20XOR(key32: chachaKey, nonce12: chachaNonce, input: ciphertext)
        let plainBytes = try unpad(padded)
        guard let str = String(data: plainBytes, encoding: .utf8) else {
            throw CipherError.invalidPayload("Decrypted bytes are not valid UTF-8")
        }
        return str
    }

    private static func deriveMessageKeys(conversationKey: Data, nonce32: Data) -> (Data, Data, Data) {
        let okm = hkdfExpand(prk: conversationKey, info: nonce32, length: 76)
        return (
            Data(okm[0..<32]),
            Data(okm[32..<44]),
            Data(okm[44..<76])
        )
    }

    private static func pad(_ plaintext: Data) -> Data {
        let paddedLen = calcPaddedLen(plaintext.count)
        var out = Data(count: 2 + paddedLen)
        out[0] = UInt8((plaintext.count >> 8) & 0xff)
        out[1] = UInt8(plaintext.count & 0xff)
        out.replaceSubrange(2..<(2 + plaintext.count), with: plaintext)
        return out
    }

    private static func unpad(_ padded: Data) throws -> Data {
        guard padded.count >= 2 else {
            throw CipherError.invalidPayload("Invalid padded payload")
        }
        let unpaddedLen = (Int(padded[0]) << 8) | Int(padded[1])
        guard unpaddedLen >= 1 && unpaddedLen <= 65_535 && padded.count == 2 + calcPaddedLen(unpaddedLen) else {
            throw CipherError.invalidPayload("Invalid NIP-44 padding length")
        }
        return Data(padded[2..<(2 + unpaddedLen)])
    }

    private static func calcPaddedLen(_ unpaddedLen: Int) -> Int {
        if unpaddedLen <= 32 { return 32 }
        var nextPower = 1
        while nextPower <= unpaddedLen - 1 { nextPower <<= 1 }
        let chunk = nextPower <= 256 ? 32 : (nextPower / 8)
        return chunk * (((unpaddedLen - 1) / chunk) + 1)
    }

    private static func hmacSha256(key: Data, data: Data) -> Data {
        let mac = HMAC<CryptoKit.SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key))
        return Data(mac)
    }

    private static func hkdfExpand(prk: Data, info: Data, length: Int) -> Data {
        var out = Data()
        out.reserveCapacity(length)
        var t = Data()
        var counter: UInt8 = 1
        while out.count < length {
            var input = Data(t)
            input.append(info)
            input.append(counter)
            t = hmacSha256(key: prk, data: input)
            out.append(t)
            counter &+= 1
        }
        return Data(out.prefix(length))
    }

    private static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for (x, y) in zip(a, b) { diff |= x ^ y }
        return diff == 0
    }

    // MARK: - RFC 8439 ChaCha20 stream cipher (counter starts at 0)

    private static func chacha20XOR(key32: Data, nonce12: Data, input: Data) -> Data {
        let keyWords = (0..<8).map { readUInt32LE(key32, offset: $0 * 4) }
        let nonceWords = (0..<3).map { readUInt32LE(nonce12, offset: $0 * 4) }
        var output = [UInt8](input)
        var counter: UInt32 = 0
        var offset = 0

        while offset < output.count {
            let block = chacha20Block(key: keyWords, counter: counter, nonce: nonceWords)
            let take = min(64, output.count - offset)
            for i in 0..<take {
                output[offset + i] ^= block[i]
            }
            offset += take
            counter &+= 1
        }
        return Data(output)
    }

    private static func chacha20Block(key: [UInt32], counter: UInt32, nonce: [UInt32]) -> [UInt8] {
        var s: [UInt32] = [
            0x61707865, 0x3320646e, 0x79622d32, 0x6b206574,
            key[0], key[1], key[2], key[3],
            key[4], key[5], key[6], key[7],
            counter, nonce[0], nonce[1], nonce[2],
        ]
        let initial = s

        for _ in 0..<10 {
            quarterRound(&s, 0, 4, 8, 12)
            quarterRound(&s, 1, 5, 9, 13)
            quarterRound(&s, 2, 6, 10, 14)
            quarterRound(&s, 3, 7, 11, 15)
            quarterRound(&s, 0, 5, 10, 15)
            quarterRound(&s, 1, 6, 11, 12)
            quarterRound(&s, 2, 7, 8, 13)
            quarterRound(&s, 3, 4, 9, 14)
        }

        var block = [UInt8](repeating: 0, count: 64)
        for i in 0..<16 {
            let w = s[i] &+ initial[i]
            block[i * 4 + 0] = UInt8(w & 0xff)
            block[i * 4 + 1] = UInt8((w >> 8) & 0xff)
            block[i * 4 + 2] = UInt8((w >> 16) & 0xff)
            block[i * 4 + 3] = UInt8((w >> 24) & 0xff)
        }
        return block
    }

    @inline(__always)
    private static func quarterRound(_ s: inout [UInt32], _ a: Int, _ b: Int, _ c: Int, _ d: Int) {
        s[a] = s[a] &+ s[b]; s[d] = rotl(s[d] ^ s[a], 16)
        s[c] = s[c] &+ s[d]; s[b] = rotl(s[b] ^ s[c], 12)
        s[a] = s[a] &+ s[b]; s[d] = rotl(s[d] ^ s[a], 8)
        s[c] = s[c] &+ s[d]; s[b] = rotl(s[b] ^ s[c], 7)
    }

    @inline(__always)
    private static func rotl(_ v: UInt32, _ n: UInt32) -> UInt32 {
        (v << n) | (v >> (32 - n))
    }

    private static func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return UInt32(data[base]) |
            (UInt32(data[base + 1]) << 8) |
            (UInt32(data[base + 2]) << 16) |
            (UInt32(data[base + 3]) << 24)
    }
}
