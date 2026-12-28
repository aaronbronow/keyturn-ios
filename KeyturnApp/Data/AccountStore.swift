import Foundation

public enum OtpAccountKind: String, Codable, Sendable {
    case standardTotp = "STANDARD_TOTP"
    case keyturnRotating = "KEYTURN_ROTATING"
}

public enum LedgerTransportKind: String, Codable, Sendable {
    case demo = "DEMO"
    case aicomputerBunker = "AICOMPUTER_BUNKER"
    case keyturnWeb = "KEYTURN_WEB"
}

public struct OtpAccount: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let issuer: String
    public let label: String
    public let secretBase32: String
    public let kind: OtpAccountKind
    public let digits: Int
    public let periodSeconds: Int64
    public let algorithm: OtpAlgorithm
    public let epochKey: String?
    public let slot: Int?
    public let startStep: Int64?
    public let prefixSchedule: [Int]?

    public init(
        id: String = UUID().uuidString,
        issuer: String,
        label: String,
        secretBase32: String,
        kind: OtpAccountKind = .standardTotp,
        digits: Int = 6,
        periodSeconds: Int64 = 30,
        algorithm: OtpAlgorithm = .sha1,
        epochKey: String? = nil,
        slot: Int? = nil,
        startStep: Int64? = nil,
        prefixSchedule: [Int]? = nil
    ) {
        self.id = id
        self.issuer = issuer
        self.label = label
        self.secretBase32 = secretBase32
        self.kind = kind
        self.digits = digits
        self.periodSeconds = periodSeconds
        self.algorithm = algorithm
        self.epochKey = epochKey
        self.slot = slot
        self.startStep = startStep
        self.prefixSchedule = prefixSchedule
    }
}

public struct PairedLedger: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let transportKind: LedgerTransportKind
    public let nodePubkey: String?
    public let relayWssUrl: String?
    public let directUrl: String?
    public let certSha256: String?
    public let genesisBlockHash: String?

    public init(
        id: String,
        label: String,
        transportKind: LedgerTransportKind,
        nodePubkey: String? = nil,
        relayWssUrl: String? = nil,
        directUrl: String? = nil,
        certSha256: String? = nil,
        genesisBlockHash: String? = nil
    ) {
        self.id = id
        self.label = label
        self.transportKind = transportKind
        self.nodePubkey = nodePubkey
        self.relayWssUrl = relayWssUrl
        self.directUrl = directUrl
        self.certSha256 = certSha256
        self.genesisBlockHash = genesisBlockHash
    }
}

public struct PersistedAppState: Codable, Sendable {
    public var accounts: [OtpAccount]
    public var ledgers: [PairedLedger]
    public var ruleCursors: [String: Int]
    public var seenRuleKeys: Set<String>
    public var enabledRuleIds: Set<String>
    public var ignoredFingerprints: [String: Int64]
    public var hasCompletedWelcome: Bool
    public var watchedRepos: [WatchedRepo]
    public var repoNotificationMode: RepoNotificationMode

    public static let defaultEnabledRules: Set<String> = [
        "notify-agent-birth",
        "notify-acl-widened",
        "notify-multikey-commit",
    ]

    public init(
        accounts: [OtpAccount] = [],
        ledgers: [PairedLedger] = [],
        ruleCursors: [String: Int] = [:],
        seenRuleKeys: Set<String> = [],
        enabledRuleIds: Set<String> = defaultEnabledRules,
        ignoredFingerprints: [String: Int64] = [:],
        hasCompletedWelcome: Bool = false,
        watchedRepos: [WatchedRepo] = [],
        repoNotificationMode: RepoNotificationMode = .off
    ) {
        self.accounts = accounts
        self.ledgers = ledgers
        self.ruleCursors = ruleCursors
        self.seenRuleKeys = seenRuleKeys
        self.enabledRuleIds = enabledRuleIds
        self.ignoredFingerprints = ignoredFingerprints
        self.hasCompletedWelcome = hasCompletedWelcome
        self.watchedRepos = watchedRepos
        self.repoNotificationMode = repoNotificationMode
    }

    enum CodingKeys: String, CodingKey {
        case accounts
        case ledgers
        case ruleCursors
        case seenRuleKeys
        case enabledRuleIds
        case ignoredFingerprints
        case hasCompletedWelcome
        case watchedRepos
        case repoNotificationMode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.accounts = try c.decodeIfPresent([OtpAccount].self, forKey: .accounts) ?? []
        self.ledgers = try c.decodeIfPresent([PairedLedger].self, forKey: .ledgers) ?? []
        self.ruleCursors = try c.decodeIfPresent([String: Int].self, forKey: .ruleCursors) ?? [:]
        self.seenRuleKeys = try c.decodeIfPresent(Set<String>.self, forKey: .seenRuleKeys) ?? []
        self.enabledRuleIds = try c.decodeIfPresent(Set<String>.self, forKey: .enabledRuleIds) ?? Self.defaultEnabledRules
        self.ignoredFingerprints = try c.decodeIfPresent([String: Int64].self, forKey: .ignoredFingerprints) ?? [:]
        self.hasCompletedWelcome = try c.decodeIfPresent(Bool.self, forKey: .hasCompletedWelcome) ?? false
        self.watchedRepos = try c.decodeIfPresent([WatchedRepo].self, forKey: .watchedRepos) ?? []
        self.repoNotificationMode = try c.decodeIfPresent(RepoNotificationMode.self, forKey: .repoNotificationMode) ?? .off
    }
}

/// Local-first state persistence stored in Application Support with
/// NSFileProtectionCompleteUntilFirstUserAuthentication and excluded from iCloud backup.
public final class AccountStore: @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()

    public init(baseDir: URL) {
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        self.fileURL = baseDir.appendingPathComponent("keyturn_state.json")
    }

    public static func defaultStore() -> AccountStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let root = support.appendingPathComponent("Keyturn", isDirectory: true)
        return AccountStore(baseDir: root)
    }

    public func load() -> PersistedAppState {
        lock.lock()
        defer { lock.unlock() }
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(PersistedAppState.self, from: data) else {
            return PersistedAppState()
        }
        return decoded
    }

    public func save(_ state: PersistedAppState) {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var mutable = fileURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutable.setResourceValues(values)
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }
}
