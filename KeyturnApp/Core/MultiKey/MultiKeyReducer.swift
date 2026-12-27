import CryptoKit
import Foundation

public enum BlockKind: Equatable, Sendable {
    case data
    case control
}

public struct SegmentBudget: Equatable, Sendable {
    public let totalBlocks: Int
    public let dataBlocks: Int
    public let controlBlocks: Int
    public let dataLimitReached: Bool
    public let segmentFull: Bool
    public let shouldTriggerRollover: Bool
    public let remainingDataSlots: Int
    public let remainingControlSlots: Int
}

public struct TrailingWindow: Sendable {
    public let blocks: [YamlChainBlock]
    public let anchorIndex: Int
    public let anchorPrevMetaHash: String
    public let trimmedCount: Int
}

public struct MultiKeyTurnRecord: Equatable, Sendable {
    public let topic: String
    public let eventId: String
    public let intent: String
    public let choice: String
    public let clientId: String
    public let proofSha256: String
    public let timestampMs: Int64
    public let receivedAtMs: Int64
    public let effectiveTsMs: Int64
    public let timeToLiveMs: Int64
    public let distanceToLiveBlocks: Int
    public let blockIndex: Int
    public let metaHash: String
}

public struct MultiKeyCommitRecord: Equatable, Sendable {
    public let topic: String
    public let eventId: String
    public let intent: String
    public let outcome: String
    public let quorumId: String
    public let turnHashes: [String]
    public let actors: [String]
    public let committedAtMs: Int64
    public let blockIndex: Int
    public let metaHash: String
    public let onChain: Bool
}

public struct RejectedTurn: Equatable, Sendable {
    public let blockIndex: Int
    public let clientId: String
    public let reason: String
}

public struct MultiKeyEventState: Identifiable, Equatable, Sendable {
    public var id: String { "\(topic)::\(eventId)" }
    public let topic: String
    public let eventId: String
    public let intent: String
    public let message: String
    public let quorumRequired: Int
    public let eligibleClients: [String]
    public let choices: [String]
    public let timeToLiveMs: Int64
    public let distanceToLiveBlocks: Int
    public let expiresAtMs: Int64
    public let status: String // open | awaiting_keys | committed | cancelled | timed_out
    public let validTurns: [MultiKeyTurnRecord]
    public let rejectedTurns: [RejectedTurn]
    public let commit: MultiKeyCommitRecord?
    public let cancelReason: String?
    public let cancelledBy: String?
}

public struct ReduceOptions: Sendable {
    public let enrolledPubkeys: [String: Data]
    public let clockSkewToleranceMs: Int64
    public let nowMs: Int64

    public init(
        enrolledPubkeys: [String: Data] = [:],
        clockSkewToleranceMs: Int64 = MultiKeyReducer.defaultClockSkewToleranceMs,
        nowMs: Int64 = 0
    ) {
        self.enrolledPubkeys = enrolledPubkeys
        self.clockSkewToleranceMs = clockSkewToleranceMs
        self.nowMs = nowMs
    }
}

public struct ReduceResult: Sendable {
    public let events: [String: MultiKeyEventState]
    public let eventsById: [String: MultiKeyEventState]
    public let blockCount: Int
    public let budget: SegmentBudget
}

public struct ForkWinner: Equatable, Sendable {
    public let branchIndex: Int
    public let chainLength: Int
    public let commitMetaHash: String
    public let tipMetaHash: String
}

/// Pure deterministic M-of-N Windowed Quorum Reducer matching MULTI-KEY-EVENT-SPEC.md,
/// keyturn-web/pkg/multikey/reducer.go, and MultiKeyReducer.kt bit-for-bit.
public enum MultiKeyReducer {
    public static let maxSegmentBlocks = 1024
    public static let maxDataBlocks = 1000
    public static let reservedControlBlocks = 24
    public static let defaultClockSkewToleranceMs: Int64 = 5000

    public enum ReducerError: LocalizedError {
        case verificationFailed(String)
        case invalidSignature(Int, String)
        case forkResolutionFailed(String)

        public var errorDescription: String? {
            switch self {
            case .verificationFailed(let msg): return msg
            case .invalidSignature(let idx, let cid): return "Invalid Ed25519 signature at block \(idx) for client \(cid)"
            case .forkResolutionFailed(let msg): return msg
            }
        }
    }

