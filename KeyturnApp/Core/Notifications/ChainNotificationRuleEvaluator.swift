import Foundation

public struct ChainNotificationRule: Sendable {
    public let id: String
    public let enabled: Bool
    public let ledgers: [String]
    public let match: [String: Any]
    public let channel: String
    public let titleTemplate: String
    public let bodyTemplate: String
    public let actions: [String]
    public let cooldownSec: Int

    public init(
        id: String,
        enabled: Bool = true,
        ledgers: [String] = ["*"],
        match: [String: Any],
        channel: String,
        titleTemplate: String,
        bodyTemplate: String,
        actions: [String] = ["inspect"],
        cooldownSec: Int = 0
    ) {
        self.id = id
        self.enabled = enabled
        self.ledgers = ledgers
        self.match = match
        self.channel = channel
        self.titleTemplate = titleTemplate
        self.bodyTemplate = bodyTemplate
        self.actions = actions
        self.cooldownSec = cooldownSec
    }

    public func withEnabled(_ enabled: Bool) -> ChainNotificationRule {
        ChainNotificationRule(
            id: id,
            enabled: enabled,
            ledgers: ledgers,
            match: match,
            channel: channel,
            titleTemplate: titleTemplate,
            bodyTemplate: bodyTemplate,
            actions: actions,
            cooldownSec: cooldownSec
        )
    }
}

extension ChainNotificationRule: @unchecked Sendable {}

public struct ChainNotificationEvent: Identifiable, Equatable, Sendable {
    public var id: String { "\(ruleId)::\(metaHash)" }
    public let ruleId: String
    public let ledgerId: String
    public let blockIndex: Int
    public let metaHash: String
    public let channel: String
    public let title: String
    public let body: String
    public let actions: [String]
}

public struct RuleCursorState: Equatable, Sendable {
    public let lastEvaluatedBlockIndex: Int
    public let seenKeys: Set<String>

    public init(lastEvaluatedBlockIndex: Int = -1, seenKeys: Set<String> = []) {
        self.lastEvaluatedBlockIndex = lastEvaluatedBlockIndex
        self.seenKeys = seenKeys
    }
}

public struct RuleEvaluationResult: Sendable {
    public let notifications: [ChainNotificationEvent]
    public let nextState: RuleCursorState
}

/// Pure deterministic local yaml-chain notification rule evaluator matching
/// NOTIFICATIONS-SPEC.md Section 4 and ChainNotificationRuleEvaluator.kt.
public enum ChainNotificationRuleEvaluator {
    public static let maxRenderedFieldLen = 140

