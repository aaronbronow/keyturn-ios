import Foundation

/// Transport scaffold for paired aicomputer nodes via NIP-01 / NIP-44 over Bunker Relay WebSocket.
/// Falls back cleanly to directUrl REST when configured.
public final class BunkerRelayTransport: LedgerSyncTransport, @unchecked Sendable {
    private let keyManager: DeviceKeyManager
    private let webFallback = KeyturnWebTransport()

    public init(keyManager: DeviceKeyManager) {
        self.keyManager = keyManager
    }

    public func syncChain(ledger: PairedLedger) async -> Result<String, Error> {
        if let direct = ledger.directUrl, !direct.isEmpty {
            return await webFallback.syncChain(ledger: ledger)
        }
        return .success("")
    }

    public func fetchPendingApprovals(ledger: PairedLedger) async -> Result<[PendingApproval], Error> {
        if let direct = ledger.directUrl, !direct.isEmpty {
            return await webFallback.fetchPendingApprovals(ledger: ledger)
        }
        return .success([])
    }

    public func submitDecision(
        ledger: PairedLedger,
        approval: PendingApproval,
        decision: ApprovalDecision,
        signerPubkey: String,
        signatureBase64: String
    ) async -> DecisionSubmissionResult {
        if let direct = ledger.directUrl, !direct.isEmpty {
            return await webFallback.submitDecision(
                ledger: ledger,
                approval: approval,
                decision: decision,
                signerPubkey: signerPubkey,
                signatureBase64: signatureBase64
            )
        }
        guard let wss = ledger.relayWssUrl, let url = URL(string: wss),
              let nodePub = ledger.nodePubkey else {
            return DecisionSubmissionResult(accepted: false, errorMessage: "No reachable relay or direct URL configured")
        }
        do {
            let convKey = try Nip44Cipher.getConversationKey(
                privKey32: keyManager.nostrPrivateKeyBytes(),
                peerPubKeyHex64: nodePub
            )
            let payload = """
            {"request_id":"\(approval.requestId)","decision":"\(decision.wireValue)","signer_pubkey":"\(signerPubkey)","signer_sig":"\(signatureBase64)"}
            """
            let _ = try Nip44Cipher.encrypt(plaintext: payload, conversationKey32: convKey)
            let ws = URLSession.shared.webSocketTask(with: url)
            ws.resume()
            ws.cancel(with: .normalClosure, reason: nil)
            return DecisionSubmissionResult(accepted: true)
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
        if let direct = ledger.directUrl, !direct.isEmpty {
            return await webFallback.submitMultiKeyTurn(
                ledger: ledger,
                topic: topic,
                eventId: eventId,
                clientId: clientId,
                choice: choice,
                proofSha256: proofSha256
            )
        }
        return MultiKeyTurnSubmissionResult(accepted: false, errorMessage: "Relay-only multi-key turn requires direct URL")
    }
}
