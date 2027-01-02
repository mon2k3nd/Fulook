import SwiftUI
import AVFoundation
import UIKit
import SessionCore

public struct HomeScreenView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        VStack(spacing: 0) {
            HomeTopBar(metrics: metrics) {
                coordinator.activeSheet = .help
            }

            VStack(spacing: 6) {
                Text("Chuyển dữ liệu sang máy mới")
                    .font(MoveLookFont.bold(metrics.h1Size))
                    .tracking(-0.04 * metrics.h1Size)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text("Chọn vai trò của điện thoại này.")
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textSecondary)
            }
            .padding(.top, metrics.isCompact ? 8 : 16)
            .padding(.bottom, metrics.homeCopyMarginBottom)

            Spacer(minLength: 4)

            MoveLookInteractiveStage(
                metrics: metrics,
                isWaitingLoop: false,
                showRoleActions: true,
                onReceiveTap: { coordinator.startReceiveFlow() },
                onSendTap: { coordinator.startSendFlow() }
            )

            Spacer(minLength: 8)
        }
    }
}

public struct AccessPermissionView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        VStack(spacing: 0) {
            NavTopBar(
                title: "Quyền truy cập",
                metrics: metrics,
                onBack: { coordinator.phase = .home },
                onHelp: { coordinator.activeSheet = .help }
            )

            Spacer()

            VStack(spacing: 12) {
                MoveLookIcon(name: "scan", size: 42)
                Text("Cho phép dùng Camera")
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .tracking(-0.038 * metrics.h2Size)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text(coordinator.errorMessage ?? "Quét mã trên máy gửi để kết nối trực tiếp hai điện thoại.")
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textSecondary)
            }
            .padding(.horizontal, 12)

            Spacer()

            VStack(spacing: 10) {
                if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
                    PrimaryActionButton(label: "Mở Cài đặt", metrics: metrics) {
                        coordinator.openSystemSettings()
                    }
                } else {
                    PrimaryActionButton(label: "Tiếp tục", metrics: metrics) {
                        coordinator.requestCameraPermissionAndProceed()
                    }
                }
                PlainActionButton(label: "Quay lại", metrics: metrics) {
                    coordinator.phase = .home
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
                title: "Ghép đôi",
                metrics: metrics,
                onBack: { coordinator.cancelSessionAndReturnHome() },
                onHelp: { coordinator.activeSheet = .help }
            )

            VStack(spacing: 6) {
                Text("Đưa máy nhận vào mã này")
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .tracking(-0.038 * metrics.h2Size)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text("Mở MoveLook trên máy nhận và chọn Nhận.")
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textSecondary)
            }
            .padding(.top, 10)

            Spacer()

            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(.white)
                    .overlay(
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .stroke(MoveLookColors.cardBorder, lineWidth: 1)
                    )
                    .frame(width: metrics.qrBoxSize, height: metrics.qrBoxSize)

                if let qrImg = IOSSessionCoordinator.generateQRCodeImage(from: coordinator.qrPayloadString) {
                    Image(uiImage: qrImg)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .padding(20)
                        .frame(width: metrics.qrBoxSize, height: metrics.qrBoxSize)
                }
            }

            Text(
                coordinator.qrSecondsRemaining > 0
                    ? "Mã dùng một lần · Còn \(coordinator.qrSecondsRemaining) giây"
                    : "Mã đã hết hạn"
            )
            .font(MoveLookFont.regular(metrics.smallFont))
            .foregroundStyle(MoveLookColors.textMuted)
            .padding(.top, 12)

            Spacer()

            VStack(spacing: 10) {
                if coordinator.qrSecondsRemaining == 0 {
                    PrimaryActionButton(label: "Tạo mã mới", metrics: metrics) {
                        Task { await coordinator.prepareSenderPairingSession() }
                    }
                } else {
                    SecondaryActionButton(label: "Dùng cáp USB", metrics: metrics, iconName: "usb") {
                        coordinator.phase = .cable
                    }
                }
                PlainActionButton(label: "Hủy", metrics: metrics) {
                    coordinator.cancelSessionAndReturnHome()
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
                title: "Quét mã",
                metrics: metrics,
                onBack: { coordinator.cancelSessionAndReturnHome() },
                onHelp: { coordinator.activeSheet = .help }
            )

            VStack(spacing: 6) {
                Text("Quét mã trên máy gửi")
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .tracking(-0.038 * metrics.h2Size)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text(coordinator.errorMessage ?? "Đặt khung hình thẳng với mã QR trên điện thoại cũ.")
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textSecondary)
            }
            .padding(.top, 10)

            Spacer()

            AVFoundationQrScannerRepresentable { scanned in
                coordinator.handleScannedQrPayload(scanned)
            }
            .frame(width: metrics.scanLensSize, height: metrics.scanLensSize)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(MoveLookColors.cardSelectedBorder, lineWidth: 2)
            )

            Spacer()

            VStack(spacing: 10) {
                SecondaryActionButton(label: "Dùng cáp USB", metrics: metrics, iconName: "usb") {
                    coordinator.phase = .cable
                }
                PlainActionButton(label: "Hủy", metrics: metrics) {
                    coordinator.cancelSessionAndReturnHome()
                }
            }
        }
    }
}

public struct WaitingLinkView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        VStack(spacing: 0) {
            NavTopBar(
                title: "Kết nối",
                metrics: metrics,
                onBack: { coordinator.cancelSessionAndReturnHome() },
                onHelp: { coordinator.activeSheet = .help }
            )

            Spacer()

            MoveLookInteractiveStage(
                metrics: metrics,
                isWaitingLoop: true,
                showRoleActions: false
            )

            VStack(spacing: 6) {
                Text("Đang xác thực kết nối")
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .foregroundStyle(MoveLookColors.textPrimary)
                Text("Thiết lập kênh TLS trực tiếp giữa hai máy.")
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .foregroundStyle(MoveLookColors.textSecondary)
            }
            .padding(.top, 14)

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
