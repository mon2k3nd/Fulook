import SwiftUI
import AVFoundation
import UIKit
import SessionCore

/// Locked V31 Home Screen (H01) in SwiftUI matching HomeScreen.kt and prototype/index.html.
public struct HomeScreenView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var introStartDate = Date()

    public var body: some View {
        TimelineView(.animation(paused: reduceMotion || coordinator.introCompleted)) { timeline in
            let rawMs = timeline.date.timeIntervalSince(introStartDate) * 1000.0
            let introMs = (reduceMotion || coordinator.introCompleted) ? 2000.0 : min(2000.0, rawMs)

            let topChrome = MoveLookLogoMath.sampleChromeReveal(tMs: introMs, index: 0)
            let h1Chrome = MoveLookLogoMath.sampleChromeReveal(tMs: introMs, index: 1)
            let fieldChrome = MoveLookLogoMath.sampleChromeReveal(tMs: introMs, index: 2)
            let giveSample = MoveLookLogoMath.sampleIntroTile(tMs: introMs, k: 0)
            let receiveSample = MoveLookLogoMath.sampleIntroTile(tMs: introMs, k: 1)

            let padH = 0.076 * metrics.width
            let padTop = 0.025 * metrics.height
            let titleFont = min(0.131 * metrics.width, 0.0665 * metrics.height)
            let titleMarginTop: CGFloat = metrics.height <= 587
                ? 0.015 * metrics.height
                : (metrics.height <= 637 ? 0.030 * metrics.height : 0.065 * metrics.height)
            let fieldTop: CGFloat = (metrics.height <= 587 ? 0.30 : 0.28) * metrics.height
            let fieldHeight: CGFloat = (metrics.height <= 587 ? 0.28 : 0.31) * metrics.height
            let hitW = 0.41 * metrics.width
            let hitH = 0.23 * metrics.height
            let roleIcon = 0.10 * metrics.width
            let roleFont = min(0.065 * metrics.width, 0.036 * metrics.height)

            ZStack(alignment: .topLeading) {
                if fieldChrome.alpha > 0.005 {
                    TransferField(isHome: true, isPaused: false)
                        .frame(width: metrics.width, height: fieldHeight)
                        .offset(x: 0, y: fieldTop + fieldChrome.offsetY)
                        .opacity(fieldChrome.alpha)
                        .allowsHitTesting(false)
                }

                HomeLogoBoard(introTimeMs: introMs)
                    .frame(width: metrics.width, height: metrics.height)
                    .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 0) {
                    HomeTopBar(metrics: metrics) {
                        coordinator.activeSheet = .help
                    }
                    .opacity(topChrome.alpha)
                    .offset(y: topChrome.offsetY)

                    Spacer().frame(height: titleMarginTop)

                    (
                        Text("Chuyển\ndữ liệu")
                            .foregroundColor(Color(hex: 0x112545))
                        + Text(".")
                            .foregroundColor(Color(hex: 0x2885F5))
                    )
                    .font(MoveLookFont.bold(titleFont))
                    .tracking(-0.045 * titleFont)
                    .lineSpacing(titleFont * 0.105)
                    .opacity(h1Chrome.alpha)
                    .offset(y: h1Chrome.offsetY)
                }
                .padding(.top, padTop)
                .padding(.horizontal, padH)

                if giveSample.labelAlpha > 0.01 {
                    Button {
                        coordinator.introCompleted = true
                        coordinator.startSendFlow()
                    } label: {
                        VStack(spacing: 0.014 * metrics.height) {
                            MoveLookIcon(name: "up", size: roleIcon, tone: .standard)
                            Text("Gửi")
                                .font(MoveLookFont.bold(roleFont))
                                .tracking(-0.045 * roleFont)
                                .foregroundStyle(Color(hex: 0x082E60))
                        }
                        .frame(width: hitW, height: hitH)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(V31ScaleButtonStyle())
                    .offset(x: 0.06 * metrics.width, y: 0.60 * metrics.height + giveSample.labelOffsetY)
                    .opacity(giveSample.labelAlpha)
                    .accessibilityLabel("Gửi dữ liệu")
                }

                if receiveSample.labelAlpha > 0.01 {
                    Button {
                        coordinator.introCompleted = true
                        coordinator.startReceiveFlow()
                    } label: {
                        VStack(spacing: 0.014 * metrics.height) {
                            MoveLookIcon(name: "down", size: roleIcon, tone: .monochromeWhite)
                            Text("Nhận")
                                .font(MoveLookFont.bold(roleFont))
                                .tracking(-0.045 * roleFont)
                                .foregroundStyle(.white)
                        }
                        .frame(width: hitW, height: hitH)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(V31ScaleButtonStyle())
                    .offset(x: 0.53 * metrics.width, y: 0.67 * metrics.height + receiveSample.labelOffsetY)
                    .opacity(receiveSample.labelAlpha)
                    .accessibilityLabel("Nhận dữ liệu")
                }
            }
            .frame(width: metrics.width, height: metrics.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture {
                if !coordinator.introCompleted && rawMs < 1580.0 {
                    coordinator.introCompleted = true
                }
            }
            .onChange(of: rawMs >= 1650.0) { finished in
                if finished && !coordinator.introCompleted {
                    coordinator.introCompleted = true
                }
            }
        }
        .onAppear { introStartDate = Date() }
    }
}

public struct AccessPermissionView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        let prompt = coordinator.currentPermissionPrompt
        VStack(spacing: 0) {
            NavTopBar(
                title: coordinator.role == .receiver ? "Máy nhận" : "Máy gửi",
                metrics: metrics,
                onBack: { coordinator.cancelSessionAndReturnHome() },
                onHelp: { coordinator.activeSheet = .help }
            )

            Spacer()

            VStack(spacing: 14) {
                MoveLookIcon(name: prompt?.iconName ?? "video", size: 36)
                    .frame(width: 88, height: 88)

                Text(prompt?.deniedHeadline ?? "Cần cấp quyền")
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .tracking(-0.048 * metrics.h2Size)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text(prompt?.description ?? "Mở Cài đặt để bật quyền cho MoveLook.")
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textSecondary)
            }
            .padding(.horizontal, 12)

            Spacer()

            VStack(spacing: 7) {
                PrimaryActionButton(
                    label: (prompt?.isBlockedInSettings == true) ? "Mở Cài đặt" : "Thử lại",
                    metrics: metrics
                ) {
                    coordinator.onPermissionPrimaryAction()
                }
                SecondaryActionButton(
                    label: (prompt?.canUseCableAlternative == true)
                        ? "Dùng cáp USB"
                        : ((prompt?.isNotification == true) ? "Tiếp tục không có thông báo" : "Bỏ qua lần này"),
                    metrics: metrics,
                    iconName: (prompt?.canUseCableAlternative == true) ? "usb" : nil
                ) {
                    coordinator.onPermissionSecondaryAction()
                }
            }
        }
    }
}

