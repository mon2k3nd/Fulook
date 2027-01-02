import SwiftUI

public enum IconTone {
    case standard
    case monochromeWhite
    case disabled
}

/// Native SwiftUI CoreGraphics renderer for all 31 transparent two-stroke V31 glyphs (assets/icons/).
public struct MoveLookIcon: View {
    public let name: String
    public var size: CGFloat = 22
    public var tone: IconTone = .standard

    public init(name: String, size: CGFloat = 22, tone: IconTone = .standard) {
        self.name = name
        self.size = size
        self.tone = tone
    }

    public var body: some View {
        Canvas { context, canvasSize in
            guard let spec = MoveLookGlyphCatalog.all[name] else { return }
            let sx = canvasSize.width / 24.0
            let sy = canvasSize.height / 24.0
            let scale = min(sx, sy)

            var p1 = SVGPathMiniParser.parse(spec.firstPath)
            var p2 = SVGPathMiniParser.parse(spec.secondPath)
            let transform = CGAffineTransform(scaleX: sx, y: sy)
            p1 = p1.applying(transform)
            p2 = p2.applying(transform)

            let c1: Color
            let c2: Color
            switch tone {
            case .monochromeWhite:
                c1 = .white
                c2 = .white.opacity(0.84)
            case .disabled:
                c1 = Color(hex: 0x6E849C)
                c2 = Color(hex: 0x9CB5CC)
            case .standard:
                if spec.isAlert {
                    c1 = MoveLookColors.alertNavy
                    c2 = MoveLookColors.alertCyan
                } else if spec.isChevron {
                    c1 = MoveLookColors.iconNavy
                    c2 = MoveLookColors.iconCyan
                } else {
                    c1 = MoveLookColors.iconBlue
                    c2 = MoveLookColors.iconCyan
                }
            }

            let style = StrokeStyle(lineWidth: spec.strokeWidth * scale, lineCap: .round, lineJoin: .round)
            context.stroke(p1, with: .color(c1), style: style)
            context.stroke(p2, with: .color(c2), style: style)
        }
        .frame(width: size, height: size)
    }
}

/// 500ms sequential two-stroke V31 check animation (175ms short stroke + 305ms long stroke starting at 195ms).
public struct AnimatedCheckGlyph: View {
    public var size: CGFloat = 28
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var p1Progress: CGFloat = 0
    @State private var p2Progress: CGFloat = 0

    public init(size: CGFloat = 28) {
        self.size = size
    }

    public var body: some View {
        Canvas { context, canvasSize in
            let sx = canvasSize.width / 24.0
            let sy = canvasSize.height / 24.0
            let scale = min(sx, sy)
            let transform = CGAffineTransform(scaleX: sx, y: sy)
            let first = SVGPathMiniParser.parse("M3.4 12.2 8.65 17.45")
                .trimmedPath(from: 0, to: reduceMotion ? 1 : p1Progress)
                .applying(transform)
            let second = SVGPathMiniParser.parse("M10.75 17.05 20.6 6.35")
                .trimmedPath(from: 0, to: reduceMotion ? 1 : p2Progress)
                .applying(transform)

            let style = StrokeStyle(lineWidth: 3.5 * scale, lineCap: .round, lineJoin: .round)
            if reduceMotion || p1Progress > 0.001 {
                context.stroke(first, with: .color(MoveLookColors.iconBlue), style: style)
            }
            if reduceMotion || p2Progress > 0.001 {
                context.stroke(second, with: .color(MoveLookColors.iconCyan), style: style)
            }
        }
        .frame(width: size, height: size)
        .onAppear {
            guard !reduceMotion else {
                p1Progress = 1
                p2Progress = 1
                return
            }
            withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.175)) {
                p1Progress = 1
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.195) {
                withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.305)) {
                    p2Progress = 1
                }
            }
        }
    }
}

public struct DualStrokeGlyphSpec {
    public let firstPath: String
    public let secondPath: String
    public var strokeWidth: CGFloat = 1.9
    public var isAlert: Bool = false
    public var isChevron: Bool = false
}

