import SwiftUI

/// Exact MoveLook V31 two-tile logo & intro/waiting motion engine from assets/brand/geometry.json.
/// - Tile shape: 166x190 quadratic-rounded rect, skewX -8.53 deg.
/// - True negative-space arrow cutout via CoreGraphics even-odd complement clipping (never painted white).
/// - Single shared monotonic timeline E(z) = v^3 * (10 - 15v + 6v^2) matching all 97 frames in frames.json.
public enum MoveLookLogoMath {
    public static let shapePath = "M-51 -95H51Q83 -95 83 -63V63Q83 95 51 95H-51Q-83 95 -83 63V-63Q-83 -95 -51 -95Z"
    public static let cut0Path = "M-4 -63 Q-14 -63 -20 -54 Q-24 -48 -18 -42 L13.04 -4.68 Q17.225 0 13.04 4.68 L-33 63H260V-63Z"
    public static let cut1Path = "M-4 -63 Q-14 -63 -20 -54 Q-24 -48 -18 -42 L13.04 -4.68 Q17.225 0 13.04 4.68 L-33 63 L-2 63 Q8 63 16 54 L53.95 6.3 Q59.8 0 53.95 -6.3 L12 -55 Q5 -63 -4 -63Z"
    public static let glintPath = "M-80 -49Q-4 -18 82 -65V-61Q82 -94 50 -94H-50Q-82 -94 -80 -49"
    public static let skewTan: CGFloat = CGFloat(tan(-8.53 * Double.pi / 180.0))

    public static func clamp01(_ z: Double) -> Double {
        max(0.0, min(1.0, z))
    }

    public static func quinticEase(_ z: Double) -> Double {
        let v = clamp01(z)
        return v * v * v * (10.0 - 15.0 * v + 6.0 * v * v)
    }

    public struct IntroTileSample {
        public let x: CGFloat
        public let y: CGFloat
        public let rotationDeg: Double
        public let pivotShiftX: CGFloat
        public let pivotShiftY: CGFloat
        public let maskTranslateX: CGFloat
        public let labelAlpha: Double
        public let labelOffsetY: CGFloat
    }

    public static func sampleIntroTile(tMs: Double, k: Int) -> IntroTileSample {
        let d: Double = (k == 1) ? 1.0 : -1.0
        let kd = Double(k)
        let a = quinticEase((tMs - 48.0 * kd) / 510.0)
        let u = quinticEase((tMs - 705.0 - 35.0 * kd) / 785.0)
        let b = sin(Double.pi * u)
        let x = 195.0 + d * (41.0 + (1.0 - a) * 215.0 + 51.0 * u + 14.0 * b)
        let y = 371.0 + d * (32.0 - 4.0 * u + 52.0 * (1.0 - a)) + 236.0 * u - 24.0 * b
        let rot = d * (1.0 - a) * 16.0
        let maskTx = -d * (1.0 - a + u) * 180.0
        let lblAlpha = quinticEase((tMs - 1210.0 - 45.0 * kd) / 315.0)
        let lblOffsetY = 10.0 * (1.0 - lblAlpha)
        return IntroTileSample(
            x: CGFloat(x),
            y: CGFloat(y),
            rotationDeg: rot,
            pivotShiftX: CGFloat(-41.0 * d),
            pivotShiftY: CGFloat(-32.0 * d),
            maskTranslateX: CGFloat(maskTx),
            labelAlpha: lblAlpha,
            labelOffsetY: CGFloat(lblOffsetY)
        )
    }

    public static func sampleChromeReveal(tMs: Double, index: Int) -> (alpha: Double, offsetY: CGFloat) {
        let f = quinticEase((tMs - 870.0 - 70.0 * Double(index)) / 520.0)
        return (f, CGFloat(14.0 * (1.0 - f)))
    }

    public static func sampleWaitFactor(tMs: Double) -> CGFloat {
        let s = sin((tMs * Double.pi) / 1650.0)
        return CGFloat(pow(s, 4.0))
    }

    public static func buildSkewedTranslated(_ d: String, cx: CGFloat, cy: CGFloat) -> Path {
        let raw = SVGPathMiniParser.parse(d)
        // SkewX(-8.53 deg) then translate(cx, cy): x' = x + y * tan(-8.53) + cx, y' = y + cy
        let tr = CGAffineTransform(a: 1.0, b: 0.0, c: skewTan, d: 1.0, tx: cx, ty: cy)
        return raw.applying(tr)
    }

    public static func tileGradient(k: Int) -> (Gradient, CGPoint, CGPoint) {
        let cx: CGFloat = (k == 1) ? 41.0 : -41.0
        let cy: CGFloat = (k == 1) ? 32.0 : -32.0
        let start = (k == 1) ? Color(hex: 0x397DFB) : Color(hex: 0xA6E3FF)
        let end = (k == 1) ? Color(hex: 0x104FCE) : Color(hex: 0x51B5FC)
        let p0 = CGPoint(x: -83.0 + (-95.0) * skewTan + cx, y: -95.0 + cy)
        let p1 = CGPoint(x: 16.6 + 95.0 * skewTan + cx, y: 95.0 + cy)
        return (Gradient(colors: [start, end]), p0, p1)
    }
}

