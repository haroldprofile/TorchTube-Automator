import CoreImage
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public enum QrCodeImageBuilder {
    private static let ciContext = CIContext()

    public static func makeImage(from text: String) -> UIImage? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else {
            return nil
        }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")

        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImage = ciContext.createCGImage(scaled, from: scaled.extent) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}

public struct ActivityShareSheet: UIViewControllerRepresentable {
    public let items: [Any]

    public init(items: [Any]) {
        self.items = items
    }

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    public func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

public struct ShareAppDialog: View {
    public let palette: ThemePalette
    public let onClose: () -> Void

    @State private var copiedFeedback = false
    @State private var showActivitySheet = false

    private var shareUrl: String { AppUpdater.directIpaDownloadUrl }

    public init(palette: ThemePalette, onClose: @escaping () -> Void) {
        self.palette = palette
        self.onClose = onClose
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Text("Share TorchTube Automator")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(palette.textPrimary)

                    Text("Scan this QR code on another iPhone to download the latest .ipa directly for AltStore or Sideloadly.")
                        .font(.system(size: 12))
                        .foregroundColor(palette.textSecondary)
                        .multilineTextAlignment(.center)

                    Group {
                        if let qrImage = QrCodeImageBuilder.makeImage(from: shareUrl) {
                            Image(uiImage: qrImage)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 210, height: 210)
                                .padding(12)
                        } else {
                            Text("Unable to generate QR code")
                                .font(.system(size: 12))
                                .foregroundColor(palette.textSecondary)
                                .frame(width: 210, height: 210)
                        }
                    }
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(palette.primary, lineWidth: 2)
                    )
                    .shadow(color: Color.black.opacity(0.18), radius: 6, y: 3)

                    Text(shareUrl)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(palette.textSecondary)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                        .padding(.horizontal, 8)

                    if copiedFeedback {
                        Text("Download link copied")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(palette.accentCyan)
                    }

                    HStack(spacing: 12) {
                        Button {
                            #if canImport(UIKit)
                            UIPasteboard.general.string = shareUrl
                            #endif
                            copiedFeedback = true
                        } label: {
                            Label("Copy Link", systemImage: "doc.on.doc")
                                .font(.system(size: 13, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.bordered)
                        .tint(palette.primary)

                        Button {
                            showActivitySheet = true
                        } label: {
                            Label("Share Link", systemImage: "square.and.arrow.up")
                                .font(.system(size: 13, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.primary)
                        .foregroundColor(palette.onPrimary)
                    }
                }
                .padding(24)
            }
            .background(palette.surface.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        onClose()
                    }
                    .foregroundColor(palette.primary)
                }
            }
            .sheet(isPresented: $showActivitySheet) {
                ActivityShareSheet(items: [
                    "Download TorchTube Automator:\n\(shareUrl)"
                ])
            }
        }
    }
}
