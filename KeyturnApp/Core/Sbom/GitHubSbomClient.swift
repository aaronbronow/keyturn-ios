import Foundation

public struct GitHubReleaseAsset: Codable, Sendable {
    public let name: String
    public let size: Int
    public let browserDownloadUrl: String

    enum CodingKeys: String, CodingKey {
        case name
        case size
        case browserDownloadUrl = "browser_download_url"
    }
}

public struct GitHubRelease: Codable, Sendable {
    public let tagName: String
    public let draft: Bool
    public let prerelease: Bool
    public let publishedAt: String?
    public let assets: [GitHubReleaseAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case draft
        case prerelease
        case publishedAt = "published_at"
        case assets
    }
}

public enum SbomFetchResult: Sendable {
    case updated(snapshot: SbomRepoDiffSnapshot, etag: String?)
    case notModified(etag: String?)
    case noSbomsPublished
    case repoNotFound
    case rateLimited
    case networkError(String)
}

public enum GitHubSbomClient {
    private static let excludedSuffixes = [
        ".pem", ".sig", ".asc", ".sha256", ".sha512",
        ".txt", ".intoto.jsonl", ".bundle", ".tar.gz", ".zip", ".gz",
    ]
    private static let variantHints = [
        "spdx.json", "cdx.json",
        "linux_amd64", "linux-amd64",
        "darwin_arm64", "darwin-arm64",
        "darwin_amd64", "darwin-amd64",
    ]
    private static let maxAssetBytes = 8 * 1024 * 1024

    public static func normalizeRepoSlug(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("https://github.com/") {
            s = String(s.dropFirst("https://github.com/".count))
        } else if s.hasPrefix("http://github.com/") {
            s = String(s.dropFirst("http://github.com/".count))
        } else if s.hasPrefix("github.com/") {
            s = String(s.dropFirst("github.com/".count))
        }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let parts = s.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        let owner = parts[0]
        var repo = parts[1]
        if repo.hasSuffix(".git") {
            repo = String(repo.dropLast(4))
        }
        guard !owner.isEmpty, !repo.isEmpty,
              owner.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }),
              repo.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }) else {
            return nil
        }
        return "\(owner)/\(repo)"
    }

    public static func isSbomAsset(_ asset: GitHubReleaseAsset) -> Bool {
        let lower = asset.name.lowercased()
        let hasKeyword = lower.contains("sbom") || lower.contains(".spdx") ||
            lower.contains(".cdx") || lower.contains("cyclonedx")
        guard hasKeyword else { return false }
        if excludedSuffixes.contains(where: { lower.hasSuffix($0) }) {
            return false
        }
        return asset.size > 1_000 && asset.size < maxAssetBytes
    }

    public static func pickSbomAsset(
        from assets: [GitHubReleaseAsset],
        preferredHint: String? = nil
    ) -> GitHubReleaseAsset? {
        let candidates = assets.filter(isSbomAsset)
        guard !candidates.isEmpty else { return nil }

        var preferences: [String] = []
        if let hint = preferredHint?.lowercased(), !hint.isEmpty {
            preferences.append(hint)
        }
        preferences.append(contentsOf: variantHints)

        for pref in preferences {
            if let match = candidates.first(where: { $0.name.lowercased().contains(pref) }) {
                return match
            }
        }
        return candidates.first
    }

    public static func variantHint(for assetName: String) -> String? {
        let lower = assetName.lowercased()
        return variantHints.first(where: { lower.contains($0) })
    }

    public static func fetchLatestDiff(
        repoSlug: String,
        etag: String?,
        session: URLSession = .shared
    ) async -> SbomFetchResult {
        guard let url = URL(string: "https://api.github.com/repos/\(repoSlug)/releases?per_page=10") else {
            return .networkError("Invalid repository URL")
        }

        var req = URLRequest(url: url)
        req.setValue("Keyturn-iOS/0.1.0", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let etag, !etag.isEmpty {
            req.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        req.timeoutInterval = 15

        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                return .networkError("Unexpected response from GitHub")
            }
            let nextEtag = http.value(forHTTPHeaderField: "ETag") ?? etag

            if http.statusCode == 304 {
                return .notModified(etag: nextEtag)
            }
            if http.statusCode == 404 {
                return .repoNotFound
            }
            if http.statusCode == 403 || http.statusCode == 429 {
                return .rateLimited
            }
            guard (200...299).contains(http.statusCode) else {
                return .networkError("GitHub returned HTTP \(http.statusCode)")
            }

            let releases = try JSONDecoder().decode([GitHubRelease].self, from: data)
            let stableWithSbom = releases.filter { !$0.draft && !$0.prerelease && pickSbomAsset(from: $0.assets) != nil }
            guard stableWithSbom.count >= 2 else {
                return .noSbomsPublished
            }

            let latestRel = stableWithSbom[0]
            let prevRel = stableWithSbom[1]
            guard let latestAsset = pickSbomAsset(from: latestRel.assets),
                  let prevAsset = pickSbomAsset(
                    from: prevRel.assets,
                    preferredHint: variantHint(for: latestAsset.name)
                  ),
                  let latestAssetUrl = URL(string: latestAsset.browserDownloadUrl),
                  let prevAssetUrl = URL(string: prevAsset.browserDownloadUrl) else {
                return .noSbomsPublished
            }

            async let latestDataTask = downloadAsset(url: latestAssetUrl, session: session)
            async let prevDataTask = downloadAsset(url: prevAssetUrl, session: session)
            let (latestData, prevData) = try await (latestDataTask, prevDataTask)

            let latestDoc = try SbomSemverDiffEngine.extractComponents(from: latestData)
            let prevDoc = try SbomSemverDiffEngine.extractComponents(from: prevData)
            guard latestDoc.format != "Unknown", prevDoc.format != "Unknown" else {
                return .noSbomsPublished
            }

            let snapshot = SbomSemverDiffEngine.diff(
                repoSlug: repoSlug,
                prevTag: prevRel.tagName,
                latestTag: latestRel.tagName,
                latestPublishedAt: latestRel.publishedAt ?? "",
                assetName: latestAsset.name,
                prevDoc: prevDoc,
                latestDoc: latestDoc
            )
            return .updated(snapshot: snapshot, etag: nextEtag)
        } catch {
            return .networkError(error.localizedDescription)
        }
    }

    private static func downloadAsset(url: URL, session: URLSession) async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue("Keyturn-iOS/0.1.0", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw NSError(domain: "GitHubSbomClient", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Failed to download SBOM release asset",
            ])
        }
        return data
    }
}
