import SwiftUI

public enum ZunePalette {
    public static let black = Color(red: 5 / 255, green: 5 / 255, blue: 7 / 255)
    public static let surface = Color(red: 17 / 255, green: 19 / 255, blue: 24 / 255)
    public static let hairline = Color(red: 32 / 255, green: 36 / 255, blue: 46 / 255)
    public static let inkPrimary = Color.white
    public static let inkMuted = Color(red: 117 / 255, green: 123 / 255, blue: 135 / 255)
    public static let magenta = Color(red: 228 / 255, green: 0 / 255, blue: 124 / 255)
    public static let orange = Color(red: 255 / 255, green: 90 / 255, blue: 31 / 255)
    public static let cobalt = Color(red: 37 / 255, green: 99 / 255, blue: 235 / 255)
    public static let allowGreen = Color(red: 22 / 255, green: 163 / 255, blue: 74 / 255)
    public static let denyRed = Color(red: 220 / 255, green: 38 / 255, blue: 38 / 255)

    // Optical prism dispersion spectrum stops + coherent incident grey-white beam
    fileprivate static let incidentLight = Color(red: 216 / 255, green: 222 / 255, blue: 233 / 255)
    fileprivate static let prismViolet = Color(red: 58 / 255, green: 54 / 255, blue: 240 / 255)
    fileprivate static let prismCyan = Color(red: 0 / 255, green: 204 / 255, blue: 255 / 255)
    fileprivate static let prismEmerald = Color(red: 34 / 255, green: 234 / 255, blue: 98 / 255)
    fileprivate static let prismAmber = Color(red: 255 / 255, green: 218 / 255, blue: 26 / 255)
    fileprivate static let prismFlame = Color(red: 255 / 255, green: 69 / 255, blue: 10 / 255)

    public static let gradient = LinearGradient(
        colors: [magenta, orange],
        startPoint: .top,
        endPoint: .bottom
    )
}

private final class SmoothProgressState {
    var current: CGFloat = 0
    var lastTimestamp: TimeInterval = 0

    func step(toward target: CGFloat, now: TimeInterval) -> CGFloat {
        if lastTimestamp == 0 {
            current = target
            lastTimestamp = now
            return current
        }
        let dt = min(0.05, max(0.0, now - lastTimestamp))
        lastTimestamp = now
        let factor = CGFloat(1.0 - exp(-dt * 12.0))
        current += (target - current) * factor
        if abs(target - current) < 0.0005 {
            current = target
        }
        return current
    }
}

/// Obsidian backdrop with subtle diagonal pinstripes enhanced by animated optical prism caustics.
/// Driven by the shared canonical `prism-caustics.json` specification so beats, timing,
/// framing, and resolution-scaled stroke weights stay aligned across iOS and Android.
public struct ZunePrismBackground<Content: View>: View {
    private let scrollProgress: CGFloat
    private let spec: PrismCausticsSpec
    private let content: Content
    @State private var launchTime: Date = .now
    @State private var hasAppeared = false
    @State private var progressTracker = SmoothProgressState()

    public init(
        scrollProgress: CGFloat = 0,
        spec: PrismCausticsSpec = .load(),
        @ViewBuilder content: () -> Content
    ) {
        self.scrollProgress = scrollProgress
        self.spec = spec
        self.content = content()
    }

