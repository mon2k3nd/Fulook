import SwiftUI

/// Locked V31 brand geometry from assets/brand/geometry.json & assets/motion/frames.json.
/// Implements:
/// - True negative-space arrow masking (Path subtraction via CoreGraphics eoFill / even-odd mask)
/// - Quintic easing 6u^5 - 15u^4 + 10u^3
/// - Intro 0..1600ms + continuous 1650ms idle wait loop
/// - Subtle white surface glint (max opacity 0.09, no outer glow or drop shadow)
public enum MoveLookBrandGeometry {
    public static let markBlueOuter =
        "M211.9 100C132.48 100 100 132.48 100 211.9V812.1C100 891.52 132.48 924 211.9 924H512V713.3H391.4C373.9 713.3 360.7 700.1 360.7 682.6C360.7 665.1 373.9 651.9 391.4 651.9H512V100Z"
    public static let markBlueCutArrow =
        "M512 487.5V228.5L394.8 345.7C383.8 356.7 366 356.7 355 345.7C344 334.7 344 316.9 355 305.9L512 148.9"
    public static let markCyanOuter =
        "M512 100H812.1C891.52 100 924 132.48 924 211.9V812.1C924 891.52 891.52 924 812.1 924H512V372.1H632.6C650.1 372.1 663.3 358.9 663.3 341.4C663.3 323.9 650.1 310.7 632.6 310.7H512V100Z"
    public static let markCyanCutArrow =
        "M512 536.5V795.5L629.2 678.3C640.2 667.3 658 667.3 669 678.3C680 689.3 680 707.1 669 718.1L512 875.1"

    public static let stageBlueTile =
        "M211.9 100C132.48 100 100 132.48 100 211.9V812.1C100 891.52 132.48 924 211.9 924H512V100Z"
    public static let stageBlueArrowHole =
        "M360.7 682.6C360.7 665.1 373.9 651.9 391.4 651.9H512V487.5V228.5L394.8 345.7C383.8 356.7 366 356.7 355 345.7C344 334.7 344 316.9 355 305.9L512 148.9V713.3H391.4C373.9 713.3 360.7 700.1 360.7 682.6Z"

    public static let stageCyanTile =
        "M512 100H812.1C891.52 100 924 132.48 924 211.9V812.1C924 891.52 891.52 924 812.1 924H512V100Z"
    public static let stageCyanArrowHole =
        "M512 310.7H632.6C650.1 310.7 663.3 323.9 663.3 341.4C663.3 358.9 650.1 372.1 632.6 372.1H512V536.5V795.5L629.2 678.3C640.2 667.3 658 667.3 669 678.3C680 689.3 680 707.1 669 718.1L512 875.1V310.7Z"

    public static func quintic(_ uIn: Double) -> Double {
        let u = min(1.0, max(0.0, uIn))
        return u * u * u * (u * (u * 6.0 - 15.0) + 10.0)
    }

    public struct MotionFrame {
        public let blueTx: CGFloat
        public let blueTy: CGFloat
        public let cyanTx: CGFloat
        public let cyanTy: CGFloat
        public let scale: CGFloat
        public let arrowReveal: CGFloat
        public let glintProgress: CGFloat
        public let glintOpacity: Double
    }

    public static func evaluateIntro(ms: Double) -> MotionFrame {
        let t = min(1600.0, max(0.0, ms))
        let dock = quintic((t - 60.0) / 680.0)
        let settle = sin(quintic((t - 660.0) / 360.0) * .pi)
        let tx = CGFloat((1.0 - dock) * 86.0 - settle * 3.5)
        let ty = CGFloat((1.0 - dock) * 24.0)
        let sc = CGFloat(0.94 + 0.06 * dock + 0.008 * settle)
        let arrow = CGFloat(quintic((t - 470.0) / 520.0))
        let glintU = min(1.0, max(0.0, (t - 860.0) / 620.0))
        let glintOp = sin(glintU * .pi) * 0.09
        return MotionFrame(
            blueTx: -tx,
            blueTy: ty,
            cyanTx: tx,
            cyanTy: -ty,
            scale: sc,
            arrowReveal: arrow,
            glintProgress: CGFloat(glintU),
            glintOpacity: glintOp
        )
    }

