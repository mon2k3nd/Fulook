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

public struct IOSPermissionPromptUi: Sendable {
    public let key: String
    public let title: String
    public let deniedHeadline: String
    public let description: String
    public let iconName: String
    public let isBlockedInSettings: Bool
    public let canUseCableAlternative: Bool
    public let isNotification: Bool
}

public struct IOSLimitationItem: Identifiable, Sendable {
    public var id: Int { index }
    public let index: Int
    public let title: String
    public let iconName: String
    public let shortWhy: String
    public let detailedReason: String
    public let manualSteps: [String]
}

public struct IOSCategoryGroup: Identifiable, Sendable {
    public var id: Int { category.rawValue }
    public var category: DataCategory
    public var totalCount: Int
    public var selectedCount: Int
    public var totalSizeMb: Double
    public var selectedSizeMb: Double
    public var items: [TransferItemModel]
}

public struct IOSReportFolderReceipt: Identifiable, Sendable {
    public let id: Int
    public let category: DataCategory
    public let sourcePath: String
    public let targetPath: String
    public let verifiedCount: Int
    public let totalCount: Int
    public let duplicateCount: Int
    public let errorReason: String?
    public let verifiedItemNames: [String]
    public let fileURLs: [URL]
}

public struct IOSReportAppReceipt: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let packageName: String?
    public let statusText: String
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
    public var isComplete: Bool { okCount == totalCount }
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
    public let isRetryable: Bool
    public let isStoreApps: Bool
    public var markedDone: Bool
}

public struct IOSReportModel: Sendable {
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
    public let plannedAppsCount: Int
    public let storageSegments: [IOSReportStorageSegment]
    public let categoryRows: [IOSReportCategoryRow]
    public let folderReceipts: [IOSReportFolderReceipt]
    public let appReceipts: [IOSReportAppReceipt]
    public var followUpTasks: [IOSFollowUpTask]
    public let hasRecoverableBlock: Bool
    public let sentTotalSizeMb: Double

    public var pendingFollowUpCount: Int {
        followUpTasks.filter { !$0.markedDone }.count
    }
}

private actor CommitSerialGate {
    private var isLocked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !isLocked {
            isLocked = true
            return
        }
        await withCheckedContinuation { cont in
            waiters.append(cont)
        }
    }

    func release() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.resume()
        } else {
            isLocked = false
        }
    }
}

private struct ResumableReceiverSnapshot {
    let previousSessionId: String
    let preset: DataPreset
    let selectedSignatures: Set<String>
    let committedBySignature: [String: IOSDestinationVerifier.CommitResult]
    let partialPartURLsBySignature: [String: URL]
    let autoResumeRun: Bool
}

/// Production iOS SessionCoordinator managing real OS permissions, QR & USB cable pairing,
/// H04 onboarding HTTP responder, bidirectional TLS 1.3 transfer, PhotoKit/Contacts/EventKit/Files
/// commitment + read-back verification, SQLite journal accounting, and locked V31 Report.
@MainActor
public final class IOSSessionCoordinator: ObservableObject {
    @Published public var phase: SessionPhase = .home {
        didSet { updateIdleTimerAndBackgroundProtection() }
    }
    @Published public var role: DeviceRole = .receiver
    @Published public var introCompleted: Bool = false
    @Published public var localDeviceName: String = UIDevice.current.name
    @Published public var peerName: String = ""
    @Published public var senderPlatform: PlatformKind = .android
    @Published public var receiverPlatform: PlatformKind = .ios
    @Published public var transportKind: TransportKind = .lan

    // Permissions
    @Published public var currentPermissionPrompt: IOSPermissionPromptUi? = nil

    // Pairing & Cable
    @Published public var qrPayloadString: String = ""
    @Published public var qrSecondsRemaining: Int = 120
    @Published public var qrScannerEpoch: Int = 0
    @Published public var pairingErrorCode: String? = nil
    @Published public var cableCheckedUnsupported: Bool = false
    @Published public var cableSearching: Bool = false
    @Published public var cableSasCode: String? = nil
    @Published public var cablePeerAwaitingSenderApproval: Bool = false
    @Published public var showFileImporter: Bool = false

    // Discovery / Manifest indexing
    @Published public var scanCurrentCategoryName: String = "Ảnh"
    @Published public var scanCategoryFound: Int = 0
    @Published public var scanOverallFound: Int = 0
    @Published public var scanSubtitle: String = "Đang đọc danh sách"

    // Pick / Custom / Items / Review
    @Published public var selectedPreset: DataPreset = .all
    @Published public var customTab: CustomTab = .all
    @Published public var categories: [IOSCategoryGroup] = []
    @Published public var activeCategory: DataCategory = .photos
    @Published public var selectedItemCount: Int = 0
    @Published public var selectedAppCount: Int = 0
    @Published public var selectedTotalSizeMb: Double = 0
    @Published public var estimatedSeconds: Int? = nil
    @Published public var priorityGroupsSummary: String = ""
    @Published public var insufficientStorageShortfallMb: Double = 0

    // Live Transfer / Verify / Sort
    @Published public var progressPercent: Int = 0
    @Published public var transferTitle: String = "Đang nhận"
    @Published public var transferSpeedEta: String = "Đang đo tốc độ truyền"
    @Published public var activeGroupTitle: String = "Ảnh"
    @Published public var activeGroupProgressText: String = "0 / 0"
    @Published public var activeGroupFraction: Double = 0
    @Published public var bytesProgressText: String = "0 MB / 0 MB"
    @Published public var readyStagedText: String = ""
    @Published public var isPaused: Bool = false
    @Published public var stagedReadyCountBeforeLost: Int = 0
    @Published public var organizeCountText: String = ""
    @Published public var organizeSubtitle: String = "Đang lưu vào thiết bị"
    @Published public var organizeFraction: Double = 0

    // Report, History & Sheets
    @Published public var report: IOSReportModel? = nil
    @Published public var reportExpandedAllRows: Bool = false
    @Published public var historyRows: [IOSSessionJournal.HistoryRow] = []
    @Published public var cleanableStagingBytes: Int64 = 0
    @Published public var activeSheet: ActiveSheet? = nil
    @Published public var previewFileURL: URL? = nil

    public enum ActiveSheet: Identifiable {
        case help
        case settings
        case privacy
        case cleanStaging
        case history
        case clearHistory
        case diagnostics
        case manualLibrary
        case manualDetail(Int)
        case limitationWhy(Int)
        case unavailableItems
        case liveQueue
        case reportReceipts
        case reportStorageSizes
        case reportCategory(Int)
        case reportFolderSearch(Int, Bool)
        case followUps
        case followUpRead(Int)
        case cancelConfirm

        public var id: String {
            switch self {
            case .help: return "help"
            case .settings: return "settings"
            case .privacy: return "privacy"
            case .cleanStaging: return "cleanStaging"
            case .history: return "history"
            case .clearHistory: return "clearHistory"
            case .diagnostics: return "diagnostics"
            case .manualLibrary: return "manualLibrary"
            case .manualDetail(let i): return "manualDetail_\(i)"
            case .limitationWhy(let i): return "limitationWhy_\(i)"
            case .unavailableItems: return "unavailableItems"
            case .liveQueue: return "liveQueue"
            case .reportReceipts: return "reportReceipts"
            case .reportStorageSizes: return "reportStorageSizes"
            case .reportCategory(let i): return "reportCategory_\(i)"
            case .reportFolderSearch(let i, let f): return "reportFolder_\(i)_\(f)"
            case .followUps: return "followUps"
            case .followUpRead(let i): return "followUpRead_\(i)"
            case .cancelConfirm: return "cancelConfirm"
            }
        }
    }

    public let storageAdapters = IOSStorageAdapters()
    private let journal: IOSSessionJournal
    private let transport = IOSLanTlsTransportEngine()
    private let onboardingHttp = IOSOnboardingHttpServer()
    private lazy var listenerProxy = TransportListenerBridge(coordinator: self)

    private var qrTimerTask: Task<Void, Never>?
    private var sessionId: String = ""
    private var currentRevision: Int = 1
    private var useCable: Bool = false
    private var skippedPermissionKeys = Set<String>()
    private var activePermissionKey: String? = nil

    private var senderManifestItems: [TransferItemModel] = []
    private var discoveredItemsOrder: [String] = []
    private var discoveredItemsById: [String: TransferItemModel] = [:]
    private var customSelectionById: [String: Bool] = [:]
    private var stagedFilesToVerify: [String: (url: URL, sha256Hex: String)] = [:]
    private var committedResults: [String: IOSDestinationVerifier.CommitResult] = [:]
    private var userMarkedFollowUps = Set<String>()
    private var transferStartDate = Date()
    private var lastValidReport: IOSReportModel? = nil
    private var pendingCableTicket: PairingTicket? = nil
    private var pendingDeepLinkQr: String? = nil
    private var pendingResumeSnapshot: ResumableReceiverSnapshot? = nil
    private var activeSenderSasCode: String? = nil
    private var backgroundTaskId: UIBackgroundTaskIdentifier = .invalid
    private var autoPausedForBackground: Bool = false
    private let commitGate = CommitSerialGate()

    public init() {
        let dbPath = storageAdapters.appSupportDirectory.appendingPathComponent("movelook_journal.sqlite").path
        self.journal = (try? IOSSessionJournal(databasePath: dbPath)) ?? (try! IOSSessionJournal(databasePath: ":memory:"))
        self.historyRows = journal.loadHistorySummaries()
        self.cleanableStagingBytes = storageAdapters.measureInactiveStagingBytes(activeSessionId: nil)
    }

    // MARK: - Idle Timer & Background Task Lifecycle