    public var body: some View {
        ZStack {
            ZunePalette.black.ignoresSafeArea()

            TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                let elapsed = max(0, timeline.date.timeIntervalSince(launchTime))
                let intro = Self.introEase(elapsed: elapsed, beats: spec.beats)
                let driftSec = Double(spec.beats.driftPeriodMs) / 1000.0
                let shimmerSec = Double(spec.beats.shimmerPeriodMs) / 1000.0
                let driftPhase = (elapsed.truncatingRemainder(dividingBy: driftSec) / driftSec) * 2.0 * .pi
                let shimmerPhase = (elapsed.truncatingRemainder(dividingBy: shimmerSec) / shimmerSec) * 2.0 * .pi
                let clampedProgress = progressTracker.step(
                    toward: min(3, max(0, scrollProgress)),
                    now: elapsed
                )

                Canvas { context, size in
                    let w = size.width
                    let h = size.height

                    // 1. Subtle diagonal Zune pinstripe hairlines
                    let pFadeStart = spec.beats.pinstripeFadeStart
                    let pinstripeAlpha = min(1, max(0, (intro - pFadeStart) / max(0.01, 1 - pFadeStart)))
                    if pinstripeAlpha > 0.01 {
                        let px = -clampedProgress * (w * spec.motion.pinstripeParallaxFrac)
                        var p1 = Path()
                        p1.move(to: CGPoint(x: w * 0.15 + px, y: 0))
                        p1.addLine(to: CGPoint(x: w + px, y: h * 0.48))
                        context.stroke(p1, with: .color(ZunePalette.magenta.opacity(0.07 * pinstripeAlpha)), lineWidth: 1.2)

                        var p2 = Path()
                        p2.move(to: CGPoint(x: px, y: h * 0.12))
                        p2.addLine(to: CGPoint(x: w + px, y: h * 0.72))
                        context.stroke(p2, with: .color(ZunePalette.cobalt.opacity(0.08 * pinstripeAlpha)), lineWidth: 1.2)

                        var p3 = Path()
                        p3.move(to: CGPoint(x: px, y: h * 0.38))
                        p3.addLine(to: CGPoint(x: w * 0.85 + px, y: h))
                        context.stroke(p3, with: .color(ZunePalette.orange.opacity(0.06 * pinstripeAlpha)), lineWidth: 1.0)
                    }

                    var screenCtx = context
                    screenCtx.blendMode = .screen

                    // 2. Solid incident grey-white beam extending past viewport edges
                    if intro < spec.beats.beamFadeEnd {
                        Self.drawIncidentWhiteBeam(in: &screenCtx, size: size, spec: spec, intro: intro)
                    }

                    // 3. Dispersed left-leaning optical prism caustics with aperture parallax
                    if intro > spec.beats.rayAppearStart {
                        for ray in spec.rays {
                            Self.drawPrismRay(
                                in: &screenCtx,
                                size: size,
                                spec: spec,
                                ray: ray,
                                intro: intro,
                                driftPhase: driftPhase,
                                shimmerPhase: shimmerPhase,
                                pageProgress: clampedProgress
                            )
                        }
                    }
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }

            content
        }
        .onAppear {
            if !hasAppeared {
                hasAppeared = true
                launchTime = .now
            }
        }
    }

    private static func introEase(elapsed: TimeInterval, beats: PrismBeatsSpec) -> CGFloat {
        let settle = Double(beats.introSettleMs) / 1000.0
        let duration = max(0.05, Double(beats.introDurationMs) / 1000.0)
        if elapsed <= settle { return 0 }
        let t = min(1.0, (elapsed - settle) / duration)
        // FastOutSlowIn cubic approximation
        return CGFloat(1.0 - pow(1.0 - t, 3.0))
    }

    private static func drawIncidentWhiteBeam(
        in context: inout GraphicsContext,
        size: CGSize,
        spec: PrismCausticsSpec,
        intro: CGFloat
    ) {
        let w = size.width
        let h = size.height
        let beam = spec.incidentBeam
        let start = CGPoint(x: w * beam.startX, y: h * beam.startY)
        let end = CGPoint(x: w * beam.endX, y: h * beam.endY)

        let breakup = min(1, max(0, intro / max(0.01, spec.beats.beamFadeEnd)))
        let fadeOut = min(1, max(0, 1 - breakup * breakup))
        let baseWidth = 3.5 + breakup * 14.0

        let layers: [(CGFloat, CGFloat)] = [
            (4.6, 0.07),
            (3.2, 0.11),
            (2.0, 0.18),
            (1.2, 0.30),
            (0.55, 0.62),
        ]
        var path = Path()
        path.move(to: start)
        path.addLine(to: end)
        for (mult, weight) in layers {
            let baseColor = mult <= 0.6 ? Color.white : ZunePalette.incidentLight
            let alpha = min(0.85, max(0, weight * fadeOut))
            context.stroke(
                path,
                with: .color(baseColor.opacity(alpha)),
                style: StrokeStyle(lineWidth: baseWidth * mult, lineCap: .butt)
            )
        }
    }

