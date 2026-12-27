import XCTest
@testable import KeyturnApp

final class YamlChainParserTests: XCTestCase {
    func testCanonicalJsonDoesNotEscapeHtmlCharacters() {
        let json = YamlChainParser.encodeCanonicalJson([
            "z": "a<b&c>d/e",
            "a": 1,
        ])
        XCTAssertEqual(json, #"{"a":1,"z":"a<b&c>d/e"}"#)
    }

    func testVerifiesGoGoldenPackablockFixture() throws {
        let bundle = Bundle(for: Self.self)
        guard let url = bundle.url(forResource: "packablock-example", withExtension: "yaml", subdirectory: "Resources")
            ?? bundle.url(forResource: "packablock-example", withExtension: "yaml") else {
            XCTFail("Missing packablock-example.yaml fixture")
            return
        }
        let raw = try String(contentsOf: url, encoding: .utf8)
        let verification = YamlChainParser.verify(raw)
        XCTAssertTrue(verification.valid, "Expected valid fixture, got: \(verification.errorMessage ?? "unknown")")
        XCTAssertGreaterThan(verification.blockCount, 0)
    }

    func testAppendAndVerifyMultiBlockChainDetectsTampering() throws {
        var chain = try YamlChainParser.appendBlock(existingChainYaml: nil, dataYaml: "event: genesis\nnode: test")
        chain = try YamlChainParser.appendBlock(existingChainYaml: chain, dataYaml: "event: decision\ndecision: allow")
        let ok = YamlChainParser.verify(chain)
        XCTAssertTrue(ok.valid)
        XCTAssertEqual(ok.blockCount, 2)

        let tampered = chain.replacingOccurrences(of: "decision: allow", with: "decision: deny")
        let bad = YamlChainParser.verify(tampered)
        XCTAssertFalse(bad.valid)
        XCTAssertEqual(bad.tamperedComponent, "data_hash")
        XCTAssertEqual(bad.tamperedBlockIndex, 1)
    }
}
