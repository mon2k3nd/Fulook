import Foundation
import SwiftUI
import AVFoundation
import CoreImage.CIFilterBuiltins
import Photos
import Contacts
import EventKit
import UserNotifications
import UIKit
import SessionCore

public struct IOSCategoryGroup: Identifiable, Sendable {
    public var id: Int { category.rawValue }
    public var category: DataCategory
    public var totalCount: Int
    public var selectedCount: Int
    public var totalSizeMb: Double
    public var selectedSizeMb: Double
    public var items: [TransferItemModel]
}

public struct IOSReportCategoryRow: Identifiable, Sendable {
    public var id: Int { category.rawValue }
    public let category: DataCategory
    public let okCount: Int
    public let totalCount: Int
    public let savedNewCount: Int
    public let existingCount: Int
    public let savedNewSizeMb: Double
    public let rightAmountLabel: String
}

public struct IOSReportStorageSegment: Identifiable, Sendable {
    public let id: String
    public let categoryIndex: Int
    public let label: String
    public let sizeMb: Double
    public let isOther: Bool
}

public struct IOSFollowUpTask: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let why: String
    public let steps: [String]
    public var markedDone: Bool
}

public struct IOSReportModel: Sendable {
    public let sessionId: String
    public let senderName: String
    public let receiverName: String
    public let durationText: String
    public let isComplete: Bool
    public let headline: String
    public let newSavedSizeMb: Double
    public let newSavedCount: Int
    public let existingCount: Int
    public let totalCheckedCount: Int
    public let totalPlannedCount: Int
    public let storageSegments: [IOSReportStorageSegment]
    public let categoryRows: [IOSReportCategoryRow]
    public let followUpTasks: [IOSFollowUpTask]
}

/// Production iOS SessionCoordinator managing real OS permissions, QR pairing, H04 onboarding HTTP responder,
/// TLS LAN session, PhotoKit/Contacts/EventKit/Files storage commitment, SQLite journal receipts, and V31 Report.
@MainActor
public final class IOSSessionCoordinator: ObservableObject {
    @Published public var phase: SessionPhase = .home
    @Published public var role: DeviceRole = .receiver
    @Published public var introCompleted: Bool = false
    @Published public var peerName: String = ""
    @Published public var peerPlatform: PlatformKind = .android
    @Published public var qrPayloadString: String = ""
    @Published public var qrSecondsRemaining: Int = 120
    @Published public var cableCheckedUnsupported: Bool = false
    @Published public var selectedPreset: DataPreset = .all
    @Published public var customTab: CustomTab = .all
    @Published public var categories: [IOSCategoryGroup] = []
    @Published public var activeCategory: DataCategory = .photos
    @Published public var progressPercent: Int = 0
    @Published public var transferTitle: String = "Đang nhận"
    @Published public var transferSpeedEta: String = "Đang ước tính"
    @Published public var transferDetail: String = ""
    @Published public var isPaused: Bool = false
    @Published public var errorMessage: String? = nil
    @Published public var activeSheet: ActiveSheet? = nil
    @Published public var report: IOSReportModel? = nil

    public enum ActiveSheet: Identifiable {
        case help
        case settings
        case unavailableItems
        case reportDetails
        case followUps
        case cancelConfirm

        public var id: String {
            switch self {
            case .help: return "help"
            case .settings: return "settings"
            case .unavailableItems: return "unavailable"
            case .reportDetails: return "reportDetails"
            case .followUps: return "followUps"
            case .cancelConfirm: return "cancelConfirm"
            }
        }
    }

    private let journal: IOSSessionJournal
    private var transport: IOSLanTlsSession?
    private let onboardingHttp = IOSOnboardingHttpServer()
    private var qrTimerTask: Task<Void, Never>?
    private var sessionId: String = UUID().uuidString.lowercased()
    private var sessionStartMonotonic = ContinuousClock.now

