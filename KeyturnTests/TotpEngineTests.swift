import XCTest
@testable import KeyturnApp

final class TotpEngineTests: XCTestCase {
    func testRfc6238Sha1GoldenVector() {
        let secret = Data("12345678901234567890".utf8)
        XCTAssertEqual(TotpEngine.totpCode(secret: secret, step: 59 / 30, digits: 8, algorithm: .sha1), "94287082")
        XCTAssertEqual(TotpEngine.totpCode(secret: secret, step: 1111111109 / 30, digits: 8, algorithm: .sha1), "07081804")
        XCTAssertEqual(TotpEngine.totpCode(secret: secret, step: 1234567890 / 30, digits: 8, algorithm: .sha1), "89005924")
    }

    func testBase32RoundTrip() throws {
        let raw = Data("Keyturn-Test-Secret".utf8)
        let encoded = TotpEngine.encodeBase32(raw)
        let decoded = try TotpEngine.decodeBase32(encoded)
        XCTAssertEqual(decoded, raw)
    }

    func testAffinePrefixMaskAndUnmaskIsBijective() {
        let epochKey = "epoch-secret-2026"
        for slot in [0, 1, 42, 999, 9999] {
            let masked = TotpEngine.maskSlot(epochKey: epochKey, slot: slot, step: 58_876_000)
            let unmasked = TotpEngine.unmaskSlot(epochKey: epochKey, shown: masked, step: 58_876_000)
            XCTAssertEqual(unmasked, slot)
        }
    }

    func testParsesTotpKeyturnAndNodePairingQrs() throws {
        let totp = try OtpUriParser.parse("otpauth://totp/GitHub:aaron%40example.com?secret=JBSWY3DPEHPK3PXP&issuer=GitHub&digits=6&period=30")
        if case .standardTotp(let issuer, let account, let secret, let digits, let period, let algo) = totp {
            XCTAssertEqual(issuer, "GitHub")
            XCTAssertEqual(account, "aaron@example.com")
            XCTAssertEqual(secret, "JBSWY3DPEHPK3PXP")
            XCTAssertEqual(digits, 6)
            XCTAssertEqual(period, 30)
            XCTAssertEqual(algo, .sha1)
        } else {
            XCTFail("Expected standardTotp")
        }

        let kt = try OtpUriParser.parse("keyturn://pair?secret=JBSWY3DPEHPK3PXP&epoch_key=ek1&slot=7&label=Rack%2001")
        if case .keyturnRotating(let label, _, _, let epochKey, let slot, _) = kt {
            XCTAssertEqual(label, "Rack 01")
            XCTAssertEqual(epochKey, "ek1")
            XCTAssertEqual(slot, 7)
        } else {
            XCTFail("Expected keyturnRotating")
        }

        let nodeJson = """
        {"label":"surf-ai","node_pubkey":"\(String(repeating: "a", count: 64))","relay_wss_url":"wss://bunker-ai.bronow.net","pairing_nonce":"n1","genesis_block_hash":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"}
        """
        let np = try OtpUriParser.parse(nodeJson)
        if case .nodePairing(let label, _, let relay, _, _, _, _) = np {
            XCTAssertEqual(label, "surf-ai")
            XCTAssertEqual(relay, "wss://bunker-ai.bronow.net")
        } else {
            XCTFail("Expected nodePairing")
        }
    }
}
