import CryptoKit
import XCTest
import Yams
@testable import KeyturnApp

private struct ExpectedMultiKeyFixture: Decodable {
    let file: String
    let event_id: String
    let status: String
    let outcome: String?
    let quorum_id: String?
    let actors: [String]?
    let turn_hashes: [String]?
    let rejected_reasons: [String]?
    let fork_winner_index: Int?
    let fork_commit_hash: String?
}

final class MultiKeyReducerTests: XCTestCase {
    private func multiKeyDir() throws -> URL {
        let bundle = Bundle(for: Self.self)
        if let url = bundle.url(forResource: "expected", withExtension: "json", subdirectory: "Resources/multi-key") {
            return url.deletingLastPathComponent()
        }
        if let url = bundle.url(forResource: "expected", withExtension: "json", subdirectory: "multi-key") {
            return url.deletingLastPathComponent()
        }
        if let url = bundle.url(forResource: "expected", withExtension: "json") {
            return url.deletingLastPathComponent()
        }
        throw NSError(domain: "MultiKeyReducerTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing multi-key fixtures in test bundle"])
    }

    func testAllEightSharedGoldenFixturesMatchGoBitForBit() throws {
        let dir = try multiKeyDir()
        let expectedData = try Data(contentsOf: dir.appendingPathComponent("expected.json"))
        let fixtures = try JSONDecoder().decode([ExpectedMultiKeyFixture].self, from: expectedData)
        XCTAssertEqual(fixtures.count, 8)

        for fx in fixtures {
            let raw = try String(contentsOf: dir.appendingPathComponent(fx.file), encoding: .utf8)
            if let winnerIdx = fx.fork_winner_index, let qId = fx.quorum_id {
                let parsed = try Yams.load(yaml: raw) as? [String: Any]
                let branchA = parsed?["branch_a"] as? String ?? ""
                let branchB = parsed?["branch_b"] as? String ?? ""
                let winner = try MultiKeyReducer.resolveCompetingForks(branches: [branchA, branchB], quorumId: qId)
                XCTAssertEqual(winner.branchIndex, winnerIdx, "\(fx.file) fork_winner_index mismatch")
                if let expectedCommit = fx.fork_commit_hash {
                    XCTAssertEqual(winner.commitMetaHash, expectedCommit, "\(fx.file) fork_commit_hash mismatch")
                }
                continue
            }

            let res = try MultiKeyReducer.reduceYaml(raw)
            guard let ev = res.eventsById[fx.event_id] else {
                XCTFail("\(fx.file): missing event_id \(fx.event_id)")
                continue
            }
            XCTAssertEqual(ev.status, fx.status, "\(fx.file) status mismatch")
            if let expectedOutcome = fx.outcome {
                XCTAssertEqual(ev.commit?.outcome, expectedOutcome, "\(fx.file) outcome mismatch")
            }
            if let expectedQid = fx.quorum_id {
                XCTAssertEqual(ev.commit?.quorumId, expectedQid, "\(fx.file) quorum_id mismatch")
            }
            if let expectedActors = fx.actors {
                XCTAssertEqual(ev.commit?.actors, expectedActors, "\(fx.file) actors mismatch")
            }
            if let expectedTurnHashes = fx.turn_hashes {
                XCTAssertEqual(ev.commit?.turnHashes, expectedTurnHashes, "\(fx.file) turn_hashes mismatch")
            }
            if let expectedReasons = fx.rejected_reasons {
                let actualReasons = ev.rejectedTurns.map(\.reason)
                for r in expectedReasons {
                    XCTAssertTrue(actualReasons.contains(r), "\(fx.file): missing rejected reason \(r), got \(actualReasons)")
                }
            }
        }
    }

    func testSegmentBudgetAndTrailingWindowEnforce1024Cap() throws {
        var chain: String? = nil
        for i in 0..<1002 {
            let doc = i == 0 ? "type: genesis_rollover\nseq: 0" : "type: key_turn\nseq: \(i)"
            chain = try YamlChainParser.appendBlock(existingChainYaml: chain, dataYaml: doc)
        }
        let blocks = try YamlChainParser.parseBlocks(chain!)
        let budget = MultiKeyReducer.checkSegmentBudget(blocks)
        XCTAssertTrue(budget.dataLimitReached)
        XCTAssertTrue(budget.shouldTriggerRollover)

        let window = MultiKeyReducer.retainTrailingWindow(blocks, maxBlocks: 500)
        XCTAssertEqual(window.blocks.count, 500)
        XCTAssertEqual(window.trimmedCount, 502)
    }

    func testTamperedChainAndInvalidSignatureAreRejected() throws {
        let priv = Curve25519.Signing.PrivateKey()
        let pub = priv.publicKey.rawRepresentation
        let dataYaml = "type: open\ntopic: unlock/test\nevent_id: e1\nclient_id: c1\nquorum_required: 1"
        let chain = try YamlChainParser.appendBlock(
            existingChainYaml: nil,
            dataYaml: dataYaml,
            extraMeta: ["signer_sig": Data("invalid-sig".utf8).base64EncodedString()]
        )
        XCTAssertThrowsError(try MultiKeyReducer.reduceYaml(chain, options: ReduceOptions(enrolledPubkeys: ["c1": pub])))
    }
}
