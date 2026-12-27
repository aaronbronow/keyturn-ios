import Foundation

public struct YamlChainBlock: Identifiable, Sendable {
    public var id: String { "\(index):\(metaHash)" }
    public let index: Int
    public let rawDataDoc: String
    public let rawMetaDoc: String
    public let dataFields: [String: Any]
    public let metaFields: [String: Any]
    public let timestamp: String
    public let dataHash: String
    public let prevMetaHash: String
    public let metaHash: String

    public init(
        index: Int,
        rawDataDoc: String,
        rawMetaDoc: String,
        dataFields: [String: Any],
        metaFields: [String: Any],
        timestamp: String,
        dataHash: String,
        prevMetaHash: String,
        metaHash: String
    ) {
        self.index = index
        self.rawDataDoc = rawDataDoc
        self.rawMetaDoc = rawMetaDoc
        self.dataFields = dataFields
        self.metaFields = metaFields
        self.timestamp = timestamp
        self.dataHash = dataHash
        self.prevMetaHash = prevMetaHash
        self.metaHash = metaHash
    }

    public var eventType: String {
        for key in ["event", "type", "action", "kind"] {
            if let v = dataFields[key] {
                return "\(v)"
            }
        }
        return index == 0 ? "genesis" : "entry"
    }

    public var summary: String {
        var parts = [String]()
        for (k, v) in dataFields {
            if k == "event" || k == "type" || k == "signature" { continue }
            if parts.count >= 3 { break }
            parts.append("\(k)=\(v)")
        }
        if parts.isEmpty {
            return rawDataDoc.trimmingCharacters(in: .whitespacesAndNewlines)
                .components(separatedBy: .newlines)
                .first ?? ""
        }
        return parts.joined(separator: " · ")
    }
}

// Values inside dataFields/metaFields are immutable after construction (String/Int/Double/Bool/Array/Dict/NSNull).
extension YamlChainBlock: @unchecked Sendable {}

public struct YamlChainVerification: Equatable, Sendable {
    public let valid: Bool
    public let blockCount: Int
    public let headMetaHash: String?
    public let tamperedBlockIndex: Int?
    public let tamperedComponent: String?
    public let errorMessage: String?

    public init(
        valid: Bool,
        blockCount: Int,
        headMetaHash: String?,
        tamperedBlockIndex: Int? = nil,
        tamperedComponent: String? = nil,
        errorMessage: String? = nil
    ) {
        self.valid = valid
        self.blockCount = blockCount
        self.headMetaHash = headMetaHash
        self.tamperedBlockIndex = tamperedBlockIndex
        self.tamperedComponent = tamperedComponent
        self.errorMessage = errorMessage
    }
}
