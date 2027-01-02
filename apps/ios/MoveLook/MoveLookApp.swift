import SwiftUI
import UniformTypeIdentifiers
import QuickLook
import SessionCore

@main
struct MoveLookApp: App {
    @StateObject private var coordinator = IOSSessionCoordinator()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            MoveLookRootView(coordinator: coordinator)
                .onOpenURL { url in
                    coordinator.handleIncomingDeepLink(url.absoluteString)
                }
                .onChange(of: scenePhase) { nextPhase in
                    switch nextPhase {
                    case .active:
                        coordinator.onAppBecameActive()
                    case .background:
                        coordinator.onAppEnteredBackground()
                    default:
                        break
                    }
                }
        }
    }
}

public struct MoveLookRootView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var enterProgress: CGFloat = 1.0

    public init(coordinator: IOSSessionCoordinator) {
        self.coordinator = coordinator
    }

    private var rootBackgroundGradient: LinearGradient {
        let isHome = (coordinator.phase == .home)
        let isReceiverReport = (coordinator.phase == .report && coordinator.role == .receiver)
        let isWork = (coordinator.phase == .scanManifest && coordinator.role == .receiver) ||
            coordinator.phase == .run ||
            coordinator.phase == .verify

        if isHome {
            return LinearGradient(
                stops: [
                    .init(color: .white, location: 0.12),
                    .init(color: Color(hex: 0xEAF6FF), location: 0.54),
                    .init(color: Color(hex: 0xFAFDFF), location: 0.85)
                ],
                startPoint: UnitPoint(x: 0.37, y: 0.0),
                endPoint: UnitPoint(x: 0.63, y: 1.0)
            )
        } else if isWork {
            return LinearGradient(
                stops: [
                    .init(color: .white, location: 0.0),
                    .init(color: Color(hex: 0xF7FBFF), location: 0.50),
                    .init(color: Color(hex: 0xEDF7FF), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        } else if isReceiverReport {
            return LinearGradient(
                stops: [
                    .init(color: Color(hex: 0xF5FAFF), location: 0.0),
                    .init(color: .white, location: 0.29),
                    .init(color: .white, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        } else {
            return LinearGradient(
                stops: [
                    .init(color: Color(hex: 0xF4F9FF), location: 0.0),
                    .init(color: .white, location: 0.44),
                    .init(color: .white, location: 1.0)
                ],
                startPoint: UnitPoint(x: 0.43, y: 0.0),
                endPoint: UnitPoint(x: 0.57, y: 1.0)
            )
        }
    }

    public var body: some View {
        GeometryReader { geo in
            let metrics = MoveLookMetrics(width: geo.size.width, height: geo.size.height)
            let isHome = (coordinator.phase == .home)
            ZStack {
                rootBackgroundGradient
                    .ignoresSafeArea()

                Group {
                    switch coordinator.phase {
                    case .home:
                        HomeScreenView(coordinator: coordinator, metrics: metrics)

                    case .access:
                        AccessPermissionView(coordinator: coordinator, metrics: metrics)
                            .padding(.horizontal, metrics.pagePadH)
                            .padding(.top, metrics.pagePadTop)
                            .padding(.bottom, metrics.pagePadBottom)

                    case .pair:
                        SenderQrPairView(coordinator: coordinator, metrics: metrics)
                            .padding(.horizontal, metrics.pagePadH)
                            .padding(.top, metrics.pagePadTop)
                            .padding(.bottom, metrics.pagePadBottom)

                    case .scan:
                        ReceiverQrScannerView(coordinator: coordinator, metrics: metrics)
                            .padding(.horizontal, metrics.pagePadH)
                            .padding(.top, metrics.pagePadTop)
                            .padding(.bottom, metrics.pagePadBottom)

                    case .cable:
                        CableConnectView(coordinator: coordinator, metrics: metrics)
                            .padding(.horizontal, metrics.pagePadH)
                            .padding(.top, metrics.pagePadTop)
                            .padding(.bottom, metrics.pagePadBottom)

                    case .link:
                        WaitingLinkView(coordinator: coordinator, metrics: metrics)
                            .padding(.horizontal, metrics.pagePadH)
                            .padding(.top, metrics.pagePadTop)
                            .padding(.bottom, metrics.pagePadBottom)

                    case .scanManifest:
                        if coordinator.role == .sender {
                            SenderConnectedWaitView(coordinator: coordinator, metrics: metrics)
                                .padding(.horizontal, metrics.pagePadH)
                                .padding(.top, metrics.pagePadTop)
                                .padding(.bottom, metrics.pagePadBottom)
                        } else {
                            LiveTransferScreenView(coordinator: coordinator, metrics: metrics)
                                .padding(.horizontal, metrics.pagePadH)
                                .padding(.top, metrics.pagePadTop)
                                .padding(.bottom, metrics.pagePadBottom)
                        }

                    case .pick:
                        if coordinator.role == .sender {
                            SenderConnectedWaitView(coordinator: coordinator, metrics: metrics)
                                .padding(.horizontal, metrics.pagePadH)
                                .padding(.top, metrics.pagePadTop)
                                .padding(.bottom, metrics.pagePadBottom)
                        } else {
                            PickDataScreenView(coordinator: coordinator, metrics: metrics)
                                .padding(.horizontal, metrics.pagePadH)
                                .padding(.top, metrics.pagePadTop)
                                .padding(.bottom, metrics.pagePadBottom)
                        }

                    case .custom:
                        CustomCategoriesScreenView(coordinator: coordinator, metrics: metrics)
                            .padding(.horizontal, metrics.pagePadH)
                            .padding(.top, metrics.pagePadTop)
                            .padding(.bottom, metrics.pagePadBottom)

                    case .items:
                        CategoryItemsScreenView(coordinator: coordinator, metrics: metrics)
                            .padding(.horizontal, metrics.pagePadH)
                            .padding(.top, metrics.pagePadTop)
                            .padding(.bottom, metrics.pagePadBottom)

                    case .review, .auth, .authRejected:
                        ReviewPlanScreenView(coordinator: coordinator, metrics: metrics)
                            .padding(.horizontal, metrics.pagePadH)
                            .padding(.top, metrics.pagePadTop)
                            .padding(.bottom, metrics.pagePadBottom)

                    case .run, .verify:
                        LiveTransferScreenView(coordinator: coordinator, metrics: metrics)
                            .padding(.horizontal, metrics.pagePadH)
                            .padding(.top, metrics.pagePadTop)
                            .padding(.bottom, metrics.pagePadBottom)

                    case .sort:
                        if coordinator.role == .sender {
                            SenderDoneScreenView(coordinator: coordinator, metrics: metrics)
                                .padding(.horizontal, metrics.pagePadH)
                                .padding(.top, metrics.pagePadTop)
                                .padding(.bottom, metrics.pagePadBottom)
                        } else {
                            OrganizeSortScreenView(coordinator: coordinator, metrics: metrics)
                                .padding(.horizontal, metrics.pagePadH)
                                .padding(.top, metrics.pagePadTop)
                                .padding(.bottom, metrics.pagePadBottom)
                        }

                    case .lost:
                        ConnectionLostView(coordinator: coordinator, metrics: metrics)
                            .padding(.horizontal, metrics.pagePadH)
                            .padding(.top, metrics.pagePadTop)
                            .padding(.bottom, metrics.pagePadBottom)

                    case .report:
                        if coordinator.role == .sender {
                            SenderDoneScreenView(coordinator: coordinator, metrics: metrics)
                                .padding(.horizontal, metrics.pagePadH)
                                .padding(.top, metrics.pagePadTop)
                                .padding(.bottom, metrics.pagePadBottom)
                        } else if let rep = coordinator.report {
                            ReceiverReportV31View(
                                report: rep,
                                expandedAllRows: coordinator.reportExpandedAllRows,
                                metrics: metrics,
                                onToggleExpandAll: { coordinator.reportExpandedAllRows.toggle() },
                                onOpenDetails: { coordinator.activeSheet = .reportReceipts },
                                onOpenStorageSizes: { coordinator.activeSheet = .reportStorageSizes },
                                onOpenCategory: { cat in coordinator.activeSheet = .reportCategory(cat.rawValue) },
                                onOpenFollowUps: { coordinator.activeSheet = .followUps },
                                onContinueProcessing: { coordinator.retryFailedItemsFromReport() },
                                onDone: { coordinator.finishAndCloseReport() }
                            )
                            .padding(.horizontal, metrics.pagePadH)
                            .padding(.top, metrics.pagePadTop)
                            .padding(.bottom, metrics.pagePadBottom)
                        } else {
                            HomeScreenView(coordinator: coordinator, metrics: metrics)
                        }
                    }
                }
                .opacity(isHome ? 1.0 : (0.28 + 0.72 * enterProgress))
                .offset(y: isHome ? 0.0 : (1.0 - enterProgress) * 10.0)
            }
            .onChange(of: coordinator.phase) { nextPhase in
                if reduceMotion || nextPhase == .home {
                    enterProgress = 1.0
                } else {
                    enterProgress = 0.0
                    withAnimation(.timingCurve(0.20, 0.77, 0.22, 1.0, duration: 0.30)) {
                        enterProgress = 1.0
                    }
                }
            }
        }
        .fileImporter(
            isPresented: $coordinator.showFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                coordinator.onUserPickedFiles(urls)
            }
        }
        .quickLookPreview($coordinator.previewFileURL)
        .sheet(item: $coordinator.activeSheet) { sheet in
            MoveLookSheetView(coordinator: coordinator, sheet: sheet)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}

struct MoveLookSheetView: View {
    @ObservedObject var coordinator: IOSSessionCoordinator
    let sheet: IOSSessionCoordinator.ActiveSheet
    @State private var folderQuery: String = ""

    var body: some View {
        NavigationStack {
            List {
                switch sheet {
                case .help:
                    Section("Hỗ trợ nhanh") {
                        if coordinator.role == .sender && (coordinator.phase == .pair || coordinator.phase == .cable) {
                            Button {
                                coordinator.activeSheet = nil
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                    coordinator.showFileImporter = true
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Thêm tệp hoặc tài liệu để gửi")
                                        .font(.headline)
                                    Text("Chọn thêm PDF, ZIP, nhạc, tài liệu từ Tệp / iCloud Drive")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        Button {
                            coordinator.activeSheet = .manualLibrary
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Hướng dẫn chuyển thủ công")
                                    .font(.headline)
                                Text("14 giới hạn hệ điều hành")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button {
                            coordinator.activeSheet = .diagnostics
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Chẩn đoán kết nối")
                                    .font(.headline)
                                Text("Kiểm tra mạng cục bộ, cáp USB và quyền")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button {
                            coordinator.activeSheet = .settings
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Cài đặt và quyền riêng tư")
                                    .font(.headline)
                                Text("Lịch sử, tệp tạm và quyền hệ thống")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                case .settings:
                    Section("Quyền và dữ liệu cục bộ") {
                        Button("Mở Cài đặt quyền của MoveLook") {
                            coordinator.openSystemSettings()
                        }
                        Button {
                            coordinator.activeSheet = .privacy
                        } label: {
                            HStack {
                                Text("Quyền riêng tư & tệp tạm")
                                Spacer()
                                Text(ViFormatters.formatBytes(coordinator.cleanableStagingBytes))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button {
                            coordinator.activeSheet = .history
                        } label: {
                            HStack {
                                Text("Phiên gần đây")
                                Spacer()
                                Text("\(coordinator.historyRows.count)")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                case .privacy:
                    Section("Dữ liệu của bạn") {
                        Text("Bản gốc trên máy gửi luôn được giữ nguyên. Mã ghép chỉ dùng một lần trong 120 giây qua TLS 1.3 ghim chứng chỉ.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("Quản lý quyền hệ thống") {
                            coordinator.openSystemSettings()
                        }
                        HStack {
                            Text("Dữ liệu tạm có thể dọn")
                            Spacer()
                            Text(ViFormatters.formatBytes(coordinator.cleanableStagingBytes))
                                .foregroundStyle(.secondary)
                        }
                        if coordinator.cleanableStagingBytes > 0 {
                            Button("Dọn tệp tạm") {
                                coordinator.activeSheet = .cleanStaging
                            }
                        }
                    }

                case .cleanStaging:
                    Section {
                        Text("Chỉ dọn phần dư (\(ViFormatters.formatBytes(coordinator.cleanableStagingBytes))) của các phiên đã đóng. Phiên đang chạy được giữ nguyên.")
                        Button("Xác nhận dọn tệp tạm", role: .destructive) {
                            coordinator.cleanInactiveStagingFiles()
                        }
                        Button("Quay lại") {
                            coordinator.activeSheet = .privacy
                        }
                    }

                case .history:
                    if coordinator.historyRows.isEmpty {
                        Section {
                            Text("Chưa có lịch sử. Báo cáo mới sẽ xuất hiện tại đây.")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Section("Phiên gần đây") {
                            ForEach(coordinator.historyRows) { row in
                                Button {
                                    coordinator.reopenHistoryEntry(row)
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("\(row.headline) · \(row.peerName)")
                                            .font(.headline)
                                        Text("\(row.dateLabel) · \(ViFormatters.formatBytes(row.savedBytes))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        Section {
                            Button("Xóa lịch sử trên máy này", role: .destructive) {
                                coordinator.activeSheet = .clearHistory
                            }
                        }
                    }

                case .clearHistory:
                    Section {
                        Text("Chỉ xóa báo cáo tóm tắt. Ảnh, danh bạ, lịch và tệp đã nhận trong ứng dụng Tệp vẫn còn nguyên.")
                        Button("Xóa lịch sử", role: .destructive) {
                            coordinator.clearSavedHistory()
                        }
                        Button("Giữ lại") {
                            coordinator.activeSheet = .history
                        }
                    }

                case .diagnostics:
                    Section("Chẩn đoán kết nối") {
                        Text("1. Qua Wi-Fi: Kết nối hai máy vào cùng mạng Wi-Fi nội bộ (không dùng mạng khách có cách ly thiết bị). Cho phép quyền Mạng cục bộ khi iOS hỏi.")
                        Text("2. Qua cáp USB: Cắm cáp dữ liệu giữa hai máy, bật Điểm truy cập cá nhân trên iPhone (hoặc Chia sẻ kết nối qua USB trên Android), mở màn hình USB trên cả hai máy rồi đối chiếu mã 6 số.")
                    }

                case .manualLibrary:
                    Section("14 hướng dẫn chuyển thủ công") {
                        ForEach(coordinator.limitationsList) { lim in
                            Button {
                                coordinator.activeSheet = .manualDetail(lim.index)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(lim.title).font(.headline)
                                    Text(lim.shortWhy).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                case .manualDetail(let idx), .limitationWhy(let idx):
                    if let lim = coordinator.limitationsList.first(where: { $0.index == idx }) {
                        Section(lim.shortWhy) {
                            Text(lim.detailedReason)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Section("Các bước thực hiện") {
                            ForEach(Array(lim.manualSteps.enumerated()), id: \.offset) { stepIdx, step in
                                Text("\(stepIdx + 1). \(step)")
                            }
                        }
                    }

                case .unavailableItems:
                    Section("\(coordinator.senderPlatform.rawValue) → \(coordinator.receiverPlatform.rawValue)") {
                        ForEach(coordinator.limitationsList) { lim in
                            Button {
                                coordinator.activeSheet = .limitationWhy(lim.index)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(lim.title).font(.headline)
                                    Text(lim.shortWhy).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                case .liveQueue:
                    Section(coordinator.readyStagedText.isEmpty ? "Hàng đợi đang xử lý" : coordinator.readyStagedText) {
                        ForEach(coordinator.categories.filter { $0.selectedCount > 0 }) { grp in
                            HStack {
                                Text(grp.category.titleVi)
                                Spacer()
                                Text("\(ViFormatters.formatCount(grp.selectedCount))")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                case .reportReceipts:
                    if let rep = coordinator.report {
                        Section("Biên nhận theo thư mục đích") {
                            ForEach(rep.folderReceipts) { f in
                                Button {
                                    coordinator.activeSheet = .reportFolderSearch(f.id, false)
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(f.category.titleVi == f.sourcePath ? f.category.titleVi : "\(f.category.titleVi) · \(f.sourcePath)")
                                                .font(.headline)
                                            Text(f.errorReason ?? "→ \(f.targetPath)")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text("\(ViFormatters.formatCount(f.verifiedCount)) / \(ViFormatters.formatCount(f.totalCount))")
                                            .font(.subheadline.bold())
                                    }
                                }
                            }
                        }
                        if !rep.appReceipts.isEmpty {
                            Section("Ứng dụng") {
                                ForEach(rep.appReceipts) { app in
                                    Button {
                                        coordinator.openAppInAppStore(appName: app.name)
                                    } label: {
                                        HStack {
                                            Text(app.name)
                                            Spacer()
                                            Text(app.statusText).foregroundStyle(.blue)
                                        }
                                    }
                                }
                            }
                        }
                    }

                case .reportStorageSizes:
                    if let rep = coordinator.report {
                        Section("\(ViFormatters.formatReportAmountMb(rep.newSavedSizeMb)) mới đã kiểm tra") {
                            ForEach(rep.categoryRows.filter { $0.category != .apps && $0.savedNewSizeMb > 0 }) { row in
                                Button {
                                    coordinator.activeSheet = .reportCategory(row.category.rawValue)
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(row.category.titleVi).font(.headline)
                                            Text("\(ViFormatters.formatCount(row.savedNewCount)) mục mới")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text(ViFormatters.formatReportAmountMb(row.savedNewSizeMb))
                                            .font(.subheadline.bold())
                                    }
                                }
                            }
                        }
                    }

                case .reportCategory(let catRaw):
                    if let rep = coordinator.report {
                        let cat = DataCategory.fromIndex(catRaw)
                        if cat == .apps {
                            Section("Tìm trên App Store") {
                                ForEach(rep.appReceipts) { app in
                                    Button {
                                        coordinator.openAppInAppStore(appName: app.name)
                                    } label: {
                                        HStack {
                                            Text(app.name)
                                            Spacer()
                                            Text("Mở App Store").foregroundStyle(.blue)
                                        }
                                    }
                                }
                            }
                        } else {
                            if let row = rep.categoryRows.first(where: { $0.category == cat }) {
                                Section("\(ViFormatters.formatCount(row.savedNewCount)) mới · \(ViFormatters.formatCount(row.existingCount)) đã có") {
                                    ForEach(rep.folderReceipts.filter { $0.category == cat }) { f in
                                        Button {
                                            coordinator.activeSheet = .reportFolderSearch(f.id, true)
                                        } label: {
                                            HStack {
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(f.targetPath).font(.headline)
                                                    Text(f.errorReason ?? "Từ \(f.sourcePath)")
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                }
                                                Spacer()
                                                Text("\(ViFormatters.formatCount(f.verifiedCount)) / \(ViFormatters.formatCount(f.totalCount))")
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                case .reportFolderSearch(let folderId, _):
                    if let rep = coordinator.report,
                       let folder = rep.folderReceipts.first(where: { $0.id == folderId }) {
                        Section(folder.targetPath) {
                            TextField("Tìm theo tên", text: $folderQuery)
                            let filteredIndices = folder.verifiedItemNames.indices.filter { i in
                                folderQuery.trimmingCharacters(in: .whitespaces).isEmpty ||
                                folder.verifiedItemNames[i].localizedCaseInsensitiveContains(folderQuery)
                            }
                            if filteredIndices.isEmpty {
                                Text("Không tìm thấy mục phù hợp.").foregroundStyle(.secondary)
                            } else {
                                ForEach(filteredIndices, id: \.self) { idx in
                                    let name = folder.verifiedItemNames[idx]
                                    let fileUrl = idx < folder.fileURLs.count ? folder.fileURLs[idx] : nil
                                    Button {
                                        if let fileUrl {
                                            coordinator.activeSheet = nil
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                                coordinator.previewFileURL = fileUrl
                                            }
                                        }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(name).font(.subheadline.bold())
                                            Text(fileUrl != nil ? "Đã kiểm tra · Chạm để mở" : "Đã kiểm tra trong thư viện hệ thống")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }

                case .followUps:
                    if let rep = coordinator.report {
                        Section(rep.pendingFollowUpCount > 0 ? "Việc cần xử lý" : "Thông tin thêm") {
                            ForEach(Array(rep.followUpTasks.enumerated()), id: \.element.id) { idx, task in
                                Button {
                                    coordinator.activeSheet = .followUpRead(idx)
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(task.title).font(.headline)
                                        Text(task.markedDone ? "Bạn đã đánh dấu xong" : task.why)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        Section {
                            Button("Hướng dẫn chuyển thủ công") {
                                coordinator.activeSheet = .manualLibrary
                            }
                        }
                    }

                case .followUpRead(let taskIdx):
                    if let rep = coordinator.report, rep.followUpTasks.indices.contains(taskIdx) {
                        let task = rep.followUpTasks[taskIdx]
                        Section {
                            Text(task.why).foregroundStyle(.secondary)
                            ForEach(Array(task.steps.enumerated()), id: \.offset) { i, step in
                                Text("\(i + 1). \(step)")
                            }
                        }
                        Section {
                            if task.isRetryable {
                                Button("Tiếp tục xử lý") {
                                    coordinator.retryFailedItemsFromReport()
                                }
                            } else if task.isStoreApps {
                                if let firstApp = rep.appReceipts.first {
                                    Button("Mở App Store") {
                                        coordinator.openAppInAppStore(appName: firstApp.name)
                                    }
                                }
                                Button(task.markedDone ? "Đánh dấu cần làm" : "Tôi đã làm xong") {
                                    coordinator.toggleFollowUpUserNote(taskIdx)
                                }
                            } else {
                                Button(task.markedDone ? "Đánh dấu cần làm" : "Tôi đã làm xong") {
                                    coordinator.toggleFollowUpUserNote(taskIdx)
                                }
                            }
                        }
                    }

                case .cancelConfirm:
                    Section {
                        Text("Bản gốc vẫn ở máy gửi. Các mục đã lưu trên máy nhận vẫn được giữ lại.")
                        Button("Hủy phiên chuyển", role: .destructive) {
                            coordinator.cancelSessionAndReturnHome()
                        }
                    }
                }
            }
            .navigationTitle(sheetTitle)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Đóng") { coordinator.activeSheet = nil }
                }
            }
        }
    }

    private var sheetTitle: String {
        switch sheet {
        case .help: return "Trợ giúp"
        case .settings: return "Cài đặt"
        case .privacy: return "Dữ liệu của bạn"
        case .cleanStaging: return "Dọn tệp tạm?"
        case .history: return "Phiên gần đây"
        case .clearHistory: return "Xóa lịch sử?"
        case .diagnostics: return "Chẩn đoán kết nối"
        case .manualLibrary: return "Hướng dẫn thủ công"
        case .manualDetail(let i), .limitationWhy(let i):
            return coordinator.limitationsList.first(where: { $0.index == i })?.title ?? "Chi tiết"
        case .unavailableItems: return "Mục cần lưu ý"
        case .liveQueue: return "Tiến độ lưu"
        case .reportReceipts: return "Chi tiết đã nhận"
        case .reportStorageSizes: return "Dung lượng đã lưu"
        case .reportCategory(let c): return DataCategory.fromIndex(c).titleVi
        case .reportFolderSearch: return "Chi tiết tệp"
        case .followUps:
            return (coordinator.report?.pendingFollowUpCount ?? 0) > 0 ? "Việc cần làm" : "Thông tin thêm"
        case .followUpRead(let i):
            if let rep = coordinator.report, rep.followUpTasks.indices.contains(i) {
                return rep.followUpTasks[i].title
            }
            return "Việc cần làm"
        case .cancelConfirm: return "Hủy phiên này?"
        }
    }
}
