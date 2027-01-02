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

public enum TransportKind: String, Codable, Sendable {
    case lan = "LAN"
    case usb = "USB"
}

public enum SessionPhase: String, Codable, Sendable {
    case home = "home"
    case access = "access"
    case pair = "pair"
    case cable = "cable"
    case link = "link"
    case scan = "scan"
    case scanManifest = "scanManifest"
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

    public static func fromIndex(_ idx: Int) -> DataCategory {
        DataCategory(rawValue: idx) ?? .documents
    }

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
            case .documents: return "Tệp · MoveLook/Documents"
            case .apps: return "App Store"
            case .music: return "Tệp · MoveLook/Music"
            case .recordings: return "Tệp · MoveLook/Recordings"
            case .notes: return "Tệp · MoveLook/Notes"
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
        if mb <= 0.0 { return "0 MB" }
        if mb < 0.5 {
            let kb = max(1, Int((mb * 1000.0).rounded()))
            return kb < 500 ? "\(formatCount(kb)) KB" : "< 1 MB"
        }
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

/// Cross-platform wire PairingTicket 100% compatible with Android MoveLookProtocol.PairingTicket.
public struct PairingTicket: Codable, Sendable {
    public static let protocolVersion: Int = 1
    public static let qrTtlMs: Int64 = 120_000
    public static let defaultChunkSize: Int = 256 * 1024

    public let version: Int
    public let sessionId: String
    public var addresses: [String]
    public let port: UInt16
    public let certSha256Hex: String
    public let nonceHex: String
    public let expiresAtEpochMs: Int64
    public let senderName: String
    public let senderOs: String
    public var onboardHttpPort: UInt16

    public init(
        version: Int = 1,
        sessionId: String,
        addresses: [String],
        port: UInt16,
        certSha256Hex: String,
        nonceHex: String,
        expiresAtEpochMs: Int64,
        senderName: String,
        senderOs: String = "iOS",
        onboardHttpPort: UInt16 = 0
    ) {
        self.version = version
        self.sessionId = sessionId
        self.addresses = addresses
        self.port = port
        self.certSha256Hex = certSha256Hex.lowercased()
        self.nonceHex = nonceHex.lowercased()
        self.expiresAtEpochMs = expiresAtEpochMs
        self.senderName = senderName
        self.senderOs = senderOs
        self.onboardHttpPort = onboardHttpPort
    }

    public func isExpired(nowEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)) -> Bool {
        nowEpochMs > expiresAtEpochMs
    }

    public func encodeQrString() -> String {
        let certB64 = Self.hexToBase64Url(certSha256Hex)
        let nonceB64 = Self.hexToBase64Url(nonceHex)
        let compact: [String: Any] = [
            "v": version,
            "s": sessionId,
            "i": addresses,
            "p": Int(port),
            "c": certB64,
            "k": nonceB64,
            "e": expiresAtEpochMs,
            "n": senderName,
            "o": senderOs
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: compact) else {
            return "movelook://pair"
        }
        let token = Self.base64UrlEncode(data)
        let primaryHost = addresses.first(where: { !$0.isEmpty }) ?? "127.0.0.1"
        if onboardHttpPort >= 1024 {
            return "http://\(primaryHost):\(onboardHttpPort)/ml#\(token)"
        } else {
            return "movelook://pair#\(token)"
        }
    }

    public static func parseQrString(_ raw: String) -> PairingTicket? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 4096 else { return nil }

        // 1. URL / Deep-link format with '#' fragment (http://<ip>:<httpPort>/ml#<b64url> or movelook://pair#<b64url>)
        if !trimmed.hasPrefix("{"), let hashIdx = trimmed.firstIndex(of: "#") {
            var frag = String(trimmed[trimmed.index(after: hashIdx)...])
            if let semi = frag.firstIndex(of: ";") {
                frag = String(frag[..<semi])
            }
            frag = frag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let decoded = base64UrlDecode(frag),
                  let obj = (try? JSONSerialization.jsonObject(with: decoded)) as? [String: Any] else {
                return nil
            }
            return parseJsonDict(obj, requireLegacyTag: false)
        }

