import XCTest
@testable import KeyturnApp

final class DeviceKeyAndNip44Tests: XCTestCase {
    func testDerivesDeterministicDualKeysAndVerifiesEd25519() {
        let seed = Data(repeating: 0x42, count: 32)
        let mgrA = DeviceKeyManager(vault: InMemorySeedVault(seed: seed))
        let mgrB = DeviceKeyManager(vault: InMemorySeedVault(seed: seed))

        let idA = mgrA.getIdentity()
        let idB = mgrB.getIdentity()
        XCTAssertEqual(idA, idB)
        XCTAssertTrue(idA.nostrNpub.hasPrefix("npub1"))

        let msg = Data("keyturn-approve".utf8)
        let sig = mgrA.signEd25519(message: msg)
        let pub = Data(base64Encoded: idA.ed25519PublicKeyBase64)!
        XCTAssertTrue(DeviceKeyManager.verifyEd25519(publicKey: pub, message: msg, signature: sig))
        XCTAssertFalse(DeviceKeyManager.verifyEd25519(publicKey: pub, message: Data("tampered".utf8), signature: sig))
    }

    func testNip44RoundTripBetweenDeviceAndNode() throws {
        let device = DeviceKeyManager(vault: InMemorySeedVault(seed: Data(repeating: 0x11, count: 32)))
        let node = DeviceKeyManager(vault: InMemorySeedVault(seed: Data(repeating: 0x22, count: 32)))

        let deviceConv = try Nip44Cipher.getConversationKey(
            privKey32: device.nostrPrivateKeyBytes(),
            peerPubKeyHex64: node.getIdentity().nostrPubkeyHex
        )
        let nodeConv = try Nip44Cipher.getConversationKey(
            privKey32: node.nostrPrivateKeyBytes(),
            peerPubKeyHex64: device.getIdentity().nostrPubkeyHex
        )
        XCTAssertEqual(deviceConv, nodeConv)

        let secret = "{\"decision\":\"allow\",\"request_id\":\"req-99\"}"
        let encrypted = try Nip44Cipher.encrypt(plaintext: secret, conversationKey32: deviceConv)
        let decrypted = try Nip44Cipher.decrypt(payloadBase64: encrypted, conversationKey32: nodeConv)
        XCTAssertEqual(decrypted, secret)
    }
}
