import CoreGraphics
import Foundation
import XCTest
@testable import KeyturnApp

final class PrismCausticsSpecTests: XCTestCase {
    private let viewports: [(CGFloat, CGFloat)] = [
        (375, 667),
        (390, 844),
        (412, 915),
        (1024, 768),
    ]

    private func loadResourceSpec() throws -> PrismCausticsSpec {
        let resourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // KeyturnTests
            .deletingLastPathComponent() // keyturn-ios
            .appendingPathComponent("KeyturnApp/Resources/prism-caustics.json")
        let data = try Data(contentsOf: resourceURL)
        return try PrismCausticsSpec.fromJson(data)
    }

    func testBundleContainsSpecAndMatchesDefault() throws {
        let bundleURL = Bundle.main.url(forResource: "prism-caustics", withExtension: "json")
        XCTAssertNotNil(bundleURL, "Expected prism-caustics.json to be bundled in KeyturnApp.app")

        let parsed = try loadResourceSpec()
        XCTAssertEqual(parsed.version, "1.0.0")
        XCTAssertEqual(parsed.rays.count, 7)
        XCTAssertEqual(parsed.gaussianLayers.count, 7)
        XCTAssertEqual(parsed, PrismCausticsSpec.default)
    }

    func testAllRaysStayInViewportAcrossTabsAndScreenSizes() throws {
        let spec = try loadResourceSpec()
        for (width, height) in viewports {
            for page in [CGFloat(0), 1, 2, 3] {
                for ray in spec.rays {
                    let seg = spec.projectRay(ray, pageProgress: page, width: width, height: height)
                    XCTAssertTrue(
                        spec.segmentIntersectsViewport(seg, width: width, height: height),
                        "Ray \(ray.id) left viewport \(width)x\(height) at page=\(page) (\(seg))"
                    )
                }
            }
        }
    }

    func testResolutionWidthScaleClampsAndMatchesReference() throws {
        let spec = try loadResourceSpec()
        XCTAssertEqual(spec.resolutionWidthScale(minDimension: 390), 1.0, accuracy: 1e-5)
        XCTAssertEqual(spec.resolutionWidthScale(minDimension: 200), spec.motion.minWidthScale, accuracy: 1e-5)
        XCTAssertEqual(spec.resolutionWidthScale(minDimension: 1400), spec.motion.maxWidthScale, accuracy: 1e-5)
        XCTAssertLessThan(spec.resolutionWidthScale(minDimension: 375), spec.resolutionWidthScale(minDimension: 412))
        XCTAssertLessThan(spec.resolutionWidthScale(minDimension: 412), spec.resolutionWidthScale(minDimension: 768))
    }
}
