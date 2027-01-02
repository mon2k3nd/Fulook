import Foundation
import CryptoKit
import SQLite3
import CMoveLookCore

public enum DeviceRole: Int, Codable, Sendable {
    case sender = 0
    case receiver = 1
}

public enum PlatformKind: String, Codable, Sendable {
    case android = "Android"
    case ios = "iOS"
}

public enum SessionPhase: String, Codable, Sendable {
    case home = "home"
    case access = "access"
    case pair = "pair"
    case cable = "cable"
    case link = "link"
    case scan = "scan"
    case pick = "pick"
    case custom = "custom"
    case items = "items"
    case review = "review"
    case auth = "auth25"
    case authRejected = "rejected25"
    case run = "run"
    case lost = "lost"
    case verify = "verify"
    case sort = "sort"
    case report = "report"
}

public enum DataPreset: Int, Codable, Sendable {
    case all = 0
    case basic = 1
    case custom = 2
}

public enum CustomTab: Int, Codable, Sendable {
    case all = 0
    case transferable = 1
    case attention = 2
}

public enum DataCategory: Int, CaseIterable, Codable, Sendable {
    case photos = 0
    case videos = 1
    case contacts = 2
    case documents = 3
    case apps = 4
    case music = 5
    case recordings = 6
    case notes = 7
    case wallpaper = 8
    case calendar = 9

    public var iconName: String {
        switch self {
        case .photos: return "photo"
        case .videos: return "video"
        case .contacts: return "user"
        case .documents: return "file"
        case .apps: return "apps"
        case .music: return "music"
        case .recordings: return "record"
        case .notes: return "notes"
        case .wallpaper: return "wallpaper"
        case .calendar: return "calendar"
        }
    }

    public var titleVi: String {
        switch self {
        case .photos: return "Ảnh"
        case .videos: return "Video"
        case .contacts: return "Danh bạ"
        case .documents: return "Tài liệu"
        case .apps: return "Ứng dụng"
        case .music: return "Nhạc"
        case .recordings: return "Ghi âm"
        case .notes: return "Ghi chú đã xuất"
        case .wallpaper: return "Hình nền"
        case .calendar: return "Lịch"
        }
    }

    public var reportTitleVi: String {
        switch self {
        case .notes: return "Ghi chú"
        case .wallpaper: return "Ảnh nền"
        default: return titleVi
        }
    }

    public var basicIncluded: Bool {
        self == .photos || self == .contacts || self == .documents
    }

    public func destinationLabel(receiver: PlatformKind) -> String {
        if receiver == .ios {
            switch self {
            case .photos: return "Ảnh · Thư viện"
            case .videos: return "Ảnh · Video"
            case .contacts: return "Danh bạ"
            case .documents: return "Tệp · Documents"
            case .apps: return "App Store"
            case .music: return "Tệp · Music"
            case .recordings: return "Tệp · Recordings"
            case .notes: return "Tệp · Notes"
            case .wallpaper: return "Ảnh · Hình nền"
            case .calendar: return "Lịch"
            }
        } else {
            switch self {
            case .photos: return "DCIM/Camera"
            case .videos: return "Movies"
            case .contacts: return "Danh bạ"
            case .documents: return "Documents"
            case .apps: return "Google Play"
            case .music: return "Music"
            case .recordings: return "Recordings"
            case .notes: return "Documents/Notes"
            case .wallpaper: return "Pictures/Wallpaper"
            case .calendar: return "Lịch"
            }
        }
    }
}

public enum ViFormatters {
    public static func formatCount(_ count: Int) -> String {
        let fmt = NumberFormatter()
        fmt.locale = Locale(identifier: "vi_VN")
        fmt.numberStyle = .decimal
        fmt.groupingSeparator = "."
        return fmt.string(from: NSNumber(value: count)) ?? "\(count)"
    }

    public static func formatMb(_ mb: Double) -> String {
        if mb >= 1000.0 {
            let fmt = NumberFormatter()
            fmt.locale = Locale(identifier: "vi_VN")
            fmt.numberStyle = .decimal
            fmt.decimalSeparator = ","
            fmt.groupingSeparator = "."
            fmt.maximumFractionDigits = 2
            let s = fmt.string(from: NSNumber(value: mb / 1000.0)) ?? String(format: "%.2f", mb / 1000.0)
            return "\(s) GB"
        }
        return "\(formatCount(Int(mb.rounded()))) MB"
    }