/// Small 32pt / 84pt / 109pt MoveLook two-tile mark (viewBox="-145 -145 290 290") with optional 1650ms wait loop.
public struct MoveLookMark: View {
    public var size: CGFloat = 32
    public var animateWaitingLoop: Bool = false
    public var paused: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startDate = Date()

    public init(size: CGFloat = 32, animateWaitingLoop: Bool = false, paused: Bool = false) {
        self.size = size
        self.animateWaitingLoop = animateWaitingLoop
        self.paused = paused
    }

    public var body: some View {
        TimelineView(.animation(paused: !animateWaitingLoop || paused || reduceMotion)) { timeline in
            let elapsedMs = (animateWaitingLoop && !paused && !reduceMotion)
                ? timeline.date.timeIntervalSince(startDate) * 1000.0
                : 0.0
            let waitA = (animateWaitingLoop && !paused && !reduceMotion)
                ? MoveLookLogoMath.sampleWaitFactor(tMs: elapsedMs)
                : 0.0

            Canvas { context, canvasSize in
                let scaleFactor = min(canvasSize.width, canvasSize.height) / 290.0
                let shape0 = MoveLookLogoMath.buildSkewedTranslated(MoveLookLogoMath.shapePath, cx: -41, cy: -32)
                let shape1 = MoveLookLogoMath.buildSkewedTranslated(MoveLookLogoMath.shapePath, cx: 41, cy: 32)
                let cut0 = SVGPathMiniParser.parse(MoveLookLogoMath.cut0Path)
                let cut1 = SVGPathMiniParser.parse(MoveLookLogoMath.cut1Path)

                for k in [1, 0] {
                    let d: CGFloat = (k == 1) ? 1.0 : -1.0
                    let tileTx = d * waitA * 44.0
                    let tileTy = d * waitA * 15.0
                    let maskTx = -d * waitA * 160.0

                    let tileShape = (k == 1) ? shape1 : shape0
                    let rawCut = (k == 1) ? cut1 : cut0
                    let shiftedCut = rawCut.applying(CGAffineTransform(translationX: maskTx, y: 0))

                    // True negative-space subtraction via even-odd exterior complement clip
                    var complementClip = Path(CGRect(x: -600, y: -600, width: 1200, height: 1200))
                    complementClip.addPath(shiftedCut)

                    let (grad, p0, p1) = MoveLookLogoMath.tileGradient(k: k)

                    context.drawLayer { layer in
                        layer.scaleBy(x: scaleFactor, y: scaleFactor)
                        layer.translateBy(x: 145.0 + tileTx, y: 145.0 + tileTy)
                        layer.clip(to: complementClip, style: FillStyle(eoFill: true))
                        layer.fill(
                            tileShape,
                            with: .linearGradient(grad, startPoint: p0, endPoint: p1)
                        )
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .onAppear { startDate = Date() }
    }
}

/// Full-page 390x810 coordinate board rendering the two animated/settled Home role tiles
/// (with top white glint at 0.09 alpha and true negative-space mask cutouts).
public struct HomeLogoBoard: View {
    public let introTimeMs: Double

    public init(introTimeMs: Double) {
        self.introTimeMs = introTimeMs
    }

    public var body: some View {
        Canvas { context, canvasSize in
            let sx = canvasSize.width / 390.0
            let sy = canvasSize.height / 810.0

            let shape0 = MoveLookLogoMath.buildSkewedTranslated(MoveLookLogoMath.shapePath, cx: -41, cy: -32)
            let shape1 = MoveLookLogoMath.buildSkewedTranslated(MoveLookLogoMath.shapePath, cx: 41, cy: 32)
            let glint0 = MoveLookLogoMath.buildSkewedTranslated(MoveLookLogoMath.glintPath, cx: -41, cy: -32)
            let glint1 = MoveLookLogoMath.buildSkewedTranslated(MoveLookLogoMath.glintPath, cx: 41, cy: 32)
            let cut0 = SVGPathMiniParser.parse(MoveLookLogoMath.cut0Path)
            let cut1 = SVGPathMiniParser.parse(MoveLookLogoMath.cut1Path)

            for k in [1, 0] {
                let sample = MoveLookLogoMath.sampleIntroTile(tMs: introTimeMs, k: k)
                let tileShape = (k == 1) ? shape1 : shape0
                let tileGlint = (k == 1) ? glint1 : glint0
                let rawCut = (k == 1) ? cut1 : cut0
                let shiftedCut = rawCut.applying(CGAffineTransform(translationX: sample.maskTranslateX, y: 0))

                var complementClip = Path(CGRect(x: -600, y: -600, width: 1200, height: 1200))
                complementClip.addPath(shiftedCut)

                let (grad, p0, p1) = MoveLookLogoMath.tileGradient(k: k)

                context.drawLayer { layer in
                    layer.scaleBy(x: sx, y: sy)
                    layer.translateBy(x: sample.x, y: sample.y)
                    layer.rotate(by: .degrees(sample.rotationDeg))
                    layer.translateBy(x: sample.pivotShiftX, y: sample.pivotShiftY)
                    layer.clip(to: complementClip, style: FillStyle(eoFill: true))
                    layer.fill(tileShape, with: .linearGradient(grad, startPoint: p0, endPoint: p1))
                    layer.fill(tileGlint, with: .color(.white.opacity(0.09)))
                }
            }
        }
    }
}