    public static func computeProofSha256(
        topic: String,
        eventId: String,
        clientId: String,
        choice: String,
        otpStep: Int64,
        otpCode: String
    ) -> String {
        YamlChainParser.sha256Hex("\(topic):\(eventId):\(clientId):\(choice):\(otpStep):\(otpCode)")
    }

    public static func computeQuorumId(
        topic: String,
        eventId: String,
        intent: String,
        outcome: String,
        turnMetaHashes: [String]
    ) -> String {
        let sorted = turnMetaHashes.sorted()
        return YamlChainParser.sha256Hex("\(topic):\(eventId):\(intent):\(outcome):\(sorted.joined(separator: ":"))")
    }

    public static func classifyBlockKind(blockType: String, hasGenesisRollover: Bool) -> BlockKind {
        if hasGenesisRollover { return .control }
        switch blockType {
        case "genesis_rollover", "admin_pair", "acl_updated", "identity_revoked", "container_banned", "cert_rotation":
            return .control
        default:
            return .data
        }
    }

    public static func checkSegmentBudget(_ blocks: [YamlChainBlock]) -> SegmentBudget {
        var dataCount = 0
        var controlCount = 0
        for blk in blocks {
            let type = strField(blk.dataFields, "type")
            let hasRollover = blk.dataFields["genesis_rollover"] != nil
            if classifyBlockKind(blockType: type, hasGenesisRollover: hasRollover) == .control {
                controlCount += 1
            } else {
                dataCount += 1
            }
        }
        return SegmentBudget(
            totalBlocks: blocks.count,
            dataBlocks: dataCount,
            controlBlocks: controlCount,
            dataLimitReached: dataCount >= maxDataBlocks,
            segmentFull: blocks.count >= maxSegmentBlocks,
            shouldTriggerRollover: dataCount >= maxDataBlocks,
            remainingDataSlots: max(0, maxDataBlocks - dataCount),
            remainingControlSlots: max(0, reservedControlBlocks - controlCount)
        )
    }

    public static func retainTrailingWindow(_ blocks: [YamlChainBlock], maxBlocks: Int = maxSegmentBlocks) -> TrailingWindow {
        let cap = maxBlocks <= 0 ? maxSegmentBlocks : maxBlocks
        if blocks.count <= cap {
            let first = blocks.first
            return TrailingWindow(
                blocks: blocks,
                anchorIndex: first?.index ?? 0,
                anchorPrevMetaHash: first?.prevMetaHash ?? YamlChainParser.genesisPrevHash,
                trimmedCount: 0
            )
        }
        let start = blocks.count - cap
        let retained = Array(blocks[start...])
        return TrailingWindow(
            blocks: retained,
            anchorIndex: retained.first!.index,
            anchorPrevMetaHash: retained.first!.prevMetaHash,
            trimmedCount: start
        )
    }

    public static func reduceYaml(_ chainYaml: String, options: ReduceOptions = ReduceOptions()) throws -> ReduceResult {
        let verification = YamlChainParser.verify(chainYaml)
        guard verification.valid else {
            throw ReducerError.verificationFailed(
                "Chain verification failed at block \(verification.tamperedBlockIndex ?? -1) (\(verification.tamperedComponent ?? "unknown")): \(verification.errorMessage ?? "")"
            )
        }
        let blocks = try YamlChainParser.parseBlocks(chainYaml)
        return try reduceBlocks(blocks, options: options)
    }

