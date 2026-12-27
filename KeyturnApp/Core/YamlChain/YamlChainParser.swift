import CryptoKit
import Foundation
import Yams

/// Exact Swift implementation of yaml-chain 1.0.0 matching keyturn-web/SPEC.md
/// and keyturn-android/app/src/main/java/com/packablock/keyturn/core/yamlchain/YamlChainParser.kt.
public enum YamlChainParser {
    public static let specVersion = "1.0.0"
    public static let genesisPrevHash = String(repeating: "0", count: 64)

    public enum ParseError: LocalizedError {
        case invalidStructure(String)
        public var errorDescription: String? {
            switch self {
            case .invalidStructure(let msg): return msg
            }
        }
    }

    public static func sha256Hex(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func deterministicMetaHash(_ meta: [String: Any]) -> String {
        var filtered = [String: Any]()
        for (k, v) in meta where k != "meta_hash" {
            filtered[k] = v
        }
        return sha256Hex(encodeCanonicalJson(filtered))
    }

    public static func splitDocuments(_ rawYaml: String) -> [String] {
        let normalized = rawYaml.replacingOccurrences(of: "\r\n", with: "\n")
        if normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return []
        }
        let lines = normalized.components(separatedBy: "\n")
        var docs = [String]()
        var current = ""
        var started = false

        for line in lines {
            if isSeparatorLine(line) {
                if started || !current.isEmpty {
                    docs.append(current)
                    current = ""
                }
                started = true
            } else {
                if !current.isEmpty { current.append("\n") }
                current.append(line)
                if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                    started = true
                }
            }
        }
        if !current.isEmpty {
            docs.append(current)
        }
        return docs.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public static func parseBlocks(_ rawYaml: String) throws -> [YamlChainBlock] {
        let docs = splitDocuments(rawYaml)
        guard !docs.isEmpty && docs.count % 2 == 0 else {
            throw ParseError.invalidStructure(
                "Invalid yaml-chain structure: expected non-empty even document count, got \(docs.count)"
            )
        }

        var blocks = [YamlChainBlock]()
        blocks.reserveCapacity(docs.count / 2)

        for i in 0..<(docs.count / 2) {
            let dataDoc = docs[2 * i]
            let metaDoc = docs[2 * i + 1]

            let parsedData: [String: Any]
            if let node = try? Yams.compose(yaml: dataDoc),
               let dict = nodeToValue(node) as? [String: Any] {
                parsedData = dict
            } else {
                parsedData = parseTopLevelScalarsFallback(dataDoc)
            }

            guard let metaNode = try? Yams.compose(yaml: metaDoc),
                  let metaWrapper = nodeToValue(metaNode) as? [String: Any],
                  let metaMap = metaWrapper["$yaml-chain-meta"] as? [String: Any] else {
                throw ParseError.invalidStructure("Block \(i) missing $yaml-chain-meta mapping")
            }

            guard let blockIndex = asInt(metaMap["block_index"]) else {
                throw ParseError.invalidStructure("Block \(i) missing integer block_index")
            }
            guard let timestampRaw = metaMap["timestamp"] else {
                throw ParseError.invalidStructure("Block \(i) missing timestamp")
            }
            let timestamp = "\(timestampRaw)"
            let dataHash = (metaMap["data_hash"] as? String) ?? "\(metaMap["data_hash"] ?? "")"
            let prevMetaHash = (metaMap["prev_meta_hash"] as? String) ?? "\(metaMap["prev_meta_hash"] ?? "")"
            let metaHash = (metaMap["meta_hash"] as? String) ?? "\(metaMap["meta_hash"] ?? "")"

            blocks.append(
                YamlChainBlock(
                    index: blockIndex,
                    rawDataDoc: dataDoc,
                    rawMetaDoc: metaDoc,
                    dataFields: parsedData,
                    metaFields: metaMap,
                    timestamp: timestamp,
                    dataHash: dataHash,
                    prevMetaHash: prevMetaHash,
                    metaHash: metaHash
                )
            )
        }

        return blocks
    }