public struct SenderQrPairView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        let isNoNetwork = coordinator.pairingErrorCode == "NO_NETWORK"
        let isExpired = !isNoNetwork && (coordinator.qrSecondsRemaining <= 0 || coordinator.pairingErrorCode == "PAIR_EXPIRED")
        let hasError = isNoNetwork || isExpired || coordinator.pairingErrorCode != nil

        VStack(spacing: 0) {
            NavTopBar(
                title: "Máy gửi",
                metrics: metrics,
                onBack: { coordinator.cancelSessionAndReturnHome() },
                onHelp: { coordinator.activeSheet = .help }
            )

            Spacer()

            VStack(spacing: 14) {
                if hasError {
                    MoveLookIcon(name: isNoNetwork ? "wifi" : "qr", size: 56)

                    Text(isNoNetwork ? "Chưa kết nối mạng nội bộ" : (isExpired ? "Mã đã hết hạn" : "Mã không hợp lệ"))
                        .font(MoveLookFont.bold(metrics.h2Size))
                        .tracking(-0.048 * metrics.h2Size)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(MoveLookColors.textPrimary)

                    Text(
                        isNoNetwork
                            ? "Bật Wi-Fi hoặc Điểm phát sóng cá nhân trên máy này rồi thử lại, hoặc dùng cáp USB."
                            : (isExpired ? "Mã trước không còn dùng được." : "Tạo mã mới để ghép với máy nhận.")
                    )
                        .font(MoveLookFont.regular(metrics.baseFont))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(MoveLookColors.textSecondary)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(.white)
                            .shadow(color: Color(hex: 0x3264AC, alpha: 0.09), radius: 18, x: 0, y: 9)
                            .frame(width: metrics.qrBoxSize, height: metrics.qrBoxSize)

                        if let qrImg = IOSSessionCoordinator.generateQRCodeImage(from: coordinator.qrPayloadString) {
                            Image(uiImage: qrImg)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .padding(0.04 * metrics.width)
                                .frame(width: metrics.qrBoxSize, height: metrics.qrBoxSize)
                        }
                    }

                    Text("Gửi dữ liệu")
                        .font(MoveLookFont.bold(metrics.h2Size))
                        .tracking(-0.048 * metrics.h2Size)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(MoveLookColors.textPrimary)

                    Text("Dùng máy nhận quét mã này")
                        .font(MoveLookFont.regular(metrics.baseFont))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(MoveLookColors.textSecondary)
                }
            }

            Spacer()

            if hasError {
                VStack(spacing: 7) {
                    PrimaryActionButton(label: isNoNetwork ? "Thử lại" : "Tạo mã mới", metrics: metrics) {
                        coordinator.retryQrScanOrRegenerate()
                    }
                    if isNoNetwork {
                        SecondaryActionButton(label: "Dùng cáp USB", metrics: metrics, iconName: "usb") {
                            coordinator.enterCableScreen()
                        }
                    }
                }
            } else {
                SecondaryActionButton(label: "Dùng cáp USB", metrics: metrics, iconName: "usb") {
                    coordinator.enterCableScreen()
                }
            }
        }
    }
}

