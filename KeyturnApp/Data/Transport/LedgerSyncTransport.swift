import Foundation

public enum ApprovalKind: String, Codable, Sendable {
    case twoFactor = "2fa"
    case blockAlert = "block_alert"
}

public enum ApprovalDecision: String, Codable, Sendable {
    case allow = "allow"
    case deny = "deny"
    case banContainer = "ban_container"

    public var wireValue: String { rawValue }
}

public struct PendingApproval: Identifiable, Equatable, Sendable {
    public var id: String { requestId }
    public let requestId: String
    public let ledgerId: String
    public let ledgerLabel: String
    public let kind: ApprovalKind
    public let title: String
    public let detail: String
    public let policyScope: String
    public let createdAtEpochSec: Int64
    public let expiresAtEpochSec: Int64

    public init(
        requestId: String,
        ledgerId: String,
        ledgerLabel: String,
        kind: ApprovalKind,
        title: String,
        detail: String,
        policyScope: String,
        createdAtEpochSec: Int64,
        expiresAtEpochSec: Int64
    ) {
        self.requestId = requestId
        self.ledgerId = ledgerId
        self.ledgerLabel = ledgerLabel
        self.kind = kind
        self.title = title
        self.detail = detail
        self.policyScope = policyScope
        self.createdAtEpochSec = createdAtEpochSec
        self.expiresAtEpochSec = expiresAtEpochSec
    }

    public func remainingSeconds(_ nowEpochSec: Int64) -> Int64 {
        max(0, expiresAtEpochSec - nowEpochSec)
    }

    public func isExpired(_ nowEpochSec: Int64) -> Bool {
        nowEpochSec >= expiresAtEpochSec
    }
}

public struct DecisionSubmissionResult: Sendable {
    public let accepted: Bool
    public let updatedChainYaml: String?
    public let errorMessage: String?

    public init(accepted: Bool, updatedChainYaml: String? = nil, errorMessage: String? = nil) {
        self.accepted = accepted
        self.updatedChainYaml = updatedChainYaml
        self.errorMessage = errorMessage
    }
}

public struct MultiKeyTurnSubmissionResult: Sendable {
    public let accepted: Bool
    public let committed: Bool
    public let updatedChainYaml: String?
    public let errorMessage: String?

    public init(accepted: Bool, committed: Bool = false, updatedChainYaml: String? = nil, errorMessage: String? = nil) {
        self.accepted = accepted
        self.committed = committed
        self.updatedChainYaml = updatedChainYaml
        self.errorMessage = errorMessage
    }
}

public protocol LedgerSyncTransport: Sendable {
    func syncChain(ledger: PairedLedger) async -> Result<String, Error>
    func fetchPendingApprovals(ledger: PairedLedger) async -> Result<[PendingApproval], Error>
    func submitDecision(
        ledger: PairedLedger,
        approval: PendingApproval,
        decision: ApprovalDecision,
        signerPubkey: String,
        signatureBase64: String
    ) async -> DecisionSubmissionResult
    func submitMultiKeyTurn(
        ledger: PairedLedger,
        topic: String,
        eventId: String,
        clientId: String,
        choice: String,
        proofSha256: String
    ) async -> MultiKeyTurnSubmissionResult
}