    private static let templateVarRegex = try! NSRegularExpression(pattern: #"\{\{\s*([a-zA-Z0-9_.-]+)\s*\}\}"#)

    public static func defaultRules() -> [ChainNotificationRule] {
        [
            ChainNotificationRule(
                id: "notify-agent-birth",
                enabled: true,
                ledgers: ["*"],
                match: ["type": "agent_birth"],
                channel: "otp_prompts",
                titleTemplate: "New agent created: {{display_name}}",
                bodyTemplate: "{{handle}} on {{ledger_label}} (parent: {{parent.id}})",
                actions: ["inspect", "suspend_agent"]
            ),
            ChainNotificationRule(
                id: "notify-acl-widened",
                enabled: true,
                ledgers: ["*"],
                match: ["type": "acl_updated"],
                channel: "unlock_quorum",
                titleTemplate: "Permissions updated on {{ledger_label}}",
                bodyTemplate: "{{target_id}} granted {{permissions}}",
                actions: ["inspect"]
            ),
            ChainNotificationRule(
                id: "notify-multikey-commit",
                enabled: true,
                ledgers: ["*"],
                match: ["type": "commit", "intent": "unlock"],
                channel: "aicomputer_status",
                titleTemplate: "Timed lock completed",
                bodyTemplate: "{{topic}} committed by {{actors}}",
                actions: ["inspect"]
            ),
        ]
    }

    public static func evaluate(
        ledgerId: String,
        ledgerLabel: String,
        blocks: [YamlChainBlock],
        rules: [ChainNotificationRule] = defaultRules(),
        state: RuleCursorState = RuleCursorState(),
        isInitialBackfill: Bool = false
    ) -> RuleEvaluationResult {
        var nextSeen = state.seenKeys
        let tipIndex = max(state.lastEvaluatedBlockIndex, blocks.map(\.index).max() ?? state.lastEvaluatedBlockIndex)

        if isInitialBackfill {
            return RuleEvaluationResult(
                notifications: [],
                nextState: RuleCursorState(lastEvaluatedBlockIndex: tipIndex, seenKeys: nextSeen)
            )
        }

        var emitted = [ChainNotificationEvent]()
        var maxCursor = state.lastEvaluatedBlockIndex

        for blk in blocks.sorted(by: { $0.index < $1.index }) {
            if blk.index <= state.lastEvaluatedBlockIndex { continue }
            if blk.index > maxCursor { maxCursor = blk.index }

            for rule in rules {
                guard rule.enabled, ledgerMatches(rule.ledgers, ledgerId) else { continue }
                guard matchCriteria(blk.dataFields, rule.match) else { continue }

                let dedupeKey = "\(rule.id)::\(blk.metaHash)"
                if !blk.metaHash.isEmpty {
                    if nextSeen.contains(dedupeKey) { continue }
                    nextSeen.insert(dedupeKey)
                }

                emitted.append(
                    ChainNotificationEvent(
                        ruleId: rule.id,
                        ledgerId: ledgerId,
                        blockIndex: blk.index,
                        metaHash: blk.metaHash,
                        channel: rule.channel,
                        title: renderTemplate(rule.titleTemplate, blk.dataFields, ledgerLabel),
                        body: renderTemplate(rule.bodyTemplate, blk.dataFields, ledgerLabel),
                        actions: rule.actions
                    )
                )
            }
        }

        return RuleEvaluationResult(
            notifications: emitted,
            nextState: RuleCursorState(lastEvaluatedBlockIndex: maxCursor, seenKeys: nextSeen)
        )
    }

    private static func ledgerMatches(_ allowed: [String], _ ledgerId: String) -> Bool {
        allowed.isEmpty || allowed.contains("*") || allowed.contains(ledgerId)
    }

    private static func matchCriteria(_ data: [String: Any], _ criteria: [String: Any]) -> Bool {
        guard !criteria.isEmpty else { return false }
        for (path, expected) in criteria {
            guard let actual = lookupDotPath(data, path) else { return false }
            if !valueMatches(actual, expected) { return false }
        }
        return true
    }

    private static func valueMatches(_ actual: Any, _ expected: Any) -> Bool {
        let actStr = scalarString(actual)
        if let expStr = expected as? String {
            if expStr.hasSuffix("*") {
                return actStr.hasPrefix(String(expStr.dropLast()))
            }
            return actStr == expStr
        }
        if let arr = expected as? [Any] {
            return arr.contains { valueMatches(actual, $0) }
        }
        return actStr == scalarString(expected)
    }

    private static func lookupDotPath(_ data: [String: Any], _ path: String) -> Any? {
        var cur: Any? = data
        for segment in path.split(separator: ".") {
            guard let map = cur as? [String: Any], let next = map[String(segment)] else {
                return nil
            }
            cur = next
        }
        return cur
    }

    private static func renderTemplate(_ tmpl: String, _ data: [String: Any], _ ledgerLabel: String) -> String {
        let ns = tmpl as NSString
        let matches = templateVarRegex.matches(in: tmpl, range: NSRange(location: 0, length: ns.length))
        var result = tmpl
        for match in matches.reversed() {
            let keyRange = match.range(at: 1)
            let key = ns.substring(with: keyRange)
            let replacement: String
            if key == "ledger_label" {
                replacement = sanitizePlain(ledgerLabel)
            } else if let value = lookupDotPath(data, key), !(value is NSNull) {
                replacement = sanitizePlain(scalarString(value))
            } else {
                replacement = ""
            }
            if let swiftRange = Range(match.range, in: result) {
                result.replaceSubrange(swiftRange, with: replacement)
            }
        }
        return sanitizePlain(result)
    }

    private static func scalarString(_ value: Any?) -> String {
        guard let v = value, !(v is NSNull) else { return "" }
        if let s = v as? String { return s }
        if let arr = v as? [Any] {
            return arr.compactMap { ($0 is NSNull) ? nil : "\($0)" }.joined(separator: ", ")
        }
        return "\(v)"
    }

    private static func sanitizePlain(_ s: String) -> String {
        var clean = ""
        clean.reserveCapacity(s.count)
        for scalar in s.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar) {
                clean.append(" ")
            } else {
                clean.unicodeScalars.append(scalar)
            }
        }
        let trimmed = clean.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count > maxRenderedFieldLen {
            return String(trimmed.prefix(maxRenderedFieldLen))
        }
        return trimmed
    }
}