    private static func drawPrismRay(
        in context: inout GraphicsContext,
        size: CGSize,
        spec: PrismCausticsSpec,
        ray: PrismRaySpec,
        intro: CGFloat,
        driftPhase: Double,
        shimmerPhase: Double,
        pageProgress: CGFloat
    ) {
        let w = size.width
        let h = size.height

        let projected = spec.projectRay(ray, pageProgress: pageProgress, width: w, height: h)
        let targetP0 = CGPoint(x: projected.x0, y: projected.y0)
        let targetP1 = CGPoint(x: projected.x1, y: projected.y1)

        let beam = spec.incidentBeam
        let beamStart = CGPoint(x: w * beam.startX, y: h * beam.startY)
        let beamEnd = CGPoint(x: w * beam.endX, y: h * beam.endY)
        let spanY = max(0.01, beam.endY - beam.startY)
        let t0 = min(0.90, max(0.05, (ray.startY - beam.startY) / spanY))
        let t1 = min(0.95, max(0.10, (ray.endY - beam.startY) / spanY))
        let originP0 = CGPoint(x: beamStart.x + (beamEnd.x - beamStart.x) * t0, y: beamStart.y + (beamEnd.y - beamStart.y) * t0)
        let originP1 = CGPoint(x: beamStart.x + (beamEnd.x - beamStart.x) * t1, y: beamStart.y + (beamEnd.y - beamStart.y) * t1)

        let spreadStart = spec.beats.raySpreadStart
        let spreadT = min(1, max(0, (intro - spreadStart) / max(0.01, 1 - spreadStart)))
        let p0 = CGPoint(x: originP0.x + (targetP0.x - originP0.x) * spreadT, y: originP0.y + (targetP0.y - originP0.y) * spreadT)
        let p1 = CGPoint(x: originP1.x + (targetP1.x - originP1.x) * spreadT, y: originP1.y + (targetP1.y - originP1.y) * spreadT)

        let dx = p1.x - p0.x
        let dy = p1.y - p0.y
        let len = max(1, hypot(dx, dy))
        let ux = dx / len
        let uy = dy / len
        let nx = -uy
        let ny = ux

        let axialGlide = CGFloat(sin(driftPhase + ray.phaseOffset)) * (h * spec.motion.axialGlideHeightFrac) * ray.driftScale * spreadT
        let lateralSway = CGFloat(cos(driftPhase * 0.5 + ray.phaseOffset)) * (w * spec.motion.lateralSwayWidthFrac) * ray.driftScale * spreadT
        let sx = ux * axialGlide + nx * lateralSway
        let sy = uy * axialGlide + ny * lateralSway

        let start = CGPoint(x: p0.x + sx, y: p0.y + sy)
        let end = CGPoint(x: p1.x + sx, y: p1.y + sy)

        let breathe = 0.80 + 0.20 * CGFloat(sin(shimmerPhase + ray.phaseOffset * 1.3))
        let introAlpha = min(1, max(0, (intro - spec.beats.rayAppearStart) / max(0.01, spec.beats.rayAppearDuration)))
        let alpha = min(0.72, max(0.02, ray.baseAlpha * breathe * introAlpha))

        let chromaMix = min(1, max(0, (intro - spec.beats.chromaMixStart) / max(0.01, spec.beats.chromaMixDuration)))
        func blended(_ r: Double, _ g: Double, _ b: Double, _ weight: CGFloat) -> Color {
            let ir = 216.0 / 255.0
            let ig = 222.0 / 255.0
            let ib = 233.0 / 255.0
            let m = Double(chromaMix)
            return Color(
                red: ir + (r - ir) * m,
                green: ig + (g - ig) * m,
                blue: ib + (b - ib) * m,
                opacity: Double(min(1, max(0, alpha * weight)))
            )
        }

        let spectrumStops: [(Double, Double, Double, CGFloat)]
        if ray.warmFirst {
            spectrumStops = [
                (0, 0, 0, 0),
                (1.0, 0.27, 0.04, 0.78),
                (1.0, 0.35, 0.12, 1.00),
                (1.0, 0.85, 0.10, 0.96),
                (0.13, 0.92, 0.38, 0.92),
                (0.0, 0.80, 1.0, 0.86),
                (0.15, 0.39, 0.92, 0.78),
                (0.23, 0.21, 0.94, 0.48),
                (0, 0, 0, 0),
            ]
        } else {
            spectrumStops = [
                (0, 0, 0, 0),
                (0.0, 0.80, 1.0, 0.92),
                (0.15, 0.39, 0.92, 0.95),
                (0.23, 0.21, 0.94, 0.72),
                (0.13, 0.92, 0.38, 0.45),
                (0, 0, 0, 0),
            ]
        }

        let widthBoost = (1.0 + (1.0 - spreadT) * spec.motion.breakupWidthBoost) * (1.0 + pageProgress * spec.motion.apertureBokehBoost)
        let resScale = spec.resolutionWidthScale(minDimension: min(w, h))
        let coreWidth = ray.coreWidth * resScale * widthBoost

        var path = Path()
        path.move(to: start)
        path.addLine(to: end)

        for layer in spec.gaussianLayers {
            let widthMult = layer.widthMult
            let weight = layer.alphaWeight
            let layerColors: [Color] = spectrumStops.map { s in
                s.3 == 0 ? .clear : blended(s.0, s.1, s.2, s.3 * weight)
            }
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: layerColors),
                startPoint: start,
                endPoint: end
            )
            context.stroke(
                path,
                with: shading,
                style: StrokeStyle(lineWidth: coreWidth * widthMult, lineCap: .round)
            )
        }
    }
}
