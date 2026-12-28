import Foundation

/// Offline demo ledger transport that seeds a valid yaml-chain genesis block,
/// enqueues simulated 2FA / audit alerts / 2-of-2 timed unlocks, and appends signed verdicts locally.
public final class DemoLedgerTransport: LedgerSyncTransport, @unchecked Sendable {
    private let chainStore: YamlChainStore
    private let lock = NSLock()
    private var pending = [PendingApproval]()

    public init(chainStore: YamlChainStore) {
        self.chainStore = chainStore
    }

    public func seedDemoChainIfEmpty(_ ledger: PairedLedger) {
        let existing = chainStore.readRaw(ledger.id)
        if let raw = existing, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return
        }
        let genesis = """
        event: genesis
        ledger: \(ledger.label)
        policy: fail_closed_120s
        """
        _ = try? chainStore.append(ledger.id, dataYaml: genesis, extraMeta: ["actor": "system"])
    }

    public func enqueueSimulatedApproval(_ ledger: PairedLedger, kind: ApprovalKind) -> PendingApproval {
        let now = Int64(Date().timeIntervalSince1970)
        let id = "req-\(UUID().uuidString.prefix(8))"
        let approval: PendingApproval
        if kind == .blockAlert {
            approval = PendingApproval(
                requestId: id,
                ledgerId: ledger.id,
                ledgerLabel: ledger.label,
                kind: .blockAlert,
                title: "New container enrolled",
                detail: "Container worker-04 requested secret broker read scope.",
                policyScope: "audit:enrollment",
                createdAtEpochSec: now,
                expiresAtEpochSec: now + 120
            )
        } else {
            approval = PendingApproval(
                requestId: id,
                ledgerId: ledger.id,
                ledgerLabel: ledger.label,
                kind: .twoFactor,
                title: "Approve secret access",
                detail: "Session broker asked to mint a 15-minute deploy token.",
                policyScope: "session_2fa",
                createdAtEpochSec: now,
                expiresAtEpochSec: now + 120
            )
        }
        lock.lock()
        pending.insert(approval, at: 0)
        lock.unlock()
        return approval
    }

    public func enqueueSimulatedPolicyGate(
        _ ledger: PairedLedger,
        repoSlug: String,
        snapshot: SbomRepoDiffSnapshot
    ) -> PendingApproval {
        let now = Int64(Date().timeIntervalSince1970)
        let id = "sbom-\(UUID().uuidString.prefix(8))"
        var parts: [String] = []
        if snapshot.counts.downgrade > 0 { parts.append("\(snapshot.counts.downgrade) downgrade") }
        if snapshot.counts.major > 0 { parts.append("\(snapshot.counts.major) major") }
        if snapshot.counts.removed > 0 { parts.append("\(snapshot.counts.removed) removed") }
        if snapshot.counts.added > 0 { parts.append("\(snapshot.counts.added) added") }
        if snapshot.counts.minor > 0 { parts.append("\(snapshot.counts.minor) minor") }
        if snapshot.counts.patch > 0 { parts.append("\(snapshot.counts.patch) patch") }
        let summary = parts.isEmpty ? "no dependency changes" : parts.joined(separator: ", ")

        let approval = PendingApproval(
            requestId: id,
            ledgerId: ledger.id,
            ledgerLabel: "\(ledger.label) · SBOM Gate",
            kind: .twoFactor,
            title: "Policy gate: \(repoSlug)",
            detail: "Release \(snapshot.prevTag) → \(snapshot.latestTag) failed policy closed (\(summary)). Sign to pass gate.",
            policyScope: "sbom_gate:\(snapshot.latestTag)",
            createdAtEpochSec: now,
            expiresAtEpochSec: now + 120
        )
        lock.lock()
        pending.insert(approval, at: 0)
        lock.unlock()
        return approval
    }

    public func enqueueSimulatedMultiKeyUnlock(_ ledger: PairedLedger) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let eventId = "evt-\(UUID().uuidString.prefix(6))"
        let expiresMs = nowMs + 120_000

        let openBlock = """
        type: open
        topic: unlock/rack-01
        event_id: \(eventId)
        intent: unlock
        message: Unlock rack-01 timed gate
        quorum_required: 2
        time_to_live_ms: 120000
        distance_to_live_blocks: 10
        ts_ms: \(nowMs)
        expires_at_ms: \(expiresMs)
        choices:
          - unlock
          - reject
        """
        _ = try? chainStore.append(ledger.id, dataYaml: openBlock, extraMeta: ["actor": "demo-node"])

        let proof1 = MultiKeyReducer.computeProofSha256(
            topic: "unlock/rack-01",
            eventId: eventId,
            clientId: "node-alpha",
            choice: "unlock",
            otpStep: nowMs / 30_000,
            otpCode: "123456"
        )
        let turn1Block = """
        type: key_turn
        topic: unlock/rack-01
        event_id: \(eventId)
        client_id: node-alpha
        choice: unlock
        proof_sha256: \(proof1)
        ts_ms: \(nowMs + 1000)
        received_at_ms: \(nowMs + 1000)
        time_to_live_ms: 120000
        distance_to_live_blocks: 10
        """
        _ = try? chainStore.append(ledger.id, dataYaml: turn1Block, extraMeta: ["actor": "node-alpha"])
    }

    public func syncChain(ledger: PairedLedger) async -> Result<String, Error> {
        seedDemoChainIfEmpty(ledger)
        return .success(chainStore.readRaw(ledger.id) ?? "")
    }

    public func fetchPendingApprovals(ledger: PairedLedger) async -> Result<[PendingApproval], Error> {
        let now = Int64(Date().timeIntervalSince1970)
        lock.lock()
        pending.removeAll { $0.isExpired(now) }
        let items = pending.filter { $0.ledgerId == ledger.id }
        lock.unlock()
        return .success(items)
    }

    public func submitDecision(
        ledger: PairedLedger,
        approval: PendingApproval,
        decision: ApprovalDecision,
        signerPubkey: String,
        signatureBase64: String
    ) async -> DecisionSubmissionResult {
        lock.lock()
        pending.removeAll { $0.requestId == approval.requestId }
        lock.unlock()

        let dataYaml = """
        event: decision
        request_id: \(approval.requestId)
        decision: \(decision.wireValue)
        kind: \(approval.kind.rawValue)
        """
        do {
            let updated = try chainStore.append(
                ledger.id,
                dataYaml: dataYaml,
                extraMeta: [
                    "signer_pubkey": signerPubkey,
                    "signer_sig": signatureBase64,
                ]
            )
            return DecisionSubmissionResult(accepted: true, updatedChainYaml: updated)
        } catch {
            return DecisionSubmissionResult(accepted: false, errorMessage: error.localizedDescription)
        }
    }

    public func submitMultiKeyTurn(
        ledger: PairedLedger,
        topic: String,
        eventId: String,
        clientId: String,
        choice: String,
        proofSha256: String
    ) async -> MultiKeyTurnSubmissionResult {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let turnYaml = """
        type: key_turn
        topic: \(topic)
        event_id: \(eventId)
        client_id: \(clientId)
        choice: \(choice)
        proof_sha256: \(proofSha256)
        ts_ms: \(nowMs)
        received_at_ms: \(nowMs)
        time_to_live_ms: 120000
        distance_to_live_blocks: 10
        """
        do {
            var updated = try chainStore.append(ledger.id, dataYaml: turnYaml, extraMeta: ["actor": clientId])
            var committed = false
            if let result = try? MultiKeyReducer.reduceYaml(updated),
               let event = result.events["\(topic)::\(eventId)"],
               event.status == "committed",
               let commit = event.commit {
                committed = true
                if !commit.onChain {
                    let actorsYaml = commit.actors.map { "  - \($0)" }.joined(separator: "\n")
                    let hashesYaml = commit.turnHashes.map { "  - \($0)" }.joined(separator: "\n")
                    let commitYaml = """
                    type: commit
                    topic: \(topic)
                    event_id: \(eventId)
                    intent: \(commit.intent)
                    outcome: \(commit.outcome)
                    quorum_id: \(commit.quorumId)
                    committed_at_ms: \(commit.committedAtMs)
                    actors:
                    \(actorsYaml)
                    turn_hashes:
                    \(hashesYaml)
                    """
                    updated = try chainStore.append(ledger.id, dataYaml: commitYaml, extraMeta: ["actor": clientId])
                }
            }
            return MultiKeyTurnSubmissionResult(accepted: true, committed: committed, updatedChainYaml: updated)
        } catch {
            return MultiKeyTurnSubmissionResult(accepted: false, errorMessage: error.localizedDescription)
        }
    }
}