public enum MoveLookGlyphCatalog {
    public static let all: [String: DualStrokeGlyphSpec] = [
        "check": .init(firstPath: "M3.4 12.2 8.65 17.45", secondPath: "M10.75 17.05 20.6 6.35", strokeWidth: 3.5),
        "up": .init(firstPath: "M3.5 14.5v3A3 3 0 0 0 6.5 20.5h11a3 3 0 0 0 3-3v-3", secondPath: "M12 15V3.5m-5 5 5-5 5 5"),
        "down": .init(firstPath: "M3.5 14.5v3A3 3 0 0 0 6.5 20.5h11a3 3 0 0 0 3-3v-3", secondPath: "M12 3.5V15m-5-5 5 5 5-5"),
        "back": .init(firstPath: "M14.7 4.8 8 12", secondPath: "M8 12l6.7 7.2", isChevron: true),
        "next": .init(firstPath: "M9.3 19.2 16 12", secondPath: "M16 12 9.3 4.8", isChevron: true),
        "close": .init(firstPath: "M6.5 6.5 17.5 17.5", secondPath: "M17.5 6.5 6.5 17.5"),
        "help": .init(firstPath: "M9.4 9a2.8 2.8 0 1 1 4.2 2.4c-.9.55-1.6 1.15-1.6 2.35v.45", secondPath: "M12 18.1h.01"),
        "qr": .init(firstPath: "M4 4h6v6H4zm10 0h6v6h-6zM4 14h6v6H4z", secondPath: "M14 14h3v3h-3zm3 3h3v3h-3zm0-3h3m-6 6h3"),
        "scan": .init(firstPath: "M4 8.5V6a2 2 0 0 1 2-2h2.5M15.5 4H18a2 2 0 0 1 2 2v2.5M20 15.5V18a2 2 0 0 1-2 2h-2.5M8.5 20H6a2 2 0 0 1-2-2v-2.5", secondPath: "M5 12h14"),
        "usb": .init(firstPath: "M6 9h12v3a6 6 0 0 1-12 0zM12 18v3.5", secondPath: "M8.5 8.5V3m7 5.5V3"),
        "cable": .init(firstPath: "M6 9h12v3a6 6 0 0 1-12 0zM12 18v3.5", secondPath: "M8.5 8.5V3m7 5.5V3"),
        "play": .init(firstPath: "M6.5 5v14", secondPath: "M9 4.2 19.2 11Q20.5 12 19.2 13L9 19.8"),
        "pause": .init(firstPath: "M8 4.5v15", secondPath: "M16 4.5v15"),
        "phone": .init(firstPath: "M8 21.3h-.5A3 3 0 0 1 4.5 18V6A3.3 3.3 0 0 1 8 2.7h8A3.3 3.3 0 0 1 19.5 6v12a3.3 3.3 0 0 1-3.5 3.3h-4", secondPath: "M10 17.8h4"),
        "folder": .init(firstPath: "M8 20H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h5l3 3h6Q21 7 21 9v9Q21 20 19 20h-7", secondPath: "M3 11h18"),
        "bell": .init(firstPath: "M4 17l1.5-3V10a6.5 6.5 0 0 1 13 0v4l1.5 3H4Z", secondPath: "M10 20a2.5 2.5 0 0 0 4 0M12 2v1.5"),
        "minus": .init(firstPath: "M5 12h6", secondPath: "M11 12h8"),
        "menu": .init(firstPath: "M3.5 5h.8m-.8 7h.8m-.8 7h.8", secondPath: "M9 5h11M9 12h11M9 19h11"),
        "redo": .init(firstPath: "M4 9a8.4 8.4 0 1 1 .6 7.4", secondPath: "M3.5 3.7V10h6.2"),
        "swap": .init(firstPath: "M3.5 8h16l-4-4", secondPath: "M20.5 16h-16l4 4"),
        "x": .init(firstPath: "M5 5l14 14", secondPath: "M19 5 5 19"),
        "wifi": .init(firstPath: "M3.5 9.2a12.5 12.5 0 0 1 17 0M6.8 12.7a7.8 7.8 0 0 1 10.4 0", secondPath: "M10.2 16.1a2.7 2.7 0 0 1 3.6 0M12 19.2h.01"),
        "alert": .init(firstPath: "M12 4.2 20.4 19a1.2 1.2 0 0 1-1.05 1.8H4.65A1.2 1.2 0 0 1 3.6 19z", secondPath: "M12 10v4.3m0 3.1h.01", isAlert: true),
        "photo": .init(firstPath: "M3.5 6.5A2.5 2.5 0 0 1 6 4h12a2.5 2.5 0 0 1 2.5 2.5v11A2.5 2.5 0 0 1 18 20H6a2.5 2.5 0 0 1-2.5-2.5z", secondPath: "M8.3 9.2a1.4 1.4 0 1 0 .01 0M4.5 17l4.6-4.4 3.4 3.2 2.7-2.5 4.3 3.7"),
        "video": .init(firstPath: "M3.5 7A2.5 2.5 0 0 1 6 4.5h8A2.5 2.5 0 0 1 16.5 7v10A2.5 2.5 0 0 1 14 19.5H6A2.5 2.5 0 0 1 3.5 17z", secondPath: "M16.5 10.2 20.5 7.8v8.4l-4-2.4M9.2 9.8l3.8 2.2-3.8 2.2z"),
        "user": .init(firstPath: "M12 12a3.8 3.8 0 1 0 0-7.6 3.8 3.8 0 0 0 0 7.6z", secondPath: "M4.8 19.5a7.3 7.3 0 0 1 14.4 0"),
        "file": .init(firstPath: "M6.5 3.5h7.3L18.5 8.2v11.3a1.8 1.8 0 0 1-1.8 1.8H6.5a1.8 1.8 0 0 1-1.8-1.8V5.3a1.8 1.8 0 0 1 1.8-1.8z", secondPath: "M13.6 3.7v4.7h4.7M8.3 13h7.4M8.3 16.5h5.2"),
        "apps": .init(firstPath: "M4.5 4.5h6v6h-6zm9 9h6v6h-6zM4.5 13.5h6v6h-6z", secondPath: "M16.5 4.2 19.8 7.5 16.5 10.8 13.2 7.5z"),
        "music": .init(firstPath: "M9 17.5V6.2l9.5-2V15.5", secondPath: "M6.8 19.7a2.2 2.2 0 1 0 0-4.4 2.2 2.2 0 0 0 0 4.4zm9.5-2a2.2 2.2 0 1 0 0-4.4 2.2 2.2 0 0 0 0 4.4z"),
        "record": .init(firstPath: "M12 3.8a3 3 0 0 1 3 3v4.7a3 3 0 0 1-6 0V6.8a3 3 0 0 1 3-3z", secondPath: "M6.2 11.3a5.8 5.8 0 0 0 11.6 0M12 17.2v3.1m-3.2 0h6.4"),
        "notes": .init(firstPath: "M5 4.5h14A1.5 1.5 0 0 1 20.5 6v12A1.5 1.5 0 0 1 19 19.5H5A1.5 1.5 0 0 1 3.5 18V6A1.5 1.5 0 0 1 5 4.5z", secondPath: "M7.5 9h9M7.5 12.5h9M7.5 16h5.5"),
        "wallpaper": .init(firstPath: "M6 3.5h12A2.2 2.2 0 0 1 20.2 5.7v12.6A2.2 2.2 0 0 1 18 20.5H6a2.2 2.2 0 0 1-2.2-2.2V5.7A2.2 2.2 0 0 1 6 3.5z", secondPath: "M7.5 15.8c2-2.8 3.6-2.8 5.2-.5 1.2-1.4 2.4-1.3 3.8.5M15.2 8.4a1.3 1.3 0 1 0 .01 0"),
        "calendar": .init(firstPath: "M4.5 6.2h15A1.5 1.5 0 0 1 21 7.7v11A1.8 1.8 0 0 1 19.2 20.5H4.8A1.8 1.8 0 0 1 3 18.7v-11a1.5 1.5 0 0 1 1.5-1.5z", secondPath: "M8 3.6v4.1m8-4.1v4.1M3.4 10.2h17.2M8.4 14.5h2.2m2.8 0h2.2"),
        "chat": .init(firstPath: "M4.5 6.5A2.5 2.5 0 0 1 7 4h10a2.5 2.5 0 0 1 2.5 2.5v7A2.5 2.5 0 0 1 17 16H9.6l-4.3 3.4V16A2.5 2.5 0 0 1 4.5 13.5z", secondPath: "M8.5 10h.01M12 10h.01M15.5 10h.01"),
        "key": .init(firstPath: "M8.5 14.8a4.3 4.3 0 1 1 3.7-6.5", secondPath: "M12.2 10.5h8.3v2.7m-2.8-2.7v2.3"),
        "sms": .init(firstPath: "M4.2 5.5h15.6A1.4 1.4 0 0 1 21.2 6.9v9.2a1.4 1.4 0 0 1-1.4 1.4H8.6L4.2 20.4z", secondPath: "M8 10.2h8M8 13.3h4.8"),
        "call": .init(firstPath: "M6.5 4.2h2.7l1.3 3.6-1.9 1.6a12.8 12.8 0 0 0 6 6l1.6-1.9 3.6 1.3v2.7a2 2 0 0 1-2.2 2A15.8 15.8 0 0 1 4.5 6.4a2 2 0 0 1 2-2.2z", secondPath: "M14.5 5.2a4.3 4.3 0 0 1 4.3 4.3m-4.3-1.5a1.5 1.5 0 0 1 1.5 1.5"),
        "sim": .init(firstPath: "M7 3.5h6.8L18.5 8.2v10.5a1.8 1.8 0 0 1-1.8 1.8H7a1.8 1.8 0 0 1-1.8-1.8V5.3A1.8 1.8 0 0 1 7 3.5z", secondPath: "M9 11.2h6v6H9zm3 0v6m-3-3h6"),
        "bank": .init(firstPath: "M3.8 9.2 12 4.2l8.2 5M5 19.5h14", secondPath: "M6.8 10.8v6.2m3.5-6.2v6.2m3.4-6.2v6.2m3.5-6.2v6.2"),
        "cloud": .init(firstPath: "M7.2 18.5h10.1a3.7 3.7 0 0 0 .5-7.4A5.3 5.3 0 0 0 7.6 9.5a3.9 3.9 0 0 0-.4 7.8z", secondPath: "M12 11.2v5m-2.2-2.2L12 11.8l2.2 2.2"),
        "lock": .init(firstPath: "M6 10.5h12a1.8 1.8 0 0 1 1.8 1.8v6.4a1.8 1.8 0 0 1-1.8 1.8H6a1.8 1.8 0 0 1-1.8-1.8v-6.4A1.8 1.8 0 0 1 6 10.5z", secondPath: "M8.3 10.5V7.7a3.7 3.7 0 0 1 7.4 0v2.8M12 14.5v2.2"),
        "tune": .init(firstPath: "M4 7h9m4 0h3M4 17h3m4 0h9", secondPath: "M15 7a2 2 0 1 0 0 .01M9 17a2 2 0 1 0 0 .01")
    ]
}