    public static func reduceBlocks(_ blocks: [YamlChainBlock], options: ReduceOptions = ReduceOptions()) throws -> ReduceResult {
        let skewTol = options.clockSkewToleranceMs > 0 ? options.clockSkewToleranceMs : defaultClockSkewToleranceMs
        var events = [String: MutableEventState]()
        var eventsById = [String: MutableEventState]()
        var seenMetaHashes = Set<String>()
        var seenReplay = Set<String>()

        for blk in blocks {
            if !blk.metaHash.isEmpty {
                if seenMetaHashes.contains(blk.metaHash) { continue }
                seenMetaHashes.insert(blk.metaHash)
            }
            let data = blk.dataFields
            let type = strField(data, "type")
            let topic = strField(data, "topic")
            let eventId = strField(data, "event_id")
            if type.isEmpty || topic.isEmpty || eventId.isEmpty { continue }

            if !options.enrolledPubkeys.isEmpty {
                let clientId = strField(data, "client_id")
                if let pub = options.enrolledPubkeys[clientId] {
                    let sigB64 = "\(blk.metaFields["signer_sig"] ?? "")"
                    let msg = Data(blk.rawDataDoc.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
                    if !verifyEd25519(publicKey: pub, message: msg, signatureBase64: sigB64) {
                        throw ReducerError.invalidSignature(blk.index, clientId)
                    }
                }
            }

            let key = "\(topic)::\(eventId)"
            switch type {
            case "open":
                if events[key] != nil { continue }
                let rawIntent = strField(data, "intent")
                let intent = rawIntent.isEmpty ? String(topic.split(separator: "/").first ?? "") : rawIntent
                let qReq = max(1, intField(data, "quorum_required"))
                let tsMs = longField(data, "ts_ms")
                let ttlMs = longField(data, "time_to_live_ms")
                let dtl = intField(data, "distance_to_live_blocks")
                let rawExp = longField(data, "expires_at_ms")
                let expMs = (rawExp == 0 && tsMs > 0 && ttlMs > 0) ? (tsMs + ttlMs) : rawExp
                let st = MutableEventState(
                    topic: topic,
                    eventId: eventId,
                    intent: intent,
                    message: strField(data, "message"),
                    quorumRequired: qReq,
                    eligibleClients: strListField(data, "eligible_clients"),
                    choices: strListField(data, "choices"),
                    timeToLiveMs: ttlMs,
                    distanceToLiveBlocks: dtl,
                    expiresAtMs: expMs,
                    status: "open"
                )
                events[key] = st
                eventsById[eventId] = st

            case "cancel":
                guard let st = events[key] else { continue }
                if st.status == "committed" || st.status == "cancelled" { continue }
                st.status = "cancelled"
                st.cancelReason = strField(data, "reason")
                st.cancelledBy = strField(data, "client_id")

            case "commit":
                guard let st = events[key] else { continue }
                if st.status == "committed" || st.status == "cancelled" { continue }
                st.status = "committed"
                st.commit = MultiKeyCommitRecord(
                    topic: topic,
                    eventId: eventId,
                    intent: strField(data, "intent"),
                    outcome: strField(data, "outcome"),
                    quorumId: strField(data, "quorum_id"),
                    turnHashes: strListField(data, "turn_hashes"),
                    actors: strListField(data, "actors"),
                    committedAtMs: longField(data, "committed_at_ms"),
                    blockIndex: blk.index,
                    metaHash: blk.metaHash,
                    onChain: true
                )

            case "key_turn":
                guard let st = events[key] else { continue }
                let clientId = strField(data, "client_id")
                if st.status == "committed" || st.status == "cancelled" {
                    st.rejectedTurns.append(RejectedTurn(blockIndex: blk.index, clientId: clientId, reason: "event_closed"))
                    continue
                }
                if !st.eligibleClients.isEmpty && !st.eligibleClients.contains(clientId) {
                    st.rejectedTurns.append(RejectedTurn(blockIndex: blk.index, clientId: clientId, reason: "ineligible_client"))
                    continue
                }
                let proof = strField(data, "proof_sha256")
                let replayKey = "\(clientId)|\(proof)|\(topic)"
                if !proof.isEmpty && seenReplay.contains(replayKey) {
                    st.rejectedTurns.append(RejectedTurn(blockIndex: blk.index, clientId: clientId, reason: "replay_detected"))
                    continue
                }
                if st.validTurns.contains(where: { $0.clientId == clientId }) {
                    st.rejectedTurns.append(RejectedTurn(blockIndex: blk.index, clientId: clientId, reason: "duplicate_client"))
                    continue
                }
                let tsMs = longField(data, "ts_ms")
                let rxMs = longField(data, "received_at_ms")
                let effTs = effectiveTimestamp(tsMs: tsMs, rxMs: rxMs, skewTolMs: skewTol)
                if st.expiresAtMs > 0 && effTs > st.expiresAtMs {
                    st.rejectedTurns.append(RejectedTurn(blockIndex: blk.index, clientId: clientId, reason: "expired"))
                    continue
                }
                if !proof.isEmpty { seenReplay.insert(replayKey) }
                let rawChoice = strField(data, "choice")
                let choice = rawChoice.isEmpty ? st.intent : rawChoice
                st.validTurns.append(
                    MultiKeyTurnRecord(
                        topic: topic,
                        eventId: eventId,
                        intent: st.intent,
                        choice: choice,
                        clientId: clientId,
                        proofSha256: proof,
                        timestampMs: tsMs,
                        receivedAtMs: rxMs,
                        effectiveTsMs: effTs,
                        timeToLiveMs: longField(data, "time_to_live_ms"),
                        distanceToLiveBlocks: intField(data, "distance_to_live_blocks"),
                        blockIndex: blk.index,
                        metaHash: blk.metaHash
                    )
                )
                st.status = "awaiting_keys"
                if let derived = evaluateQuorum(st, choice: choice) {
                    st.status = "committed"
                    st.commit = derived
                }

            default:
                break
            }
        }

        for st in events.values {
            if st.status == "open" || st.status == "awaiting_keys" {
                if options.nowMs > 0 && st.expiresAtMs > 0 && options.nowMs > st.expiresAtMs {
                    st.status = "timed_out"
                } else if st.rejectedTurns.contains(where: { $0.reason == "expired" }) {
                    st.status = "timed_out"
                }
            }
        }

        let frozen = events.mapValues { $0.freeze() }
        let frozenById = eventsById.mapValues { $0.freeze() }
        return ReduceResult(
            events: frozen,
            eventsById: frozenById,
            blockCount: blocks.count,
            budget: checkSegmentBudget(blocks)
        )
    }

    public static func resolveCompetingForks(branches: [String], quorumId: String) throws -> ForkWinner {
        guard !branches.isEmpty else {
            throw ReducerError.forkResolutionFailed("No branches supplied")
        }
        var best: ForkWinner?
        for (index, raw) in branches.enumerated() {
            guard YamlChainParser.verify(raw).valid,
                  let blocks = try? YamlChainParser.parseBlocks(raw),
                  !blocks.isEmpty else { continue }
            guard let commitBlock = blocks.first(where: {
                strField($0.dataFields, "type") == "commit" && strField($0.dataFields, "quorum_id") == quorumId
            }) else { continue }
            let cand = ForkWinner(
                branchIndex: index,
                chainLength: blocks.count,
                commitMetaHash: commitBlock.metaHash,
                tipMetaHash: blocks.last!.metaHash
            )
            if let current = best {
                if isBetterBranch(cand, current) { best = cand }
            } else {
                best = cand
            }
        }
        guard let winner = best else {
            throw ReducerError.forkResolutionFailed("No valid branch contains commit for quorum_id \(quorumId)")
        }
        return winner
    }

    private static func isBetterBranch(_ cand: ForkWinner, _ cur: ForkWinner) -> Bool {
        if cand.chainLength != cur.chainLength { return cand.chainLength > cur.chainLength }
        if cand.commitMetaHash != cur.commitMetaHash { return cand.commitMetaHash < cur.commitMetaHash }
        return cand.tipMetaHash < cur.tipMetaHash
    }

    private static func evaluateQuorum(_ st: MutableEventState, choice: String) -> MultiKeyCommitRecord? {
        let matching = st.validTurns.filter { $0.choice == choice }
        let m = st.quorumRequired
        if matching.count < m { return nil }

        var bestSubset: [MultiKeyTurnRecord]?
        var cur = [MultiKeyTurnRecord]()
        func search(start: Int) {
            if bestSubset != nil { return }
            if cur.count == m {
                if subsetSatisfiesBounds(st, cur) {
                    bestSubset = cur
                }
                return
            }
            let limit = matching.count - (m - cur.count)
            if start > limit { return }
            for i in start...limit {
                cur.append(matching[i])
                search(start: i + 1)
                cur.removeLast()
            }
        }
        search(start: 0)
        guard let subset = bestSubset else { return nil }

        let turnHashes = subset.map(\.metaHash).sorted()
        let actors = subset.map(\.clientId).sorted()
        let quorumId = computeQuorumId(
            topic: st.topic,
            eventId: st.eventId,
            intent: st.intent,
            outcome: choice,
            turnMetaHashes: turnHashes
        )
        return MultiKeyCommitRecord(
            topic: st.topic,
            eventId: st.eventId,
            intent: st.intent,
            outcome: choice,
            quorumId: quorumId,
            turnHashes: turnHashes,
            actors: actors,
            committedAtMs: subset.map(\.effectiveTsMs).max() ?? 0,
            blockIndex: subset.map(\.blockIndex).max() ?? 0,
            metaHash: "",
            onChain: false
        )
    }

    private static func subsetSatisfiesBounds(_ st: MutableEventState, _ subset: [MultiKeyTurnRecord]) -> Bool {
        guard let first = subset.first else { return false }
        var minBlk = first.blockIndex
        var maxBlk = first.blockIndex
        var minTs = first.effectiveTsMs
        var maxTs = first.effectiveTsMs
        var effDtl = st.distanceToLiveBlocks
        var effTtl = st.timeToLiveMs
        var seenClients = Set<String>()

        for t in subset {
            if seenClients.contains(t.clientId) { return false }
            seenClients.insert(t.clientId)
            minBlk = min(minBlk, t.blockIndex)
            maxBlk = max(maxBlk, t.blockIndex)
            minTs = min(minTs, t.effectiveTsMs)
            maxTs = max(maxTs, t.effectiveTsMs)
            if t.distanceToLiveBlocks > 0 && (effDtl <= 0 || t.distanceToLiveBlocks < effDtl) {
                effDtl = t.distanceToLiveBlocks
            }
            if t.timeToLiveMs > 0 && (effTtl <= 0 || t.timeToLiveMs < effTtl) {
                effTtl = t.timeToLiveMs
            }
            if st.expiresAtMs > 0 && t.effectiveTsMs > st.expiresAtMs { return false }
        }
        if effDtl > 0 && (maxBlk - minBlk) > effDtl { return false }
        if effTtl > 0 && (maxTs - minTs) > effTtl { return false }
        return true
    }

    private static func effectiveTimestamp(tsMs: Int64, rxMs: Int64, skewTolMs: Int64) -> Int64 {
        if tsMs == 0 { return rxMs }
        if rxMs > 0 && abs(rxMs - tsMs) > skewTolMs { return rxMs }
        return tsMs
    }

    private static func verifyEd25519(publicKey: Data, message: Data, signatureBase64: String) -> Bool {
        guard !signatureBase64.isEmpty,
              let sig = Data(base64Encoded: signatureBase64),
              let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey) else {
            return false
        }
        return pub.isValidSignature(sig, for: message)
    }

