import SwiftUI

public extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch cleaned.count {
        case 6:
            (a, r, g, b) = (255, (int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = ((int >> 24) & 0xFF, (int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: Double(a) / 255.0
        )
    }
}

public struct ThemePalette: Equatable, Sendable {
    public let mode: AppThemeMode
    public let backgroundHex: String
    public let surfaceHex: String
    public let surfaceElevatedHex: String
    public let outlineHex: String
    public let primaryHex: String
    public let onPrimaryHex: String
    public let primaryContainerHex: String
    public let onPrimaryContainerHex: String
    public let tertiaryHex: String
    public let accentCyanContainerHex: String
    public let secondaryHex: String
    public let onSecondaryHex: String
    public let textPrimaryHex: String
    public let textSecondaryHex: String
    public let colorScheme: ColorScheme

    public var background: Color { Color(hex: backgroundHex) }
    public var surface: Color { Color(hex: surfaceHex) }
    public var surfaceElevated: Color { Color(hex: surfaceElevatedHex) }
    public var outline: Color { Color(hex: outlineHex) }
    public var primary: Color { Color(hex: primaryHex) }
    public var onPrimary: Color { Color(hex: onPrimaryHex) }
    public var primaryContainer: Color { Color(hex: primaryContainerHex) }
    public var onPrimaryContainer: Color { Color(hex: onPrimaryContainerHex) }
    public var tertiary: Color { Color(hex: tertiaryHex) }
    public var accentCyan: Color { Color(hex: tertiaryHex) }
    public var accentCyanContainer: Color { Color(hex: accentCyanContainerHex) }
    public var secondary: Color { Color(hex: secondaryHex) }
    public var onSecondary: Color { Color(hex: onSecondaryHex) }
    public var textPrimary: Color { Color(hex: textPrimaryHex) }
    public var textSecondary: Color { Color(hex: textSecondaryHex) }

    public static let dark = ThemePalette(
        mode: .dark,
        backgroundHex: "#0B101B",
        surfaceHex: "#131A2A",
        surfaceElevatedHex: "#1B2438",
        outlineHex: "#2A3652",
        primaryHex: "#FF9F1C",
        onPrimaryHex: "#1A1000",
        primaryContainerHex: "#3B2600",
        onPrimaryContainerHex: "#FFD89B",
        tertiaryHex: "#38BDF8",
        accentCyanContainerHex: "#0D2C44",
        secondaryHex: "#F43F5E",
        onSecondaryHex: "#FFFFFF",
        textPrimaryHex: "#F8FAFC",
        textSecondaryHex: "#94A3B8",
        colorScheme: .dark
    )

    public static let light = ThemePalette(
        mode: .light,
        backgroundHex: "#F8FAFC",
        surfaceHex: "#FFFFFF",
        surfaceElevatedHex: "#F1F5F9",
        outlineHex: "#CBD5E1",
        primaryHex: "#D97706",
        onPrimaryHex: "#FFFFFF",
        primaryContainerHex: "#FEF3C7",
        onPrimaryContainerHex: "#78350F",
        tertiaryHex: "#0284C7",
        accentCyanContainerHex: "#E0F2FE",
        secondaryHex: "#E11D48",
        onSecondaryHex: "#FFFFFF",
        textPrimaryHex: "#0F172A",
        textSecondaryHex: "#475569",
        colorScheme: .light
    )

    public static let pink = ThemePalette(
        mode: .pink,
        backgroundHex: "#FFF0F5",
        surfaceHex: "#FFFFFF",
        surfaceElevatedHex: "#FFE4EE",
        outlineHex: "#F9A8D4",
        primaryHex: "#E11D74",
        onPrimaryHex: "#FFFFFF",
        primaryContainerHex: "#FCE7F3",
        onPrimaryContainerHex: "#831843",
        tertiaryHex: "#DB2777",
        accentCyanContainerHex: "#FCE7F3",
        secondaryHex: "#BE123C",
        onSecondaryHex: "#FFFFFF",
        textPrimaryHex: "#3B0726",
        textSecondaryHex: "#831843",
        colorScheme: .light
    )

    public static func palette(for mode: AppThemeMode) -> ThemePalette {
        switch mode {
        case .dark: return .dark
        case .light: return .light
        case .pink: return .pink
        }
    }
}

public extension AppThemeMode {
    var palette: ThemePalette {
        ThemePalette.palette(for: self)
    }
}

public enum ThemeTokens {
    public static let warningContainerHex = "#2B1E05"
    public static let warningStrokeHex = "#FF9F1C"
    public static let warningTextPrimaryHex = "#F8FAFC"
    public static let warningTextSecondaryHex = "#CBD5E1"
    public static let icLauncherBgHex = "#141B29"

    public static var warningContainer: Color { Color(hex: warningContainerHex) }
    public static var warningStroke: Color { Color(hex: warningStrokeHex) }
    public static var warningTextPrimary: Color { Color(hex: warningTextPrimaryHex) }
    public static var warningTextSecondary: Color { Color(hex: warningTextSecondaryHex) }
    public static var icLauncherBg: Color { Color(hex: icLauncherBgHex) }
}

private struct ThemePaletteKey: EnvironmentKey {
    static let defaultValue: ThemePalette = .dark
}

public extension EnvironmentValues {
    var themePalette: ThemePalette {
        get { self[ThemePaletteKey.self] }
        set { self[ThemePaletteKey.self] = newValue }
    }
}

public struct ThemedCardModifier: ViewModifier {
    let palette: ThemePalette
    let cornerRadius: CGFloat
    let elevated: Bool

    public init(palette: ThemePalette, cornerRadius: CGFloat = 18, elevated: Bool = false) {
        self.palette = palette
        self.cornerRadius = cornerRadius
        self.elevated = elevated
    }

    public func body(content: Content) -> some View {
        content
            .padding(16)
            .background(elevated ? palette.surfaceElevated : palette.surface)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(palette.outline, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

public extension View {
    func themedCard(_ palette: ThemePalette, cornerRadius: CGFloat = 18, elevated: Bool = false) -> some View {
        modifier(ThemedCardModifier(palette: palette, cornerRadius: cornerRadius, elevated: elevated))
    }
}
