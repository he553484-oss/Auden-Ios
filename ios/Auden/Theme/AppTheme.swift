// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI

public enum ThemeMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return "Sistema"
        case .light: return "Claro"
        case .dark: return "Oscuro"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

public enum AppTypographyMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case appleMusic
    case legacy

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .appleMusic: return "Apple Music"
        case .legacy: return "Clásica"
        }
    }
}

/// Core color tokens ported from `app/.../ui/theme/Theme.kt`.
public struct AppThemeColors: Sendable {
    public let primary: Color
    public let onPrimary: Color
    public let background: Color
    public let onBackground: Color
    public let surface: Color
    public let onSurface: Color
    public let surfaceVariant: Color
    public let onSurfaceVariant: Color
    public let outline: Color
    public let accentRed: Color

    public static let dark = AppThemeColors(
        primary: .white,
        onPrimary: .black,
        background: .black,
        onBackground: .white,
        surface: Color(rgb: 0x0D0D0F),
        onSurface: .white,
        surfaceVariant: Color(rgb: 0x1C1C1E),
        onSurfaceVariant: Color(rgb: 0x8E8E93),
        outline: Color(rgb: 0x2C2C2E),
        accentRed: Color(rgb: 0xFA2D48)
    )

    public static let light = AppThemeColors(
        primary: .black,
        onPrimary: .white,
        background: .white,
        onBackground: .black,
        surface: Color(rgb: 0xF7F7F9),
        onSurface: .black,
        surfaceVariant: Color(rgb: 0xF2F2F7),
        onSurfaceVariant: Color(rgb: 0x6E6E73),
        outline: Color(rgb: 0xE5E5EA),
        accentRed: Color(rgb: 0xFA2D48)
    )

    public static func resolve(isDark: Bool) -> AppThemeColors {
        isDark ? .dark : .light
    }
}

/// SF Pro type scale ported from `app/.../ui/theme/Theme.kt` (`BitChordTypography` / `LegacyTypography`).
/// Android draws every weight one cut lighter than asked (see `SFProDisplay`): W800 draws Bold, W700 Semibold,
/// W600 Medium. The weights below are the drawn ones. Letter spacing lives in `AppTextStyle.tracking`.
public struct AppTypography {
    public static func displayLarge(_ mode: AppTypographyMode = .appleMusic) -> Font {
        .system(size: 34, weight: mode == .legacy ? .heavy : .bold)
    }

    public static func headlineLarge(_ mode: AppTypographyMode = .appleMusic) -> Font {
        .system(size: 30, weight: mode == .legacy ? .heavy : .bold)
    }

    public static func headlineMedium(_ mode: AppTypographyMode = .appleMusic) -> Font {
        .system(size: 22, weight: mode == .legacy ? .bold : .semibold)
    }

    public static func titleLarge(_ mode: AppTypographyMode = .appleMusic) -> Font {
        .system(size: 20, weight: mode == .legacy ? .bold : .semibold)
    }

    public static func titleMedium(_ mode: AppTypographyMode = .appleMusic) -> Font {
        .system(size: 16, weight: mode == .legacy ? .semibold : .medium)
    }

    public static func bodyLarge() -> Font {
        .system(size: 16, weight: .regular)
    }

    public static func bodyMedium() -> Font {
        .system(size: 14, weight: .regular)
    }

    public static func labelMedium() -> Font {
        .system(size: 12, weight: .medium)
    }

    public static func labelSmall() -> Font {
        .system(size: 11, weight: .medium)
    }
}

/// Text styles of the Android scale; `audenFont(_:)` applies font and letter spacing together.
public enum AppTextStyle: CaseIterable, Sendable {
    case displayLarge, headlineLarge, headlineMedium, titleLarge, titleMedium
    case bodyLarge, bodyMedium, labelMedium, labelSmall

