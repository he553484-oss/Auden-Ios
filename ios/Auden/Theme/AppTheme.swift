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

/// Apple Music SF Pro typography scale ported from `Theme.kt`.
public struct AppTypography {
    public static func displayLarge(_ mode: AppTypographyMode = .appleMusic) -> Font {
        .system(size: 34, weight: mode == .legacy ? .heavy : .bold, design: .default)
    }

    public static func headlineLarge(_ mode: AppTypographyMode = .appleMusic) -> Font {
        .system(size: 30, weight: mode == .legacy ? .heavy : .bold, design: .default)
    }

    public static func headlineMedium(_ mode: AppTypographyMode = .appleMusic) -> Font {
        .system(size: 22, weight: mode == .legacy ? .bold : .semibold, design: .default)
    }

    public static func titleLarge(_ mode: AppTypographyMode = .appleMusic) -> Font {
        .system(size: 20, weight: mode == .legacy ? .bold : .semibold, design: .default)
    }

    public static func titleMedium(_ mode: AppTypographyMode = .appleMusic) -> Font {
        .system(size: 16, weight: .semibold, design: .default)
    }

    public static func bodyLarge() -> Font {
        .system(size: 16, weight: .regular, design: .default)
    }

    public static func bodyMedium() -> Font {
        .system(size: 14, weight: .regular, design: .default)
    }

    public static func labelMedium() -> Font {
        .system(size: 12, weight: .semibold, design: .default)
    }

    public static func labelSmall() -> Font {
        .system(size: 11, weight: .semibold, design: .default)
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
