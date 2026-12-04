import AVFoundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public struct QrScannerSheet: View {
    public let palette: ThemePalette
    public let onScanned: (String) -> Void
    public let onCancel: () -> Void

    @State private var authStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var errorMessage: String?

    public init(
        palette: ThemePalette,
        onScanned: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.palette = palette
        self.onScanned = onScanned
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Scan TorchTube Host QR Code")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(palette.textPrimary)

                Spacer()

                Button("Cancel") {
                    onCancel()
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(palette.primary)
            }
            .padding(16)
            .background(palette.surface)

            Divider().background(palette.outline)

            ZStack {
                palette.background.ignoresSafeArea()

                switch authStatus {
                case .authorized:
                    QrCameraPreviewRepresentable(
                        onCodeScanned: onScanned,
                        onError: { msg in errorMessage = msg }
                    )
                    .ignoresSafeArea(edges: .bottom)

                    VStack {
                        Spacer()
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(palette.primary, lineWidth: 3)
                            .frame(width: 230, height: 230)
                            .background(Color.clear)
                        Spacer()
                        Text(errorMessage ?? "Point camera at the Host QR code (torchtube://pair?...)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.65))
                            .clipShape(Capsule())
                            .padding(.bottom, 28)
                    }

                case .notDetermined:
                    VStack(spacing: 14) {
                        ProgressView()
                            .tint(palette.primary)
                        Text("Requesting Camera permission...")
                            .font(.system(size: 14))
                            .foregroundColor(palette.textSecondary)
                    }
                    .padding(24)

                default:
                    VStack(spacing: 14) {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 36))
                            .foregroundColor(palette.primary)
                        Text("Camera Access Required")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(palette.textPrimary)
                        Text("Enable Camera access in Settings to scan TorchTube pairing QR codes.")
                            .font(.system(size: 13))
                            .foregroundColor(palette.textSecondary)
                            .multilineTextAlignment(.center)

                        Button("Open Settings") {
                            #if canImport(UIKit)
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                            #endif
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.primary)
                    }
                    .padding(28)
                }
            }
        }
        .onAppear {
            if authStatus == .notDetermined {
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    DispatchQueue.main.async {
                        authStatus = granted ? .authorized : .denied
                    }
                }
            }
        }
    }
}

private struct QrCameraPreviewRepresentable: UIViewControllerRepresentable {
    let onCodeScanned: (String) -> Void
    let onError: (String) -> Void

    func makeUIViewController(context: Context) -> QrScannerViewController {
        let controller = QrScannerViewController()
        controller.onCodeScanned = onCodeScanned
        controller.onError = onError
        return controller
    }

    func updateUIViewController(_ uiViewController: QrScannerViewController, context: Context) {}
}

private final class QrScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCodeScanned: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private let sessionQueue = DispatchQueue(label: "com.torchtube.automator.qr.session")
    private var captureSession: AVCaptureSession?
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var didEmitResult = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        configureSession()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopSession()
    }

    private func emitErrorAsync(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onError?(message)
        }
    }

    private func configureSession() {
        let session = AVCaptureSession()
        guard let device = AVCaptureDevice.default(for: .video) else {
            emitErrorAsync("Camera unavailable on this device.")
            return
        }

        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                emitErrorAsync("Could not start camera input.")
                return
            }
            session.addInput(input)

            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else {
                emitErrorAsync("QR metadata output unavailable.")
                return
            }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            if output.availableMetadataObjectTypes.contains(.qr) {
                output.metadataObjectTypes = [.qr]
            }

            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspectFill
            layer.frame = view.bounds
            view.layer.addSublayer(layer)

            self.captureSession = session
            self.previewLayer = layer

            sessionQueue.async {
                if !session.isRunning {
                    session.startRunning()
                }
            }
        } catch {
            emitErrorAsync("Camera setup failed: \(error.localizedDescription)")
        }
    }

    private func stopSession() {
        guard let session = captureSession else { return }
        sessionQueue.async {
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !didEmitResult,
              let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let raw = readable.stringValue,
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        didEmitResult = true
        stopSession()
        onCodeScanned?(raw)
    }
}
