import SwiftUI

public struct UpdatingDialog: View {
    public let title: String
    public let versionName: String
    public let percent: Int
    public let statusText: String
    public let palette: ThemePalette
    public let onCancel: () -> Void

    @State private var orbitAngle: Double = 0
    @State private var floatOffset: CGFloat = 5
    @State private var pulse1Scale: CGFloat = 0.78
    @State private var pulse1Opacity: Double = 0.75
    @State private var pulse2Scale: CGFloat = 0.78
    @State private var pulse2Opacity: Double = 0.75

    public init(
        title: String,
        versionName: String,
        percent: Int,
        statusText: String,
        palette: ThemePalette,
        onCancel: @escaping () -> Void
    ) {
        self.title = title
        self.versionName = versionName
        self.percent = percent
        self.statusText = statusText
        self.palette = palette
        self.onCancel = onCancel
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(palette.accentCyan, lineWidth: 2.5)
                        .frame(width: 88, height: 88)
                        .scaleEffect(pulse1Scale)
                        .opacity(pulse1Opacity)

                    Circle()
                        .stroke(palette.accentCyan, lineWidth: 2.5)
                        .frame(width: 88, height: 88)
                        .scaleEffect(pulse2Scale)
                        .opacity(pulse2Opacity)

                    Circle()
                        .stroke(
                            AngularGradient(
                                gradient: Gradient(colors: [
                                    .clear,
                                    palette.primary,
                                    palette.accentCyan
                                ]),
                                center: .center
                            ),
                            style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                        )
                        .frame(width: 102, height: 102)
                        .rotationEffect(.degrees(orbitAngle))

                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(ThemeTokens.icLauncherBg)
                        .frame(width: 72, height: 72)
                        .overlay(
                            Image("BrandLogo")
                                .resizable()
                                .scaledToFit()
                                .padding(10)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .stroke(palette.primary, lineWidth: 1.5)
                        )
                        .shadow(color: Color.black.opacity(0.35), radius: 8, y: 4)
                        .offset(y: floatOffset)
                }
                .frame(width: 136, height: 136)

                Text(title)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(palette.textPrimary)

                Text("v\(versionName)")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(palette.primary)

                if percent >= 0 {
                    ProgressView(value: Double(min(max(percent, 0), 100)), total: 100.0)
                        .progressViewStyle(.linear)
                        .tint(palette.primary)
                        .padding(.top, 4)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(palette.primary)
                        .padding(.top, 4)
                }

                Text(statusText)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(palette.textSecondary)

                Button("Cancel") {
                    onCancel()
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(palette.secondary)
                .padding(.top, 4)
            }
            .padding(24)
            .frame(maxWidth: 320)
            .background(palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(palette.outline, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.4), radius: 18, y: 8)
            .padding(24)
        }
        .onAppear {
            withAnimation(.linear(duration: 1.5).repeatForever(autoreverses: false)) {
                orbitAngle = 360
            }
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                floatOffset = -5
            }
            withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) {
                pulse1Scale = 1.55
                pulse1Opacity = 0.0
            }
            withAnimation(.easeOut(duration: 1.4).delay(0.7).repeatForever(autoreverses: false)) {
                pulse2Scale = 1.55
                pulse2Opacity = 0.0
            }
        }
    }
}
