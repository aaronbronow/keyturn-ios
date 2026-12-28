import Foundation

public struct SbomParsedDocument: Sendable {
    public let format: String
    public let components: [String: (name: String, version: String)]
}

public enum SbomSemverDiffEngine {
    public static let maxStoredItems = 150

    public static func extractComponents(from data: Data) throws -> SbomParsedDocument {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "SbomSemverDiffEngine", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "SBOM asset is not valid JSON",
            ])
        }
        return extractComponents(from: root)
    }

    public static func extractComponents(from root: [String: Any]) -> SbomParsedDocument {
        let doc: [String: Any]
        if let predicate = root["predicate"] as? [String: Any] {
            doc = predicate
        } else {
            doc = root
        }

        var components: [String: (name: String, version: String)] = [:]

        if doc["spdxVersion"] != nil, let packages = doc["packages"] as? [[String: Any]] {
            for pkg in packages {
                guard let rawName = pkg["name"] as? String,
                      let rawVer = pkg["versionInfo"] as? String else { continue }
                let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                let version = rawVer.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, !version.isEmpty else { continue }

                var purlKey: String?
                if let refs = pkg["externalRefs"] as? [[String: Any]] {
                    for ref in refs {
                        if (ref["referenceType"] as? String) == "purl",
                           let loc = ref["referenceLocator"] as? String,
                           !loc.isEmpty {
                            purlKey = String(loc.split(separator: "@", maxSplits: 1).first ?? Substring(loc))
                            break
                        }
                    }
                }
                components[purlKey ?? name] = (name: name, version: version)
            }
            return SbomParsedDocument(format: "SPDX", components: components)
        }

        if (doc["bomFormat"] as? String) == "CycloneDX",
           let list = doc["components"] as? [[String: Any]] {
            for comp in list {
                guard let rawName = comp["name"] as? String,
                      let rawVer = comp["version"] as? String else { continue }
                let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                let version = rawVer.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, !version.isEmpty else { continue }

                let purlKey: String? = (comp["purl"] as? String).flatMap { loc in
                    loc.isEmpty ? nil : String(loc.split(separator: "@", maxSplits: 1).first ?? Substring(loc))
                }
                components[purlKey ?? name] = (name: name, version: version)
            }
            return SbomParsedDocument(format: "CycloneDX", components: components)
        }

        if let artifacts = doc["artifacts"] as? [[String: Any]] {
            for art in artifacts {
                guard let rawName = art["name"] as? String,
                      let rawVer = art["version"] as? String else { continue }
                let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                let version = rawVer.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, !version.isEmpty else { continue }

                let purlKey: String? = (art["purl"] as? String).flatMap { loc in
                    loc.isEmpty ? nil : String(loc.split(separator: "@", maxSplits: 1).first ?? Substring(loc))
                }
                components[purlKey ?? name] = (name: name, version: version)
            }
            return SbomParsedDocument(format: "Syft", components: components)
        }

        return SbomParsedDocument(format: "Unknown", components: [:])
    }

    public static func parseSemver(_ raw: String) -> (Int, Int, Int)? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        let core = trimmed.split(whereSeparator: { $0 == "-" || $0 == "+" }).first.map(String.init) ?? trimmed
        let parts = core.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let major = Int(parts[0]),
              let minor = Int(parts[1]),
              let patch = Int(parts[2]),
              major >= 0, minor >= 0, patch >= 0 else {
            return nil
        }
        return (major, minor, patch)
    }

    public static func classifyChange(oldVersion: String, newVersion: String) -> SbomDiffBucket {
        guard let old = parseSemver(oldVersion), let new = parseSemver(newVersion) else {
            return .other
        }
        if new < old {
            return .downgrade
        }
        if new.0 > old.0 {
            return .major
        }
        if new.1 > old.1 {
            return .minor
        }
        if new.2 > old.2 {
            return .patch
        }
        return .other
    }

    public static func diff(
        repoSlug: String,
        prevTag: String,
        latestTag: String,
        latestPublishedAt: String,
        assetName: String,
        prevDoc: SbomParsedDocument,
        latestDoc: SbomParsedDocument
    ) -> SbomRepoDiffSnapshot {
        let allKeys = Set(prevDoc.components.keys).union(latestDoc.components.keys)
        var items: [SbomDiffItem] = []
        var counts = SbomDiffCounts()

        for key in allKeys {
            let prev = prevDoc.components[key]
            let latest = latestDoc.components[key]

            if prev == nil, let latest {
                counts.added += 1
                items.append(SbomDiffItem(
                    key: key,
                    name: latest.name,
                    oldVersion: nil,
                    newVersion: latest.version,
                    bucket: .added
                ))
            } else if let prev, latest == nil {
                counts.removed += 1
                items.append(SbomDiffItem(
                    key: key,
                    name: prev.name,
                    oldVersion: prev.version,
                    newVersion: nil,
                    bucket: .removed
                ))
            } else if let prev, let latest, prev.version != latest.version {
                let bucket = classifyChange(oldVersion: prev.version, newVersion: latest.version)
                switch bucket {
                case .downgrade: counts.downgrade += 1
                case .major: counts.major += 1
                case .removed: counts.removed += 1
                case .added: counts.added += 1
                case .minor: counts.minor += 1
                case .patch: counts.patch += 1
                case .other: counts.other += 1
                }
                items.append(SbomDiffItem(
                    key: key,
                    name: latest.name,
                    oldVersion: prev.version,
                    newVersion: latest.version,
                    bucket: bucket
                ))
            }
        }

        items.sort { lhs, rhs in
            if lhs.bucket.severityOrder != rhs.bucket.severityOrder {
                return lhs.bucket.severityOrder < rhs.bucket.severityOrder
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        return SbomRepoDiffSnapshot(
            repoSlug: repoSlug,
            prevTag: prevTag,
            latestTag: latestTag,
            latestPublishedAt: latestPublishedAt,
            sbomFormat: latestDoc.format,
            assetName: assetName,
            counts: counts,
            items: Array(items.prefix(maxStoredItems))
        )
    }
}