public struct ReceiverQrScannerView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        let hasError = coordinator.pairingErrorCode != nil
        let isExpired = coordinator.pairingErrorCode == "PAIR_EXPIRED"

        VStack(spacing: 0) {
            NavTopBar(
                title: "Máy nhận",
                metrics: metrics,
                onBack: { coordinator.cancelSessionAndReturnHome() },
                onHelp: { coordinator.activeSheet = .help }
            )

            Spacer()

            VStack(spacing: 14) {
                if hasError {
                    MoveLookIcon(name: "video", size: 56)

                    Text(isExpired ? "Mã đã hết hạn" : "Mã không hợp lệ")
                        .font(MoveLookFont.bold(metrics.h2Size))
                        .tracking(-0.048 * metrics.h2Size)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(MoveLookColors.textPrimary)

                    Text(isExpired ? "Hãy tạo mã mới trên máy gửi rồi quét lại." : "Quét mã MoveLook đang hiển thị trên máy gửi.")
                        .font(MoveLookFont.regular(metrics.baseFont))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(MoveLookColors.textSecondary)
                } else {
                    AVFoundationQrScannerRepresentable(epoch: coordinator.qrScannerEpoch) { scanned in
                        coordinator.handleScannedQrPayload(scanned)
                    }
                    .frame(width: metrics.qrBoxSize, height: metrics.qrBoxSize)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .padding(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 30, style: .continuous)
                            .stroke(Color(hex: 0x4C9BFF), lineWidth: 2)
                    )

                    Text("Quét mã QR")
                        .font(MoveLookFont.bold(metrics.h2Size))
                        .tracking(-0.048 * metrics.h2Size)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(MoveLookColors.textPrimary)

                    Text("Đặt mã trên máy gửi vào khung")
                        .font(MoveLookFont.regular(metrics.baseFont))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(MoveLookColors.textSecondary)
                }
            }

            Spacer()

            if hasError {
                PrimaryActionButton(label: "Quét lại", metrics: metrics) {
                    coordinator.retryQrScanOrRegenerate()
                }
            } else {
                SecondaryActionButton(label: "Dùng cáp USB", metrics: metrics, iconName: "usb") {
                    coordinator.enterCableScreen()
                }
            }
        }
    }
}