    private func updateIdleTimerAndBackgroundProtection() {
        let activeSession = (phase != .home && phase != .report)
        UIApplication.shared.isIdleTimerDisabled = activeSession

        let needsBgTask = (phase == .run || phase == .verify || phase == .sort)
        if needsBgTask && backgroundTaskId == .invalid {
            backgroundTaskId = UIApplication.shared.beginBackgroundTask(withName: "MoveLookActiveTransfer") { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    // Gracefully pause TLS stream before iOS freezes sockets on background task expiry
                    if self.phase == .run && !self.isPaused {
                        self.autoPausedForBackground = true
                        self.togglePauseResume()
                        self.postLocalCompletionNotification(
                            title: "Phiên chuyển đang tạm giữ",
                            body: "Mở lại MoveLook để tiếp tục chuyển dữ liệu."
                        )
                    }
                    self.endBackgroundTaskIfNeeded()
                }
            }
        } else if !needsBgTask {
            endBackgroundTaskIfNeeded()
        }
    }

    private func endBackgroundTaskIfNeeded() {
        if backgroundTaskId != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTaskId)
            backgroundTaskId = .invalid
        }
    }

    public func onAppEnteredBackground() {
        updateIdleTimerAndBackgroundProtection()
    }

    public func onAppBecameActive() {
        updateIdleTimerAndBackgroundProtection()
        if autoPausedForBackground {
            autoPausedForBackground = false
            if phase == .run && isPaused {
                togglePauseResume()
            }
        }
        if phase == .access, activePermissionKey != nil {
            Task { await advancePermissionsOrEnterPairing(autoPromptNotDetermined: false) }
        }
    }

    // MARK: - Role Entry & Sequential Real OS Permission Broker

    public func startSendFlow() {
        resetSessionWorkingState(newRole: .sender)
        senderPlatform = .ios
        receiverPlatform = .android
        Task { await advancePermissionsOrEnterPairing(autoPromptNotDetermined: true) }
    }

    public func startReceiveFlow() {
        resetSessionWorkingState(newRole: .receiver)
        senderPlatform = .android
        receiverPlatform = .ios
        Task { await advancePermissionsOrEnterPairing(autoPromptNotDetermined: true) }
    }

    private func resetSessionWorkingState(newRole: DeviceRole) {
        qrTimerTask?.cancel()
        onboardingHttp.stop()
        transport.setCableDiscoveryEnabled(false)
        transport.closeQuietly()
        storageAdapters.clearPickedCache()

        role = newRole
        useCable = false
        sessionId = "ml31-\(PairingTicket.generateRandomHex(byteCount: 12))"
        currentRevision = 1
        skippedPermissionKeys.removeAll()
        activePermissionKey = nil
        currentPermissionPrompt = nil
        pairingErrorCode = nil
        cableCheckedUnsupported = false
        cableSearching = false
        cableSasCode = nil
        cablePeerAwaitingSenderApproval = false
        pendingCableTicket = nil
        pendingDeepLinkQr = nil
        pendingResumeSnapshot = nil
        activeSenderSasCode = nil
        autoPausedForBackground = false
        stagedReadyCountBeforeLost = 0
        isPaused = false
        activeSheet = nil

        senderManifestItems.removeAll()
        discoveredItemsOrder.removeAll()
        discoveredItemsById.removeAll()
        customSelectionById.removeAll()
        stagedFilesToVerify.removeAll()
        committedResults.removeAll()
        userMarkedFollowUps.removeAll()
    }

    private func orderedPermissionKeys(for role: DeviceRole, useCable: Bool) -> [String] {
        var keys = [String]()
        if role == .receiver && !useCable {
            keys.append("cam")
        }
        keys.append("media")
        keys.append("people")
        keys.append("calendar")
        keys.append("notify")
        return keys
    }

    private func checkPermissionState(_ key: String, role: DeviceRole) async -> (granted: Bool, notDetermined: Bool) {
        switch key {
        case "cam":
            let st = AVCaptureDevice.authorizationStatus(for: .video)
            return (st == .authorized, st == .notDetermined)
        case "media":
            let level: PHAccessLevel = (role == .sender) ? .readWrite : .addOnly
            let rw = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if rw == .authorized || rw == .limited { return (true, false) }
            let st = PHPhotoLibrary.authorizationStatus(for: level)
            return (st == .authorized || st == .limited, st == .notDetermined)
        case "people":
            let st = CNContactStore.authorizationStatus(for: .contacts)
            return (st == .authorized || st.rawValue == 4, st == .notDetermined)
        case "calendar":
            let st = EKEventStore.authorizationStatus(for: .event)
            if #available(iOS 17.0, *) {
                let ok = (role == .sender) ? (st == .fullAccess) : (st == .fullAccess || st == .writeOnly)
                return (ok, st == .notDetermined)
            } else {
                return (st == .authorized, st == .notDetermined)
            }
        case "notify":
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            let ok = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            return (ok, settings.authorizationStatus == .notDetermined)
        default:
            return (true, false)
        }
    }

    private func requestSystemPermission(_ key: String, role: DeviceRole) async -> Bool {
        switch key {
        case "cam":
            return await AVCaptureDevice.requestAccess(for: .video)
        case "media":
            let level: PHAccessLevel = (role == .sender) ? .readWrite : .addOnly
            let st = await PHPhotoLibrary.requestAuthorization(for: level)
            return st == .authorized || st == .limited
        case "people":
            return (try? await CNContactStore().requestAccess(for: .contacts)) ?? false
        case "calendar":
            let store = EKEventStore()
            if #available(iOS 17.0, *) {
                return (try? await store.requestFullAccessToEvents()) ?? false
            } else {
                return await withCheckedContinuation { cont in
                    store.requestAccess(to: .event) { ok, _ in cont.resume(returning: ok) }
                }
            }
        case "notify":
            return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        default:
            return true
        }
    }

    private func buildDeniedPrompt(for key: String, role: DeviceRole, isBlocked: Bool) -> IOSPermissionPromptUi {
        switch key {
        case "cam":
            return IOSPermissionPromptUi(
                key: key,
                title: "Camera",
                deniedHeadline: "Không thể quét mã",
                description: isBlocked
                    ? "Mở Cài đặt, chọn MoveLook rồi bật quyền Camera."
                    : "Quét mã QR đang hiển thị trên máy gửi.",
                iconName: "video",
                isBlockedInSettings: isBlocked,
                canUseCableAlternative: true,
                isNotification: false
            )
        case "media":
            return IOSPermissionPromptUi(
                key: key,
                title: "Ảnh và video",
                deniedHeadline: role == .sender ? "Chưa thể đọc ảnh và video" : "Chưa thể lưu ảnh và video",
                description: isBlocked
                    ? "Mở Cài đặt, chọn MoveLook rồi bật quyền Ảnh."
                    : (role == .sender ? "Tìm ảnh và video để gửi sang máy nhận." : "Lưu ảnh và video đã nhận vào thư viện Ảnh."),
                iconName: "photo",
                isBlockedInSettings: isBlocked,
                canUseCableAlternative: false,
                isNotification: false
            )
        case "people":
            return IOSPermissionPromptUi(
                key: key,
                title: "Danh bạ",
                deniedHeadline: "Chưa thể chuyển danh bạ",
                description: isBlocked
                    ? "Mở Cài đặt, chọn MoveLook rồi bật quyền Danh bạ."
                    : (role == .sender ? "Đọc các liên hệ bạn muốn chuyển." : "Thêm các liên hệ đã chọn vào Danh bạ."),
                iconName: "user",
                isBlockedInSettings: isBlocked,
                canUseCableAlternative: false,
                isNotification: false
            )
        case "calendar":
            return IOSPermissionPromptUi(
                key: key,
                title: "Lịch",
                deniedHeadline: "Chưa thể chuyển lịch",
                description: isBlocked
                    ? "Mở Cài đặt, chọn MoveLook rồi bật quyền Lịch."
                    : (role == .sender ? "Đọc các sự kiện lịch bạn chọn để gửi." : "Thêm các sự kiện đã nhận vào Lịch."),
                iconName: "calendar",
                isBlockedInSettings: isBlocked,
                canUseCableAlternative: false,
                isNotification: false
            )
        default:
            return IOSPermissionPromptUi(
                key: key,
                title: "Thông báo",
                deniedHeadline: "Thông báo đang tắt",
                description: "Bạn vẫn có thể xem tiến độ trực tiếp trong MoveLook.",
                iconName: "bell",
                isBlockedInSettings: isBlocked,
                canUseCableAlternative: false,
                isNotification: true
            )
        }
    }

    private func advancePermissionsOrEnterPairing(autoPromptNotDetermined: Bool) async {
        let skipCam = useCable || (role == .receiver && pendingDeepLinkQr != nil)
        for key in orderedPermissionKeys(for: role, useCable: skipCam) {
            if skippedPermissionKeys.contains(key) { continue }
            let state = await checkPermissionState(key, role: role)
            if state.granted { continue }

            if state.notDetermined && autoPromptNotDetermined {
                let grantedNow = await requestSystemPermission(key, role: role)
                if grantedNow { continue }
                // On iOS, once denied, status is immediately .denied (requires Settings)
                if key == "notify" {
                    skippedPermissionKeys.insert("notify")
                    continue
                }
                activePermissionKey = key
                currentPermissionPrompt = buildDeniedPrompt(for: key, role: role, isBlocked: true)
                phase = .access
                return
            } else {
                if key == "notify" {
                    skippedPermissionKeys.insert("notify")
                    continue
                }
                activePermissionKey = key
                currentPermissionPrompt = buildDeniedPrompt(for: key, role: role, isBlocked: !state.notDetermined)
                phase = .access
                return
            }
        }

        activePermissionKey = nil
        currentPermissionPrompt = nil

        if role == .sender {
            await prepareSenderPairingSession()
        } else {
            if let deepLink = pendingDeepLinkQr {
                pendingDeepLinkQr = nil
                phase = .scan
                handleScannedQrPayload(deepLink)
                return
            }
            qrScannerEpoch += 1
            phase = useCable ? .cable : .scan
        }
    }

    public func onPermissionPrimaryAction() {
        guard let key = activePermissionKey else { return }
        Task {
            let state = await checkPermissionState(key, role: role)
            if state.granted {
                await advancePermissionsOrEnterPairing(autoPromptNotDetermined: true)
            } else if state.notDetermined {
                _ = await requestSystemPermission(key, role: role)
                await advancePermissionsOrEnterPairing(autoPromptNotDetermined: true)
            } else {
                openSystemSettings()
            }
        }
    }

    public func onPermissionSecondaryAction() {
        guard let key = activePermissionKey else { return }
        if key == "cam" {
            // Enable Cable mode and continue requesting destination write permissions (Photos, Contacts, Calendar)!
            useCable = true
            pendingCableTicket = nil
            activePermissionKey = nil
            currentPermissionPrompt = nil
            Task { await advancePermissionsOrEnterPairing(autoPromptNotDetermined: true) }
            return
        }
        skippedPermissionKeys.insert(key)
        activePermissionKey = nil
        Task { await advancePermissionsOrEnterPairing(autoPromptNotDetermined: true) }
    }

    public func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    // MARK: - User-Picked Additional Files on Sender

    public func onUserPickedFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let coordinator = self
        Task.detached(priority: .userInitiated) {
            _ = coordinator.storageAdapters.addUserPickedURLs(urls)
            await MainActor.run {
                if coordinator.role == .sender && (coordinator.phase == .pair || coordinator.phase == .cable) {
                    Task { await coordinator.prepareSenderPairingSession() }
                }
            }
        }
    }

    // MARK: - Sender Server Setup, QR Generation & 120s Countdown

    public func prepareSenderPairingSession() async {
        qrTimerTask?.cancel()
        sessionId = "ml31-\(PairingTicket.generateRandomHex(byteCount: 12))"
        let sidCopy = sessionId
        let deviceName = localDeviceName
        let skipMedia = skippedPermissionKeys.contains("media")
        let skipContacts = skippedPermissionKeys.contains("people")
        let skipCalendar = skippedPermissionKeys.contains("calendar")
        let adapters = storageAdapters

        // Start permitted resource discovery in parallel so TLS server & QR code display in < 80ms even on 50,000+ photos!
        let scanTask = Task.detached(priority: .userInitiated) {
            adapters.scanPermittedResources(
                skipMedia: skipMedia,
                skipContacts: skipContacts,
                skipCalendar: skipCalendar
            )
        }
        Task { @MainActor [weak self] in
            let scanned = await scanTask.value
            guard let self, self.sessionId == sidCopy else { return }
            self.senderManifestItems = scanned
            self.selectedItemCount = scanned.filter { $0.category != .apps }.count
        }

        let httpPort: UInt16 = await withCheckedContinuation { cont in
            onboardingHttp.start(senderName: deviceName) { port in
                cont.resume(returning: port)
            }
        }

        transport.setCableDiscoveryEnabled(useCable)
        let eng = transport
        let proxy = listenerProxy
        do {
            let ticket: PairingTicket = try await Task.detached(priority: .userInitiated) { [weak self] in
                try eng.startSenderServer(
                    sessionId: sidCopy,
                    senderName: deviceName,
                    senderPlatform: .ios,
                    onboardHttpPort: httpPort,
                    manifestProvider: { [weak self] in
                        let scanned = await scanTask.value
                        await MainActor.run {
                            if let self, self.sessionId == sidCopy {
                                self.senderManifestItems = scanned
                                self.selectedItemCount = scanned.filter { $0.category != .apps }.count
                            }
                        }
                        return scanned
                    },
                    sourceFileProvider: { item in
                        try await adapters.prepareSourceFileForStreaming(item: item, sessionId: sidCopy)
                    },
                    listener: proxy
                )
            }.value
            let sas = PairingTicket.computeSasCode6Digits(certSha256Hex: ticket.certSha256Hex, sessionId: ticket.sessionId)
            activeSenderSasCode = sas
            qrPayloadString = ticket.encodeQrString()
            qrSecondsRemaining = 120
            pairingErrorCode = nil
            cableCheckedUnsupported = false
            cableSearching = false
            cablePeerAwaitingSenderApproval = false
            cableSasCode = useCable ? sas : nil
            phase = useCable ? .cable : .pair
            startQrCountdown(for: sidCopy)
        } catch {
            scanTask.cancel()
            let nsErr = error as NSError
            if nsErr.code == 21 || nsErr.localizedDescription == "NO_NETWORK" {
                pairingErrorCode = "NO_NETWORK"
            } else {
                pairingErrorCode = "LINK_LOST"
            }
            phase = .pair
        }
    }

    private func startQrCountdown(for expectedSid: String) {
        qrTimerTask?.cancel()
        qrTimerTask = Task {
            while !Task.isCancelled && qrSecondsRemaining > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                guard sessionId == expectedSid,
                      role == .sender,
                      (phase == .pair || phase == .cable),
                      !cablePeerAwaitingSenderApproval else {
                    return
                }
                qrSecondsRemaining -= 1
                if qrSecondsRemaining <= 0 {
                    transport.setCableDiscoveryEnabled(false)
                    transport.closeQuietly()
                    onboardingHttp.stop()
                    cableSasCode = nil
                    phase = .pair
                    return
                }
            }
        }
    }

    // MARK: - USB Cable Pairing & K06 6-Digit SAS Verification

    private func itemSignature(_ item: TransferItemModel) -> String {
        "\(item.category.rawValue)|\(item.relativePath)|\(item.displayName)|\(item.sizeBytes)"
    }

    private func captureResumeSnapshotBeforeReconnect() {
        guard role == .receiver, !discoveredItemsById.isEmpty else { return }
        let selected = resolveSelectedItems()
        guard !selected.isEmpty else { return }
        var sigSet = Set<String>()
        var committedBySig = [String: IOSDestinationVerifier.CommitResult]()
        var partBySig = [String: URL]()
        for item in selected {
            let sig = itemSignature(item)
            sigSet.insert(sig)
            if let comm = committedResults[item.id], comm.success {
                committedBySig[sig] = comm
            } else {
                let partURL = storageAdapters.stagingFileURL(sessionId: sessionId, itemId: item.id)
                let partSize = ((try? FileManager.default.attributesOfItem(atPath: partURL.path)[.size]) as? NSNumber)?.int64Value ?? 0
                if partSize >= Int64(PairingTicket.defaultChunkSize) {
                    partBySig[sig] = partURL
                }
            }
        }
        pendingResumeSnapshot = ResumableReceiverSnapshot(
            previousSessionId: sessionId,
            preset: selectedPreset,
            selectedSignatures: sigSet,
            committedBySignature: committedBySig,
            partialPartURLsBySignature: partBySig,
            autoResumeRun: (progressPercent > 0 || !committedBySig.isEmpty || !partBySig.isEmpty)
        )
    }

    public func enterCableScreen() {
        if phase == .lost && role == .receiver {
            captureResumeSnapshotBeforeReconnect()
        }
        useCable = true
        pendingCableTicket = nil
        pairingErrorCode = nil
        cableCheckedUnsupported = false
        cableSearching = false
        cablePeerAwaitingSenderApproval = false

        if role == .sender {
            transport.setCableDiscoveryEnabled(true)
            if qrPayloadString.isEmpty || qrSecondsRemaining <= 0 {
                Task { await prepareSenderPairingSession() }
                return
            }
            cableSasCode = activeSenderSasCode
            phase = .cable
        } else {
            cableSasCode = nil
            phase = .cable
        }
    }

    public func handlePrimaryCableAction() {
        if phase != .cable {
            enterCableScreen()
            return
        }

        // Sender confirming K06 6-digit SAS match ("Trùng khớp · Cho phép")
        if role == .sender && cablePeerAwaitingSenderApproval {
            transport.resolveSenderCableSasApproval(true)
            cablePeerAwaitingSenderApproval = false
            return
        }

        // Receiver confirming K06 6-digit SAS match ("Trùng khớp · Kết nối")
        if role == .receiver, cableSasCode != nil, let ticket = pendingCableTicket {
            pendingCableTicket = nil
            connectReceiver(using: ticket, kind: .usb)
            return
        }

        if role == .sender {
            Task { await prepareSenderPairingSession() }
            return
        }

        // Receiver probing USB / direct interface for Sender
        guard !cableSearching else { return }
        cableSearching = true
        cableCheckedUnsupported = false
        cableSasCode = nil

        Task {
            let found = await IOSLanTlsTransportEngine.discoverSenderOverCableOrLink(timeoutMs: 3500)
            if let found, !found.isExpired() {
                pendingCableTicket = found
                peerName = found.senderName
                cableSasCode = PairingTicket.computeSasCode6Digits(certSha256Hex: found.certSha256Hex, sessionId: found.sessionId)
                cableSearching = false
                cableCheckedUnsupported = false
            } else {
                cableSearching = false
                cableCheckedUnsupported = true
                cableSasCode = nil
            }
        }
    }

    public func returnFromCableToQr() {
        let wasAwaitingApproval = (role == .sender && cablePeerAwaitingSenderApproval)
        if wasAwaitingApproval {
            transport.resolveSenderCableSasApproval(false)
        }
        useCable = false
        pendingCableTicket = nil
        cableCheckedUnsupported = false
        cableSearching = false
        cableSasCode = nil
        cablePeerAwaitingSenderApproval = false
        pairingErrorCode = nil
        transport.setCableDiscoveryEnabled(false)

        if role == .sender {
            if qrPayloadString.isEmpty || qrSecondsRemaining <= 0 || wasAwaitingApproval {
                Task { await prepareSenderPairingSession() }
            } else {
                phase = .pair
            }
        } else {
            let cam = AVCaptureDevice.authorizationStatus(for: .video)
            if cam == .authorized {
                qrScannerEpoch += 1
                phase = .scan
            } else {
                activePermissionKey = "cam"
                currentPermissionPrompt = buildDeniedPrompt(for: "cam", role: .receiver, isBlocked: cam != .notDetermined)
                phase = .access
            }
        }
    }

    public func retryQrScanOrRegenerate() {
        if phase == .lost && role == .receiver {
            captureResumeSnapshotBeforeReconnect()
        }
        pairingErrorCode = nil
        if phase == .lost && transportKind == .usb {
            enterCableScreen()
            return
        }
        if role == .sender {
            Task { await prepareSenderPairingSession() }
        } else {
            let cam = AVCaptureDevice.authorizationStatus(for: .video)
            if cam == .authorized {
                qrScannerEpoch += 1
                phase = .scan
            } else {
                activePermissionKey = "cam"
                currentPermissionPrompt = buildDeniedPrompt(for: "cam", role: .receiver, isBlocked: cam != .notDetermined)
                phase = .access
            }
        }
    }

    // MARK: - Receiver QR Handling & TLS Connection

    public func handleIncomingDeepLink(_ rawUrl: String) {
        guard let ticket = PairingTicket.parseQrString(rawUrl) else { return }
        resetSessionWorkingState(newRole: .receiver)
        senderPlatform = ticket.senderOs.caseInsensitiveCompare("iOS") == .orderedSame ? .ios : .android
        receiverPlatform = .ios
        if ticket.isExpired() {
            pairingErrorCode = "PAIR_EXPIRED"
            phase = .scan
            return
        }
        pendingDeepLinkQr = rawUrl
        Task { await advancePermissionsOrEnterPairing(autoPromptNotDetermined: true) }
    }

    public func handleScannedQrPayload(_ raw: String) {
        guard phase == .scan else { return }
        guard let ticket = PairingTicket.parseQrString(raw) else {
            pairingErrorCode = "PEER_MISMATCH"
            return
        }
        guard !ticket.isExpired() else {
            pairingErrorCode = "PAIR_EXPIRED"
            return
        }
        connectReceiver(using: ticket, kind: .lan)
    }

    private func connectReceiver(using ticket: PairingTicket, kind: TransportKind) {
        role = .receiver
        sessionId = ticket.sessionId
        peerName = ticket.senderName
        senderPlatform = ticket.senderOs.caseInsensitiveCompare("iOS") == .orderedSame ? .ios : .android
        receiverPlatform = .ios
        transportKind = kind
        pairingErrorCode = nil
        cableSasCode = nil
        cableSearching = false

        discoveredItemsOrder.removeAll()
        discoveredItemsById.removeAll()
        customSelectionById.removeAll()
        stagedFilesToVerify.removeAll()
        committedResults.removeAll()

        phase = .link
        let adapters = storageAdapters
        let jrnl = journal
        let sidCopy = ticket.sessionId

        transport.connectReceiverToSender(
            ticket: ticket,
            receiverName: localDeviceName,
            receiverPlatform: .ios,
            viaCable: (kind == .usb),
            stagingFileProvider: { itemId in
                adapters.stagingFileURL(sessionId: sidCopy, itemId: itemId)
            },
            onChunkDurableRecord: { rev, itemId, idx, off, len, digest in
                if len > 0 {
                    jrnl.recordDurableChunk(
                        sessionId: sidCopy,
                        revision: rev,
                        itemId: itemId,
                        chunkIdx: idx,
                        offsetBytes: off,
                        lengthBytes: len,
                        digest: digest
                    )
                }
            },
            listener: listenerProxy
        )
    }

    // MARK: - Selection, Custom Categories, Single-Item Picker & Review Plan

    public func applyPreset(_ preset: DataPreset) {
        if preset == .custom {
            selectedPreset = .custom
            customTab = .all
            recomputePlanMetrics()
            phase = .custom
            return
        }
        selectedPreset = preset
        recomputePlanMetrics()
        phase = .pick
    }

    public func returnFromCustomToPick() {
        recomputePlanMetrics()
        phase = .pick
    }

    public func toggleSelectAllEligible() {
        let allOn = discoveredItemsOrder.allSatisfy { customSelectionById[$0] != false }
        let next = !allOn
        for id in discoveredItemsOrder {
            customSelectionById[id] = next
        }
        selectedPreset = .custom
        recomputePlanMetrics()
    }

    public func toggleCategory(_ cat: DataCategory) {
        let catIds = discoveredItemsOrder.filter { discoveredItemsById[$0]?.category == cat }
        let allOn = catIds.allSatisfy { customSelectionById[$0] != false }
        let next = !allOn
        for id in catIds {
            customSelectionById[id] = next
        }
        selectedPreset = .custom
        recomputePlanMetrics()
    }

    public func openCategoryItems(_ cat: DataCategory) {
        selectedPreset = .custom
        activeCategory = cat
        recomputePlanMetrics()
        phase = .items
    }

    public func toggleSingleItem(_ itemId: String) {
        let cur = customSelectionById[itemId] != false
        customSelectionById[itemId] = !cur
        selectedPreset = .custom
        recomputePlanMetrics()
    }

    public func toggleAllInActiveCategory() {
        toggleCategory(activeCategory)
    }

    public func proceedToReview() {
        guard selectedItemCount > 0 || selectedAppCount > 0 else { return }
        insufficientStorageShortfallMb = 0
        recomputePlanMetrics()
        phase = .review
    }

    public func backFromReview() {
        phase = (selectedPreset == .custom) ? .custom : .pick
    }

    private func resolveSelectedItems() -> [TransferItemModel] {
        let all = discoveredItemsOrder.compactMap { discoveredItemsById[$0] }
        switch selectedPreset {
        case .all:
            return all
        case .basic:
            return all.filter { $0.category.basicIncluded }
        case .custom:
            return all.filter { customSelectionById[$0.id] != false }
        }
    }

    private func recomputePlanMetrics() {
        var built = [IOSCategoryGroup]()
        for cat in DataCategory.allCases {
            let items = discoveredItemsOrder.compactMap { discoveredItemsById[$0] }.filter { $0.category == cat }
            if items.isEmpty { continue }
            let mapped = items.map { item -> TransferItemModel in
                var copy = item
                switch selectedPreset {
                case .all: copy.selected = true
                case .basic: copy.selected = cat.basicIncluded
                case .custom: copy.selected = (customSelectionById[item.id] != false)
                }
                return copy
            }
            let selected = mapped.filter(\.selected)
            let totalMb = Double(mapped.reduce(0) { $0 + $1.sizeBytes }) / 1_000_000.0
            let selMb = Double(selected.reduce(0) { $0 + $1.sizeBytes }) / 1_000_000.0
            built.append(IOSCategoryGroup(
                category: cat,
                totalCount: mapped.count,
                selectedCount: selected.count,
                totalSizeMb: totalMb,
                selectedSizeMb: selMb,
                items: mapped
            ))
        }
        categories = built

        let nonApps = built.filter { $0.category != .apps }
        selectedItemCount = nonApps.reduce(0) { $0 + $1.selectedCount }
        selectedAppCount = built.first(where: { $0.category == .apps })?.selectedCount ?? 0
        selectedTotalSizeMb = nonApps.reduce(0.0) { $0 + $1.selectedSizeMb }

        let priorityOrder: [DataCategory] = [
            .contacts, .calendar, .notes, .wallpaper, .documents, .recordings, .music, .photos, .videos
        ]
        priorityGroupsSummary = nonApps
            .filter { $0.selectedCount > 0 }
            .sorted { (priorityOrder.firstIndex(of: $0.category) ?? 99) < (priorityOrder.firstIndex(of: $1.category) ?? 99) }
            .prefix(3)
            .map { $0.category.titleVi.lowercased() }
            .joined(separator: ", ")

        if selectedTotalSizeMb > 0 {
            estimatedSeconds = max(1, Int(ceil(selectedTotalSizeMb / 28.0 + Double(selectedItemCount) * 0.008)))
        } else {
            estimatedSeconds = nil
        }
    }

    // MARK: - Approve Plan, Live Transfer, Verify, Commit & Report V31

    public func approvePlanAndStartTransfer() {
        let selected = resolveSelectedItems()
        let binaryItems = selected.filter { $0.category != .apps }

        let remainingBinary = binaryItems.filter { committedResults[$0.id]?.success != true }
        let priorCommittedBinary = binaryItems.filter { committedResults[$0.id]?.success == true }
        let priorCommittedBytes = priorCommittedBinary.reduce(Int64(0)) { acc, item in
            acc + (committedResults[item.id]?.verifiedBytes ?? item.sizeBytes)
        }
        var priorCategoryDone = [DataCategory: Int]()
        for item in priorCommittedBinary {
            priorCategoryDone[item.category, default: 0] += 1
        }

        // Compute 256 KiB-aligned chunk resume offsets from partial .part files on disk
        var resumeOffsets = [String: Int64]()
        var alreadyStagedPrefixBytes: Int64 = 0
        let chunkSz = Int64(PairingTicket.defaultChunkSize)
        for item in remainingBinary {
            let partURL = storageAdapters.stagingFileURL(sessionId: sessionId, itemId: item.id)
            let partLen = ((try? FileManager.default.attributesOfItem(atPath: partURL.path)[.size]) as? NSNumber)?.int64Value ?? 0
            let aligned = (partLen / chunkSz) * chunkSz
            if aligned >= chunkSz && aligned < item.sizeBytes {
                resumeOffsets[item.id] = aligned
                alreadyStagedPrefixBytes += aligned
            }
        }

        // Pipelined per-item background commitment deletes each .part file right after commit,
        // so peak extra disk headroom is at most 1 in-flight item (capped at 64 MiB) + 16 MiB!
        let remainingDestinationBytes = max(Int64(0), remainingBinary.reduce(Int64(0)) { $0 + $1.sizeBytes } - alreadyStagedPrefixBytes)
        let maxSingleHeadroom = min(remainingBinary.map(\.sizeBytes).max() ?? 0, Int64(64 * 1024 * 1024))
        let neededDiskBytes = remainingDestinationBytes + maxSingleHeadroom + Int64(16 * 1024 * 1024)
        let availBytes = storageAdapters.availableStorageBytes()
        if remainingDestinationBytes > 0 && availBytes > 0 && availBytes < neededDiskBytes {
            let shortfall = Double(neededDiskBytes - availBytes) / 1_000_000.0
            insufficientStorageShortfallMb = max(1.0, shortfall)
            return
        }

        currentRevision += 1
        if priorCommittedBinary.isEmpty {
            transferStartDate = Date()
        }
        insufficientStorageShortfallMb = 0
        isPaused = false
        autoPausedForBackground = false

        try? journal.upsertSession(
            id: sessionId,
            role: "receive",
            peerRef: peerName.isEmpty ? "peer" : peerName,
            phase: "run",
            revision: currentRevision
        )
        for item in binaryItems {
            journal.registerPlannedItem(
                sessionId: sessionId,
                revision: currentRevision,
                itemId: item.id,
                kind: item.category.iconName,
                sourceRef: item.id,
                expectedBytes: item.sizeBytes
            )
            if let prior = committedResults[item.id], prior.success {
                journal.markItemVerified(
                    sessionId: sessionId,
                    revision: currentRevision,
                    itemId: item.id,
                    targetRef: prior.targetReference,
                    verifiedProofRef: "sha256:\(prior.readBackSha256Hex)",
                    actualBytes: prior.verifiedBytes,
                    isExistingDuplicate: prior.isExistingDuplicate
                )
            }
        }

        let totalAllBytes = binaryItems.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let initialAckedBytes = priorCommittedBytes + alreadyStagedPrefixBytes
        let initialFrac = totalAllBytes > 0 ? min(1.0, max(0.0, Double(initialAckedBytes) / Double(totalAllBytes))) : 0.0
        let initialPct = totalAllBytes > initialAckedBytes ? min(99, Int(floor(initialFrac * 100.0))) : 0
        let firstCat = remainingBinary.first?.category ?? binaryItems.first?.category ?? .photos
        let firstTotal = binaryItems.filter { $0.category == firstCat }.count
        let firstDone = priorCategoryDone[firstCat] ?? 0

        progressPercent = initialPct
        transferTitle = "Đang nhận"
        transferSpeedEta = "Đang đo tốc độ truyền"
        activeGroupTitle = firstCat.titleVi
        activeGroupProgressText = "\(ViFormatters.formatCount(firstDone)) / \(ViFormatters.formatCount(firstTotal))"
        activeGroupFraction = initialFrac
        bytesProgressText = "\(ViFormatters.formatBytes(initialAckedBytes)) / \(ViFormatters.formatBytes(totalAllBytes))"
        readyStagedText = "\(ViFormatters.formatCount(priorCommittedBinary.count)) mục đã lưu tạm"
        phase = .run

        let remainingSelectedForWire = selected.filter {
            $0.category == .apps || committedResults[$0.id]?.success != true
        }

        transport.sendApprovedPlanFromReceiver(
            sessionId: sessionId,
            revision: currentRevision,
            selectedIds: remainingSelectedForWire.map(\.id),
            resumeOffsets: resumeOffsets,
            priorCommittedBytes: priorCommittedBytes,
            priorCommittedCount: priorCommittedBinary.count,
            priorCategoryDone: priorCategoryDone
        )
    }

    public func togglePauseResume() {
        let next = !isPaused
        isPaused = next
        transport.setPaused(sessionId: sessionId, revision: currentRevision, paused: next)
        if next {
            transferSpeedEta = "Tiến độ đã được giữ"
        }
    }

    public func requestCancelConfirmation() {
        activeSheet = .cancelConfirm
    }

    public func cancelSessionAndReturnHome() {
        qrTimerTask?.cancel()
        onboardingHttp.stop()
        transport.setCableDiscoveryEnabled(false)
        transport.cancelActiveSession(sessionId: sessionId, revision: currentRevision)
        storageAdapters.clearPickedCache()
        senderManifestItems.removeAll()
        pendingCableTicket = nil
        pendingDeepLinkQr = nil
        let prevResumeSid = pendingResumeSnapshot?.previousSessionId
        pendingResumeSnapshot = nil
        autoPausedForBackground = false
        let sidCopy = sessionId
        let adapters = storageAdapters
        activeSheet = nil
        isPaused = false
        cableCheckedUnsupported = false
        cableSearching = false
        cableSasCode = nil
        cablePeerAwaitingSenderApproval = false
        phase = .home

        Task.detached(priority: .utility) {
            if !sidCopy.isEmpty {
                try? FileManager.default.removeItem(at: adapters.stagingDirectory(for: sidCopy))
            }
            if let prevResumeSid, !prevResumeSid.isEmpty, prevResumeSid != sidCopy {
                try? FileManager.default.removeItem(at: adapters.stagingDirectory(for: prevResumeSid))
            }
            let rem = adapters.measureInactiveStagingBytes(activeSessionId: nil)
            await MainActor.run {
                self.cleanableStagingBytes = rem
            }
        }
    }

    public func commitStagedItemsAfterDisconnect() {
        guard !stagedFilesToVerify.isEmpty || !committedResults.isEmpty else { return }
        Task { await runReceiverVerifyAndCommitPipeline(revision: currentRevision) }
    }

    fileprivate func runReceiverVerifyAndCommitPipeline(revision: Int) async {
        let sidSnapshot = sessionId
        let selected = resolveSelectedItems()
        let binaryItems = selected.filter { $0.category != .apps }
        let totalCount = binaryItems.count
        let totalBytes = binaryItems.reduce(Int64(0)) { $0 + $1.sizeBytes }

        phase = .verify
        transferTitle = "Đang kiểm tra"
        progressPercent = 99
        transferSpeedEta = "Giữ hai máy kết nối"
        activeGroupTitle = "Đã kiểm tra"
        activeGroupProgressText = "0 / \(ViFormatters.formatCount(totalCount))"
        activeGroupFraction = totalCount == 0 ? 1.0 : 0.0
        bytesProgressText = "\(ViFormatters.formatBytes(totalBytes)) / \(ViFormatters.formatBytes(totalBytes))"

        // Synchronize with pipelined per-item background commitment worker so zero items race
        await commitGate.acquire()
        guard sessionId == sidSnapshot else {
            await commitGate.release()
            return
        }

        var allStagedIntact = true
        for (idx, item) in binaryItems.enumerated() {
            let alreadyOk = committedResults[item.id]?.success == true
            let priorFail = committedResults[item.id].flatMap { $0.success ? nil : $0 }
            if !alreadyOk && priorFail == nil {
                if let staged = stagedFilesToVerify[item.id],
                   let (sha, _) = try? IOSDestinationVerifier.sha256Hex(of: staged.url),
                   sha.lowercased() == staged.sha256Hex.lowercased() {
                    // intact
                } else {
                    allStagedIntact = false
                }
            }
            let done = idx + 1
            let frac = totalCount > 0 ? Double(done) / Double(totalCount) : 1.0
            progressPercent = min(100, max(0, Int((frac * 100.0).rounded())))
            activeGroupProgressText = "\(ViFormatters.formatCount(done)) / \(ViFormatters.formatCount(totalCount))"
            activeGroupFraction = frac
        }

        // Always release Sender before entering offline destination commitment ("Có thể ngắt kết nối máy gửi")
        transport.sendSourceReleaseFromReceiver(
            sessionId: sidSnapshot,
            revision: revision,
            verifiedAll: allStagedIntact
        )

        let alreadyCommittedCount = binaryItems.filter { committedResults[$0.id]?.success == true }.count
        phase = .sort
        organizeCountText = "\(ViFormatters.formatCount(alreadyCommittedCount)) / \(ViFormatters.formatCount(totalCount))"
        organizeSubtitle = "Đang lưu vào thiết bị"
        organizeFraction = totalCount > 0 ? Double(alreadyCommittedCount) / Double(totalCount) : 1.0

        let adapters = storageAdapters
        for (idx, item) in binaryItems.enumerated() {
            let res: IOSDestinationVerifier.CommitResult
            if let existingOk = committedResults[item.id], existingOk.success {
                res = existingOk
            } else if let priorFail = committedResults[item.id], !priorFail.success, stagedFilesToVerify[item.id] == nil {
                res = priorFail
            } else if let staged = stagedFilesToVerify[item.id], FileManager.default.fileExists(atPath: staged.url.path) {
                let itemSnap = item
                res = await Task.detached(priority: .userInitiated) {
                    await adapters.commitStagedItemAndVerify(
                        item: itemSnap,
                        stagedURL: staged.url,
                        expectedSha256Hex: staged.sha256Hex
                    )
                }.value
            } else {
                res = IOSDestinationVerifier.CommitResult(
                    success: false,
                    isExistingDuplicate: false,
                    destinationURL: nil,
                    actualFolder: item.category.destinationLabel(receiver: .ios),
                    verifiedBytes: 0,
                    readBackSha256Hex: "",
                    errorCode: "HASH_MISMATCH"
                )
            }

            committedResults[item.id] = res
            if res.success {
                stagedFilesToVerify.removeValue(forKey: item.id)
                journal.markItemVerified(
                    sessionId: sidSnapshot,
                    revision: revision,
                    itemId: item.id,
                    targetRef: res.targetReference,
                    verifiedProofRef: "sha256:\(res.readBackSha256Hex)",
                    actualBytes: res.verifiedBytes,
                    isExistingDuplicate: res.isExistingDuplicate
                )
            } else {
                journal.markItemFailed(
                    sessionId: sidSnapshot,
                    revision: revision,
                    itemId: item.id,
                    reasonCode: res.errorCode ?? "WRITE_DENIED"
                )
            }

            let done = idx + 1
            organizeCountText = "\(ViFormatters.formatCount(done)) / \(ViFormatters.formatCount(totalCount))"
            organizeSubtitle = res.actualFolder.isEmpty ? item.category.destinationLabel(receiver: .ios) : res.actualFolder
            organizeFraction = totalCount > 0 ? Double(done) / Double(totalCount) : 1.0
        }

        await commitGate.release()
        finalizeReceiverReport()
    }

    public func retryFailedItemsFromReport() {
        let selected = resolveSelectedItems()
        let failedIds = committedResults.filter { !$0.value.success }.map(\.key)
        if failedIds.isEmpty {
            if let firstApp = report?.appReceipts.first {
                openAppInAppStore(appName: firstApp.name)
            }
            return
        }

        activeSheet = nil
        phase = .sort
        organizeSubtitle = "Đang thử lưu lại"

        Task {
            for id in failedIds {
                guard let item = selected.first(where: { $0.id == id }),
                      let staged = stagedFilesToVerify[id] else { continue }
                let res = await storageAdapters.commitStagedItemAndVerify(
                    item: item,
                    stagedURL: staged.url,
                    expectedSha256Hex: staged.sha256Hex
                )
                committedResults[id] = res
                if res.success {
                    stagedFilesToVerify.removeValue(forKey: id)
                    journal.markItemVerified(
                        sessionId: sessionId,
                        revision: currentRevision,
                        itemId: id,
                        targetRef: res.targetReference,
                        verifiedProofRef: "sha256:\(res.readBackSha256Hex)",
                        actualBytes: res.verifiedBytes,
                        isExistingDuplicate: res.isExistingDuplicate
                    )
                } else {
                    journal.markItemFailed(
                        sessionId: sessionId,
                        revision: currentRevision,
                        itemId: id,
                        reasonCode: res.errorCode ?? "WRITE_DENIED",
                        incrementRetry: true
                    )
                }
            }
            finalizeReceiverReport()
        }
    }

    public func openAppInAppStore(appName: String) {
        let encoded = appName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? appName
        if let url = URL(string: "itms-apps://itunes.apple.com/search?term=\(encoded)") {
            UIApplication.shared.open(url)
        } else if let web = URL(string: "https://apps.apple.com/vn/iphone/search?term=\(encoded)") {
            UIApplication.shared.open(web)
        }
    }

    private func finalizeReceiverReport() {
        let selected = resolveSelectedItems()
        let binaryItems = selected.filter { $0.category != .apps }
        let appItems = selected.filter { $0.category == .apps }
        let elapsedSec = max(1, Int(Date().timeIntervalSince(transferStartDate).rounded()))

        let totals = journal.readTotals(sessionId: sessionId)
        let savedNewCount = totals?.saved ?? committedResults.values.filter { $0.success && !$0.isExistingDuplicate }.count
        let existingCount = totals?.existingCount ?? committedResults.values.filter { $0.success && $0.isExistingDuplicate }.count
        let okTotalCount = savedNewCount + existingCount
        let newSavedBytes = committedResults.values
            .filter { $0.success && !$0.isExistingDuplicate }
            .reduce(Int64(0)) { $0 + $1.verifiedBytes }
        let newSavedMb = Double(newSavedBytes) / 1_000_000.0

        let appReceipts = appItems.map { app in
            IOSReportAppReceipt(
                id: app.id,
                name: app.displayName,
                packageName: app.packageName,
                statusText: "Tìm trên App Store"
            )
        }

        var catRows = [IOSReportCategoryRow]()
        for cat in DataCategory.allCases where cat != .apps {
            let catList = binaryItems.filter { $0.category == cat }
            if catList.isEmpty { continue }
            var catSaved = 0
            var catExisting = 0
            var catBytes: Int64 = 0
            for item in catList {
                if let r = committedResults[item.id], r.success {
                    if r.isExistingDuplicate {
                        catExisting += 1
                    } else {
                        catSaved += 1
                        catBytes += r.verifiedBytes
                    }
                }
            }
            let catOk = catSaved + catExisting
            let catMb = Double(catBytes) / 1_000_000.0
            let detail: String
            if catOk < catList.count {
                detail = "Chưa đủ"
            } else if catSaved > 0 {
                detail = ViFormatters.formatReportAmountMb(catMb)
            } else {
                detail = "Có sẵn"
            }
            catRows.append(IOSReportCategoryRow(
                category: cat,
                okCount: catOk,
                totalCount: catList.count,
                savedNewCount: catSaved,
                existingCount: catExisting,
                savedNewSizeMb: catMb,
                rightAmountLabel: detail
            ))
        }
        if !appItems.isEmpty {
            catRows.append(IOSReportCategoryRow(
                category: .apps,
                okCount: 0,
                totalCount: appItems.count,
                savedNewCount: 0,
                existingCount: 0,
                savedNewSizeMb: 0,
                rightAmountLabel: "App Store"
            ))
        }
        catRows.sort { a, b in
            if a.isComplete != b.isComplete { return !a.isComplete }
            return a.category.rawValue < b.category.rawValue
        }

        let positiveCats = catRows
            .filter { $0.category != .apps && $0.savedNewSizeMb > 0 }
            .sorted { $0.savedNewSizeMb > $1.savedNewSizeMb }
        var storageSegments = [IOSReportStorageSegment]()
        for r in positiveCats.prefix(3) {
            storageSegments.append(IOSReportStorageSegment(
                id: "seg_\(r.category.rawValue)",
                categoryIndex: r.category.rawValue,
                label: r.category.titleVi,
                sizeMb: r.savedNewSizeMb,
                isOther: false
            ))
        }
        if positiveCats.count > 3 {
            let restMb = positiveCats.dropFirst(3).reduce(0.0) { $0 + $1.savedNewSizeMb }
            storageSegments.append(IOSReportStorageSegment(
                id: "seg_other",
                categoryIndex: -1,
                label: "Khác",
                sizeMb: restMb,
                isOther: true
            ))
        }

        var groupedFolders = [String: (cat: DataCategory, src: String, items: [TransferItemModel])]()
        var folderKeysOrder = [String]()
        for item in binaryItems {
            let src = item.relativePath.isEmpty ? item.category.destinationLabel(receiver: .ios) : item.relativePath
            let key = "\(item.category.rawValue)|\(src)"
            if groupedFolders[key] == nil {
                folderKeysOrder.append(key)
                groupedFolders[key] = (item.category, src, [item])
            } else {
                groupedFolders[key]?.items.append(item)
            }
        }
        var folderReceipts = [IOSReportFolderReceipt]()
        for (idx, key) in folderKeysOrder.enumerated() {
            guard let g = groupedFolders[key] else { continue }
            let okItems = g.items.filter { committedResults[$0.id]?.success == true }
            let dupCount = g.items.filter { committedResults[$0.id]?.isExistingDuplicate == true }.count
            let targetPath = okItems.compactMap { committedResults[$0.id]?.actualFolder }.first(where: { !$0.isEmpty })
                ?? g.cat.destinationLabel(receiver: .ios)
            let errReason = g.items.contains(where: { committedResults[$0.id]?.success != true }) ? "Chưa ghi được" : nil
            let urls = okItems.compactMap { committedResults[$0.id]?.destinationURL }
            folderReceipts.append(IOSReportFolderReceipt(
                id: idx,
                category: g.cat,
                sourcePath: g.src,
                targetPath: targetPath,
                verifiedCount: okItems.count,
                totalCount: g.items.count,
                duplicateCount: dupCount,
                errorReason: errReason,
                verifiedItemNames: okItems.map(\.displayName),
                fileURLs: urls
            ))
        }

        let failedItemsCount = max(0, binaryItems.count - okTotalCount)
        let isAppsOnly = binaryItems.isEmpty && !appItems.isEmpty
        let isComplete = failedItemsCount == 0 && appItems.isEmpty && !binaryItems.isEmpty
        let headline: String
        if isAppsOnly {
            headline = "Đang chờ cài đặt"
        } else if failedItemsCount == 0 && !binaryItems.isEmpty {
            headline = "Đã nhận dữ liệu"
        } else if okTotalCount > 0 {
            headline = "Đã nhận một phần"
        } else {
            headline = "Chưa nhận được dữ liệu"
        }

        var followUps = [IOSFollowUpTask]()
        if failedItemsCount > 0 {
            followUps.append(IOSFollowUpTask(
                id: "write",
                title: "Lưu tiếp \(ViFormatters.formatCount(failedItemsCount)) mục",
                why: "Một số mục chưa được ghi hoặc kiểm tra quyền xong.",
                steps: ["Kiểm tra bộ nhớ trống và quyền Ảnh / Danh bạ / Lịch trong Cài đặt, sau đó bấm Tiếp tục xử lý."],
                isRetryable: true,
                isStoreApps: false,
                markedDone: false
            ))
        }
        if !appReceipts.isEmpty {
            followUps.append(IOSFollowUpTask(
                id: "apps",
                title: "Tìm \(appReceipts.count) ứng dụng trên App Store",
                why: "iOS không cài gói APK từ hệ điều hành khác. Hãy tải phiên bản chính thức từ App Store.",
                steps: [
                    appReceipts.map(\.name).joined(separator: ", "),
                    "Mở App Store, kiểm tra đúng nhà phát triển và tải ứng dụng.",
                    "Mở ứng dụng sau khi cài để đăng nhập lại nếu cần."
                ],
                isRetryable: false,
                isStoreApps: true,
                markedDone: userMarkedFollowUps.contains("apps")
            ))
        }
        if binaryItems.contains(where: { $0.category == .wallpaper }) {
            followUps.append(IOSFollowUpTask(
                id: "wall",
                title: "Đặt lại hình nền",
                why: "Ảnh đã lưu vào thư viện Ảnh. iOS không cho ứng dụng tự đổi hình nền hệ thống.",
                steps: [
                    "Mở ứng dụng Ảnh và chọn tấm hình nền vừa nhận.",
                    "Bấm nút Chia sẻ → Dùng làm hình nền.",
                    "Căn chỉnh và chọn Đặt cho Màn hình khóa hoặc Màn hình chính."
                ],
                isRetryable: false,
                isStoreApps: false,
                markedDone: userMarkedFollowUps.contains("wall")
            ))
        }

        let builtReport = IOSReportModel(
            sessionId: sessionId,
            senderName: peerName.isEmpty ? "Thiết bị gửi" : peerName,
            receiverName: localDeviceName,
            durationText: ViFormatters.formatDurationSeconds(elapsedSec),
            isComplete: failedItemsCount == 0 && !isAppsOnly && !binaryItems.isEmpty,
            isAppsOnly: isAppsOnly,
            headline: headline,
            newSavedSizeMb: newSavedMb,
            newSavedCount: savedNewCount,
            existingCount: existingCount,
            totalCheckedCount: okTotalCount,
            totalPlannedCount: binaryItems.count,
            plannedAppsCount: appItems.count,
            storageSegments: storageSegments,
            categoryRows: catRows,
            folderReceipts: folderReceipts,
            appReceipts: appReceipts,
            followUpTasks: followUps,
            hasRecoverableBlock: failedItemsCount > 0,
            sentTotalSizeMb: newSavedMb
        )

        lastValidReport = builtReport
        report = builtReport
        reportExpandedAllRows = false
        journal.saveHistorySummary(
            sessionId: sessionId,
            role: .receiver,
            peerName: builtReport.senderName,
            savedBytes: newSavedBytes,
            savedCount: savedNewCount,
            existingCount: existingCount,
            failedCount: failedItemsCount,
            headline: headline
        )
        historyRows = journal.loadHistorySummaries()
        postLocalCompletionNotification(title: headline, body: "Mở MoveLook để xem kết quả.")
        phase = .report
    }

    public func toggleFollowUpUserNote(_ index: Int) {
        guard var rep = report, rep.followUpTasks.indices.contains(index) else { return }
        let id = rep.followUpTasks[index].id
        if userMarkedFollowUps.contains(id) {
            userMarkedFollowUps.remove(id)
        } else {
            userMarkedFollowUps.insert(id)
        }
        for i in rep.followUpTasks.indices where !rep.followUpTasks[i].isRetryable {
            rep.followUpTasks[i].markedDone = userMarkedFollowUps.contains(rep.followUpTasks[i].id)
        }
        report = rep
        activeSheet = .followUps
    }

    public func finishAndCloseReport() {
        if let rep = report {
            lastValidReport = rep
        }
        onboardingHttp.stop()
        transport.closeQuietly()
        storageAdapters.clearPickedCache()
        senderManifestItems.removeAll()
        activeSheet = nil
        reportExpandedAllRows = false
        historyRows = journal.loadHistorySummaries()
        cleanableStagingBytes = storageAdapters.measureInactiveStagingBytes(activeSessionId: nil)
        phase = .home
    }

    public func reopenHistoryEntry(_ row: IOSSessionJournal.HistoryRow? = nil) {
        if let prev = lastValidReport, (row == nil || prev.sessionId == row?.sessionId) {
            role = row?.role ?? .receiver
            report = prev
            activeSheet = nil
            phase = .report
            return
        }
        guard let row else { return }
        let savedMb = Double(row.savedBytes) / 1_000_000.0
        let checked = row.savedCount + row.existingCount
        let planned = checked + row.failedCount
        report = IOSReportModel(
            sessionId: row.sessionId,
            senderName: row.role == .receiver ? (row.peerName.isEmpty ? "Thiết bị gửi" : row.peerName) : localDeviceName,
            receiverName: row.role == .sender ? (row.peerName.isEmpty ? "Thiết bị nhận" : row.peerName) : localDeviceName,
            durationText: row.dateLabel,
            isComplete: row.failedCount == 0,
            isAppsOnly: false,
            headline: row.headline,
            newSavedSizeMb: savedMb,
            newSavedCount: row.savedCount,
            existingCount: row.existingCount,
            totalCheckedCount: checked,
            totalPlannedCount: planned,
            plannedAppsCount: 0,
            storageSegments: [],
            categoryRows: [],
            folderReceipts: [],
            appReceipts: [],
            followUpTasks: [],
            hasRecoverableBlock: false,
            sentTotalSizeMb: savedMb
        )
        role = row.role
        activeSheet = nil
        phase = .report
    }

    public func clearSavedHistory() {
        lastValidReport = nil
        journal.clearHistorySummaries()
        historyRows = []
        activeSheet = .history
    }

    public func cleanInactiveStagingFiles() {
        let activeSid = (phase == .run || phase == .verify || phase == .sort) ? sessionId : nil
        storageAdapters.cleanInactiveStaging(activeSessionId: activeSid)
        cleanableStagingBytes = storageAdapters.measureInactiveStagingBytes(activeSessionId: activeSid)
        activeSheet = .privacy
    }

    private func postLocalCompletionNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: "movelook_done_\(sessionId)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    // MARK: - QR Image Renderer

    public static func generateQRCodeImage(from payload: String) -> UIImage? {
        guard !payload.isEmpty else { return nil }
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let transformed = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgimg = context.createCGImage(transformed, from: transformed.extent) else { return nil }
        return UIImage(cgImage: cgimg)
    }

    // MARK: - 14 OS Limitations Catalog (Matching Android LimitationsCatalog.kt & docs/06-MANUAL.md)

    public var limitationsList: [IOSLimitationItem] {
        let sameOs = (senderPlatform == receiverPlatform)
        let dstAndroid = (receiverPlatform == .android)
        return [
            IOSLimitationItem(
                index: 0,
                title: "Màn hình chính",
                iconName: "phone",
                shortWhy: sameOs ? "Cần công cụ hệ thống" : "Cần tự sắp xếp",
                detailedReason: sameOs
                    ? "Cùng hệ điều hành chưa đủ để MoveLook áp dụng bố cục. Cần quy trình khôi phục của hệ thống."
                    : "MoveLook không đọc được vị trí từng biểu tượng trên máy gửi.",
                manualSteps: [
                    "Chụp từng trang màn hình chính trên máy gửi.",
                    "Trên máy nhận, nhấn giữ và kéo từng biểu tượng đến vị trí tương ứng."
                ]
            ),
            IOSLimitationItem(
                index: 1,
                title: "Widget",
                iconName: "phone",
                shortWhy: "Không tương thích",
                detailedReason: "Widget phụ thuộc ứng dụng và trình khởi chạy trên máy nhận.",
                manualSteps: [
                    "Cài ứng dụng đi kèm tiện ích.",
                    "Nhấn giữ vùng trống trên màn hình chính, tìm mục thêm tiện ích.",
                    "Chọn kích thước và đặt vào vị trí mong muốn."
                ]
            ),
            IOSLimitationItem(
                index: 2,
                title: "Cài đặt hệ thống",
                iconName: "file",
                shortWhy: "Hệ thống quản lý",
                detailedReason: "MoveLook không được ghi toàn bộ tùy chỉnh hệ thống của điện thoại khác.",
                manualSteps: [
                    "Trên máy gửi, ghi lại cỡ chữ, âm thanh, chế độ tập trung và giao diện đang dùng.",
                    "Mở Cài đặt trên máy nhận, tìm từng mục để áp dụng lại."
                ]
            ),
            IOSLimitationItem(
                index: 3,
                title: "Mạng và mật khẩu Wi-Fi",
                iconName: "wifi",
                shortWhy: "Dữ liệu được bảo vệ",
                detailedReason: "MoveLook không đọc hay xuất mật khẩu đã lưu.",
                manualSteps: [
                    "Mở thông tin mạng trên máy đã kết nối.",
                    "Nếu có nút Chia sẻ Wi-Fi, dùng tính năng đó với máy nhận. Nếu không, nhập mật khẩu trực tiếp trên máy nhận."
                ]
            ),
            IOSLimitationItem(
                index: 4,
                title: "Tin nhắn SMS",
                iconName: "file",
                shortWhy: dstAndroid ? "Cần luồng nhập hợp lệ" : "Thiếu hỗ trợ hệ thống",
                detailedReason: dstAndroid
                    ? "Không có quyền nhập SMS trong phiên này. Kiểm tra công cụ thiết lập Android."
                    : "Cặp thiết bị này không có luồng nhập tin nhắn được cấp phép sau khi đã thiết lập máy.",
                manualSteps: [
                    "Kiểm tra công cụ chuyển dữ liệu chính thức khi thiết lập máy nhận.",
                    "Nếu máy đã thiết lập xong, kiểm tra lựa chọn đồng bộ của nhà cung cấp. Không xóa máy chỉ để thử lại."
                ]
            ),
            IOSLimitationItem(
                index: 5,
                title: "Nhật ký cuộc gọi",
                iconName: "phone",
                shortWhy: "Quyền hệ thống",
                detailedReason: "Phiên này không có quyền nhập lịch sử cuộc gọi vào máy nhận.",
                manualSteps: [
                    "Kiểm tra bản sao lưu do hệ điều hành hỗ trợ.",
                    "Nếu không có tùy chọn nhập, giữ lại lịch sử trên máy gửi."
                ]
            ),
            IOSLimitationItem(
                index: 6,
                title: "Dữ liệu trong ứng dụng",
                iconName: "file",
                shortWhy: "Vùng lưu trữ riêng",
                detailedReason: "Ứng dụng khác quản lý nội dung, phiên đăng nhập và bản sao lưu riêng của họ (Zalo, WhatsApp, ngân hàng).",
                manualSteps: [
                    "Mở ứng dụng trên máy gửi. Tìm Sao lưu, Đồng bộ hoặc Chuyển thiết bị.",
                    "Làm theo hướng dẫn riêng của ứng dụng. Kiểm tra nội dung trên máy nhận trước khi đăng xuất ở máy gửi."
                ]
            ),
            IOSLimitationItem(
                index: 7,
                title: "Thư mục bảo mật",
                iconName: "lock",
                shortWhy: "Vùng lưu trữ riêng",
                detailedReason: "Không thể rà soát nội dung bảo mật hoặc Album Bị ẩn của máy gửi từ phiên này.",
                manualSteps: [
                    "Mở vùng bảo mật bằng phương thức xác thực của thiết bị.",
                    "Chỉ dùng công cụ sao lưu hoặc chuyển được nhà sản xuất hỗ trợ."
                ]
            ),
            IOSLimitationItem(
                index: 8,
                title: "Thiết bị Bluetooth",
                iconName: "wifi",
                shortWhy: "Cần ghép lại",
                detailedReason: "Khóa ghép nối phụ kiện và đồng hồ không chuyển qua phiên này.",
                manualSteps: [
                    "Đưa phụ kiện vào chế độ ghép đôi.",
                    "Mở Bluetooth trên máy nhận, chọn đúng phụ kiện rồi xác nhận."
                ]
            ),
            IOSLimitationItem(
                index: 9,
                title: "Báo thức",
                iconName: "file",
                shortWhy: dstAndroid ? "Thiết lập có xác nhận" : "Không có đích ghi",
                detailedReason: "Không thể ghi trực tiếp vào ứng dụng Đồng hồ của máy nhận.",
                manualSteps: [
                    "Ghi lại giờ, các ngày lặp và âm báo.",
                    "Mở Đồng hồ trên máy nhận, tạo báo thức rồi kiểm tra lần đổ chuông tiếp theo."
                ]
            ),
            IOSLimitationItem(
                index: 10,
                title: "eSIM",
                iconName: "sim",
                shortWhy: "Nhà mạng quản lý",
                detailedReason: "Hồ sơ eSIM gắn với chip bảo mật thiết bị, không phải là tệp có thể sao chép.",
                manualSteps: [
                    "Kiểm tra nhà mạng có hỗ trợ chuyển nhanh eSIM trên cặp máy này không.",
                    "Dùng mục Thêm eSIM trong Cài đặt hoặc quét mã QR của nhà mạng. Kiểm tra nghe gọi trước khi gỡ cấu hình cũ."
                ]
            ),
            IOSLimitationItem(
                index: 11,
                title: "Mật khẩu và khóa đăng nhập",
                iconName: "key",
                shortWhy: "Dữ liệu được bảo vệ",
                detailedReason: "Không đọc mật khẩu Keychain, mã xác thực hay phiên đăng nhập tài khoản.",
                manualSteps: [
                    "Mở trình quản lý mật khẩu bạn đang sử dụng (iCloud Keychain / Google Password Manager).",
                    "Đăng nhập trên máy nhận và xác thực bằng phương thức chính thức."
                ]
            ),
            IOSLimitationItem(
                index: 12,
                title: "Ứng dụng không có bản phù hợp",
                iconName: "apps",
                shortWhy: sameOs ? "Chưa có bản tương thích" : "Không tương thích",
                detailedReason: sameOs
                    ? "Một gói ứng dụng không phù hợp phiên bản hệ điều hành của máy nhận."
                    : "iOS và Android dùng định dạng ứng dụng khác nhau. MoveLook đối chiếu danh sách để bạn tải bản chính thức từ App Store.",
                manualSteps: [
                    "Mở Việc cần làm ở cuối báo cáo để tìm đúng tên ứng dụng trên cửa hàng chính thức.",
                    "Nếu chưa hỗ trợ, tìm bản web chính thức hoặc xuất nội dung trên máy gửi."
                ]
            ),
            IOSLimitationItem(
                index: 13,
                title: "Video và nhạc được bảo vệ DRM",
                iconName: "video",
                shortWhy: "Nội dung có bản quyền",
                detailedReason: "Tệp tải ngoại tuyến bị giới hạn bởi giấy phép DRM của ứng dụng phát nhạc / video.",
                manualSteps: [
                    "Mở dịch vụ đã cung cấp nội dung trên máy nhận.",
                    "Đăng nhập đúng tài khoản và tải lại ngoại tuyến nếu giấy phép cho phép."
                ]
            )
        ]
    }

    // MARK: - Transport Listener Bridge (Background -> @MainActor Serialized)

    private final class TransportListenerBridge: IOSLanTransportListener, @unchecked Sendable {
        weak var coordinator: IOSSessionCoordinator?

        init(coordinator: IOSSessionCoordinator) {
            self.coordinator = coordinator
        }

        func onCableSasConfirmationNeededOnSender(peerName: String, sasCode: String) {
            Task { @MainActor [weak coordinator] in
                guard let c = coordinator else { return }
                c.qrTimerTask?.cancel()
                c.peerName = peerName
                c.cableSasCode = sasCode
                c.cablePeerAwaitingSenderApproval = true
                c.phase = .cable
            }
        }

        func onPeerAuthenticated(peerName: String, peerPlatform: PlatformKind) {
            Task { @MainActor [weak coordinator] in
                guard let c = coordinator else { return }
                c.qrTimerTask?.cancel()
                c.peerName = peerName
                c.cablePeerAwaitingSenderApproval = false
                if c.role == .sender {
                    c.receiverPlatform = peerPlatform
                    c.phase = .scanManifest
                } else {
                    c.senderPlatform = peerPlatform
                    c.scanOverallFound = 0
                    c.scanSubtitle = "Đang đọc danh sách"
                    c.phase = .scanManifest
                }
            }
        }

        func onPairingRejected(errorCode: String) {
            Task { @MainActor [weak coordinator] in
                guard let c = coordinator else { return }
                c.pairingErrorCode = errorCode
                if c.role == .sender {
                    if errorCode == "PAIR_EXPIRED" {
                        c.qrSecondsRemaining = 0
                    }
                    c.phase = .pair
                } else {
                    c.phase = .scan
                }
            }
        }

        func onManifestPageReceived(page: Int, items: [TransferItemModel]) {
            Task { @MainActor [weak coordinator] in
                guard let c = coordinator else { return }
                for item in items {
                    if c.discoveredItemsById[item.id] == nil {
                        c.discoveredItemsOrder.append(item.id)
                    }
                    c.discoveredItemsById[item.id] = item
                    if c.customSelectionById[item.id] == nil {
                        c.customSelectionById[item.id] = true
                    }
                }
                let latestCat = items.last?.category ?? .photos
                let catCount = c.discoveredItemsById.values.filter { $0.category == latestCat }.count
                let totalNonApps = c.discoveredItemsById.values.filter { $0.category != .apps }.count
                c.scanCurrentCategoryName = latestCat.titleVi
                c.scanCategoryFound = catCount
                c.scanOverallFound = totalNonApps
                c.scanSubtitle = "Đã tìm thấy \(ViFormatters.formatCount(totalNonApps)) mục"
                c.phase = .scanManifest
            }
        }

        func onManifestCompleted(totalItems: Int) {
            Task { @MainActor [weak coordinator] in
                guard let c = coordinator else { return }
                try? c.journal.upsertSession(
                    id: c.sessionId,
                    role: "receive",
                    peerRef: c.peerName.isEmpty ? "peer" : c.peerName,
                    phase: "pick",
                    revision: 1
                )
                if let resumeSnap = c.pendingResumeSnapshot {
                    c.pendingResumeSnapshot = nil
                    let fm = FileManager.default
                    for id in c.discoveredItemsOrder {
                        guard let item = c.discoveredItemsById[id] else { continue }
                        let sig = c.itemSignature(item)
                        c.customSelectionById[id] = resumeSnap.selectedSignatures.contains(sig)
                        if let comm = resumeSnap.committedBySignature[sig] {
                            c.committedResults[id] = comm
                        }
                        if let oldPart = resumeSnap.partialPartURLsBySignature[sig], fm.fileExists(atPath: oldPart.path) {
                            let newPart = c.storageAdapters.stagingFileURL(sessionId: c.sessionId, itemId: id)
                            if oldPart.path != newPart.path {
                                try? fm.removeItem(at: newPart)
                                if (try? fm.moveItem(at: oldPart, to: newPart)) == nil {
                                    try? fm.copyItem(at: oldPart, to: newPart)
                                    try? fm.removeItem(at: oldPart)
                                }
                            }
                        }
                    }
                    if !resumeSnap.previousSessionId.isEmpty && resumeSnap.previousSessionId != c.sessionId {
                        try? fm.removeItem(at: c.storageAdapters.stagingDirectory(for: resumeSnap.previousSessionId))
                    }
                    c.selectedPreset = resumeSnap.preset
                    c.recomputePlanMetrics()
                    c.phase = .pick
                    if resumeSnap.autoResumeRun {
                        c.approvePlanAndStartTransfer()
                    }
                    return
                }

                c.selectedPreset = .all
                c.recomputePlanMetrics()
                c.phase = .pick
            }
        }

        func onPlanReceivedOnSender(selectedIds: [String], revision: Int) {
            Task { @MainActor [weak coordinator] in
                guard let c = coordinator else { return }
                c.currentRevision = revision
                c.transferStartDate = Date()
                var map = [String: TransferItemModel]()
                for item in c.senderManifestItems { map[item.id] = item }
                let chosen = selectedIds.compactMap { map[$0] }.filter { $0.category != .apps }
                let totalBytes = chosen.reduce(Int64(0)) { $0 + $1.sizeBytes }
                let firstCat = chosen.first?.category ?? .photos
                let firstCount = chosen.filter { $0.category == firstCat }.count

                c.progressPercent = 0
                c.transferTitle = "Đang gửi"
                c.transferSpeedEta = "Đang đo tốc độ truyền"
                c.activeGroupTitle = firstCat.titleVi
                c.activeGroupProgressText = "0 / \(ViFormatters.formatCount(firstCount))"
                c.activeGroupFraction = 0
                c.bytesProgressText = "0 MB / \(ViFormatters.formatBytes(totalBytes))"
                c.readyStagedText = "0 mục đã xác nhận"
                c.phase = .run
            }
        }

        func onTransferProgress(
            activeCategory: DataCategory,
            categoryDoneItems: Int,
            categoryTotalItems: Int,
            ackedBytes: Int64,
            totalBytes: Int64,
            durableItemsCount: Int,
            goodputBytesPerSec: Double
        ) {
            Task { @MainActor [weak coordinator] in
                guard let c = coordinator else { return }
                let frac = totalBytes > 0 ? min(1.0, max(0.0, Double(ackedBytes) / Double(totalBytes))) : 1.0
                let rawPct = min(100, max(0, Int(floor(frac * 100.0 + 1e-6))))
                let remBytes = max(Int64(0), totalBytes - ackedBytes)
                let pct = remBytes > 0 ? min(99, rawPct) : rawPct
                let eta: String
                if c.isPaused {
                    eta = "Tiến độ đã được giữ"
                } else if remBytes == 0 {
                    eta = "Đang kiểm tra dữ liệu"
                } else if goodputBytesPerSec > 1024.0 {
                    let remSec = max(1, Int(ceil(Double(remBytes) / goodputBytesPerSec)))
                    eta = "Còn khoảng \(ViFormatters.formatDurationSeconds(remSec))"
                } else {
                    eta = "Đang đo tốc độ truyền"
                }

                c.progressPercent = pct
                c.transferTitle = c.isPaused ? "Đã tạm dừng" : (c.role == .sender ? "Đang gửi" : "Đang nhận")
                c.transferSpeedEta = eta
                c.activeGroupTitle = activeCategory.titleVi
                c.activeGroupProgressText = "\(ViFormatters.formatCount(categoryDoneItems)) / \(ViFormatters.formatCount(categoryTotalItems))"
                c.activeGroupFraction = frac
                c.bytesProgressText = "\(ViFormatters.formatBytes(ackedBytes)) / \(ViFormatters.formatBytes(totalBytes))"
                c.readyStagedText = c.role == .sender
                    ? "\(ViFormatters.formatCount(durableItemsCount)) mục đã xác nhận"
                    : "\(ViFormatters.formatCount(durableItemsCount)) mục đã lưu tạm"
            }
        }

        func onItemStagedOnReceiver(
            item: TransferItemModel,
            stagedFileURL: URL,
            expectedSha256Hex: String,
            revision: Int
        ) {
            Task { @MainActor [weak coordinator] in
                guard let c = coordinator else { return }
                if var existing = c.discoveredItemsById[item.id] {
                    existing.sizeBytes = item.sizeBytes
                    c.discoveredItemsById[item.id] = existing
                }
                c.stagedFilesToVerify[item.id] = (stagedFileURL, expectedSha256Hex)

                // Pipelined streaming destination commitment: commit each finished item immediately
                // in background and delete its .part file so peak disk usage never reaches 2x transfer size!
                let sidSnap = c.sessionId
                let adapters = c.storageAdapters
                let gate = c.commitGate
                Task.detached(priority: .userInitiated) { [weak coordinator] in
                    await gate.acquire()
                    let pending: (url: URL, sha: String)? = await MainActor.run {
                        guard let c = coordinator, c.sessionId == sidSnap else { return nil }
                        if c.committedResults[item.id]?.success == true { return nil }
                        guard let st = c.stagedFilesToVerify[item.id] else { return nil }
                        return (st.url, st.sha256Hex)
                    }
                    guard let pending, FileManager.default.fileExists(atPath: pending.url.path) else {
                        await gate.release()
                        return
                    }
                    let res = await adapters.commitStagedItemAndVerify(
                        item: item,
                        stagedURL: pending.url,
                        expectedSha256Hex: pending.sha
                    )
                    await MainActor.run {
                        if let c = coordinator, c.sessionId == sidSnap {
                            c.committedResults[item.id] = res
                            if res.success {
                                c.stagedFilesToVerify.removeValue(forKey: item.id)
                                c.journal.markItemVerified(
                                    sessionId: sidSnap,
                                    revision: revision,
                                    itemId: item.id,
                                    targetRef: res.targetReference,
                                    verifiedProofRef: "sha256:\(res.readBackSha256Hex)",
                                    actualBytes: res.verifiedBytes,
                                    isExistingDuplicate: res.isExistingDuplicate
                                )
                            }
                        }
                    }
                    await gate.release()
                }
            }
        }

        func onItemSourceFailedOnReceiver(itemId: String, reasonCode: String, revision: Int) {
            Task { @MainActor [weak coordinator] in
                guard let c = coordinator else { return }
                let folder = c.discoveredItemsById[itemId]?.category.destinationLabel(receiver: .ios) ?? ""
                c.committedResults[itemId] = IOSDestinationVerifier.CommitResult(
                    success: false,
                    isExistingDuplicate: false,
                    destinationURL: nil,
                    actualFolder: folder,
                    verifiedBytes: 0,
                    readBackSha256Hex: "",
                    errorCode: reasonCode.isEmpty ? "SOURCE_CHANGED" : reasonCode
                )
            }
        }

        func onAllChunksStagedOnReceiver(revision: Int) {
            Task { @MainActor [weak coordinator] in
                guard let c = coordinator else { return }
                await c.runReceiverVerifyAndCommitPipeline(revision: revision)
            }
        }

        func onSourceReleasedOnSender(sentBytes: Int64) {
            Task { @MainActor [weak coordinator] in
                guard let c = coordinator else { return }
                let elapsedSec = max(1, Int(Date().timeIntervalSince(c.transferStartDate).rounded()))
                let sentMb = Double(sentBytes) / 1_000_000.0
                c.onboardingHttp.stop()
                c.journal.saveHistorySummary(
                    sessionId: c.sessionId,
                    role: .sender,
                    peerName: c.peerName,
                    savedBytes: sentBytes,
                    savedCount: 0,
                    existingCount: 0,
                    failedCount: 0,
                    headline: "Đã gửi xong"
                )
                c.historyRows = c.journal.loadHistorySummaries()
                c.report = IOSReportModel(
                    sessionId: c.sessionId,
                    senderName: c.localDeviceName,
                    receiverName: c.peerName,
                    durationText: ViFormatters.formatDurationSeconds(elapsedSec),
                    isComplete: true,
                    isAppsOnly: false,
                    headline: "Đã gửi xong",
                    newSavedSizeMb: sentMb,
                    newSavedCount: 0,
                    existingCount: 0,
                    totalCheckedCount: 0,
                    totalPlannedCount: 0,
                    plannedAppsCount: 0,
                    storageSegments: [],
                    categoryRows: [],
                    folderReceipts: [],
                    appReceipts: [],
                    followUpTasks: [],
                    hasRecoverableBlock: false,
                    sentTotalSizeMb: sentMb
                )
                c.postLocalCompletionNotification(title: "Đã gửi xong", body: "Bạn có thể ngắt kết nối.")
                c.phase = .report
            }
        }

        func onRemotePaused(_ paused: Bool) {
            Task { @MainActor [weak coordinator] in
                guard let c = coordinator else { return }
                c.isPaused = paused
                if paused {
                    c.transferSpeedEta = "Tiến độ đã được giữ"
                }
            }
        }

        func onRemoteCancelled() {
            Task { @MainActor [weak coordinator] in
                guard let c = coordinator else { return }
                let sidCopy = c.sessionId
                let adapters = c.storageAdapters
                c.onboardingHttp.stop()
                c.activeSheet = nil
                c.isPaused = false
                c.phase = .home
                Task.detached(priority: .utility) {
                    if !sidCopy.isEmpty {
                        try? FileManager.default.removeItem(at: adapters.stagingDirectory(for: sidCopy))
                    }
                }
            }
        }

        func onTransportDisconnected(errorCode: String) {
            Task { @MainActor [weak coordinator] in
                guard let c = coordinator else { return }
                let activeSet: Set<SessionPhase> = [.link, .scanManifest, .run, .verify]
                if activeSet.contains(c.phase) {
                    c.pairingErrorCode = errorCode
                    c.stagedReadyCountBeforeLost = c.role == .receiver
                        ? (c.stagedFilesToVerify.count + c.committedResults.values.filter(\.success).count)
                        : 0
                    c.phase = .lost
                }
            }
        }
    }
}
