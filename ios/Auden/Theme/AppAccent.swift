// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI

/// Accent colors available across tabs, library icons, and active track indicators.
/// Ported from `sharedUi/.../ui/components/AppAccent.kt`.
public enum AccentChoice: String, CaseIterable, Identifiable, Codable, Sendable {
    case blue
    case red
    case green
    case lime
    case yellow
    case orange
    case pink
    case magenta
    case violet
    case white

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .blue: return "Azul"
        case .red: return "Rojo"
        case .green: return "Verde"
        case .lime: return "Lima"
        case .yellow: return "Amarillo"
        case .orange: return "Naranja"
        case .pink: return "Rosa"
        case .magenta: return "Magenta"
        case .violet: return "Violeta"
        case .white: return "Blanco"
        }
    }

    public var hexRGB: UInt32 {
        switch self {
        case .blue: return 0x0A84FF
        case .red: return 0xFC3C53
        case .green: return 0x03BA9E
        case .lime: return 0xB5D609
        case .yellow: return 0xFECA36
        case .orange: return 0xFD7F66
        case .pink: return 0xF770AA
        case .magenta: return 0xDB69DB
        case .violet: return 0x9F5BFC
        case .white: return 0xFFFFFF
        }
    }

    public var navHexRGB: UInt32 {
        switch self {
        case .blue: return 0x4A8BEE
        default: return hexRGB
        }
    }

    public var color: Color { Color(rgb: hexRGB) }

    /// White would disappear on a light background, so it flips to black in light mode.
    public func shown(isLightTheme: Bool) -> Color {
        if self == .white && isLightTheme {
            return .black
        }
        return color
    }

    /// Navigation bar's step of the accent, adjusted for glass legibility.
    public func navColor(isLightTheme: Bool) -> Color {
        if self == .white {
            return shown(isLightTheme: isLightTheme)
        }
        let base = RGBAColor(rgb: navHexRGB)
        if isLightTheme {
            return base.blended(with: .black, fraction: Self.navAccentDarken).swiftUIColor
        } else {
            return base.blended(with: .white, fraction: Self.navAccentLighten).swiftUIColor
        }
    }

    public static func fromKey(_ key: String?) -> AccentChoice {
        guard let key else { return .blue }
        return AccentChoice(rawValue: key) ?? .blue
    }

    private static let navAccentLighten: Double = 0.09
    private static let navAccentDarken: Double = 0.12
}

public struct RGBAColor: Equatable, Sendable {
    public let r: Double
    public let g: Double
    public let b: Double
    public let a: Double

    public static let black = RGBAColor(r: 0, g: 0, b: 0, a: 1)
    public static let white = RGBAColor(r: 1, g: 1, b: 1, a: 1)

    public init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = min(max(r, 0), 1)
        self.g = min(max(g, 0), 1)
        self.b = min(max(b, 0), 1)
        self.a = min(max(a, 0), 1)
    }

    public init(rgb: UInt32, alpha: Double = 1.0) {
        self.r = Double((rgb >> 16) & 0xFF) / 255.0
        self.g = Double((rgb >> 8) & 0xFF) / 255.0
        self.b = Double(rgb & 0xFF) / 255.0
        self.a = alpha
    }

    public var swiftUIColor: Color {
        Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    public func blended(with other: RGBAColor, fraction: Double) -> RGBAColor {
        let t = min(max(fraction, 0), 1)
        return RGBAColor(
            r: r + (other.r - r) * t,
            g: g + (other.g - g) * t,
            b: b + (other.b - b) * t,
            a: a + (other.a - a) * t
        )
    }
}

public extension Color {
    init(rgb: UInt32, opacity: Double = 1.0) {
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}