public struct CableConnectView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        VStack(spacing: 0) {
            NavTopBar(
                title: "USB",
                metrics: metrics,
                onBack: { coordinator.cancelSessionAndReturnHome() },
                onHelp: { coordinator.activeSheet = .help }
            )

            Spacer()

            VStack(spacing: 14) {
                if coordinator.cableSearching {
                    let linkSize = min(0.28 * metrics.width, 0.15 * metrics.height)
                    MoveLookMark(size: linkSize, animateWaitingLoop: true)
                } else {
                    MoveLookIcon(name: "usb", size: 56)
                }

                Text(cableHeadline)
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .tracking(-0.048 * metrics.h2Size)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text(cableSubtitle)
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textSecondary)
                    .padding(.horizontal, 6)
            }

            Spacer()

            VStack(spacing: 7) {
                if coordinator.cableSearching {
                    PlainActionButton(label: "Dùng mã QR", metrics: metrics) {
                        coordinator.returnFromCableToQr()
                    }
                } else if coordinator.role == .sender && coordinator.cablePeerAwaitingSenderApproval, coordinator.cableSasCode != nil {
                    PrimaryActionButton(label: "Trùng khớp · Cho phép", metrics: metrics) {
                        coordinator.handlePrimaryCableAction()
                    }
                    PlainActionButton(label: "Không khớp · Ngắt kết nối", metrics: metrics, isDanger: true) {
                        coordinator.returnFromCableToQr()
                    }
                } else if coordinator.role == .receiver, coordinator.cableSasCode != nil {
                    PrimaryActionButton(label: "Trùng khớp · Kết nối", metrics: metrics) {
                        coordinator.handlePrimaryCableAction()
                    }
                    PlainActionButton(label: "Không khớp · Dùng mã QR", metrics: metrics) {
                        coordinator.returnFromCableToQr()
                    }
                } else if coordinator.role == .sender, coordinator.cableSasCode != nil {
                    SecondaryActionButton(label: "Mở Cài đặt Điểm truy cập", metrics: metrics, iconName: "usb") {
                        coordinator.openSystemSettings()
                    }
                    PlainActionButton(label: "Dùng mã QR", metrics: metrics) {
                        coordinator.returnFromCableToQr()
                    }
                } else if coordinator.cableCheckedUnsupported {
                    PrimaryActionButton(label: "Thử lại qua cáp", metrics: metrics) {
                        coordinator.handlePrimaryCableAction()
                    }
                    SecondaryActionButton(label: "Mở Cài đặt Điểm truy cập", metrics: metrics, iconName: "usb") {
                        coordinator.openSystemSettings()
                    }
                    PlainActionButton(label: "Dùng mã QR", metrics: metrics) {
                        coordinator.returnFromCableToQr()
                    }
                } else {
                    PrimaryActionButton(label: "Đã nối cáp", metrics: metrics) {
                        coordinator.handlePrimaryCableAction()
                    }
                    PlainActionButton(label: "Dùng mã QR", metrics: metrics) {
                        coordinator.returnFromCableToQr()
                    }
                }
            }
        }
    }

    private var cableHeadline: String {
        if coordinator.cableSearching {
            return "Đang tìm máy gửi qua cáp"
        }
        if coordinator.role == .sender && coordinator.cablePeerAwaitingSenderApproval, coordinator.cableSasCode != nil {
            return "Đúng hai máy này?"
        }
        if coordinator.role == .receiver, coordinator.cableSasCode != nil {
            return "Đúng hai máy này?"
        }
        if coordinator.role == .sender, let sas = coordinator.cableSasCode {
            return "Mã cáp: \(sas)"
        }
        if coordinator.cableCheckedUnsupported {
            return "Chưa thấy kênh dữ liệu cáp"
        }
        return "Nối hai máy"
    }

    private var cableSubtitle: String {
        if coordinator.cableSearching {
            return "Giữ hai máy mở khóa trên màn hình USB."
        }
        if coordinator.role == .sender && coordinator.cablePeerAwaitingSenderApproval, let sas = coordinator.cableSasCode {
            return "Chỉ cho phép khi máy nhận (\(coordinator.peerName)) cùng hiển thị mã \(sas)."
        }
        if coordinator.role == .receiver, let sas = coordinator.cableSasCode {
            return "Chỉ tiếp tục khi máy gửi (\(coordinator.peerName)) cùng hiển thị mã \(sas)."
        }
        if coordinator.role == .sender {
            return "Cắm cáp USB dữ liệu, bật Điểm truy cập cá nhân trên iPhone (hoặc Chia sẻ kết nối qua USB trên Android) rồi bấm Đã nối cáp trên máy nhận."
        }
        if coordinator.cableCheckedUnsupported {
            return "Mở MoveLook → Gửi → Dùng cáp USB trên máy gửi, bật Chia sẻ kết nối qua USB (hoặc Điểm truy cập cá nhân), rồi bấm Thử lại."
        }
        return "Cắm cáp truyền dữ liệu, bật Điểm truy cập cá nhân (hoặc Chia sẻ kết nối qua USB trên Android) rồi bấm Đã nối cáp."
    }
}

