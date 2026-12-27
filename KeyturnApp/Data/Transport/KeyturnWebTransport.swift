import Foundation

private struct RemotePendingDTO: Decodable {
    let request_id: String
    let kind: String?
    let title: String
    let detail: String
    let policy_scope: String?
    let created_at_epoch_sec: Int64
    let expires_at_epoch_sec: Int64
}

private struct RemotePendingListDTO: Decodable {
    let pending: [RemotePendingDTO]
}

private struct RemoteVerdictRequestDTO: Encodable {
    let request_id: String
    let decision: String
    let signer_pubkey: String
    let signer_sig: String
    let decided_at: Int64
}

private struct RemoteVerdictResponseDTO: Decodable {
    let accepted: Bool?
    let updated_chain_yaml: String?
    let error: String?
}

private struct RemoteMultiKeyTurnDTO: Encodable {
    let event_id: String
    let client_id: String
    let choice: String
    let proof_sha256: String
}

private struct RemoteMultiKeyResponseDTO: Decodable {
    let quorum_state: String?
    let error: String?
}

/// Transport for keyturn-web switchboard and nodesim servers (REST chain sync, 2FA, and multi-key).
public final class KeyturnWebTransport: LedgerSyncTransport, @unchecked Sendable {
    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        self.session = URLSession(configuration: config)
    }

    public func syncChain(ledger: PairedLedger) async -> Result<String, Error> {
        guard let base = ledger.directUrl?.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
              let url = URL(string: "\(base)/api/chain") else {
            return .failure(NSError(domain: "KeyturnWeb", code: -1, userInfo: [NSLocalizedDescriptionKey: "Missing server URL for \(ledger.label)"]))
        }
        do {
            let (data, resp) = try await session.data(from: url)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
                return .failure(NSError(domain: "KeyturnWeb", code: code, userInfo: [NSLocalizedDescriptionKey: "Chain sync failed (HTTP \(code))"]))
            }
            return .success(String(data: data, encoding: .utf8) ?? "")
        } catch {
            return .failure(error)
        }
    }

    public func fetchPendingApprovals(ledger: PairedLedger) async -> Result<[PendingApproval], Error> {
        guard let base = ledger.directUrl?.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
              let url = URL(string: "\(base)/api/2fa/pending") else {
            return .success([])
        }
        do {
            let (data, resp) = try await session.data(from: url)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode), !data.isEmpty else {
                return .success([])
            }
            let decoded = try JSONDecoder().decode(RemotePendingListDTO.self, from: data)
            let items = decoded.pending.map { dto in
                PendingApproval(
                    requestId: dto.request_id,
                    ledgerId: ledger.id,
                    ledgerLabel: ledger.label,
                    kind: dto.kind == "block_alert" ? .blockAlert : .twoFactor,
                    title: dto.title,
                    detail: dto.detail,
                    policyScope: dto.policy_scope ?? "2fa",
                    createdAtEpochSec: dto.created_at_epoch_sec,
                    expiresAtEpochSec: dto.expires_at_epoch_sec
                )
            }
            return .success(items)
        } catch {
            return .success([])
        }
    }

    public func submitDecision(
        ledger: PairedLedger,
        approval: PendingApproval,
        decision: ApprovalDecision,
        signerPubkey: String,
        signatureBase64: String
    ) async -> DecisionSubmissionResult {
        guard let base = ledger.directUrl?.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
              let url = URL(string: "\(base)/api/2fa/verdict") else {
            return DecisionSubmissionResult(accepted: false, errorMessage: "Missing server URL for \(ledger.label)")
        }
        let now = Int64(Date().timeIntervalSince1970)
        if approval.isExpired(now) {
            return DecisionSubmissionResult(accepted: false, errorMessage: "Request expired (120s fail-closed window elapsed).")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let payload = RemoteVerdictRequestDTO(
            request_id: approval.requestId,
            decision: decision.wireValue,
            signer_pubkey: signerPubkey,
            signer_sig: signatureBase64,
            decided_at: now
        )
        req.httpBody = try? JSONEncoder().encode(payload)

        do {
            let (data, resp) = try await session.data(for: req)
            let decoded = try? JSONDecoder().decode(RemoteVerdictResponseDTO.self, from: data)
            if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                return DecisionSubmissionResult(
                    accepted: decoded?.accepted ?? true,
                    updatedChainYaml: decoded?.updated_chain_yaml
                )
            }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            return DecisionSubmissionResult(
                accepted: false,
                errorMessage: decoded?.error ?? "Server rejected decision (HTTP \(code))"
            )
        } catch {
            return DecisionSubmissionResult(
                accepted: false,
                errorMessage: "Offline — failed closed: \(error.localizedDescription)"
            )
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
        guard let base = ledger.directUrl?.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
              let url = URL(string: "\(base)/chains/\(topic)/blocks") else {
            return MultiKeyTurnSubmissionResult(accepted: false, errorMessage: "Missing server URL for \(ledger.label)")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONEncoder().encode(
            RemoteMultiKeyTurnDTO(
                event_id: eventId,
                client_id: clientId,
                choice: choice,
                proof_sha256: proofSha256
            )
        )
        do {
            let (data, resp) = try await session.data(for: req)
            let decoded = try? JSONDecoder().decode(RemoteMultiKeyResponseDTO.self, from: data)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
                return MultiKeyTurnSubmissionResult(
                    accepted: false,
                    errorMessage: decoded?.error ?? "Multi-key turn rejected (HTTP \(code))"
                )
            }
            let refreshed = try? await syncChain(ledger: ledger).get()
            return MultiKeyTurnSubmissionResult(
                accepted: true,
                committed: decoded?.quorum_state == "committed",
                updatedChainYaml: refreshed
            )
        } catch {
            return MultiKeyTurnSubmissionResult(
                accepted: false,
                errorMessage: "Offline — failed closed: \(error.localizedDescription)"
            )
        }
    }
}