    public static func formatReportAmountMb(_ mb: Double) -> String {
        if mb > 0.0 && mb < 0.5 { return "< 1 MB" }
        return formatMb(mb)
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 MB" }
        let mb = Double(bytes) / 1_000_000.0
        if mb < 0.5 {
            let kb = max(1, Int((Double(bytes) / 1_000.0).rounded()))
            return kb < 500 ? "\(formatCount(kb)) KB" : "< 1 MB"
        }
        return formatMb(mb)
    }

    public static func formatDurationSeconds(_ seconds: Int) -> String {
        let s = max(1, seconds)
        if s >= 60 {
            let m = s / 60
            let r = s % 60
            return r != 0 ? "\(m) phút \(r) giây" : "\(m) phút"
        }
        return "\(s) giây"
    }
}

/// Direct Swift bridge over native/core/ml_copy.c.
public enum MlCopyBridge {
    private final class StreamBox {
        let readFn: (UnsafeMutablePointer<UInt8>, Int) -> Int64
        let writeFn: (UnsafePointer<UInt8>, Int) -> Int64
        let progressFn: ((Int64) -> Bool)?

        init(
            readFn: @escaping (UnsafeMutablePointer<UInt8>, Int) -> Int64,
            writeFn: @escaping (UnsafePointer<UInt8>, Int) -> Int64,
            progressFn: ((Int64) -> Bool)?
        ) {
            self.readFn = readFn
            self.writeFn = writeFn
            self.progressFn = progressFn
        }
    }

    public static func copyStream(
        length: Int64,
        read: @escaping (UnsafeMutablePointer<UInt8>, Int) -> Int64,
        write: @escaping (UnsafePointer<UInt8>, Int) -> Int64,
        shouldCancel: ((Int64) -> Bool)? = nil
    ) -> (status: Int32, written: Int64) {
        let box = StreamBox(readFn: read, writeFn: write, progressFn: shouldCancel)
        let opaque = Unmanaged.passUnretained(box).toOpaque()
        var writtenCount: Int64 = 0

        let cRead: ml_read_fn = { ctx, buf, count in
            guard let ctx, let buf else { return -1 }
            let b = Unmanaged<StreamBox>.fromOpaque(ctx).takeUnretainedValue()
            return b.readFn(buf, count)
        }
        let cWrite: ml_write_fn = { ctx, buf, count in
            guard let ctx, let buf else { return -1 }
            let b = Unmanaged<StreamBox>.fromOpaque(ctx).takeUnretainedValue()
            return b.writeFn(buf, count)
        }
        let cProg: ml_progress_fn = { ctx, total in
            guard let ctx else { return 0 }
            let b = Unmanaged<StreamBox>.fromOpaque(ctx).takeUnretainedValue()
            return (b.progressFn?(total) == true) ? 1 : 0
        }

        let rc = ml_copy(length, cRead, opaque, cWrite, opaque, cProg, opaque, &writtenCount)
        return (rc, writtenCount)
    }
}

/// Cross-platform wire protocol matching Android MoveLookProtocol & protocol/schema.json.
public struct PairingTicket: Codable, Sendable {
    public let p: String
    public let v: Int
    public let sid: String
    public let ips: [String]
    public let port: UInt16
    public let cert: String
    public let nonce: String
    public let exp: Int64
    public let name: String
    public let os: String

    public init(
        sid: String,
        ips: [String],
        port: UInt16,
        certSha256Hex: String,
        nonceHex: String,
        expiresAtEpochMs: Int64,
        senderName: String,
        senderOs: String = "iOS"
    ) {
        self.p = "movelook-v31"
        self.v = 1
        self.sid = sid
        self.ips = ips
        self.port = port
        self.cert = certSha256Hex
        self.nonce = nonceHex
        self.exp = expiresAtEpochMs
        self.name = senderName
        self.os = senderOs
    }

    public var isExpired: Bool {
        Int64(Date().timeIntervalSince1970 * 1000.0) > exp
    }

    public static func computeHandshakeProofHex(nonceHex: String, sessionId: String, role: String) -> String {
        let key = SymmetricKey(data: Data(nonceHex.utf8))
        let msg = Data("\(sessionId):\(role)".utf8)
        let mac = HMAC<SHA256>.authenticationCode(for: msg, using: key)
        return mac.map { String(format: "%02x", $0) }.joined()
    }
}

