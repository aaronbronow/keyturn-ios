import XCTest

final class CopyGuardrailTests: XCTestCase {
    private let bannedTerms = ["sovereign", "crypto", "blockchain"]

    func testNoBannedTermsInUiSources() throws {
        let uiURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // KeyturnTests
            .deletingLastPathComponent() // keyturn-ios
            .appendingPathComponent("KeyturnApp/UI")

        guard FileManager.default.fileExists(atPath: uiURL.path) else {
            return
        }
        let enumerator = FileManager.default.enumerator(at: uiURL, includingPropertiesForKeys: nil)
        var violations = [String]()
        while let fileURL = enumerator?.nextObject() as? URL {
            guard fileURL.pathExtension == "swift" || fileURL.pathExtension == "strings" else { continue }
            let content = try String(contentsOf: fileURL, encoding: .utf8).lowercased()
            for term in bannedTerms where content.contains(term) {
                violations.append("\(fileURL.lastPathComponent) contains banned term '\(term)'")
            }
        }
        XCTAssertTrue(violations.isEmpty, "Copy guardrail violations: \(violations)")
    }
}
