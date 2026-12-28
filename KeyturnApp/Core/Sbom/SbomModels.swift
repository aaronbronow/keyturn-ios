import Foundation

public enum SbomDiffBucket: String, Codable, CaseIterable, Sendable {
    case downgrade
    case major
    case removed
    case added
    case minor
    case patch
    case other

    public var severityOrder: Int {
        switch self {
        case .downgrade: return 0
        case .major: return 1
        case .removed: return 2
        case .added: return 3
        case .minor: return 4
        case .patch: return 5
        case .other: return 6
        }
    }

    public var displayTitle: String {
        switch self {
        case .downgrade: return "Downgrade"
        case .major: return "Major"
        case .removed: return "Removed"
        case .added: return "Added"
        case .minor: return "Minor"
        case .patch: return "Patch"
        case .other: return "Other"
        }
    }

    public var shortLabel: String {
        switch self {
        case .downgrade: return "down"
        case .major: return "major"
        case .removed: return "removed"
        case .added: return "added"
        case .minor: return "minor"
        case .patch: return "patch"
        case .other: return "other"
        }
    }
}

public struct SbomDiffCounts: Codable, Equatable, Sendable {
    public var downgrade: Int
    public var major: Int
    public var removed: Int
    public var added: Int
    public var minor: Int
    public var patch: Int
    public var other: Int

    public init(
        downgrade: Int = 0,
        major: Int = 0,
        removed: Int = 0,
        added: Int = 0,
        minor: Int = 0,
        patch: Int = 0,
        other: Int = 0
    ) {
        self.downgrade = downgrade
        self.major = major
        self.removed = removed
        self.added = added
        self.minor = minor
        self.patch = patch
        self.other = other
    }

    public var totalChanges: Int {
        downgrade + major + removed + added + minor + patch + other
    }

    public var hasHighSeverity: Bool {
        downgrade > 0 || major > 0
    }
}

public struct SbomDiffItem: Identifiable, Codable, Equatable, Sendable {
    public var id: String { "\(bucket.rawValue):\(key)" }
    public let key: String
    public let name: String
    public let oldVersion: String?
    public let newVersion: String?
    public let bucket: SbomDiffBucket

    public init(
        key: String,
        name: String,
        oldVersion: String?,
        newVersion: String?,
        bucket: SbomDiffBucket
    ) {
        self.key = key
        self.name = name
        self.oldVersion = oldVersion
        self.newVersion = newVersion
        self.bucket = bucket
    }
}

public struct SbomRepoDiffSnapshot: Codable, Equatable, Sendable {
    public let repoSlug: String
    public let prevTag: String
    public let latestTag: String
    public let latestPublishedAt: String
    public let sbomFormat: String
    public let assetName: String
    public let counts: SbomDiffCounts
    public let items: [SbomDiffItem]

    public init(
        repoSlug: String,
        prevTag: String,
        latestTag: String,
        latestPublishedAt: String,
        sbomFormat: String,
        assetName: String,
        counts: SbomDiffCounts,
        items: [SbomDiffItem]
    ) {
        self.repoSlug = repoSlug
        self.prevTag = prevTag
        self.latestTag = latestTag
        self.latestPublishedAt = latestPublishedAt
        self.sbomFormat = sbomFormat
        self.assetName = assetName
        self.counts = counts
        self.items = items
    }
}

public struct WatchedRepo: Identifiable, Codable, Equatable, Sendable {
    public var id: String { slug }
    public let slug: String
    public let title: String
    public let addedAtEpochSec: Int64
    public var lastCheckedEpochSec: Int64?
    public var etag: String?
    public var latestSnapshot: SbomRepoDiffSnapshot?
    public var lastError: String?
    public var hasUnreadRelease: Bool

    public init(
        slug: String,
        title: String,
        addedAtEpochSec: Int64 = Int64(Date().timeIntervalSince1970),
        lastCheckedEpochSec: Int64? = nil,
        etag: String? = nil,
        latestSnapshot: SbomRepoDiffSnapshot? = nil,
        lastError: String? = nil,
        hasUnreadRelease: Bool = false
    ) {
        self.slug = slug
        self.title = title
        self.addedAtEpochSec = addedAtEpochSec
        self.lastCheckedEpochSec = lastCheckedEpochSec
        self.etag = etag
        self.latestSnapshot = latestSnapshot
        self.lastError = lastError
        self.hasUnreadRelease = hasUnreadRelease
    }
}

public enum RepoNotificationMode: String, Codable, CaseIterable, Sendable {
    case off = "OFF"
    case majorOnly = "MAJOR_ONLY"
    case allReleases = "ALL_RELEASES"

    public var label: String {
        switch self {
        case .off: return "Off"
        case .majorOnly: return "Major & downgrades"
        case .allReleases: return "All releases"
        }
    }
}

public struct SbomCatalogRepo: Identifiable, Codable, Equatable, Sendable {
    public var id: String { slug }
    public let slug: String
    public let title: String
    public let summary: String
}

public struct SbomCatalogCategory: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let repos: [SbomCatalogRepo]
}

public struct SbomWatchlistCatalog: Codable, Equatable, Sendable {
    public let version: String
    public let defaultFavorites: [String]
    public let categories: [SbomCatalogCategory]
    public let bundledSnapshots: [String: SbomRepoDiffSnapshot]

    public func repoEntry(for slug: String) -> SbomCatalogRepo? {
        for cat in categories {
            if let found = cat.repos.first(where: { $0.slug.caseInsensitiveCompare(slug) == .orderedSame }) {
                return found
            }
        }
        return nil
    }

    public static func loadBundled(bundle: Bundle = .main) -> SbomWatchlistCatalog {
        if let url = bundle.url(forResource: "sbom-watchlist-catalog", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(SbomWatchlistCatalog.self, from: data) {
            return decoded
        }
        return SbomWatchlistCatalog(
            version: "fallback",
            defaultFavorites: ["sigstore/cosign", "anchore/syft", "caddyserver/caddy"],
            categories: [
                SbomCatalogCategory(
                    id: "security-signing",
                    title: "Security & Signing",
                    subtitle: "Supply-chain verification and SBOM tooling",
                    repos: [
                        SbomCatalogRepo(slug: "sigstore/cosign", title: "cosign", summary: "Container & artifact signing"),
                        SbomCatalogRepo(slug: "anchore/syft", title: "syft", summary: "CLI SBOM generator"),
                    ]
                ),
                SbomCatalogCategory(
                    id: "web-release",
                    title: "Web & Release Tools",
                    subtitle: "Servers and automated release pipelines",
                    repos: [
                        SbomCatalogRepo(slug: "caddyserver/caddy", title: "caddy", summary: "Automatic HTTPS web server"),
                    ]
                ),
            ],
            bundledSnapshots: [:]
        )
    }
}