    public init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MoveLook", isDirectory: true)
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        let dbPath = appSupport.appendingPathComponent("movelook_journal.sqlite").path
        self.journal = (try? IOSSessionJournal(databasePath: dbPath)) ?? (try! IOSSessionJournal(databasePath: ":memory:"))
    }

    // MARK: - Role entry & real OS permissions

    public func startReceiveFlow() {
        role = .receiver
        cableCheckedUnsupported = false
        errorMessage = nil
        let camStatus = AVCaptureDevice.authorizationStatus(for: .video)
        switch camStatus {
        case .authorized:
            phase = .scan
        case .notDetermined:
            phase = .access
        case .denied, .restricted:
            errorMessage = "Cần quyền Camera để quét mã trên máy gửi."
            phase = .access
        @unknown default:
            phase = .access
        }
    }

    public func startSendFlow() {
        role = .sender
        cableCheckedUnsupported = false
        errorMessage = nil
        Task {
            await prepareSenderPairingSession()
        }
    }

    public func requestCameraPermissionAndProceed() {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            Task { @MainActor in
                if granted {
                    self.phase = .scan
                } else {
                    self.errorMessage = "Camera đang tắt. Hãy mở Cài đặt để cho phép quét mã QR."
                }
            }
        }
    }

    public func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    // MARK: - USB Cable Check (K10 / K13 per docs/04-PERMISSIONS.md)

    public func enterCableScreen() {
        cableCheckedUnsupported = false
        phase = .cable
    }

    public func verifyCableCapability() {
        // iOS does not expose raw arbitrary USB bulk host transport without MFi ExternalAccessory protocol
        cableCheckedUnsupported = true
    }

    public func returnFromCableToQr() {
        cableCheckedUnsupported = false
        if role == .sender {
            if qrPayloadString.isEmpty || qrSecondsRemaining <= 0 {
                Task { await prepareSenderPairingSession() }
            } else {
                phase = .pair
            }
        } else {
            startReceiveFlow()
        }
    }

    // MARK: - QR Pairing & LAN TLS

    public func prepareSenderPairingSession() async {
        sessionId = "ml31-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(24)
        let deviceName = UIDevice.current.name
        let lanIp = Self.discoverLocalIPv4() ?? "192.168.1.2"
        var nonceBytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, nonceBytes.count, &nonceBytes)
        let nonceB64 = Data(nonceBytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let expMs = Int64(Date().timeIntervalSince1970 * 1000) + 120_000

        let httpPort: UInt16 = await withCheckedContinuation { cont in
            onboardingHttp.start(senderName: deviceName) { port in
                cont.resume(returning: port)
            }
        }

        let compact: [String: Any] = [
            "v": 1,
            "s": sessionId,
            "i": [lanIp],
            "p": 45131,
            "k": nonceB64,
            "e": expMs,
            "n": deviceName,
            "o": "iOS"
        ]
        if let data = try? JSONSerialization.data(withJSONObject: compact) {
            let token = data.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            if httpPort >= 1024 {
                qrPayloadString = "http://\(lanIp):\(httpPort)/ml#\(token)"
            } else {
                qrPayloadString = "movelook://pair#\(token)"
            }
        }
        qrSecondsRemaining = 120
        phase = .pair
        startQrCountdown()
    }

    private func startQrCountdown() {
        qrTimerTask?.cancel()
        qrTimerTask = Task {
            while !Task.isCancelled && qrSecondsRemaining > 0 && phase == .pair {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { break }
                qrSecondsRemaining -= 1
            }
        }
    }

    public func handleScannedQrPayload(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var parsedObj: [String: Any]? = nil

        if !trimmed.hasPrefix("{"), let hashIdx = trimmed.firstIndex(of: "#") {
            var frag = String(trimmed[trimmed.index(after: hashIdx)...])
            if let semi = frag.firstIndex(of: ";") { frag = String(frag[..<semi]) }
            var b64 = frag.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            let rem = b64.count % 4
            if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
            if let decoded = Data(base64Encoded: b64),
               let obj = try? JSONSerialization.jsonObject(with: decoded) as? [String: Any] {
                parsedObj = obj
            }
        } else if let data = trimmed.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (obj["p"] as? String) == "movelook-v31" {
            parsedObj = obj
        }

        guard let obj = parsedObj,
              let sid = (obj["s"] as? String) ?? (obj["sid"] as? String),
              let ips = (obj["i"] as? [String]) ?? (obj["ips"] as? [String]), let host = ips.first,
              let portNum = (obj["p"] as? Int) ?? (obj["port"] as? Int),
              let exp = (obj["e"] as? Int64) ?? (obj["exp"] as? Int64) else {
            errorMessage = "Mã QR không hợp lệ hoặc không thuộc MoveLook."
            return
        }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        guard exp > nowMs else {
            errorMessage = "Mã QR đã hết hạn. Hãy tạo mã mới trên máy gửi."
            return
        }

        role = .receiver
        sessionId = sid
        peerName = (obj["n"] as? String) ?? (obj["name"] as? String) ?? "Thiết bị gửi"
        let osStr = (obj["o"] as? String) ?? (obj["os"] as? String) ?? "Android"
        peerPlatform = (osStr == "iOS") ? .ios : .android
        let certHex: String = {
            if let cB64 = obj["c"] as? String {
                var std = cB64.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
                let r = std.count % 4
                if r > 0 { std += String(repeating: "=", count: 4 - r) }
                if let bytes = Data(base64Encoded: std) {
                    return bytes.map { String(format: "%02x", $0) }.joined()
                }
            }
            return (obj["cert"] as? String) ?? ""
        }()

        phase = .link
        let tls = IOSLanTlsSession(pinnedCertSha256Hex: certHex)
        self.transport = tls
        tls.connectToSender(host: host, port: UInt16(portNum)) { [weak self] ready in
            Task { @MainActor in
                guard let self else { return }
                if ready {
                    self.sessionStartMonotonic = ContinuousClock.now
                    try? self.journal.upsertSession(
                        id: sid,
                        role: "receive",
                        peerRef: self.peerName,
                        phase: "pick",
                        revision: 1
                    )
                    await self.discoverAuthorizedLocalCategories()
                    self.phase = .pick
                } else {
                    self.errorMessage = "Không thể thiết lập kênh TLS trực tiếp trên cùng mạng Wi-Fi."
                    self.phase = .lost
                }
            }
        }
    }

    // MARK: - Real Authorized Local Discovery (PhotoKit / Contacts)

    public func discoverAuthorizedLocalCategories() async {
        var built: [IOSCategoryGroup] = []

        let photoAuth = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        var photoItems: [TransferItemModel] = []
        var videoItems: [TransferItemModel] = []
        if photoAuth == .authorized || photoAuth == .limited {
            let assets = PHAsset.fetchAssets(with: nil)
            assets.enumerateObjects { asset, idx, _ in
                let resources = PHAssetResource.assetResources(for: asset)
                let res = resources.first
                let name = res?.originalFilename ?? "IMG_\(idx).JPG"
                let size = (res?.value(forKey: "fileSize") as? Int64) ?? 0
                if asset.mediaType == .image {
                    photoItems.append(TransferItemModel(
                        id: asset.localIdentifier,
                        category: .photos,
                        displayName: name,
                        relativePath: "Photos",
                        mimeType: "image/jpeg",
                        sizeBytes: size
                    ))
                } else if asset.mediaType == .video {
                    videoItems.append(TransferItemModel(
                        id: asset.localIdentifier,
                        category: .videos,
                        displayName: name,
                        relativePath: "Videos",
                        mimeType: "video/mp4",
                        sizeBytes: size
                    ))
                }
            }
        }

        var contactItems: [TransferItemModel] = []
        let cnAuth = CNContactStore.authorizationStatus(for: .contacts)
        if cnAuth == .authorized {
            let store = CNContactStore()
            let req = CNContactFetchRequest(keysToFetch: [
                CNContactIdentifierKey as CNKeyDescriptor,
                CNContactGivenNameKey as CNKeyDescriptor,
                CNContactFamilyNameKey as CNKeyDescriptor
            ])
            try? store.enumerateContacts(with: req) { c, _ in
                let fullName = "\(c.familyName) \(c.givenName)".trimmingCharacters(in: .whitespaces)
                contactItems.append(TransferItemModel(
                    id: c.identifier,
                    category: .contacts,
                    displayName: fullName.isEmpty ? "Liên hệ" : fullName,
                    relativePath: "Danh bạ",
                    mimeType: "text/vcard",
                    sizeBytes: 512
                ))
            }
        }

        for cat in DataCategory.allCases {
            let list: [TransferItemModel]
            switch cat {
            case .photos: list = photoItems
            case .videos: list = videoItems
            case .contacts: list = contactItems
            default: list = []
            }
            let mb = Double(list.reduce(0) { $0 + $1.sizeBytes }) / 1_000_000.0
            built.append(IOSCategoryGroup(
                category: cat,
                totalCount: list.count,
                selectedCount: list.count,
                totalSizeMb: mb,
                selectedSizeMb: mb,
                items: list
            ))
        }
        categories = built
    }

    public func applyPreset(_ preset: DataPreset) {
        selectedPreset = preset
        if preset == .custom {
            phase = .custom
            return
        }
        categories = categories.map { grp in
            var copy = grp
            let include = (preset == .all) || grp.category.basicIncluded
            copy.selectedCount = include ? grp.totalCount : 0
            copy.selectedSizeMb = include ? grp.totalSizeMb : 0
            return copy
        }
    }

    public func toggleCategory(_ cat: DataCategory) {
        categories = categories.map { grp in
            guard grp.category == cat else { return grp }
            var copy = grp
            if copy.selectedCount > 0 {
                copy.selectedCount = 0
                copy.selectedSizeMb = 0
            } else {
                copy.selectedCount = copy.totalCount
                copy.selectedSizeMb = copy.totalSizeMb
            }
            return copy
        }
    }

    public var totalSelectedCount: Int {
        categories.reduce(0) { $0 + $1.selectedCount }
    }

    public var totalSelectedSizeMb: Double {
        categories.reduce(0.0) { $0 + $1.selectedSizeMb }
    }

    public func proceedToReview() {
        guard totalSelectedCount > 0 else { return }
        phase = .review
    }

    public func cancelSessionAndReturnHome() {
        qrTimerTask?.cancel()
        onboardingHttp.stop()
        transport?.close()
        transport = nil
        activeSheet = nil
        cableCheckedUnsupported = false
        phase = .home
    }

    public static func generateQRCodeImage(from payload: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let transformed = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgimg = context.createCGImage(transformed, from: transformed.extent) else { return nil }
        return UIImage(cgImage: cgimg)
    }

    private static func discoverLocalIPv4() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let interface = ptr.pointee
            let addrFamily = interface.ifa_addr.pointee.sa_family
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" || name.hasPrefix("bridge") {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(
                        interface.ifa_addr,
                        socklen_t(interface.ifa_addr.pointee.sa_len),
                        &hostname,
                        socklen_t(hostname.count),
                        nil,
                        0,
                        NI_NUMERICHOST
                    )
                    address = String(cString: hostname)
                    if name == "en0" { break }
                }
            }
        }
        return address
    }
}
