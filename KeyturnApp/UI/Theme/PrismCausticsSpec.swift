import CoreGraphics
import Foundation

public struct PrismBeatsSpec: Codable, Equatable, Sendable {
    public let introSettleMs: Int
    public let introDurationMs: Int
    public let beamFadeEnd: CGFloat
    public let rayAppearStart: CGFloat
    public let rayAppearDuration: CGFloat
    public let raySpreadStart: CGFloat
    public let chromaMixStart: CGFloat
    public let chromaMixDuration: CGFloat
    public let pinstripeFadeStart: CGFloat
    public let driftPeriodMs: Int
    public let shimmerPeriodMs: Int
}

public struct PrismMotionSpec: Codable, Equatable, Sendable {
    public let apertureScaleCoeff: CGFloat
    public let pinstripeParallaxFrac: CGFloat
    public let axialGlideHeightFrac: CGFloat
    public let lateralSwayWidthFrac: CGFloat
    public let breakupWidthBoost: CGFloat
    public let apertureBokehBoost: CGFloat
    public let referenceMinDimension: CGFloat
    public let minWidthScale: CGFloat
    public let maxWidthScale: CGFloat
}

public struct IncidentBeamSpec: Codable, Equatable, Sendable {
    public let startX: CGFloat
    public let startY: CGFloat
    public let endX: CGFloat
    public let endY: CGFloat
}

public struct GaussianLayerSpec: Codable, Equatable, Sendable {
    public let widthMult: CGFloat
    public let alphaWeight: CGFloat
}

public struct PrismRaySpec: Codable, Equatable, Sendable {
    public let id: String
    public let startX: CGFloat
    public let startY: CGFloat
    public let endX: CGFloat
    public let endY: CGFloat
    public let coreWidth: CGFloat
    public let baseAlpha: CGFloat
    public let phaseOffset: Double
    public let driftScale: CGFloat
    public let depth: CGFloat
    public let warmFirst: Bool
}

public struct ProjectedSegment: Equatable, Sendable {
    public let x0: CGFloat
    public let y0: CGFloat
    public let x1: CGFloat
    public let y1: CGFloat
}

public struct PrismCausticsSpec: Codable, Equatable, Sendable {
    public let version: String
    public let beats: PrismBeatsSpec
    public let motion: PrismMotionSpec
    public let incidentBeam: IncidentBeamSpec
    public let gaussianLayers: [GaussianLayerSpec]
    public let rays: [PrismRaySpec]

    public static let resourceName = "prism-caustics"