    public func font(_ mode: AppTypographyMode = .appleMusic) -> Font {
        switch self {
        case .displayLarge: return AppTypography.displayLarge(mode)
        case .headlineLarge: return AppTypography.headlineLarge(mode)
        case .headlineMedium: return AppTypography.headlineMedium(mode)
        case .titleLarge: return AppTypography.titleLarge(mode)
        case .titleMedium: return AppTypography.titleMedium(mode)
        case .bodyLarge: return AppTypography.bodyLarge()
        case .bodyMedium: return AppTypography.bodyMedium()
        case .labelMedium: return AppTypography.labelMedium()
        case .labelSmall: return AppTypography.labelSmall()
        }
    }

    /// `letterSpacing` in `Theme.kt`, in points.
    public func tracking(_ mode: AppTypographyMode = .appleMusic) -> CGFloat {
        switch (self, mode) {
        case (.displayLarge, .appleMusic): return -0.5
        case (.headlineLarge, .appleMusic): return -0.4
        case (.headlineMedium, .appleMusic): return -0.25
        case (.titleLarge, .appleMusic): return -0.2
        case (.titleMedium, .appleMusic): return 0.05
        case (.bodyLarge, .appleMusic): return 0.2
        case (.bodyMedium, .appleMusic): return 0.3
        case (.labelMedium, .appleMusic): return 0.25
        case (.labelSmall, .appleMusic): return 0.3
        case (.displayLarge, .legacy): return -0.8
        case (.headlineLarge, .legacy): return -0.7
        case (.headlineMedium, .legacy): return -0.4
        case (.titleLarge, .legacy): return -0.3
        case (.titleMedium, .legacy): return -0.2
        default: return 0
        }
    }
}

private struct AudenFontModifier: ViewModifier {
    let style: AppTextStyle
    @AppStorage("auden.theme.typography") private var rawMode = AppTypographyMode.appleMusic.rawValue

    func body(content: Content) -> some View {
        let mode = AppTypographyMode(rawValue: rawMode) ?? .appleMusic
        content
            .font(style.font(mode))
            .tracking(style.tracking(mode))
    }
}

public extension View {
    /// Font + letter spacing of the Android type scale, following the user's typography setting.
    func audenFont(_ style: AppTextStyle) -> some View {
        modifier(AudenFontModifier(style: style))
    }
}

@MainActor
public final class ThemeSettings: ObservableObject {
    @Published public var mode: ThemeMode {
        didSet { defaults.set(mode.rawValue, forKey: Keys.themeMode) }
    }
    @Published public var accent: AccentChoice {
        didSet { defaults.set(accent.rawValue, forKey: Keys.accent) }
    }
    @Published public var typography: AppTypographyMode {
        didSet { defaults.set(typography.rawValue, forKey: Keys.typography) }
    }
    @Published public var dynamicArtworkTheme: Bool {
        didSet { defaults.set(dynamicArtworkTheme, forKey: Keys.dynamicArtworkTheme) }
    }
    @Published public var reduceAnimation: Bool {
        didSet { defaults.set(reduceAnimation, forKey: Keys.reduceAnimation) }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.mode = ThemeMode(rawValue: defaults.string(forKey: Keys.themeMode) ?? "") ?? .system
        self.accent = AccentChoice.fromKey(defaults.string(forKey: Keys.accent))
        self.typography = AppTypographyMode(rawValue: defaults.string(forKey: Keys.typography) ?? "") ?? .appleMusic
        if defaults.object(forKey: Keys.dynamicArtworkTheme) == nil {
            self.dynamicArtworkTheme = true
        } else {
            self.dynamicArtworkTheme = defaults.bool(forKey: Keys.dynamicArtworkTheme)
        }
        self.reduceAnimation = defaults.bool(forKey: Keys.reduceAnimation)
    }

    public func isDark(systemScheme: ColorScheme) -> Bool {
        switch mode {
        case .system: return systemScheme == .dark
        case .light: return false
        case .dark: return true
        }
    }

    private enum Keys {
        static let themeMode = "auden.theme.mode"
        static let accent = "auden.theme.accent"
        static let typography = "auden.theme.typography"
        static let dynamicArtworkTheme = "auden.theme.dynamicArtwork"
        static let reduceAnimation = "auden.theme.reduceAnimation"
    }
}