/// Compact SVG Path `d` parser supporting M/m, L/l, H/h, V/v, C/c, A/a, Z/z for V31 brand & icon vectors.
public enum SVGPathMiniParser {
    public static func parse(_ d: String) -> Path {
        var path = Path()
        let tokens = tokenize(d)
        var idx = 0
        var cmd: Character = "M"
        var cur = CGPoint.zero
        var start = CGPoint.zero

        func nextNum() -> CGFloat {
            guard idx < tokens.count else { return 0 }
            let val = Double(tokens[idx]) ?? 0
            idx += 1
            return CGFloat(val)
        }

        func hasNum() -> Bool {
            guard idx < tokens.count, let first = tokens[idx].first else { return false }
            return first.isNumber || first == "-" || first == "+" || first == "."
        }

        while idx < tokens.count {
            let tok = tokens[idx]
            if tok.count == 1, let ch = tok.first, ch.isLetter {
                cmd = ch
                idx += 1
            }

            switch cmd {
            case "M":
                let p = CGPoint(x: nextNum(), y: nextNum())
                path.move(to: p)
                cur = p; start = p
                cmd = "L"
            case "m":
                let p = CGPoint(x: cur.x + nextNum(), y: cur.y + nextNum())
                path.move(to: p)
                cur = p; start = p
                cmd = "l"
            case "L":
                let p = CGPoint(x: nextNum(), y: nextNum())
                path.addLine(to: p)
                cur = p
            case "l":
                let p = CGPoint(x: cur.x + nextNum(), y: cur.y + nextNum())
                path.addLine(to: p)
                cur = p
            case "H":
                let p = CGPoint(x: nextNum(), y: cur.y)
                path.addLine(to: p)
                cur = p
            case "h":
                let p = CGPoint(x: cur.x + nextNum(), y: cur.y)
                path.addLine(to: p)
                cur = p
            case "V":
                let p = CGPoint(x: cur.x, y: nextNum())
                path.addLine(to: p)
                cur = p
            case "v":
                let p = CGPoint(x: cur.x, y: cur.y + nextNum())
                path.addLine(to: p)
                cur = p
            case "Q":
                let ctrl = CGPoint(x: nextNum(), y: nextNum())
                let p = CGPoint(x: nextNum(), y: nextNum())
                path.addQuadCurve(to: p, control: ctrl)
                cur = p
            case "q":
                let ctrl = CGPoint(x: cur.x + nextNum(), y: cur.y + nextNum())
                let p = CGPoint(x: cur.x + nextNum(), y: cur.y + nextNum())
                path.addQuadCurve(to: p, control: ctrl)
                cur = p
            case "C":
                let c1 = CGPoint(x: nextNum(), y: nextNum())
                let c2 = CGPoint(x: nextNum(), y: nextNum())
                let p = CGPoint(x: nextNum(), y: nextNum())
                path.addCurve(to: p, control1: c1, control2: c2)
                cur = p
            case "c":
                let c1 = CGPoint(x: cur.x + nextNum(), y: cur.y + nextNum())
                let c2 = CGPoint(x: cur.x + nextNum(), y: cur.y + nextNum())
                let p = CGPoint(x: cur.x + nextNum(), y: cur.y + nextNum())
                path.addCurve(to: p, control1: c1, control2: c2)
                cur = p
            case "A", "a":
                let isRel = (cmd == "a")
                let rx = abs(nextNum())
                let ry = abs(nextNum())
                let xRot = nextNum() * .pi / 180.0
                let largeArc = nextNum() != 0
                let sweep = nextNum() != 0
                let endPt = isRel
                    ? CGPoint(x: cur.x + nextNum(), y: cur.y + nextNum())
                    : CGPoint(x: nextNum(), y: nextNum())
                addSVGArc(to: &path, from: cur, end: endPt, rx: rx, ry: ry, phi: xRot, largeArc: largeArc, sweep: sweep)
                cur = endPt
            case "Z", "z":
                path.closeSubpath()
                cur = start
            default:
                if hasNum() { _ = nextNum() } else { idx += 1 }
            }
        }
        return path
    }

