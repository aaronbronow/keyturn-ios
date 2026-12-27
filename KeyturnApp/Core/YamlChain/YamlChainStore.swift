import Foundation

/// Thread-safe, atomic local file store for per-ledger yaml-chain (1.0.0) replicas.
public final class YamlChainStore: @unchecked Sendable {
    private let chainsDir: URL
    private let lock = NSLock()

    public init(baseDir: URL) {
        self.chainsDir = baseDir.appendingPathComponent("chains", isDirectory: true)
        try? FileManager.default.createDirectory(at: chainsDir, withIntermediateDirectories: true)
        excludeFromBackup(chainsDir)
    }

    public static func defaultStore() -> YamlChainStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let root = support.appendingPathComponent("Keyturn", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return YamlChainStore(baseDir: root)
    }

    private func fileURL(for ledgerId: String) -> URL {
        let safe = ledgerId.replacingOccurrences(of: #"[^a-zA-Z0-9._-]"#, with: "_", options: .regularExpression)
        return chainsDir.appendingPathComponent("\(safe).yaml")
    }

    public func readRaw(_ ledgerId: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        let url = fileURL(for: ledgerId)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    public func writeRaw(_ ledgerId: String, rawYaml: String) {
        lock.lock()
        defer { lock.unlock() }
        let url = fileURL(for: ledgerId)
        try? FileManager.default.createDirectory(at: chainsDir, withIntermediateDirectories: true)
        let data = Data(rawYaml.utf8)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        excludeFromBackup(url)
    }

    public func readBlocks(_ ledgerId: String) -> [YamlChainBlock] {
        guard let raw = readRaw(ledgerId), !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }
        return (try? YamlChainParser.parseBlocks(raw)) ?? []
    }

    public func verify(_ ledgerId: String) -> YamlChainVerification {
        guard let raw = readRaw(ledgerId), !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return YamlChainVerification(valid: true, blockCount: 0, headMetaHash: nil)
        }
        return YamlChainParser.verify(raw)
    }

    @discardableResult
    public func append(
        _ ledgerId: String,
        dataYaml: String,
        extraMeta: [String: String] = [:],
        timestamp: Date = Date()
    ) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        let url = fileURL(for: ledgerId)
        let existing = try? String(contentsOf: url, encoding: .utf8)
        let updated = try YamlChainParser.appendBlock(
            existingChainYaml: existing,
            dataYaml: dataYaml,
            extraMeta: extraMeta,
            timestamp: timestamp
        )
        try FileManager.default.createDirectory(at: chainsDir, withIntermediateDirectories: true)
        try Data(updated.utf8).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        excludeFromBackup(url)
        return updated
    }

    public func delete(_ ledgerId: String) {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL(for: ledgerId))
    }

    public func clearAll() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: chainsDir)
        try? FileManager.default.createDirectory(at: chainsDir, withIntermediateDirectories: true)
    }

    private func excludeFromBackup(_ url: URL) {
        var mutable = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutable.setResourceValues(values)
    }
}