    public static func verify(_ rawYaml: String) -> YamlChainVerification {
        let docs = splitDocuments(rawYaml)
        guard !docs.isEmpty && docs.count % 2 == 0 else {
            return YamlChainVerification(
                valid: false,
                blockCount: 0,
                headMetaHash: nil,
                tamperedBlockIndex: nil,
                tamperedComponent: "structure",
                errorMessage: "Chain must contain a non-empty even number of YAML documents"
            )
        }

        let blocks: [YamlChainBlock]
        do {
            blocks = try parseBlocks(rawYaml)
        } catch {
            return YamlChainVerification(
                valid: false,
                blockCount: 0,
                headMetaHash: nil,
                tamperedComponent: "structure",
                errorMessage: error.localizedDescription
            )
        }

        for (i, block) in blocks.enumerated() {
            if block.index != i {
                return YamlChainVerification(
                    valid: false,
                    blockCount: blocks.count,
                    headMetaHash: blocks.last?.metaHash,
                    tamperedBlockIndex: i,
                    tamperedComponent: "block_index",
                    errorMessage: "Expected block_index \(i), found \(block.index)"
                )
            }

            let expectedDataHash = sha256Hex(block.rawDataDoc.trimmingCharacters(in: .whitespacesAndNewlines))
            if block.dataHash != expectedDataHash {
                return YamlChainVerification(
                    valid: false,
                    blockCount: blocks.count,
                    headMetaHash: blocks.last?.metaHash,
                    tamperedBlockIndex: i,
                    tamperedComponent: "data_hash",
                    errorMessage: "Block \(i) data_hash mismatch"
                )
            }

            if i == 0 {
                let rollover = hasTruthyGenesisRollover(block.dataFields)
                if rollover {
                    if !isHex64(block.prevMetaHash) {
                        return YamlChainVerification(
                            valid: false,
                            blockCount: blocks.count,
                            headMetaHash: blocks.last?.metaHash,
                            tamperedBlockIndex: 0,
                            tamperedComponent: "prev_meta_hash",
                            errorMessage: "Genesis rollover prev_meta_hash must be 64-char hex"
                        )
                    }
                } else if block.prevMetaHash != genesisPrevHash {
                    return YamlChainVerification(
                        valid: false,
                        blockCount: blocks.count,
                        headMetaHash: blocks.last?.metaHash,
                        tamperedBlockIndex: 0,
                        tamperedComponent: "prev_meta_hash",
                        errorMessage: "Genesis prev_meta_hash must be 64 zeros"
                    )
                }
            } else {
                let prevHash = blocks[i - 1].metaHash
                if block.prevMetaHash != prevHash {
                    return YamlChainVerification(
                        valid: false,
                        blockCount: blocks.count,
                        headMetaHash: blocks.last?.metaHash,
                        tamperedBlockIndex: i,
                        tamperedComponent: "prev_meta_hash",
                        errorMessage: "Block \(i) prev_meta_hash does not match block \(i - 1)"
                    )
                }
            }

            let expectedMetaHash = deterministicMetaHash(block.metaFields)
            if block.metaHash != expectedMetaHash {
                return YamlChainVerification(
                    valid: false,
                    blockCount: blocks.count,
                    headMetaHash: blocks.last?.metaHash,
                    tamperedBlockIndex: i,
                    tamperedComponent: "meta_hash",
                    errorMessage: "Block \(i) meta_hash mismatch"
                )
            }
        }

        return YamlChainVerification(
            valid: true,
            blockCount: blocks.count,
            headMetaHash: blocks.last?.metaHash
        )
    }

    public static func appendBlock(
        existingChainYaml: String?,
        dataYaml: String,
        extraMeta: [String: String] = [:],
        timestamp: Date = Date()
    ) throws -> String {
        let existingBlocks: [YamlChainBlock]
        if let existing = existingChainYaml, !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            existingBlocks = try parseBlocks(existing)
        } else {
            existingBlocks = []
        }

        let nextIndex = existingBlocks.count
        let prevHash = existingBlocks.last?.metaHash ?? genesisPrevHash
        let cleanData = dataYaml.trimmingCharacters(in: .whitespacesAndNewlines)
        let dataHash = sha256Hex(cleanData)
        let tsString = isoMillisString(timestamp)

        var metaMap: [String: Any] = [
            "version": specVersion,
            "block_index": nextIndex,
            "timestamp": tsString,
            "hashing_strategy": "raw",
            "data_hash": dataHash,
            "prev_meta_hash": prevHash,
        ]
        for (k, v) in extraMeta where k != "meta_hash" {
            metaMap[k] = v
        }
        let metaHash = deterministicMetaHash(metaMap)

        var metaLines = [
            "$yaml-chain-meta:",
            "  version: \(specVersion)",
            "  block_index: \(nextIndex)",
            "  timestamp: \(tsString)",
            "  hashing_strategy: raw",
            "  data_hash: \(dataHash)",
            "  prev_meta_hash: \"\(prevHash)\"",
        ]
        for k in extraMeta.keys.sorted() where k != "meta_hash" {
            if let v = extraMeta[k] {
                let escaped = v.replacingOccurrences(of: "\"", with: "\\\"")
                metaLines.append("  \(k): \"\(escaped)\"")
            }
        }
        metaLines.append("  meta_hash: \(metaHash)")

