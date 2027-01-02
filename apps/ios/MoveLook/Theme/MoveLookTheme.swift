import SwiftUI

/// Locked V31 palette & typography tokens from contracts/tokens.json and prototype/ui.css.
public enum MoveLookColors {
    public static let pageTop = Color(hex: 0xFBFEFF)
    public static let pageBottom = Color(hex: 0xF5FAFF)
    public static let textPrimary = Color(hex: 0x0A1628)
    public static let textSecondary = Color(hex: 0x4E647B)
    public static let textMuted = Color(hex: 0x55718D)

    public static let iconBlue = Color(hex: 0x0F4AC8)
    public static let iconCyan = Color(hex: 0x22BEEA)
    public static let iconNavy = Color(hex: 0x102A45)
    public static let alertNavy = Color(hex: 0x102A45)
    public static let alertCyan = Color(hex: 0x24BFEA)

    public static let brandBlueStart = Color(hex: 0x0D2C8C)
    public static let brandBlueMid = Color(hex: 0x155FE8)
    public static let brandBlueEnd = Color(hex: 0x24ADE5)

    public static let brandCyanStart = Color(hex: 0x2088EC)
    public static let brandCyanMid = Color(hex: 0x2BC9EC)
    public static let brandCyanEnd = Color(hex: 0x7AEAF6)

    public static let receiveText = Color.white
    public static let giveText = Color(hex: 0x0C347C)

    public static let actionPrimary = Color(hex: 0x155CE6)
    public static let actionSoftBg = Color(hex: 0xE6F1FD)
    public static let actionSoftText = Color(hex: 0x1247B5)
    public static let plainText = Color(hex: 0x4A637D)
    public static let dangerText = Color(hex: 0x9B2C3E)
    public static let blueLink = Color(hex: 0x155CE6)

    public static let lineDivider = Color(hex: 0xDFECF9)
    public static let footRule = Color(hex: 0xDFECF9)
    public static let cardBg = Color.white
    public static let cardBorder = Color(hex: 0xCFE2F6)
    public static let cardSelectedBg = Color(hex: 0xEEF6FF)
    public static let cardSelectedBorder = Color(hex: 0x1762E8)

    public static let tickFill = Color(hex: 0x155CE6)
    public static let tickEmptyBorder = Color(hex: 0xAECCE9)
    public static let segBg = Color(hex: 0xE7F1FC)

    public static let reviewCardBg = Color(hex: 0xEFF6FE)
    public static let progressTrack = Color(hex: 0xDCEBFA)
    public static let progressStart = Color(hex: 0x124DD8)
    public static let progressMid = Color(hex: 0x1D8CF0)
    public static let progressEnd = Color(hex: 0x35D8EE)

    public static let pillDot = Color(hex: 0x1E9BE9)
    public static let pillText = Color(hex: 0x1B4D84)

    public static let reportTopText = Color(hex: 0x0C1A33)
    public static let reportBlue = Color(hex: 0x155CE8)
    public static let reportMeta = Color(hex: 0x5B718A)
    public static let reportSub = Color(hex: 0x5B7088)
    public static let reportRule = Color(hex: 0xCFDEED)
    public static let reportFootRule = Color(hex: 0xC8DAEB)
    public static let reportTrack = Color(hex: 0xDCE9F7)
    public static let reportCount = Color(hex: 0x586E86)

    public static let tint30: [Color] = [
        Color(hex: 0x29C8EB), // Ảnh
        Color(hex: 0x155AE6), // Video
        Color(hex: 0x58A8F6), // Danh bạ
        Color(hex: 0x7AE4F2), // Tài liệu
        Color(hex: 0x29C8EB), // Ứng dụng
        Color(hex: 0x3C86F0), // Nhạc
        Color(hex: 0x62D3EC), // Ghi âm
        Color(hex: 0x8AA6C4), // Ghi chú
        Color(hex: 0x4CB9EE), // Hình nền
        Color(hex: 0x7398BE)  // Lịch
    ]
    public static let tint30Other = Color(hex: 0x93A9C3)
}

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

public enum MoveLookFont {
    public static func regular(_ size: CGFloat) -> Font {
        .custom("Manrope-Regular", size: size)
    }

    public static func bold(_ size: CGFloat) -> Font {
        .custom("Manrope-Bold", size: size)
    }
}

/// Exact responsive metrics mirroring MoveLookMetrics.kt and prototype/ui.css media queries.
public struct MoveLookMetrics: Equatable {
    public let width: CGFloat
    public let height: CGFloat

    public var isCompact: Bool { height <= 620 || width <= 340 }
    public var isWide: Bool { width >= 520 }

    public var baseFont: CGFloat { isCompact ? 14 : 15 }
    public var smallFont: CGFloat { 13 }
    public var pagePadH: CGFloat { isWide ? 36 : (isCompact ? 16 : 22) }
    public var pagePadTop: CGFloat { isCompact ? 4 : 8 }
    public var pagePadBottom: CGFloat { isCompact ? 10 : 14 }
    public var topBarHeight: CGFloat { isCompact ? 44 : 46 }
    public var reportTopBarHeight: CGFloat { 42 }

    public var h1Size: CGFloat {
        if isCompact { return 25 }
        return min(max(29, width * 0.08), 34)
    }
    public var h2Size: CGFloat {
        if isCompact { return 23 }
        return min(max(26, width * 0.072), 30)
    }
    public var bigPercentSize: CGFloat {
        if isCompact { return 46 }
        return min(max(56, width * 0.16), 68)
    }

    public var ctaHeight: CGFloat { isCompact ? 50 : 54 }
    public var ctaRadius: CGFloat { 18 }
    public var ctaFont: CGFloat { 16 }

    public var homeCopyMarginBottom: CGFloat { isCompact ? 4 : 10 }
    public var stageMaxSize: CGFloat {
        if isCompact {
            return min(244, min(width - 36, height - 252))
        }
        return min(344, min(width - 36, height - 300))
    }
    public var roleHitWidth: CGFloat { isCompact ? 96 : 116 }
    public var roleHitHeight: CGFloat { isCompact ? 82 : 98 }
    public var roleIconSize: CGFloat { isCompact ? 23 : 28 }
    public var roleLabelFont: CGFloat { isCompact ? 19 : 23 }

    public var qrBoxSize: CGFloat {
        let cap: CGFloat = isCompact ? 190 : 252
        return min(cap, min(width - 84, height - 390))
    }
    public var scanLensSize: CGFloat {
        let cap: CGFloat = isCompact ? 206 : 264
        return min(cap, min(width - 78, height - 350))
    }

    public init(width: CGFloat, height: CGFloat) {
        self.width = width
        self.height = height
    }
}
