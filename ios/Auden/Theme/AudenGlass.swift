// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI
import UIKit

/// Exact metrics read from the Android app (`FloatingBottomBar.kt`, `MiniPlayer.kt`, `LiquidGlass.kt`).
/// See `docs/IOS_UI_PARITY.md` for the Android file behind each value.
public enum AudenMetrics {
    public static let navGutter: CGFloat = 19          // NAV_BAR_GUTTER
    public static let navLift: CGFloat = 6             // NAV_BAR_LIFT
    public static let pillInset: CGFloat = 4           // PILL_INSET
    public static let tabIconSize: CGFloat = 28        // TAB_ICON_SIZE
    public static let tabLabelSize: CGFloat = 10       // tabLabelStyle(): 10sp, +0.5 tracking
    public static let tabLabelTracking: CGFloat = 0.5
    public static let tabGap: CGFloat = 6              // gapPx in FloatingBottomBar
    public static let edgeWidth: CGFloat = 0.4         // GLASS_EDGE_WIDTH
    public static let edgeOpacity: Double = 0.055      // GLASS_EDGE_COLOR alpha
    public static let miniEdgeWidth: CGFloat = 0.5     // MiniPlayer border
    public static let miniEdgeOpacity: Double = 0.10
    public static let miniArt: CGFloat = 40
    public static let miniArtCorner: CGFloat = 8       // ART_CORNER
    public static let miniPadH: CGFloat = 12           // ROW_PADDING_HORIZONTAL
    public static let miniPadV: CGFloat = 8            // ROW_PADDING_VERTICAL
    public static let miniGlyphSlot: CGFloat = 40      // GLYPH_SLOT
    public static let miniGlyphSize: CGFloat = 32      // GLYPH_SIZE
    public static let miniTransportGap: CGFloat = 8    // TRANSPORT_GAP
    public static let miniTitleGap: CGFloat = 10
    public static let glassPressGrow: CGFloat = 1.14   // GLASS_PRESS_GROW
    public static let indicatorOpacity: Double = 0.14  // accentIndicator alpha
    public static let stretch: CGFloat = 0.16          // STRETCH
    public static let squash: CGFloat = 0.5            // SQUASH
    /// `GlassSpring` = spring(damping 0.72, stiffness 320): period 2π/√320 s.
    public static let glassSpringResponse: Double = 2 * Double.pi / 320.0.squareRoot()
    public static let glassSpringDamping: Double = 0.72
    /// `LYRIC_EASING` and `LYRIC_SETTLE_MS` from `PlayerLyrics.kt`.
    public static let lyricSettle: Double = 0.4
}

public extension Animation {
    /// Android `GlassSpring` (FloatingBottomBar.kt).
    static var audenGlassSpring: Animation {
        .spring(response: AudenMetrics.glassSpringResponse, dampingFraction: AudenMetrics.glassSpringDamping)
    }
    /// Android `LYRIC_EASING = CubicBezierEasing(0.41, 0, 0.12, 0.99)` over 400 ms.
    static var audenLyric: Animation {
        .timingCurve(0.41, 0, 0.12, 0.99, duration: AudenMetrics.lyricSettle)
    }
}

/// Whether the iOS 26 Liquid Glass APIs are available at runtime.
public enum AudenGlassSupport {
    public static var isNative: Bool {
        if #available(iOS 26, *) { return true }
        return false
    }
}

/// Haptics used where Android calls `rememberHaptics()`.
public enum AudenHaptics {
    @MainActor public static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
    @MainActor public static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    @MainActor public static func medium() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
}

@available(iOS 26.0, *)
private func audenNativeGlass(interactive: Bool, tint: Color?) -> Glass {
    var glass: Glass = .regular
    if let tint { glass = glass.tint(tint) }
    if interactive { glass = glass.interactive() }
    return glass
}

private struct AudenGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let tint: Color?
    let solidFill: Color
    let edgeWidth: CGFloat
    let edgeOpacity: Double
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if reduceTransparency {
            // Reduce Transparency: opaque surface (Android `reduceDynamicBlur` -> `background(container)`).
            content
                .background(solidFill, in: shape)
                .overlay(shape.strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
        } else if #available(iOS 26, *) {
            content.glassEffect(audenNativeGlass(interactive: interactive, tint: tint), in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(Color.white.opacity(max(edgeOpacity, colorScheme == .dark ? 0.10 : 0.0)), lineWidth: edgeWidth))
                .overlay(shape.strokeBorder(Color.black.opacity(colorScheme == .dark ? 0 : 0.06), lineWidth: 0.5))
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.12), radius: 14, y: 6)
        }
    }
}

public extension View {
    /// The one glass of the app: native `glassEffect` on iOS 26+, material + hairline edge below,
    /// opaque under Reduce Transparency. Use on controls and navigation only, never over lyrics text.
    func audenGlass<S: InsettableShape>(
        in shape: S,
        interactive: Bool = false,
        tint: Color? = nil,
        solidFill: Color = Color(uiColor: .secondarySystemBackground),
        edgeWidth: CGFloat = AudenMetrics.edgeWidth,
        edgeOpacity: Double = AudenMetrics.edgeOpacity
    ) -> some View {
        modifier(AudenGlassModifier(
            shape: shape, interactive: interactive, tint: tint, solidFill: solidFill,
            edgeWidth: edgeWidth, edgeOpacity: edgeOpacity
        ))
    }

    /// Shared identity for Liquid Glass morphing (`glassEffectID`); no-op before iOS 26.
    @ViewBuilder
    func audenGlassID(_ id: some Hashable & Sendable, in namespace: Namespace.ID) -> some View {
        if #available(iOS 26, *) {
            self.glassEffectID(id, in: namespace)
        } else {
            self
        }
    }

    /// `.buttonStyle(.glass)` / `.glassProminent` on iOS 26+, a material capsule below.
    @ViewBuilder
    func audenGlassButtonStyle(prominent: Bool = false) -> some View {
        if #available(iOS 26, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
            } else {
                self.buttonStyle(.glass)
            }
        } else {
            self.buttonStyle(AudenFallbackGlassButtonStyle(prominent: prominent))
        }
    }

    /// Native soft scroll edge under toolbars (iOS 26); no-op before.
    @ViewBuilder
    func audenSoftScrollEdge() -> some View {
        if #available(iOS 26, *) {
            self.scrollEdgeEffectStyle(.soft, for: .all)
        } else {
            self
        }
    }
}

/// Wraps content in `GlassEffectContainer` (iOS 26) so neighbouring glass blends and morphs.
public struct AudenGlassContainer<Content: View>: View {
    private let spacing: CGFloat
    private let content: Content

    public init(spacing: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

struct AudenFallbackGlassButtonStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .background {
                if prominent {
                    Capsule().fill(Color.accentColor)
                } else if reduceTransparency {
                    Capsule().fill(Color(uiColor: .secondarySystemBackground))
                } else {
                    Capsule().fill(.ultraThinMaterial)
                }
            }
            .overlay(Capsule().strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.10 : 0.0), lineWidth: AudenMetrics.miniEdgeWidth))
            .scaleEffect(configuration.isPressed && !reduceMotion ? AudenMetrics.glassPressGrow : 1)
            .animation(reduceMotion ? nil : .audenGlassSpring, value: configuration.isPressed)
    }
}