        // 2. Legacy raw JSON format
        guard trimmed.hasPrefix("{"),
              let data = trimmed.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        return parseJsonDict(obj, requireLegacyTag: true)
    }

    private static func parseJsonDict(_ obj: [String: Any], requireLegacyTag: Bool) -> PairingTicket? {
        if requireLegacyTag && (obj["p"] as? String) != "movelook-v31" {
            return nil
        }
        let v = (obj["v"] as? NSNumber)?.intValue ?? -1
        guard v == protocolVersion else { return nil }
        let sid = (obj["s"] as? String) ?? (obj["sid"] as? String) ?? ""
        guard sid.count >= 16 && sid.count <= 128 else { return nil }
        let rawIps = (obj["i"] as? [Any]) ?? (obj["ips"] as? [Any]) ?? []
        let ips = rawIps.compactMap { $0 as? String }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !ips.isEmpty else { return nil }

        let portVal: Int
        if requireLegacyTag {
            portVal = (obj["port"] as? NSNumber)?.intValue ?? -1
        } else {
            portVal = (obj["p"] as? NSNumber)?.intValue ?? (obj["port"] as? NSNumber)?.intValue ?? -1
        }
        guard portVal >= 1024 && portVal <= 65535 else { return nil }

        let certHex: String
        if let cB64 = obj["c"] as? String {
            guard let h = base64UrlToHex(cB64) else { return nil }
            certHex = h
        } else if let cRaw = obj["cert"] as? String {
            certHex = cRaw.lowercased()
        } else {
            return nil
        }

        let nonceHex: String
        if let kB64 = obj["k"] as? String {
            guard let h = base64UrlToHex(kB64) else { return nil }
            nonceHex = h
        } else if let nRaw = obj["nonce"] as? String {
            nonceHex = nRaw.lowercased()
        } else {
            return nil
        }
        guard certHex.count == 64 && nonceHex.count >= 32 else { return nil }

        guard let exp = (obj["e"] as? NSNumber)?.int64Value ?? (obj["exp"] as? NSNumber)?.int64Value else {
            return nil
        }
        let name = String(((obj["n"] as? String) ?? (obj["name"] as? String) ?? "Thiết bị").prefix(64))
        let osStr = String(((obj["o"] as? String) ?? (obj["os"] as? String) ?? "Android").prefix(16))

        return PairingTicket(
            version: v,
            sessionId: sid,
            addresses: ips,
            port: UInt16(portVal),
            certSha256Hex: certHex,
            nonceHex: nonceHex,
            expiresAtEpochMs: exp,
            senderName: name,
            senderOs: osStr
        )
    }

    public static func generateRandomHex(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    public static func computeHandshakeProofHex(nonceHex: String, sessionId: String, role: String) -> String {
        let key = SymmetricKey(data: Data(nonceHex.lowercased().utf8))
        let msg = Data("\(sessionId):\(role)".utf8)
        let mac = HMAC<SHA256>.authenticationCode(for: msg, using: key)
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    public static func computeSasCode6Digits(certSha256Hex: String, sessionId: String) -> String {
        let input = Data("\(certSha256Hex.lowercased()):\(sessionId)".utf8)
        let digest = Array(SHA256.hash(data: input))
        let raw = (UInt32(digest[0]) << 24) |
            (UInt32(digest[1]) << 16) |
            (UInt32(digest[2]) << 8) |
            UInt32(digest[3])
        let six = Int(raw % 1_000_000)
        let padded = String(format: "%06d", six)
        let idx = padded.index(padded.startIndex, offsetBy: 3)
        return "\(padded[..<idx]) \(padded[idx...])"
    }

    public static func base64UrlEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func base64UrlDecode(_ b64Url: String) -> Data? {
        var std = b64Url
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = std.count % 4
        if rem > 0 {
            std += String(repeating: "=", count: 4 - rem)
        }
        return Data(base64Encoded: std)
    }

    public static func hexToData(_ hex: String) -> Data? {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count % 2 == 0 else { return nil }
        var out = Data(capacity: clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let b = UInt8(clean[idx..<next], radix: 16) else { return nil }
            out.append(b)
            idx = next
        }
        return out
    }

    private static func hexToBase64Url(_ hex: String) -> String {
        guard let d = hexToData(hex) else { return "" }
        return base64UrlEncode(d)
    }

    private static func base64UrlToHex(_ b64Url: String) -> String? {
        guard let d = base64UrlDecode(b64Url) else { return nil }
        return d.map { String(format: "%02x", $0) }.joined()
    }
}

public struct TransferItemModel: Identifiable, Codable, Sendable {
    public let id: String
    public let category: DataCategory
    public let displayName: String
    public let relativePath: String
    public let mimeType: String
    public var sizeBytes: Int64
    public let modifiedEpochMs: Int64
    public let packageName: String?
    public let localIdentifier: String
    public var selected: Bool

    public init(
        id: String,
        category: DataCategory,
        displayName: String,
        relativePath: String,
        mimeType: String,
        sizeBytes: Int64,
        modifiedEpochMs: Int64 = 0,
        packageName: String? = nil,
        localIdentifier: String = "",
        selected: Bool = true
    ) {
        self.id = id
        self.category = category
        self.displayName = displayName
        self.relativePath = relativePath
        self.mimeType = mimeType
        self.sizeBytes = sizeBytes
        self.modifiedEpochMs = modifiedEpochMs
        self.packageName = packageName
        self.localIdentifier = localIdentifier
        self.selected = selected
    }
}
