import SwiftUI

/// V31 32-stream-line Bezier field + 3 light parcels rendered natively via SwiftUI Canvas.
public struct TransferField: View {
    public var isReverse: Bool = false
    public var isPaused: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startDate = Date()

    public init(isReverse: Bool = false, isPaused: Bool = false) {
        self.isReverse = isReverse
        self.isPaused = isPaused
    }

    public var body: some View {
        TimelineView(.animation(paused: reduceMotion || isPaused)) { timeline in
            let t = (reduceMotion || isPaused) ? 0.35 : timeline.date.timeIntervalSince(startDate)
            Canvas { context, size in
                let w = size.width
                let h = size.height
                let lineCount = 32

                for i in 0..<lineCount {
                    let frac = CGFloat(i) / CGFloat(lineCount - 1)
                    let yStart = h * (0.12 + 0.76 * frac)
                    let spread = (frac - 0.5) * h * 0.44
                    let yMid = h * 0.5 + spread * 0.38
                    let yEnd = h * (0.18 + 0.64 * frac)

                    var p = Path()
                    p.move(to: CGPoint(x: 0, y: yStart))
                    p.addCurve(
                        to: CGPoint(x: w, y: yEnd),
                        control1: CGPoint(x: w * 0.34, y: yMid - 10),
                        control2: CGPoint(x: w * 0.66, y: yMid + 10)
                    )

                    let alpha = 0.08 + 0.14 * (1.0 - abs(Double(frac) - 0.5) * 1.6)
                    let strokeColor = (i % 2 == 0)
                        ? MoveLookColors.progressMid.opacity(max(0.05, alpha))
                        : MoveLookColors.progressEnd.opacity(max(0.05, alpha))
                    context.stroke(p, with: .color(strokeColor), lineWidth: 1.15)
                }

                // 3 gentle moving parcels
                for pIdx in 0..<3 {
                    let speed = 0.38 + Double(pIdx) * 0.09
                    let rawU = (t * speed + Double(pIdx) * 0.33).truncatingRemainder(dividingBy: 1.0)
                    let u = CGFloat(isReverse ? (1.0 - rawU) : rawU)
                    let lane = CGFloat(pIdx - 1) * (h * 0.18)
                    let x = u * w
                    let arch = sin(u * .pi) * 6.0
                    let y = h * 0.5 + lane * (0.65 + 0.35 * cos(u * .pi)) - arch
                    let fade = Double(sin(u * .pi))

                    let pill = CGRect(x: x - 11, y: y - 3, width: 22, height: 6)
                    context.fill(
                        Path(roundedRect: pill, cornerRadius: 3),
                        with: .linearGradient(
                            Gradient(colors: [
                                MoveLookColors.progressStart.opacity(0.25 * fade),
                                MoveLookColors.progressEnd.opacity(0.85 * fade)
                            ]),
                            startPoint: CGPoint(x: pill.minX, y: pill.midY),
                            endPoint: CGPoint(x: pill.maxX, y: pill.midY)
                        )
                    )
                }
            }
        }
        .frame(height: 92)
        .onAppear { startDate = Date() }
    }
}
