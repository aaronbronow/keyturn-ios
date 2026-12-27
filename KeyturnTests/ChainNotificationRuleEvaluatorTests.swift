import XCTest
@testable import KeyturnApp

final class ChainNotificationRuleEvaluatorTests: XCTestCase {
    func testBackfillSuppressionLiveMatchingAndDeduplication() throws {
        var chain = try YamlChainParser.appendBlock(
            existingChainYaml: nil,
            dataYaml: "type: agent_birth\ndisplay_name: Builder\nhandle: @builder\nparent:\n  id: root-human"
        )
        let blocks1 = try YamlChainParser.parseBlocks(chain)
        let backfill = ChainNotificationRuleEvaluator.evaluate(
            ledgerId: "l1",
            ledgerLabel: "Demo Node",
            blocks: blocks1,
            isInitialBackfill: true
        )
        XCTAssertTrue(backfill.notifications.isEmpty)
        XCTAssertEqual(backfill.nextState.lastEvaluatedBlockIndex, 0)

        chain = try YamlChainParser.appendBlock(
            existingChainYaml: chain,
            dataYaml: "type: acl_updated\ntarget_id: agent-1\npermissions: read,write"
        )
        let blocks2 = try YamlChainParser.parseBlocks(chain)
        let live = ChainNotificationRuleEvaluator.evaluate(
            ledgerId: "l1",
            ledgerLabel: "Demo Node",
            blocks: blocks2,
            state: backfill.nextState
        )
        XCTAssertEqual(live.notifications.count, 1)
        XCTAssertEqual(live.notifications.first?.ruleId, "notify-acl-widened")
        XCTAssertEqual(live.notifications.first?.channel, "unlock_quorum")

        // Re-running with same state yields zero duplicates
        let deduped = ChainNotificationRuleEvaluator.evaluate(
            ledgerId: "l1",
            ledgerLabel: "Demo Node",
            blocks: blocks2,
            state: live.nextState
        )
        XCTAssertTrue(deduped.notifications.isEmpty)
    }

    func testPrefixGlobAndPlainTextSanitization() throws {
        let chain = try YamlChainParser.appendBlock(
            existingChainYaml: nil,
            dataYaml: "type: agent_birth\ndisplay_name: \"A\\u0007B\"\nhandle: @ab\nparent:\n  id: human"
        )
        let blocks = try YamlChainParser.parseBlocks(chain)
        let res = ChainNotificationRuleEvaluator.evaluate(
            ledgerId: "l1",
            ledgerLabel: "Lab",
            blocks: blocks,
            rules: [
                ChainNotificationRule(
                    id: "glob-test",
                    match: ["type": "agent_*"],
                    channel: "otp_prompts",
                    titleTemplate: "{{display_name}}",
                    bodyTemplate: "{{handle}}"
                ),
            ]
        )
        XCTAssertEqual(res.notifications.count, 1)
        XCTAssertFalse(res.notifications[0].title.contains("\u{07}"))
    }
}
