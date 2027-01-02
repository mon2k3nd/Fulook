import SwiftUI

/// Exact MoveLook V31 stream illustration field (32 Bezier flow curves + 3 parcels: Contact, Photo, Document)
/// matching TransferField.kt and prototype/app.js (viewBox 0 0 390 250).
public struct TransferField: View {
    public var isHome: Bool = false
    public var isPaused: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startDate = Date()

    public init(isHome: Bool = false, isPaused: Bool = false) {
        self.isHome = isHome
        self.isPaused = isPaused
    }

    public var body: some View {
        TimelineView(.animation(paused: reduceMotion || isPaused)) { timeline in
            let timeMs = (reduceMotion || isPaused)
                ? 0.0
                : timeline.date.timeIntervalSince(startDate) * 1000.0

            Canvas { context, size in
                let sx = size.width / 390.0
                let sy = size.height / 250.0
                guard sx > 0, sy > 0 else { return }

                let streamGrad = Gradient(stops: [
                    .init(color: Color(hex: 0x56CAFF), location: 0.0),
                    .init(color: Color(hex: 0x428BFA), location: 0.45),
                    .init(color: Color(hex: 0x75D7FF), location: 1.0)
                ])

                context.drawLayer { layer in
                    layer.scaleBy(x: sx, y: sy)

                    for idx in 0..<32 {
                        let u = CGFloat(idx) / 31.0
                        var p = Path()
                        p.move(to: CGPoint(x: -20, y: 50 + 127 * u))
                        p.addCurve(
                            to: CGPoint(x: 410, y: 115 - 86 * u),
                            control1: CGPoint(x: 105, y: 20 + 170 * u),
                            control2: CGPoint(x: 206, y: 290 - 161 * u)
                        )
                        let alpha = 0.11 + 0.28 * pow(Double(u), 3.0)
                        let sw: CGFloat = (idx == 31) ? 1.8 : 0.9
                        var sub = layer
                        sub.opacity = alpha
                        sub.stroke(
                            p,
                            with: .linearGradient(
                                streamGrad,
                                startPoint: .zero,
                                endPoint: CGPoint(x: 390, y: 50)
                            ),
                            lineWidth: sw
                        )
                    }

                    let homeScales: [Double] = [0.72, 1.11, 0.79]
                    let contactShoulders = SVGPathMiniParser.parse("M-13 14Q-13 -5 0 2Q13 -5 13 14")
                    let photoHillLeft = SVGPathMiniParser.parse("M-25 6L-13 -6Q-10 -9 -7 -6L22 21Q20 25 13 25H-14Q-25 25 -25 14")
                    let photoHillRight = SVGPathMiniParser.parse("M-16 25L9 2Q12 -1 15 2L25 11V14Q25 25 14 25")
                    let docBody = SVGPathMiniParser.parse("M-17 -16Q-17 -22 -11 -22H6L18 -10V16Q18 22 12 22H-11Q-17 22 -17 16")
                    let docFold = SVGPathMiniParser.parse("M6 -22V-10H18")

                    for k in 0..<3 {
                        let phase = isHome
                            ? MoveLookLogoMath.clamp01(((timeMs + 500.0).truncatingRemainder(dividingBy: 6800.0) - 3900.0) / 2500.0)
                            : 0.0
                        let u: Double = {
                            if reduceMotion { return Double(k) / 3.0 + 0.155 }
                            if isHome { return (Double(k) / 3.0 + 0.16 + MoveLookLogoMath.quinticEase(phase)).truncatingRemainder(dividingBy: 1.0) }
                            return (Double(k) / 3.0 + 0.16 + timeMs / 5100.0).truncatingRemainder(dividingBy: 1.0)
                        }()
                        let x = isHome ? (u * 319.0 + 37.0) : (u * 510.0 - 60.0)
                        let y = 127.0
                            - 43.0 * sin((u - 0.45) * 3.7)
                            + 10.0 * sin(u * 7.0)
                            + 5.0 * sin(timeMs / 780.0 + 2.0 * Double(k))
                        let baseScale = isHome ? homeScales[k] : (0.7 + 0.21 * sin(u * .pi))
                        let edgeFade = MoveLookLogoMath.clamp01(min(u, 1.0 - u) * 8.0)
                        let s = CGFloat(baseScale * edgeFade)
                        let rot = (u - 0.5) * 36.0

                        if s > 0.01 {
                            layer.drawLayer { pLayer in
                                pLayer.translateBy(x: CGFloat(x), y: CGFloat(y))
                                pLayer.rotate(by: .degrees(rot))
                                let aspectComp = sy > 0 ? (sx / sy) : 1.0
                                pLayer.scaleBy(x: s, y: s * aspectComp)

                                let shadowRect = CGRect(x: -32, y: -25, width: 64, height: 64)
                                let cardRect = CGRect(x: -32, y: -32, width: 64, height: 64)
                                pLayer.fill(Path(roundedRect: shadowRect, cornerRadius: 18), with: .color(Color(hex: 0x236CDC, alpha: 0.09)))
                                pLayer.fill(Path(roundedRect: cardRect, cornerRadius: 18), with: .color(.white))
                                pLayer.stroke(Path(roundedRect: cardRect, cornerRadius: 18), with: .color(Color(hex: 0xDCEAFA)), lineWidth: 1)

                                switch k {
                                case 0:
                                    pLayer.fill(Path(roundedRect: CGRect(x: -20, y: -20, width: 40, height: 40), cornerRadius: 10), with: .color(Color(hex: 0xDEEDFF)))
                                    pLayer.fill(Path(ellipseIn: CGRect(x: -7, y: -13, width: 14, height: 14)), with: .color(Color(hex: 0x569BFA)))
                                    pLayer.fill(contactShoulders, with: .color(Color(hex: 0x3176EF)))
                                case 1:
                                    pLayer.fill(Path(roundedRect: CGRect(x: -25, y: -25, width: 50, height: 50), cornerRadius: 11), with: .color(Color(hex: 0xCCEFFF)))
                                    pLayer.fill(Path(ellipseIn: CGRect(x: 4.4, y: -17.6, width: 11.2, height: 11.2)), with: .color(Color(hex: 0xFFB960)))
                                    pLayer.fill(photoHillLeft, with: .color(Color(hex: 0x4FAEFF)))
                                    pLayer.fill(photoHillRight, with: .color(Color(hex: 0x235EDA)))
                                default:
                                    pLayer.fill(docBody, with: .color(Color(hex: 0x458CFF)))
                                    pLayer.fill(docFold, with: .color(Color(hex: 0xA9DAFF)))
                                    var lines = Path()
                                    lines.move(to: CGPoint(x: -8, y: 0))
                                    lines.addLine(to: CGPoint(x: 9, y: 0))
                                    lines.move(to: CGPoint(x: -8, y: 8))
                                    lines.addLine(to: CGPoint(x: 4, y: 8))
                                    pLayer.stroke(lines, with: .color(.white), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                }
                            }
                        }
                    }
                }
            }
        }
        .onAppear { startDate = Date() }
    }
}