        let blockText = cleanData + "\n---\n" + metaLines.joined(separator: "\n") + "\n"
        if let existing = existingChainYaml, !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return existing.trimmingCharacters(in: .whitespacesAndNewlines) + "\n---\n" + blockText
        }
        return blockText
    }

    // MARK: - Canonical JSON (keys sorted recursively, no HTML escaping)

    public static func encodeCanonicalJson(_ value: Any?) -> String {
        guard let value = value else { return "null" }
        if value is NSNull { return "null" }
        if let b = value as? Bool { return b ? "true" : "false" }
        if let n = value as? NSNumber {
            // Distinguish Bool from numeric NSNumber on Apple platforms
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return n.boolValue ? "true" : "false"
            }
            if let i = value as? Int { return "\(i)" }
            if let i64 = value as? Int64 { return "\(i64)" }
            if let d = value as? Double {
                if d.rounded(.towardZero) == d && abs(d) < 1e15 {
                    return "\(Int64(d))"
                }
                return "\(d)"
            }
            return n.stringValue
        }
        if let s = value as? String {
            return jsonEscapeString(s)
        }
        if let dict = value as? [String: Any] {
            let sortedKeys = dict.keys.sorted()
            let inner = sortedKeys.map { k in
                "\(jsonEscapeString(k)):\(encodeCanonicalJson(dict[k]))"
            }.joined(separator: ",")
            return "{\(inner)}"
        }
        if let arr = value as? [Any] {
            let inner = arr.map { encodeCanonicalJson($0) }.joined(separator: ",")
            return "[\(inner)]"
        }
        return jsonEscapeString("\(value)")
    }

    private static func jsonEscapeString(_ s: String) -> String {
        var out = "\""
        out.reserveCapacity(s.count + 2)
        for scalar in s.unicodeScalars {
            switch scalar.value {
            case 0x22: out.append("\\\"")
            case 0x5C: out.append("\\\\")
            case 0x08: out.append("\\b")
            case 0x0C: out.append("\\f")
            case 0x0A: out.append("\\n")
            case 0x0D: out.append("\\r")
            case 0x09: out.append("\\t")
            case 0x00..<0x20:
                out.append(String(format: "\\u%04x", scalar.value))
            default:
                // Preserve <, >, &, / literally (matching Go SetEscapeHTML(false) & Kotlin)
                out.unicodeScalars.append(scalar)
            }
        }
        out.append("\"")
        return out
    }

    // MARK: - Yams AST conversion (preserves timestamps as raw String scalars!)

    private static func nodeToValue(_ node: Yams.Node) -> Any {
        switch node {
        case .scalar(let scalar):
            return parseScalar(scalar)
        case .mapping(let mapping):
            var dict = [String: Any]()
            for (k, v) in mapping {
                let keyStr: String
                if case .scalar(let ks) = k {
                    keyStr = ks.string
                } else {
                    keyStr = "\(nodeToValue(k))"
                }
                dict[keyStr] = nodeToValue(v)
            }
            return dict
        case .sequence(let sequence):
            return sequence.map { nodeToValue($0) }
        case .alias(let alias):
            return alias.anchor.rawValue
        }
    }

    private static func parseScalar(_ scalar: Yams.Node.Scalar) -> Any {
        let raw = scalar.string
        // Quoted scalars are always strings
        if scalar.style == .singleQuoted || scalar.style == .doubleQuoted || scalar.style == .literal || scalar.style == .folded {
            return raw
        }
        let tagName = scalar.tag.description
        if tagName == Tag.Name.null.rawValue || raw == "null" || raw == "~" || raw.isEmpty {
            return NSNull()
        }
        if tagName == Tag.Name.bool.rawValue {
            if let b = Bool(raw.lowercased()) { return b }
        }
        if raw == "true" || raw == "True" || raw == "TRUE" { return true }
        if raw == "false" || raw == "False" || raw == "FALSE" { return false }
        if tagName == Tag.Name.str.rawValue { return raw }
        // Preserve timestamps and semver strings like 1.0.0 as raw String scalars
        if let i = Int64(raw), !raw.hasPrefix("0") || raw == "0" {
            return i
        }
        if raw.contains(".") && raw.range(of: #"^-?\d+\.\d+$"#, options: .regularExpression) != nil,
           let d = Double(raw) {
            return d
        }
        return raw
    }

    private static func parseTopLevelScalarsFallback(_ dataDoc: String) -> [String: Any] {
        var dict = [String: Any]()
        for line in dataDoc.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard let idx = trimmed.firstIndex(of: ":") else { continue }
            let key = trimmed[..<idx].trimmingCharacters(in: .whitespaces)
            let val = trimmed[trimmed.index(after: idx)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty {
                dict[key] = val.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            }
        }
        return dict
    }

    private static func isSeparatorLine(_ line: String) -> Bool {
        guard line.hasPrefix("---") else { return false }
        return line.dropFirst(3).trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func isHex64(_ s: String) -> Bool {
        s.count == 64 && s.allSatisfy { ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f") }
    }

    private static func hasTruthyGenesisRollover(_ fields: [String: Any]) -> Bool {
        if isTruthy(fields["genesis_rollover"]) { return true }
        for value in fields.values {
            if let nested = value as? [String: Any], isTruthy(nested["genesis_rollover"]) {
                return true
            }
        }
        return false
    }

    private static func isTruthy(_ value: Any?) -> Bool {
        guard let value = value else { return false }
        if let b = value as? Bool { return b }
        if let s = value as? String {
            return ["true", "1", "yes"].contains(s.lowercased())
        }
        if let i = value as? Int64 { return i != 0 }
        if let i = value as? Int { return i != 0 }
        return false
    }

    private static func asInt(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let i64 = value as? Int64 { return Int(i64) }
        if let d = value as? Double { return Int(d) }
        if let s = value as? String { return Int(s) }
        return nil
    }

    private static func isoMillisString(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
        return fmt.string(from: date)
    }
}