    private static func strField(_ map: [String: Any], _ key: String) -> String {
        guard let v = map[key], !(v is NSNull) else { return "" }
        return "\(v)"
    }

    private static func intField(_ map: [String: Any], _ key: String) -> Int {
        Int(longField(map, key))
    }

    private static func longField(_ map: [String: Any], _ key: String) -> Int64 {
        guard let v = map[key] else { return 0 }
        if let i = v as? Int64 { return i }
        if let i = v as? Int { return Int64(i) }
        if let d = v as? Double { return Int64(d) }
        if let s = v as? String { return Int64(s) ?? 0 }
        return 0
    }

    private static func strListField(_ map: [String: Any], _ key: String) -> [String] {
        guard let arr = map[key] as? [Any] else { return [] }
        return arr.compactMap { ($0 is NSNull) ? nil : "\($0)" }
    }

    private final class MutableEventState {
        let topic: String
        let eventId: String
        let intent: String
        let message: String
        let quorumRequired: Int
        let eligibleClients: [String]
        let choices: [String]
        let timeToLiveMs: Int64
        let distanceToLiveBlocks: Int
        let expiresAtMs: Int64
        var status: String
        var validTurns = [MultiKeyTurnRecord]()
        var rejectedTurns = [RejectedTurn]()
        var commit: MultiKeyCommitRecord?
        var cancelReason: String?
        var cancelledBy: String?

