import SwiftUI
import AVFoundation
import UIKit
import SessionCore

/// Locked V31 Home Screen (H01) in SwiftUI matching HomeScreen.kt and prototype/index.html:
/// - Left-aligned "Chuyển\ndữ liệu." with #2885F5 dot
/// - Full-width 32-Bezier TransferField across middle
/// - Two-tile skewed HomeLogoBoard separating to "Gửi" higher on left (0.06W, 0.60H) and "Nhận" lower on right (0.53W, 0.67H)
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

                // Role 1: Gửi (higher on left: x = 0.06W, y = 0.60H)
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

                // Role 2: Nhận (lower on right: x = 0.53W, y = 0.67H)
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
        VStack(spacing: 0) {
            NavTopBar(
                title: coordinator.role == .receiver ? "Máy nhận" : "Máy gửi",
                metrics: metrics,
                onBack: { coordinator.cancelSessionAndReturnHome() },
                onHelp: { coordinator.activeSheet = .help }
            )

            Spacer()

            VStack(spacing: 14) {
                MoveLookIcon(name: "video", size: 36)
                    .frame(width: 88, height: 88)

                Text(AVCaptureDevice.authorizationStatus(for: .video) == .denied ? "Không thể quét mã" : "Quét mã bằng camera")
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .tracking(-0.048 * metrics.h2Size)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text(coordinator.errorMessage ?? "Quét mã QR trên máy gửi.")
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textSecondary)
            }
            .padding(.horizontal, 12)

            Spacer()

            VStack(spacing: 7) {
                if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
                    PrimaryActionButton(label: "Mở Cài đặt", metrics: metrics) {
                        coordinator.openSystemSettings()
                    }
                } else {
                    PrimaryActionButton(label: "Tiếp tục", metrics: metrics) {
                        coordinator.requestCameraPermissionAndProceed()
                    }
                }
                SecondaryActionButton(label: "Dùng cáp USB", metrics: metrics, iconName: "usb") {
                    coordinator.enterCableScreen()
                }
            }
        }
    }
}

public struct SenderQrPairView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        VStack(spacing: 0) {
            NavTopBar(
                title: "Máy gửi",
                metrics: metrics,
                onBack: { coordinator.cancelSessionAndReturnHome() },
                onHelp: { coordinator.activeSheet = .help }
            )

            Spacer()

            VStack(spacing: 14) {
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

                Text(coordinator.qrSecondsRemaining > 0 ? "Gửi dữ liệu" : "Mã đã hết hạn")
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .tracking(-0.048 * metrics.h2Size)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text(coordinator.qrSecondsRemaining > 0 ? "Dùng máy nhận quét mã này" : "Mã trước không còn dùng được.")
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textSecondary)
            }

            Spacer()

            if coordinator.qrSecondsRemaining == 0 {
                PrimaryActionButton(label: "Tạo mã mới", metrics: metrics) {
                    Task { await coordinator.prepareSenderPairingSession() }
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
        VStack(spacing: 0) {
            NavTopBar(
                title: "Máy nhận",
                metrics: metrics,
                onBack: { coordinator.cancelSessionAndReturnHome() },
                onHelp: { coordinator.activeSheet = .help }
            )

            Spacer()

            VStack(spacing: 14) {
                AVFoundationQrScannerRepresentable { scanned in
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

                Text(coordinator.errorMessage ?? "Đặt mã trên máy gửi vào khung")
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textSecondary)
            }

            Spacer()

            SecondaryActionButton(label: "Dùng cáp USB", metrics: metrics, iconName: "usb") {
                coordinator.enterCableScreen()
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
                MoveLookIcon(name: "usb", size: 56)

                Text(coordinator.cableCheckedUnsupported ? "Chưa hỗ trợ cáp trên hai máy này" : "Nối hai máy")
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .tracking(-0.048 * metrics.h2Size)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text(
                    coordinator.cableCheckedUnsupported
                        ? "Chuyển sang kết nối không dây."
                        : "Dùng cáp truyền dữ liệu và mở khóa hai máy."
                )
                .font(MoveLookFont.regular(metrics.baseFont))
                .multilineTextAlignment(.center)
                .foregroundStyle(MoveLookColors.textSecondary)
            }

            Spacer()

            VStack(spacing: 7) {
                if coordinator.cableCheckedUnsupported {
                    PrimaryActionButton(label: "Dùng mã QR", metrics: metrics) {
                        coordinator.returnFromCableToQr()
                    }
                    PlainActionButton(label: "Trợ giúp", metrics: metrics) {
                        coordinator.activeSheet = .help
                    }
                } else {
                    PrimaryActionButton(label: "Đã nối cáp", metrics: metrics) {
                        coordinator.verifyCableCapability()
                    }
                    PlainActionButton(label: "Dùng mã QR", metrics: metrics) {
                        coordinator.returnFromCableToQr()
                    }
                }
            }
        }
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

struct AVFoundationQrScannerRepresentable: UIViewRepresentable {
    let onDetected: (String) -> Void

    func makeCoordinator() -> ScannerCoordinator {
        ScannerCoordinator(onDetected: onDetected)
    }

    func makeUIView(context: Context) -> ScannerPreviewView {
        let view = ScannerPreviewView()
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: ScannerPreviewView, context: Context) {}

    final class ScannerPreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    final class ScannerCoordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        private let onDetected: (String) -> Void
        private let session = AVCaptureSession()
        private var didEmit = false

        init(onDetected: @escaping (String) -> Void) {
            self.onDetected = onDetected
        }

        func attach(to view: ScannerPreviewView) {
            view.previewLayer.session = session
            view.previewLayer.videoGravity = .resizeAspectFill
            guard let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else { return }
            session.addInput(input)

            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { return }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            if output.availableMetadataObjectTypes.contains(.qr) {
                output.metadataObjectTypes = [.qr]
            }
            DispatchQueue.global(qos: .userInitiated).async { [session] in
                session.startRunning()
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
                  let raw = obj.stringValue else { return }
            didEmit = true
            session.stopRunning()
            onDetected(raw)
        }
    }
}