public struct TransferItemModel: Identifiable, Codable, Sendable {
    public let id: String
    public let category: DataCategory
    public let displayName: String
    public let relativePath: String
    public let mimeType: String
    public let sizeBytes: Int64
    public var selected: Bool

    public init(
        id: String,
        category: DataCategory,
        displayName: String,
        relativePath: String,
        mimeType: String,
        sizeBytes: Int64,
        selected: Bool = true
    ) {
        self.id = id
        self.category = category
        self.displayName = displayName
        self.relativePath = relativePath
        self.mimeType = mimeType
        self.sizeBytes = sizeBytes
        self.selected = selected
    }
}

public struct ReportStorageSegmentModel: Identifiable, Sendable {
    public var id: String { label }
    public let categoryIndex: Int
    public let label: String
    public let sizeMb: Double
    public let isOther: Bool

    public init(categoryIndex: Int, label: String, sizeMb: Double, isOther: Bool = false) {
        self.categoryIndex = categoryIndex
        self.label = label
        self.sizeMb = sizeMb
        self.isOther = isOther
    }
}

public struct ReportCategoryRowModel: Identifiable, Sendable {
    public var id: Int { category.rawValue }
    public let category: DataCategory
    public let okCount: Int
    public let totalCount: Int
    public let savedNewCount: Int
    public let existingCount: Int
    public let savedNewSizeMb: Double
    public let detailText: String

    public var isComplete: Bool { okCount == totalCount }

    public init(
        category: DataCategory,
        okCount: Int,
        totalCount: Int,
        savedNewCount: Int,
        existingCount: Int,
        savedNewSizeMb: Double,
        detailText: String
    ) {
        self.category = category
        self.okCount = okCount
        self.totalCount = totalCount
        self.savedNewCount = savedNewCount
        self.existingCount = existingCount
        self.savedNewSizeMb = savedNewSizeMb
        self.detailText = detailText
    }
}

public struct FollowUpTaskModel: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let why: String
    public let steps: [String]
    public let isRetryable: Bool
    public var userMarkedDone: Bool

    public init(
        id: String,
        title: String,
        why: String,
        steps: [String],
        isRetryable: Bool = false,
        userMarkedDone: Bool = false
    ) {
        self.id = id
        self.title = title
        self.why = why
        self.steps = steps
        self.isRetryable = isRetryable
        self.userMarkedDone = userMarkedDone
    }
}

public struct ReportSummaryModel: Sendable {
    public let sessionId: String
    public let senderName: String
    public let receiverName: String
    public let durationText: String
    public let isComplete: Bool
    public let isAppsOnly: Bool
    public let headline: String
    public let newSavedSizeMb: Double
    public let newSavedCount: Int
    public let existingCount: Int
    public let totalCheckedCount: Int
    public let totalPlannedCount: Int
    public let storageSegments: [ReportStorageSegmentModel]
    public let categoryRows: [ReportCategoryRowModel]
    public var followUpTasks: [FollowUpTaskModel]
    public let hasRecoverableBlock: Bool

    public var pendingFollowUpCount: Int {
        followUpTasks.filter { !$0.userMarkedDone }.count
    }

    public init(
        sessionId: String,
        senderName: String,
        receiverName: String,
        durationText: String,
        isComplete: Bool,
        isAppsOnly: Bool,
        headline: String,
        newSavedSizeMb: Double,
        newSavedCount: Int,
        existingCount: Int,
        totalCheckedCount: Int,
        totalPlannedCount: Int,
        storageSegments: [ReportStorageSegmentModel],
        categoryRows: [ReportCategoryRowModel],
        followUpTasks: [FollowUpTaskModel],
        hasRecoverableBlock: Bool
    ) {
        self.sessionId = sessionId
        self.senderName = senderName
        self.receiverName = receiverName
        self.durationText = durationText
        self.isComplete = isComplete
        self.isAppsOnly = isAppsOnly
        self.headline = headline
        self.newSavedSizeMb = newSavedSizeMb
        self.newSavedCount = newSavedCount
        self.existingCount = existingCount
        self.totalCheckedCount = totalCheckedCount
        self.totalPlannedCount = totalPlannedCount
        self.storageSegments = storageSegments
        self.categoryRows = categoryRows
        self.followUpTasks = followUpTasks
        self.hasRecoverableBlock = hasRecoverableBlock
    }
}
