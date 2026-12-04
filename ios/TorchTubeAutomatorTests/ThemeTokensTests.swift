import XCTest
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
@testable import TorchTubeAutomator

final class ThemeTokensTests: XCTestCase {

    func testDarkPaletteMatchesExactAndroidColorTokens() {
        let dark = ThemePalette.dark
        XCTAssertEqual(.dark, dark.mode)
        XCTAssertEqual(.dark, dark.colorScheme)
        XCTAssertEqual("#0B101B", dark.backgroundHex)
        XCTAssertEqual("#131A2A", dark.surfaceHex)
        XCTAssertEqual("#1B2438", dark.surfaceElevatedHex)
        XCTAssertEqual("#2A3652", dark.outlineHex)
        XCTAssertEqual("#FF9F1C", dark.primaryHex)
        XCTAssertEqual("#1A1000", dark.onPrimaryHex)
        XCTAssertEqual("#3B2600", dark.primaryContainerHex)
        XCTAssertEqual("#FFD89B", dark.onPrimaryContainerHex)
        XCTAssertEqual("#38BDF8", dark.tertiaryHex)
        XCTAssertEqual("#0D2C44", dark.accentCyanContainerHex)
        XCTAssertEqual("#F43F5E", dark.secondaryHex)
        XCTAssertEqual("#FFFFFF", dark.onSecondaryHex)
        XCTAssertEqual("#F8FAFC", dark.textPrimaryHex)
        XCTAssertEqual("#94A3B8", dark.textSecondaryHex)
    }

    func testLightPaletteMatchesExactAndroidColorTokens() {
        let light = ThemePalette.light
        XCTAssertEqual(.light, light.mode)
        XCTAssertEqual(.light, light.colorScheme)
        XCTAssertEqual("#F8FAFC", light.backgroundHex)
        XCTAssertEqual("#FFFFFF", light.surfaceHex)
        XCTAssertEqual("#F1F5F9", light.surfaceElevatedHex)
        XCTAssertEqual("#CBD5E1", light.outlineHex)
        XCTAssertEqual("#D97706", light.primaryHex)
        XCTAssertEqual("#FFFFFF", light.onPrimaryHex)
        XCTAssertEqual("#FEF3C7", light.primaryContainerHex)
        XCTAssertEqual("#78350F", light.onPrimaryContainerHex)
        XCTAssertEqual("#0284C7", light.tertiaryHex)
        XCTAssertEqual("#E11D48", light.secondaryHex)
        XCTAssertEqual("#FFFFFF", light.onSecondaryHex)
        XCTAssertEqual("#0F172A", light.textPrimaryHex)
        XCTAssertEqual("#475569", light.textSecondaryHex)
    }

    func testPinkPaletteMatchesExactAndroidColorTokens() {
        let pink = ThemePalette.pink
        XCTAssertEqual(.pink, pink.mode)
        XCTAssertEqual(.light, pink.colorScheme)
        XCTAssertEqual("#FFF0F5", pink.backgroundHex)
        XCTAssertEqual("#FFFFFF", pink.surfaceHex)
        XCTAssertEqual("#FFE4EE", pink.surfaceElevatedHex)
        XCTAssertEqual("#F9A8D4", pink.outlineHex)
        XCTAssertEqual("#E11D74", pink.primaryHex)
        XCTAssertEqual("#FFFFFF", pink.onPrimaryHex)
        XCTAssertEqual("#FCE7F3", pink.primaryContainerHex)
        XCTAssertEqual("#831843", pink.onPrimaryContainerHex)
        XCTAssertEqual("#DB2777", pink.tertiaryHex)
        XCTAssertEqual("#BE123C", pink.secondaryHex)
        XCTAssertEqual("#FFFFFF", pink.onSecondaryHex)
        XCTAssertEqual("#3B0726", pink.textPrimaryHex)
        XCTAssertEqual("#831843", pink.textSecondaryHex)
    }

    func testSharedWarningAndBrandConstantsAndModeLookup() {
        XCTAssertEqual("#2B1E05", ThemeTokens.warningContainerHex)
        XCTAssertEqual("#FF9F1C", ThemeTokens.warningStrokeHex)
        XCTAssertEqual("#F8FAFC", ThemeTokens.warningTextPrimaryHex)
        XCTAssertEqual("#CBD5E1", ThemeTokens.warningTextSecondaryHex)
        XCTAssertEqual("#141B29", ThemeTokens.icLauncherBgHex)

        XCTAssertEqual(.dark, ThemePalette.palette(for: .dark))
        XCTAssertEqual(.light, ThemePalette.palette(for: .light))
        XCTAssertEqual(.pink, ThemePalette.palette(for: .pink))

        XCTAssertEqual(ThemePalette.dark, AppThemeMode.dark.palette)
        XCTAssertEqual(ThemePalette.light, AppThemeMode.light.palette)
        XCTAssertEqual(ThemePalette.pink, AppThemeMode.pink.palette)

        XCTAssertEqual("Dark", AppThemeMode.dark.displayName)
        XCTAssertEqual("Light", AppThemeMode.light.displayName)
        XCTAssertEqual("Pink", AppThemeMode.pink.displayName)
    }

    func testColorHexParserAndPrefsThemePersistence() {
        #if canImport(UIKit)
        let color = Color(hex: "#FF9F1C")
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        XCTAssertTrue(UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a))
        XCTAssertEqual(1.0, r, accuracy: 0.01)
        XCTAssertEqual(159.0 / 255.0, g, accuracy: 0.01)
        XCTAssertEqual(28.0 / 255.0, b, accuracy: 0.01)
        XCTAssertEqual(1.0, a, accuracy: 0.01)
        #endif

        let suiteName = "com.torchtube.automator.theme.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = Prefs(userDefaults: defaults)
        XCTAssertEqual(.dark, prefs.themeMode)
        for mode in AppThemeMode.allCases {
            prefs.themeMode = mode
            XCTAssertEqual(mode, Prefs(userDefaults: defaults).themeMode)
        }

        defaults.set("INVALID_THEME", forKey: "theme_mode")
        XCTAssertEqual(.dark, Prefs(userDefaults: defaults).themeMode)
    }
}
