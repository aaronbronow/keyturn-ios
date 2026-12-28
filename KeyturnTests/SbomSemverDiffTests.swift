import XCTest
@testable import KeyturnApp

final class SbomSemverDiffTests: XCTestCase {

    func testSharedSemverDiffVectorsMatchExpected() throws {
        let bundle = Bundle(for: SbomSemverDiffTests.self)
        let url = try XCTUnwrap(
            bundle.url(forResource: "sbom-semver-diff-vectors", withExtension: "json", subdirectory: "Resources")
                ?? bundle.url(forResource: "sbom-semver-diff-vectors", withExtension: "json")
        )
        let data = try Data(contentsOf: url)
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 3)

        for testCase in cases {
            let id = try XCTUnwrap(testCase["id"] as? String)
            let prevSbom = try XCTUnwrap(testCase["prevSbom"] as? [String: Any])
            let latestSbom = try XCTUnwrap(testCase["latestSbom"] as? [String: Any])
            let expectedFormat = try XCTUnwrap(testCase["expectedFormat"] as? String)
            let expectedCounts = try XCTUnwrap(testCase["expectedCounts"] as? [String: Int])
            let expectedOrder = try XCTUnwrap(testCase["expectedOrder"] as? [String])

            let prevDoc = SbomSemverDiffEngine.extractComponents(from: prevSbom)
            let latestDoc = SbomSemverDiffEngine.extractComponents(from: latestSbom)
            let snapshot = SbomSemverDiffEngine.diff(
                repoSlug: "test/\(id)",
                prevTag: "v1.0.0",
                latestTag: "v1.1.0",
                latestPublishedAt: "2026-12-27T00:00:00Z",
                assetName: "test.sbom.json",
                prevDoc: prevDoc,
                latestDoc: latestDoc
            )

            XCTAssertEqual(snapshot.sbomFormat, expectedFormat, "Format mismatch for \(id)")
            XCTAssertEqual(snapshot.counts.downgrade, expectedCounts["downgrade"], "Downgrade mismatch for \(id)")
            XCTAssertEqual(snapshot.counts.major, expectedCounts["major"], "Major mismatch for \(id)")
            XCTAssertEqual(snapshot.counts.removed, expectedCounts["removed"], "Removed mismatch for \(id)")
            XCTAssertEqual(snapshot.counts.added, expectedCounts["added"], "Added mismatch for \(id)")
            XCTAssertEqual(snapshot.counts.minor, expectedCounts["minor"], "Minor mismatch for \(id)")
            XCTAssertEqual(snapshot.counts.patch, expectedCounts["patch"], "Patch mismatch for \(id)")
            XCTAssertEqual(snapshot.counts.other, expectedCounts["other"], "Other mismatch for \(id)")
            XCTAssertEqual(snapshot.items.map(\.bucket.rawValue), expectedOrder, "Order mismatch for \(id)")
        }
    }

    func testBundledCatalogLoadsDefaultsAndSnapshots() {
        let catalog = SbomWatchlistCatalog.loadBundled(bundle: .main)
        XCTAssertEqual(catalog.defaultFavorites.count, 3)
        XCTAssertGreaterThanOrEqual(catalog.categories.count, 3)
        for slug in catalog.defaultFavorites {
            XCTAssertNotNil(catalog.bundledSnapshots[slug], "Missing bundled snapshot for \(slug)")
        }
    }

    func testAssetMatcherIgnoresSignatureSidecarsAndPairsPlatform() {
        let assets = [
            GitHubReleaseAsset(name: "caddy_2.11.9_linux_amd64.sbom.pem", size: 3200, browserDownloadUrl: "https://example.com/1"),
            GitHubReleaseAsset(name: "caddy_2.11.9_linux_amd64.sbom.sig", size: 3200, browserDownloadUrl: "https://example.com/2"),
            GitHubReleaseAsset(name: "caddy_2.11.9_freebsd_amd64.sbom", size: 144000, browserDownloadUrl: "https://example.com/3"),
            GitHubReleaseAsset(name: "caddy_2.11.9_linux_amd64.sbom", size: 145000, browserDownloadUrl: "https://example.com/4"),
        ]
        let picked = GitHubSbomClient.pickSbomAsset(from: assets)
        XCTAssertEqual(picked?.name, "caddy_2.11.9_linux_amd64.sbom")
        XCTAssertEqual(GitHubSbomClient.normalizeRepoSlug("https://github.com/Sigstore/Cosign/"), "Sigstore/Cosign")
        XCTAssertNil(GitHubSbomClient.normalizeRepoSlug("not-a-repo"))
    }
}
