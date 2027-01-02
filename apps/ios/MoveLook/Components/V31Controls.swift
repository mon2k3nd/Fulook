import SwiftUI
import SessionCore

/// Press-scale (.965 in 160ms) V31 button style without system tint or background flash.
public struct V31ScaleButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.965 : 1.0)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

public struct TransparentCircleIconButton: View {
    public let iconName: String
    public let accessibilityText: String
    public let action: () -> Void

    public init(iconName: String, accessibilityText: String, action: @escaping () -> Void) {
        self.iconName = iconName
        self.accessibilityText = accessibilityText
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            MoveLookIcon(name: iconName, size: 22)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(V31ScaleButtonStyle())
        .accessibilityLabel(accessibilityText)
    }
}

public struct HomeTopBar: View {
    public let metrics: MoveLookMetrics
    public let onHelp: () -> Void

    public init(metrics: MoveLookMetrics, onHelp: @escaping () -> Void) {
        self.metrics = metrics
        self.onHelp = onHelp
    }

    public var body: some View {
        let brandFont = metrics.baseFont * 1.35
        HStack {
            HStack(spacing: 9) {
                MoveLookMark(size: 32)
                Text("MoveLook")
                    .font(MoveLookFont.bold(brandFont))
                    .tracking(-0.055 * brandFont)
                    .foregroundStyle(MoveLookColors.textPrimary)
            }
            Spacer()
            TransparentCircleIconButton(iconName: "help", accessibilityText: "Trợ giúp", action: onHelp)
        }
        .frame(height: metrics.topBarHeight)
    }
}

public struct NavTopBar: View {
    public let title: String
    public let metrics: MoveLookMetrics
    public let onBack: () -> Void
    public let onHelp: () -> Void

    public init(title: String, metrics: MoveLookMetrics, onBack: @escaping () -> Void, onHelp: @escaping () -> Void) {
        self.title = title
        self.metrics = metrics
        self.onBack = onBack
        self.onHelp = onHelp
    }

    public var body: some View {
        HStack {
            TransparentCircleIconButton(iconName: "back", accessibilityText: "Quay lại", action: onBack)
            Spacer()
            Text(title)
                .font(MoveLookFont.bold(metrics.baseFont * 0.94))
                .foregroundStyle(MoveLookColors.textSecondary)
            Spacer()
            TransparentCircleIconButton(iconName: "help", accessibilityText: "Trợ giúp", action: onHelp)
        }
        .frame(height: metrics.topBarHeight)
    }
}

public struct DeviceLabelTopBar: View {
    public let peerName: String
    public let metrics: MoveLookMetrics
    public var trailingBlueLabel: String? = nil
    public var onTrailingBlue: (() -> Void)? = nil
    public var onHelp: (() -> Void)? = nil

    public var body: some View {
        HStack {
            HStack(spacing: 7) {
                Circle()
                    .fill(MoveLookColors.pillDot)
                    .frame(width: 7, height: 7)
                Text(peerName)
                    .font(MoveLookFont.bold(metrics.baseFont * 0.93))
                    .foregroundStyle(MoveLookColors.pillText)
            }
            Spacer()
            if let label = trailingBlueLabel, let action = onTrailingBlue {
                Button(action: action) {
                    Text(label)
                        .font(MoveLookFont.bold(metrics.baseFont))
                        .foregroundStyle(MoveLookColors.blueLink)
                        .frame(height: 44)
                }
                .buttonStyle(V31ScaleButtonStyle())
            } else if let help = onHelp {
                TransparentCircleIconButton(iconName: "help", accessibilityText: "Trợ giúp", action: help)
            }
        }
        .frame(height: metrics.topBarHeight)
    }
}

public struct ReportTopBar: View {
    public let metrics: MoveLookMetrics
    public let onDetails: () -> Void

    public var body: some View {
        HStack {
            Text("Báo cáo")
                .font(MoveLookFont.bold(16))
                .tracking(-0.56)
                .foregroundStyle(MoveLookColors.reportTopText)
            Spacer()
            Button(action: onDetails) {
                Text("Chi tiết")
                    .font(MoveLookFont.bold(14))
                    .foregroundStyle(MoveLookColors.reportBlue)
                    .frame(minWidth: 58, minHeight: 44, alignment: .trailing)
            }
            .buttonStyle(V31ScaleButtonStyle())
        }
        .frame(height: metrics.reportTopBarHeight)
    }
}

public struct PrimaryActionButton: View {
    public let label: String
    public let metrics: MoveLookMetrics
    public var iconName: String? = nil
    public var enabled: Bool = true
    public let action: () -> Void

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let icon = iconName {
                    MoveLookIcon(name: icon, size: 22, tone: .monochromeWhite)
                }
                Text(label)
                    .font(MoveLookFont.bold(metrics.ctaFont))
                    .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity)
            .frame(height: metrics.ctaHeight)
            .background(
                RoundedRectangle(cornerRadius: metrics.ctaRadius, style: .continuous)
                    .fill(MoveLookColors.actionPrimary.opacity(enabled ? 1.0 : 0.42))
                    .shadow(color: Color(hex: 0x1853DF, alpha: 0.22), radius: 4, x: 0, y: 2)
            )
        }
        .buttonStyle(V31ScaleButtonStyle())
        .disabled(!enabled)
    }
}

public struct SecondaryActionButton: View {
    public let label: String
    public let metrics: MoveLookMetrics
    public var iconName: String? = nil
    public let action: () -> Void

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let icon = iconName {
                    MoveLookIcon(name: icon, size: 22)
                }
                Text(label)
                    .font(MoveLookFont.bold(metrics.ctaFont))
                    .foregroundStyle(MoveLookColors.actionSoftText)
            }
            .frame(maxWidth: .infinity)
            .frame(height: metrics.ctaHeight)
            .background(
                RoundedRectangle(cornerRadius: metrics.ctaRadius, style: .continuous)
                    .fill(MoveLookColors.actionSoftBg)
            )
        }
        .buttonStyle(V31ScaleButtonStyle())
    }
}

public struct PlainActionButton: View {
    public let label: String
    public let metrics: MoveLookMetrics
    public var isDanger: Bool = false
    public let action: () -> Void

    public var body: some View {
        Button(action: action) {
            Text(label)
                .font(MoveLookFont.bold(metrics.ctaFont))
                .foregroundStyle(isDanger ? MoveLookColors.dangerText : MoveLookColors.plainText)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
        }
        .buttonStyle(V31ScaleButtonStyle())
    }
}

public struct TriStateTickView: View {
    public enum State {
        case unchecked, partial, checked
    }
    public let state: State

    public var body: some View {
        ZStack {
            switch state {
            case .unchecked:
                Circle()
                    .stroke(MoveLookColors.tickEmptyBorder, lineWidth: 1.5)
                    .frame(width: 21, height: 21)
            case .partial:
                Circle()
                    .fill(MoveLookColors.tickFill)
                    .frame(width: 24, height: 24)
                Capsule()
                    .fill(.white)
                    .frame(width: 10, height: 2.2)
            case .checked:
                Circle()
                    .fill(MoveLookColors.tickFill)
                    .frame(width: 24, height: 24)
                Path { p in
                    p.move(to: CGPoint(x: 7.2, y: 12.3))
                    p.addLine(to: CGPoint(x: 10.5, y: 15.6))
                    p.addLine(to: CGPoint(x: 17.0, y: 8.8))
                }
                .stroke(.white, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                .frame(width: 24, height: 24)
            }
        }
        .frame(width: 24, height: 24)
    }
}
