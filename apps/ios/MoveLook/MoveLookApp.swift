import SwiftUI
import SessionCore

@main
struct MoveLookApp: App {
    @StateObject private var coordinator = IOSSessionCoordinator()

    var body: some Scene {
        WindowGroup {
            MoveLookRootView(coordinator: coordinator)
                .onOpenURL { url in
                    coordinator.handleScannedQrPayload(url.absoluteString)
                }
        }
    }
}

public struct MoveLookRootView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator

    public init(coordinator: IOSSessionCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        GeometryReader { geo in
            let metrics = MoveLookMetrics(width: geo.size.width, height: geo.size.height)
            ZStack {
                LinearGradient(
                    colors: [MoveLookColors.pageTop, MoveLookColors.pageBottom],
                    startPoint: .top,
                    endPoint: .bottom
                )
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
                    case .pick:
                        PickDataScreenView(coordinator: coordinator, metrics: metrics)
                            .padding(.horizontal, metrics.pagePadH)
                            .padding(.top, metrics.pagePadTop)
                            .padding(.bottom, metrics.pagePadBottom)
                    case .custom, .items:
                        CustomCategoriesScreenView(coordinator: coordinator, metrics: metrics)
                            .padding(.horizontal, metrics.pagePadH)
                            .padding(.top, metrics.pagePadTop)
                            .padding(.bottom, metrics.pagePadBottom)
                    case .review, .auth, .authRejected:
                        ReviewPlanScreenView(coordinator: coordinator, metrics: metrics)
                            .padding(.horizontal, metrics.pagePadH)
                            .padding(.top, metrics.pagePadTop)
                            .padding(.bottom, metrics.pagePadBottom)
                    case .run, .lost, .verify, .sort:
                        LiveTransferScreenView(coordinator: coordinator, metrics: metrics)
                            .padding(.horizontal, metrics.pagePadH)
                            .padding(.top, metrics.pagePadTop)
                            .padding(.bottom, metrics.pagePadBottom)
                    case .report:
                        if let rep = coordinator.report {
                            ReceiverReportV31View(
                                report: rep,
                                metrics: metrics,
                                onOpenDetails: { coordinator.activeSheet = .reportDetails },
                                onOpenFollowUps: { coordinator.activeSheet = .followUps },
                                onDone: { coordinator.cancelSessionAndReturnHome() }
                            )
                            .padding(.horizontal, metrics.pagePadH)
                            .padding(.top, metrics.pagePadTop)
                            .padding(.bottom, metrics.pagePadBottom)
                        } else {
                            HomeScreenView(coordinator: coordinator, metrics: metrics)
                        }
                    }
                }
            }
        }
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

    var body: some View {
        NavigationStack {
            List {
                switch sheet {
                case .help:
                    Section("Kết nối & bảo mật") {
                        Label("Hai máy kết nối trực tiếp qua TLS 1.3 trên mạng cục bộ.", systemImage: "lock.shield")
                        Label("Bản gốc trên máy gửi luôn được giữ nguyên.", systemImage: "checkmark.shield")
                    }
                case .unavailableItems:
                    Section("Cần đăng nhập hoặc thao tác trên máy nhận") {
                        Text("Ứng dụng ngân hàng, eSIM, bố cục màn hình chính, mật khẩu đã lưu và phiên đăng nhập bảo mật được hệ điều hành bảo vệ riêng.")
                    }
                case .reportDetails:
                    if let rep = coordinator.report {
                        ForEach(rep.categoryRows) { row in
                            HStack {
                                Text(row.category.titleVi)
                                Spacer()
                                Text("\(row.okCount)/\(row.totalCount) · \(row.rightAmountLabel)")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                case .followUps:
                    if let rep = coordinator.report {
                        ForEach(rep.followUpTasks) { task in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(task.title).font(.headline)
                                Text(task.why).font(.subheadline).foregroundStyle(.secondary)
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
                case .settings:
                    Section {
                        Button("Mở Cài đặt quyền hệ thống") {
                            coordinator.openSystemSettings()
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
        case .unavailableItems: return "Giới hạn hệ điều hành"
        case .reportDetails: return "Chi tiết báo cáo"
        case .followUps: return "Việc cần làm"
        case .cancelConfirm: return "Hủy phiên?"
        }
    }
}