    public static func evaluateWait(ms: Double) -> MotionFrame {
        let cycle = ms.truncatingRemainder(dividingBy: 1650.0)
        let phase = (cycle / 1650.0) * 2.0 * .pi
        let wave = sin(phase)
        let tx = CGFloat(wave * 5.5)
        let ty = CGFloat(cos(phase) * 3.2)
        let glintU = cycle / 1650.0
        let glintOp = max(0.0, sin(glintU * .pi)) * 0.065
        return MotionFrame(
            blueTx: -tx,
            blueTy: ty,
            cyanTx: tx,
            cyanTy: -ty,
            scale: CGFloat(1.0 + 0.008 * wave),
            arrowReveal: 1.0,
            glintProgress: CGFloat(glintU),
            glintOpacity: glintOp
        )
    }
}

/// Top-bar 32pt MoveLook mark rendered from 1024x1024 geometry with negative-space center arrows.
public struct MoveLookMark: View {
    public var size: CGFloat = 32

    public init(size: CGFloat = 32) {
        self.size = size
    }

    public var body: some View {
        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 1024.0
            let tr = CGAffineTransform(scaleX: s, y: s)

            var blueCompound = SVGPathMiniParser.parse(MoveLookBrandGeometry.stageBlueTile)
            blueCompound.addPath(SVGPathMiniParser.parse(MoveLookBrandGeometry.stageBlueArrowHole))
            blueCompound = blueCompound.applying(tr)

            var cyanCompound = SVGPathMiniParser.parse(MoveLookBrandGeometry.stageCyanTile)
            cyanCompound.addPath(SVGPathMiniParser.parse(MoveLookBrandGeometry.stageCyanArrowHole))
            cyanCompound = cyanCompound.applying(tr)

            let blueGrad = Gradient(colors: [
                MoveLookColors.brandBlueStart,
                MoveLookColors.brandBlueMid,
                MoveLookColors.brandBlueEnd
            ])
            let cyanGrad = Gradient(colors: [
                MoveLookColors.brandCyanStart,
                MoveLookColors.brandCyanMid,
                MoveLookColors.brandCyanEnd
            ])

            context.fill(
                blueCompound,
                with: .linearGradient(
                    blueGrad,
                    startPoint: CGPoint(x: 100 * s, y: 100 * s),
                    endPoint: CGPoint(x: 512 * s, y: 924 * s)
                ),
                style: FillStyle(eoFill: true)
            )
            context.fill(
                cyanCompound,
                with: .linearGradient(
                    cyanGrad,
                    startPoint: CGPoint(x: 512 * s, y: 100 * s),
                    endPoint: CGPoint(x: 924 * s, y: 924 * s)
                ),
                style: FillStyle(eoFill: true)
            )
        }
        .frame(width: size, height: size)
    }
}

/// Interactive / animated two-half MoveLook stage used on Home ("Nhận" / "Gửi") and Wait states.
public struct MoveLookInteractiveStage: View {
    public let metrics: MoveLookMetrics
    public var isWaitingLoop: Bool = false
    public var showRoleActions: Bool = true
    public var onReceiveTap: (() -> Void)? = nil
    public var onSendTap: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startDate = Date()

    public init(
        metrics: MoveLookMetrics,
        isWaitingLoop: Bool = false,
        showRoleActions: Bool = true,
        onReceiveTap: (() -> Void)? = nil,
        onSendTap: (() -> Void)? = nil
    ) {
        self.metrics = metrics
        self.isWaitingLoop = isWaitingLoop
        self.showRoleActions = showRoleActions
        self.onReceiveTap = onReceiveTap
        self.onSendTap = onSendTap
    }