    public static let `default` = PrismCausticsSpec(
        version: "1.0.0",
        beats: PrismBeatsSpec(
            introSettleMs: 160,
            introDurationMs: 1150,
            beamFadeEnd: 0.58,
            rayAppearStart: 0.06,
            rayAppearDuration: 0.34,
            raySpreadStart: 0.08,
            chromaMixStart: 0.14,
            chromaMixDuration: 0.52,
            pinstripeFadeStart: 0.25,
            driftPeriodMs: 20000,
            shimmerPeriodMs: 13000
        ),
        motion: PrismMotionSpec(
            apertureScaleCoeff: 0.14,
            pinstripeParallaxFrac: 0.03,
            axialGlideHeightFrac: 0.028,
            lateralSwayWidthFrac: 0.006,
            breakupWidthBoost: 1.15,
            apertureBokehBoost: 0.08,
            referenceMinDimension: 390.0,
            minWidthScale: 0.85,
            maxWidthScale: 1.85
        ),
        incidentBeam: IncidentBeamSpec(
            startX: 0.14,
            startY: -0.14,
            endX: 0.86,
            endY: 1.14
        ),
        gaussianLayers: [
            GaussianLayerSpec(widthMult: 3.80, alphaWeight: 0.045),
            GaussianLayerSpec(widthMult: 2.90, alphaWeight: 0.065),
            GaussianLayerSpec(widthMult: 2.15, alphaWeight: 0.095),
            GaussianLayerSpec(widthMult: 1.55, alphaWeight: 0.135),
            GaussianLayerSpec(widthMult: 1.08, alphaWeight: 0.185),
            GaussianLayerSpec(widthMult: 0.70, alphaWeight: 0.240),
            GaussianLayerSpec(widthMult: 0.38, alphaWeight: 0.310),
        ],
        rays: [
            PrismRaySpec(id: "upper_right", startX: 0.66, startY: 0.10, endX: 0.94, endY: 0.52, coreWidth: 7.5, baseAlpha: 0.58, phaseOffset: 0.0, driftScale: 1.00, depth: 0.95, warmFirst: true),
            PrismRaySpec(id: "upper_left", startX: 0.20, startY: 0.08, endX: 0.52, endY: 0.36, coreWidth: 6.5, baseAlpha: 0.48, phaseOffset: 1.7, driftScale: 0.85, depth: 1.10, warmFirst: true),
            PrismRaySpec(id: "far_left", startX: -0.05, startY: 0.02, endX: 0.28, endY: 0.37, coreWidth: 7.5, baseAlpha: 0.54, phaseOffset: 3.1, driftScale: 0.90, depth: 1.25, warmFirst: false),
            PrismRaySpec(id: "lower_left", startX: 0.16, startY: 0.61, endX: 0.57, endY: 1.00, coreWidth: 8.0, baseAlpha: 0.64, phaseOffset: 4.6, driftScale: 1.10, depth: 1.40, warmFirst: true),
            PrismRaySpec(id: "mid_glint_1", startX: 0.41, startY: 0.53, endX: 0.51, endY: 0.66, coreWidth: 4.5, baseAlpha: 0.40, phaseOffset: 2.4, driftScale: 0.40, depth: 0.24, warmFirst: true),
            PrismRaySpec(id: "mid_glint_2", startX: 0.64, startY: 0.55, endX: 0.72, endY: 0.70, coreWidth: 4.0, baseAlpha: 0.32, phaseOffset: 5.2, driftScale: 0.35, depth: 0.20, warmFirst: false),
            PrismRaySpec(id: "mid_glint_3", startX: 0.71, startY: 0.76, endX: 0.81, endY: 0.87, coreWidth: 4.5, baseAlpha: 0.30, phaseOffset: 0.9, driftScale: 0.45, depth: 0.28, warmFirst: true),
        ]
    )

    public static func fromJson(_ data: Data) throws -> PrismCausticsSpec {
        try JSONDecoder().decode(PrismCausticsSpec.self, from: data)
    }

    public static func load(bundle: Bundle = .main) -> PrismCausticsSpec {
        guard let url = bundle.url(forResource: resourceName, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? fromJson(data) else {
            return .default
        }
        return decoded
    }

    public func resolutionWidthScale(minDimension: CGFloat) -> CGFloat {
        let ratio = minDimension / motion.referenceMinDimension
        return min(motion.maxWidthScale, max(motion.minWidthScale, ratio))
    }

    public func projectRay(
        _ ray: PrismRaySpec,
        pageProgress: CGFloat,
        width: CGFloat,
        height: CGFloat
    ) -> ProjectedSegment {
        let cx = width * 0.5
        let cy = height * 0.5
        let clamped = min(3, max(0, pageProgress))
        let apertureScale = 1.0 + clamped * motion.apertureScaleCoeff * ray.depth
        return ProjectedSegment(
            x0: cx + (width * ray.startX - cx) * apertureScale,
            y0: cy + (height * ray.startY - cy) * apertureScale,
            x1: cx + (width * ray.endX - cx) * apertureScale,
            y1: cy + (height * ray.endY - cy) * apertureScale
        )
    }

    /// Liang-Barsky segment-vs-viewport intersection test against [0..width] x [0..height].
    public func segmentIntersectsViewport(
        _ seg: ProjectedSegment,
        width: CGFloat,
        height: CGFloat
    ) -> Bool {
        let dx = seg.x1 - seg.x0
        let dy = seg.y1 - seg.y0
        var t0: CGFloat = 0
        var t1: CGFloat = 1
        let p = [-dx, dx, -dy, dy]
        let q = [seg.x0, width - seg.x0, seg.y0, height - seg.y0]
        for i in 0..<4 {
            if p[i] == 0 {
                if q[i] < 0 { return false }
            } else {
                let r = q[i] / p[i]
                if p[i] < 0 {
                    if r > t1 { return false }
                    if r > t0 { t0 = r }
                } else {
                    if r < t0 { return false }
                    if r < t1 { t1 = r }
                }
            }
        }
        return t0 <= t1
    }
}