public struct WaitingLinkView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        let linkSize = min(0.28 * metrics.width, 0.15 * metrics.height)
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 14) {
                MoveLookMark(size: linkSize, animateWaitingLoop: true)
                    .padding(.bottom, 0.02 * metrics.height)

                Text("Đang kết nối với")
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .tracking(-0.048 * metrics.h2Size)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text(coordinator.peerName.isEmpty ? "Thiết bị kia" : coordinator.peerName)
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .foregroundStyle(MoveLookColors.textSecondary)
            }

            Spacer()

            PlainActionButton(label: "Hủy", metrics: metrics) {
                coordinator.cancelSessionAndReturnHome()
            }
        }
    }
}

public struct SenderConnectedWaitView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        let linkSize = min(0.28 * metrics.width, 0.15 * metrics.height)
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 14) {
                MoveLookMark(size: linkSize, animateWaitingLoop: !coordinator.isPaused)
                    .padding(.bottom, 0.02 * metrics.height)

                Text(coordinator.isPaused ? "Đã tạm dừng" : "Đã kết nối với")
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .tracking(-0.048 * metrics.h2Size)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text("\(coordinator.peerName.isEmpty ? "Máy nhận" : coordinator.peerName)\nChọn dữ liệu cần chuyển trên máy nhận.")
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textSecondary)
            }

            Spacer()

            PlainActionButton(label: "Hủy", metrics: metrics, isDanger: true) {
                coordinator.requestCancelConfirmation()
            }
        }
    }
}

