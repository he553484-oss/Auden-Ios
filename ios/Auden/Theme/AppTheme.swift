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

    public var pointSize: CGFloat {
        switch self {
        case .displayLarge: return 34
        case .headlineLarge: return 30
        case .headlineMedium: return 22
        case .titleLarge: return 20
        case .titleMedium: return 16
        case .bodyLarge: return 16
        case .bodyMedium: return 14
        case .labelMedium: return 12
        case .labelSmall: return 11
        }
    }

    public func weight(_ mode: AppTypographyMode = .appleMusic) -> Font.Weight {
        switch (self, mode) {
        case (.displayLarge, .legacy), (.headlineLarge, .legacy): return .heavy
        case (.displayLarge, .appleMusic), (.headlineLarge, .appleMusic): return .bold
        case (.headlineMedium, .legacy), (.titleLarge, .legacy): return .bold
        case (.headlineMedium, .appleMusic), (.titleLarge, .appleMusic): return .semibold
        case (.titleMedium, .legacy): return .semibold
        case (.titleMedium, .appleMusic): return .medium
        case (.bodyLarge, _), (.bodyMedium, _): return .regular
        case (.labelMedium, _), (.labelSmall, _): return .medium
        }
    }

    public static func dynamicScale(for size: DynamicTypeSize) -> CGFloat {
        switch size {
        case .xSmall: return 0.85
        case .small: return 0.90
        case .medium: return 0.95
        case .large: return 1.0
        case .xLarge: return 1.08
        case .xxLarge: return 1.16
        case .xxxLarge: return 1.24
        case .accessibility1: return 1.32
        case .accessibility2: return 1.40
        case .accessibility3: return 1.48
        case .accessibility4: return 1.54
        case .accessibility5: return 1.60
        @unknown default: return 1.0
        }
    }

    public func font(_ mode: AppTypographyMode = .appleMusic, dynamicTypeSize: DynamicTypeSize = .large) -> Font {
        let scaled = (pointSize * Self.dynamicScale(for: dynamicTypeSize)).rounded()
        return .system(size: scaled, weight: weight(mode))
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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        let mode = AppTypographyMode(rawValue: rawMode) ?? .appleMusic
        content
            .font(style.font(mode, dynamicTypeSize: dynamicTypeSize))
            .tracking(style.tracking(mode))
    }
}

public extension View {
    /// Font + letter spacing of the Android type scale, following the user's typography setting.
    func audenFont(_ style: AppTextStyle) -> some View {
        modifier(AudenFontModifier(style: style))
    }
}

public enum PlayerBackdropStyle: String, CaseIterable, Identifiable, Sendable {
    case appleMusic
    case blurredArtwork
    case classic

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .appleMusic: return "Apple Music"
        case .blurredArtwork: return "Portada"
        case .classic: return "Clásico"
        }
    }

    public var subtitle: String {
        switch self {
        case .appleMusic: return "Malla líquida vibrante 1:1 estilo Apple Music"
        case .blurredArtwork: return "La misma portada desenfocada en lugar de colores planos"
        case .classic: return "Desenfoque de portada clásico con degradado"
        }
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
    @Published public var playerBackdropStyle: PlayerBackdropStyle {
        didSet { defaults.set(playerBackdropStyle.rawValue, forKey: Keys.playerBackdropStyle) }
    }
    @Published public var blurredArtworkInLyrics: Bool {
        didSet { defaults.set(blurredArtworkInLyrics, forKey: Keys.blurredArtworkInLyrics) }
    }
    @Published public var reactiveBackdrop: Bool {
        didSet {
            defaults.set(reactiveBackdrop, forKey: Keys.reactiveBackdrop)
            AudioReactivityMonitor.shared.setEnabledPreference(reactiveBackdrop)
        }
    }
    @Published public var reduceAnimation: Bool {
        didSet { defaults.set(reduceAnimation, forKey: Keys.reduceAnimation) }
    }
    @Published public var fullBleedArtwork: Bool {
        didSet { defaults.set(fullBleedArtwork, forKey: Keys.fullBleedArtwork) }
    }
    @Published public var animatedCoverArt: Bool {
        didSet { defaults.set(animatedCoverArt, forKey: Keys.animatedCoverArt) }
    }
    @Published public var lockScreenFullArtwork: Bool {
        didSet {
            defaults.set(lockScreenFullArtwork, forKey: Keys.lockScreenFullArtwork)
            LockScreenArtworkService.shared.setEnabledPreference(lockScreenFullArtwork)
        }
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
        self.playerBackdropStyle = PlayerBackdropStyle(rawValue: defaults.string(forKey: Keys.playerBackdropStyle) ?? "") ?? .appleMusic
        self.blurredArtworkInLyrics = defaults.bool(forKey: Keys.blurredArtworkInLyrics)
        let initialReactive: Bool = defaults.object(forKey: Keys.reactiveBackdrop) == nil
            ? true
            : defaults.bool(forKey: Keys.reactiveBackdrop)
        self.reactiveBackdrop = initialReactive
        AudioReactivityMonitor.shared.setEnabledPreference(initialReactive)
        self.reduceAnimation = defaults.bool(forKey: Keys.reduceAnimation)
        self.fullBleedArtwork = defaults.bool(forKey: Keys.fullBleedArtwork)
        if defaults.object(forKey: Keys.animatedCoverArt) == nil {
            self.animatedCoverArt = true
        } else {
            self.animatedCoverArt = defaults.bool(forKey: Keys.animatedCoverArt)
        }
        let initialLockScreen: Bool = defaults.object(forKey: Keys.lockScreenFullArtwork) == nil
            ? true
            : defaults.bool(forKey: Keys.lockScreenFullArtwork)
        self.lockScreenFullArtwork = initialLockScreen
        LockScreenArtworkService.shared.setEnabledPreference(initialLockScreen)
    }

    public func effectiveBackdropStyle(forLyrics: Bool) -> PlayerBackdropStyle {
        if forLyrics {
            return blurredArtworkInLyrics
                ? .blurredArtwork
                : (playerBackdropStyle == .blurredArtwork ? .appleMusic : playerBackdropStyle)
        }
        return playerBackdropStyle
    }

    public func isDark(systemScheme: ColorScheme) -> Bool {
        switch mode {
        case .system: return systemScheme == .dark
        case .light: return false
        case .dark: return true
        }
    }

    public nonisolated static var prefersOpticalBlurDefault: Bool {
        let defaults = UserDefaults.standard
        let rawStyle = defaults.string(forKey: Keys.playerBackdropStyle)
        return rawStyle == PlayerBackdropStyle.blurredArtwork.rawValue
            || defaults.bool(forKey: Keys.blurredArtworkInLyrics)
    }

    private enum Keys {
        static let themeMode = "auden.theme.mode"
        static let accent = "auden.theme.accent"
        static let typography = "auden.theme.typography"
        static let dynamicArtworkTheme = "auden.theme.dynamicArtwork"
        static let playerBackdropStyle = "auden.theme.playerBackdropStyle"
        static let blurredArtworkInLyrics = "auden.theme.blurredArtworkInLyrics"
        static let reactiveBackdrop = "auden.theme.reactiveBackdrop"
        static let reduceAnimation = "auden.theme.reduceAnimation"
        static let fullBleedArtwork = "auden.theme.fullBleedArtwork"
        static let animatedCoverArt = "auden.theme.animatedCoverArt"
        static let lockScreenFullArtwork = "auden.theme.lockScreenFullArtwork"
    }
}