        init(
            topic: String,
            eventId: String,
            intent: String,
            message: String,
            quorumRequired: Int,
            eligibleClients: [String],
            choices: [String],
            timeToLiveMs: Int64,
            distanceToLiveBlocks: Int,
            expiresAtMs: Int64,
            status: String
        ) {
            self.topic = topic
            self.eventId = eventId
            self.intent = intent
            self.message = message
            self.quorumRequired = quorumRequired
            self.eligibleClients = eligibleClients
            self.choices = choices
            self.timeToLiveMs = timeToLiveMs
            self.distanceToLiveBlocks = distanceToLiveBlocks
            self.expiresAtMs = expiresAtMs
            self.status = status
        }

        func freeze() -> MultiKeyEventState {
            MultiKeyEventState(
                topic: topic,
                eventId: eventId,
                intent: intent,
                message: message,
                quorumRequired: quorumRequired,
                eligibleClients: eligibleClients,
                choices: choices,
                timeToLiveMs: timeToLiveMs,
                distanceToLiveBlocks: distanceToLiveBlocks,
                expiresAtMs: expiresAtMs,
                status: status,
                validTurns: validTurns,
                rejectedTurns: rejectedTurns,
                commit: commit,
                cancelReason: cancelReason,
                cancelledBy: cancelledBy
            )
        }
    }
}
