import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public enum Tactile3DVariant {
    case primary
    case danger
    case surface
}

public struct Tactile3DButtonStyle: ButtonStyle {
    public let variant: Tactile3DVariant
    public let palette: ThemePalette
    public var cornerRadius: CGFloat = 14
    public var height: CGFloat = 50
    public var ledgeHeight: CGFloat = 4

    public init(
        variant: Tactile3DVariant,
        palette: ThemePalette,
        cornerRadius: CGFloat = 14,
        height: CGFloat = 50,
        ledgeHeight: CGFloat = 4
    ) {
        self.variant = variant
        self.palette = palette
        self.cornerRadius = cornerRadius
        self.height = height
        self.ledgeHeight = ledgeHeight
    }

    public func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let topOffset: CGFloat = pressed ? ledgeHeight - 1 : 0
        let bottomPadding: CGFloat = pressed ? 1 : ledgeHeight

        return ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(ledgeColor(pressed: pressed))
                .padding(.top, 3)

            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(topGradient(pressed: pressed))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(strokeColor(pressed: pressed), lineWidth: 1)
                )
                .padding(.top, topOffset)
                .padding(.bottom, bottomPadding)

            configuration.label
                .foregroundColor(labelColor)
                .offset(y: pressed ? 1.5 : -1.5)
        }
        .frame(height: height)
        .scaleEffect(pressed ? 0.97 : 1.0)
        .animation(
            pressed
                ? .easeInOut(duration: 0.065)
                : .spring(response: 0.28, dampingFraction: 0.55),
            value: pressed
        )
        .onChange(of: pressed) { isNowPressed in
            #if canImport(UIKit)
            if isNowPressed {
                let generator = UIImpactFeedbackGenerator(style: .light)
                generator.impactOccurred()
            }
            #endif
        }
    }

    private func ledgeColor(pressed: Bool) -> Color {
        switch variant {
        case .primary:
            return Color(hex: pressed ? "#9A4505" : "#B45309")
        case .danger:
            return Color(hex: pressed ? "#881337" : "#9F1239")
        case .surface:
            return palette.outline
        }
    }

    private func topGradient(pressed: Bool) -> LinearGradient {
        switch variant {
        case .primary:
            let colors = pressed
                ? [Color(hex: "#FFA726"), Color(hex: "#EA8C0C")]
                : [Color(hex: "#FFB84D"), Color(hex: "#FF9F1C")]
            return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
        case .danger:
            let colors = pressed
                ? [Color(hex: "#E11D48"), Color(hex: "#BE123C")]
                : [Color(hex: "#FB7185"), Color(hex: "#E11D48")]
            return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
        case .surface:
            let color = pressed ? palette.surface : palette.surfaceElevated
            return LinearGradient(colors: [color, color], startPoint: .top, endPoint: .bottom)
        }
    }

    private func strokeColor(pressed: Bool) -> Color {
        switch variant {
        case .primary:
            return Color(hex: pressed ? "#FFCC75" : "#FFD58A")
        case .danger:
            return Color(hex: "#FDA4AF")
        case .surface:
            return pressed ? palette.primary : palette.outline
        }
    }

    private var labelColor: Color {
        switch variant {
        case .primary:
            return Color(hex: "#1A1000")
        case .danger:
            return .white
        case .surface:
            return palette.textPrimary
        }
    }
}

public struct Tactile3DButton<Label: View>: View {
    public let variant: Tactile3DVariant
    public let palette: ThemePalette
    public var cornerRadius: CGFloat = 14
    public var height: CGFloat = 50
    public let action: () -> Void
    @ViewBuilder public let label: () -> Label

    public init(
        variant: Tactile3DVariant,
        palette: ThemePalette,
        cornerRadius: CGFloat = 14,
        height: CGFloat = 50,
        action: @escaping () -> Void,
        @ViewBuilder label: @escaping () -> Label
    ) {
        self.variant = variant
        self.palette = palette
        self.cornerRadius = cornerRadius
        self.height = height
        self.action = action
        self.label = label
    }

    public var body: some View {
        Button(action: action) {
            label()
                .font(.system(size: 13, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(
            Tactile3DButtonStyle(
                variant: variant,
                palette: palette,
                cornerRadius: cornerRadius,
                height: height
            )
        )
    }
}