    private static func tokenize(_ s: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var hasDot = false
        var prevExp = false
        for ch in s {
            if ch.isLetter && ch != "e" && ch != "E" {
                if !cur.isEmpty { out.append(cur); cur = ""; hasDot = false }
                out.append(String(ch))
                prevExp = false
            } else if ch == "," || ch.isWhitespace {
                if !cur.isEmpty { out.append(cur); cur = ""; hasDot = false }
                prevExp = false
            } else if (ch == "-" || ch == "+") && !cur.isEmpty && !prevExp {
                out.append(cur); cur = String(ch); hasDot = false
                prevExp = false
            } else if ch == "." && hasDot {
                out.append(cur); cur = "."; hasDot = true
                prevExp = false
            } else {
                if ch == "." { hasDot = true }
                prevExp = (ch == "e" || ch == "E")
                cur.append(ch)
            }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    private static func addSVGArc(
        to path: inout Path,
        from p1: CGPoint,
        end p2: CGPoint,
        rx rxIn: CGFloat,
        ry ryIn: CGFloat,
        phi: CGFloat,
        largeArc: Bool,
        sweep: Bool
    ) {
        if p1 == p2 { return }
        if rxIn == 0 || ryIn == 0 {
            path.addLine(to: p2)
            return
        }
        var rx = rxIn
        var ry = ryIn
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)
        let dx2 = (p1.x - p2.x) / 2.0
        let dy2 = (p1.y - p2.y) / 2.0
        let x1p = cosPhi * dx2 + sinPhi * dy2
        let y1p = -sinPhi * dx2 + cosPhi * dy2

        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1 {
            let s = sqrt(lambda)
            rx *= s; ry *= s
        }

        let rxSq = rx * rx
        let rySq = ry * ry
        let x1pSq = x1p * x1p
        let y1pSq = y1p * y1p
        let num = max(0, rxSq * rySq - rxSq * y1pSq - rySq * x1pSq)
        let den = rxSq * y1pSq + rySq * x1pSq
        let sign: CGFloat = (largeArc == sweep) ? -1 : 1
        let coef = sign * sqrt(den > 0 ? num / den : 0)
        let cxp = coef * (rx * y1p / ry)
        let cyp = coef * (-ry * x1p / rx)

        let cx = cosPhi * cxp - sinPhi * cyp + (p1.x + p2.x) / 2.0
        let cy = sinPhi * cxp + cosPhi * cyp + (p1.y + p2.y) / 2.0

        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let dot = ux * vx + uy * vy
            let len = sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy))
            let a = acos(min(1, max(-1, dot / max(len, 1e-9))))
            return (ux * vy - uy * vx < 0) ? -a : a
        }

        let theta1 = angle(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
        var dTheta = angle((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
        if !sweep && dTheta > 0 { dTheta -= 2 * .pi }
        if sweep && dTheta < 0 { dTheta += 2 * .pi }

        let steps = max(8, Int(ceil(abs(dTheta) / (.pi / 12))))
        for i in 1...steps {
            let t = theta1 + dTheta * CGFloat(i) / CGFloat(steps)
            let ct = cos(t)
            let st = sin(t)
            let x = cosPhi * rx * ct - sinPhi * ry * st + cx
            let y = sinPhi * rx * ct + cosPhi * ry * st + cy
            path.addLine(to: CGPoint(x: x, y: y))
        }
    }
}