public struct ConnectionLostView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        let subtitleText: String = {
            if coordinator.stagedReadyCountBeforeLost > 0 {
                return "Đã lưu tạm \(ViFormatters.formatCount(coordinator.stagedReadyCountBeforeLost)) mục (\(coordinator.progressPercent)%). Bạn có thể lưu ngay phần đã nhận hoặc kết nối lại."
            } else if coordinator.progressPercent > 0 {
                return "Đã lưu tiến độ \(coordinator.progressPercent)%. Kiểm tra kết nối giữa hai máy rồi thử lại."
            } else {
                return "Kiểm tra hai máy đang kết nối cùng mạng Wi-Fi nội bộ (không bật cách ly thiết bị) và đã bật quyền Mạng cục bộ cho MoveLook."
            }
        }()

        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 14) {
                MoveLookIcon(name: "wifi", size: 60)

                Text("Mất kết nối")
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .tracking(-0.048 * metrics.h2Size)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text(subtitleText)
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textSecondary)
            }

            Spacer()

            VStack(spacing: 7) {
                PrimaryActionButton(label: "Kết nối lại", metrics: metrics) {
                    coordinator.retryQrScanOrRegenerate()
                }
                if coordinator.stagedReadyCountBeforeLost > 0 {
                    SecondaryActionButton(
                        label: "Lưu \(ViFormatters.formatCount(coordinator.stagedReadyCountBeforeLost)) mục đã nhận",
                        metrics: metrics
                    ) {
                        coordinator.commitStagedItemsAfterDisconnect()
                    }
                }
                PlainActionButton(label: "Hủy", metrics: metrics) {
                    coordinator.requestCancelConfirmation()
                }
            }
        }
    }
}

struct AVFoundationQrScannerRepresentable: UIViewRepresentable {
    let epoch: Int
    let onDetected: (String) -> Void

    func makeCoordinator() -> ScannerCoordinator {
        ScannerCoordinator(onDetected: onDetected)
    }

    func makeUIView(context: Context) -> ScannerPreviewView {
        let view = ScannerPreviewView()
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: ScannerPreviewView, context: Context) {
        context.coordinator.ensureRunning(for: epoch)
    }

    static func dismantleUIView(_ uiView: ScannerPreviewView, coordinator: ScannerCoordinator) {
        coordinator.stop()
    }

    final class ScannerPreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    final class ScannerCoordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        private let onDetected: (String) -> Void
        private let session = AVCaptureSession()
        private let captureQueue = DispatchQueue(label: "com.movelook.qr.capture", qos: .userInitiated)
        private var didEmit = false
        private var currentEpoch = -1
        private var configured = false

        init(onDetected: @escaping (String) -> Void) {
            self.onDetected = onDetected
        }

        func attach(to view: ScannerPreviewView) {
            view.previewLayer.session = session
            view.previewLayer.videoGravity = .resizeAspectFill
            guard !configured else { return }
            configured = true
            captureQueue.async { [weak self] in
                guard let self else { return }
                self.session.beginConfiguration()
                if let device = AVCaptureDevice.default(for: .video),
                   let input = try? AVCaptureDeviceInput(device: device),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                }
                let output = AVCaptureMetadataOutput()
                if self.session.canAddOutput(output) {
                    self.session.addOutput(output)
                    output.setMetadataObjectsDelegate(self, queue: .main)
                    if output.availableMetadataObjectTypes.contains(.qr) {
                        output.metadataObjectTypes = [.qr]
                    }
                }
                self.session.commitConfiguration()
                if !self.session.isRunning {
                    self.session.startRunning()
                }
            }
        }

        func ensureRunning(for epoch: Int) {
            guard epoch != currentEpoch else { return }
            currentEpoch = epoch
            didEmit = false
            guard configured else { return }
            captureQueue.async { [weak self] in
                guard let self, !self.session.isRunning else { return }
                self.session.startRunning()
            }
        }

        func stop() {
            captureQueue.async { [weak self] in
                guard let self, self.session.isRunning else { return }
                self.session.stopRunning()
            }
        }

        func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard !didEmit,
                  let obj = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                  obj.type == .qr,
                  let raw = obj.stringValue,
                  !raw.isEmpty else { return }
            didEmit = true
            captureQueue.async { [weak self] in
                if let self, self.session.isRunning {
                    self.session.stopRunning()
                }
            }
            onDetected(raw)
        }
    }
}