    public var body: some View {
        let stageSide = metrics.stageMaxSize
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let elapsedMs = timeline.date.timeIntervalSince(startDate) * 1000.0
            let frame: MoveLookBrandGeometry.MotionFrame = {
                if reduceMotion {
                    return .init(
                        blueTx: 0, blueTy: 0, cyanTx: 0, cyanTy: 0,
                        scale: 1, arrowReveal: 1, glintProgress: 0, glintOpacity: 0
                    )
                }
                if isWaitingLoop {
                    return MoveLookBrandGeometry.evaluateWait(ms: elapsedMs)
                }
                return MoveLookBrandGeometry.evaluateIntro(ms: elapsedMs)
            }()

            ZStack {
                Canvas { context, canvasSize in
                    let s = min(canvasSize.width, canvasSize.height) / 1024.0
                    let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)

                    var bluePath = SVGPathMiniParser.parse(MoveLookBrandGeometry.stageBlueTile)
                    if frame.arrowReveal > 0.01 {
                        bluePath.addPath(SVGPathMiniParser.parse(MoveLookBrandGeometry.stageBlueArrowHole))
                    }

                    var cyanPath = SVGPathMiniParser.parse(MoveLookBrandGeometry.stageCyanTile)
                    if frame.arrowReveal > 0.01 {
                        cyanPath.addPath(SVGPathMiniParser.parse(MoveLookBrandGeometry.stageCyanArrowHole))
                    }

                    let baseScale = CGAffineTransform(translationX: center.x, y: center.y)
                        .scaledBy(x: frame.scale, y: frame.scale)
                        .translatedBy(x: -center.x, y: -center.y)

                    let blueTr = CGAffineTransform(scaleX: s, y: s)
                        .concatenating(CGAffineTransform(translationX: frame.blueTx * s, y: frame.blueTy * s))
                        .concatenating(baseScale)

                    let cyanTr = CGAffineTransform(scaleX: s, y: s)
                        .concatenating(CGAffineTransform(translationX: frame.cyanTx * s, y: frame.cyanTy * s))
                        .concatenating(baseScale)

                    let blueFinal = bluePath.applying(blueTr)
                    let cyanFinal = cyanPath.applying(cyanTr)

                    context.fill(
                        blueFinal,
                        with: .linearGradient(
                            Gradient(colors: [
                                MoveLookColors.brandBlueStart,
                                MoveLookColors.brandBlueMid,
                                MoveLookColors.brandBlueEnd
                            ]),
                            startPoint: CGPoint(x: 100 * s, y: 100 * s),
                            endPoint: CGPoint(x: 512 * s, y: 924 * s)
                        ),
                        style: FillStyle(eoFill: true)
                    )
                    context.fill(
                        cyanFinal,
                        with: .linearGradient(
                            Gradient(colors: [
                                MoveLookColors.brandCyanStart,
                                MoveLookColors.brandCyanMid,
                                MoveLookColors.brandCyanEnd
                            ]),
                            startPoint: CGPoint(x: 512 * s, y: 100 * s),
                            endPoint: CGPoint(x: 924 * s, y: 924 * s)
                        ),
                        style: FillStyle(eoFill: true)
                    )

                    if frame.glintOpacity > 0.001 {
                        let gx = (-0.2 + 1.4 * frame.glintProgress) * canvasSize.width
                        var unionPath = blueFinal
                        unionPath.addPath(cyanFinal)
                        context.drawLayer { layer in
                            layer.clip(to: unionPath, style: FillStyle(eoFill: true))
                            let rect = CGRect(x: gx - 48, y: 0, width: 96, height: canvasSize.height)
                            layer.fill(
                                Path(rect),
                                with: .linearGradient(
                                    Gradient(colors: [
                                        .white.opacity(0),
                                        .white.opacity(frame.glintOpacity),
                                        .white.opacity(0)
                                    ]),
                                    startPoint: CGPoint(x: rect.minX, y: 0),
                                    endPoint: CGPoint(x: rect.maxX, y: canvasSize.height * 0.3)
                                )
                            )
                        }
                    }
                }

                if showRoleActions {
                    HStack(spacing: stageSide * 0.14) {
                        Button(action: { onReceiveTap?() }) {
                            VStack(spacing: 8) {
                                MoveLookIcon(name: "down", size: metrics.roleIconSize, tone: .monochromeWhite)
                                Text("Nhận")
                                    .font(MoveLookFont.bold(metrics.roleLabelFont))
                                    .tracking(-0.04 * metrics.roleLabelFont)
                                    .foregroundStyle(MoveLookColors.receiveText)
                            }
                            .frame(width: metrics.roleHitWidth, height: metrics.roleHitHeight)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Nhận dữ liệu")

                        Button(action: { onSendTap?() }) {
                            VStack(spacing: 8) {
                                MoveLookIcon(name: "up", size: metrics.roleIconSize, tone: .standard)
                                Text("Gửi")
                                    .font(MoveLookFont.bold(metrics.roleLabelFont))
                                    .tracking(-0.04 * metrics.roleLabelFont)
                                    .foregroundStyle(MoveLookColors.giveText)
                            }
                            .frame(width: metrics.roleHitWidth, height: metrics.roleHitHeight)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Gửi dữ liệu")
                    }
                }
            }
            .frame(width: stageSide, height: stageSide)
        }
        .onAppear { startDate = Date() }
    }
}
