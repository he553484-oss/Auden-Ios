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

/// Adaptive iPhone layout metrics tuned for iPhone 15 Pro (393 x 852 pt) while scaling gracefully on compact and Max devices.
public enum AudenDeviceLayout {
    public static func playerHorizontalPadding(for width: CGFloat) -> CGFloat {
        width <= 375 ? 20 : (width >= 420 ? 28 : 26)
    }

    public static func playerCoverSide(width: CGFloat, usableHeight: CGFloat) -> CGFloat {
        min(width - playerHorizontalPadding(for: width) * 2, max(210, min(344, usableHeight * 0.445)))
    }

    public static func fullBleedHeroHeight(width: CGFloat, totalHeight: CGFloat) -> CGFloat {
        min(totalHeight * 0.64, max(width * 1.15, totalHeight * 0.56))
    }

    public static func detailHeroHeight(width: CGFloat, isArtist: Bool) -> CGFloat {
        isArtist ? min(430, max(360, width * 1.04)) : min(440, max(380, width * 1.08))
    }

    public static func featuredCardSize(for containerWidth: CGFloat) -> CGSize {
        let w = min(276, max(236, ((containerWidth - 40) * 0.72).rounded()))
        return CGSize(width: w, height: (w * 1.31).rounded())
    }

    public static func standardCardSide(for containerWidth: CGFloat) -> CGFloat {
        min(176, max(148, ((containerWidth - 54) / 2.15).rounded()))
    }

    @MainActor public static func realSafeAreaInsets(fallback: EdgeInsets) -> EdgeInsets {
        if fallback.top > 0 || fallback.bottom > 0 { return fallback }
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        let insets = (windows.first(where: \.isKeyWindow) ?? windows.first)?.safeAreaInsets ?? .zero
        return EdgeInsets(top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right)
    }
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
    static var audenAppleSpring: Animation {
        .spring(response: 0.42, dampingFraction: 0.84)
    }
    static var audenSnappySpring: Animation {
        .spring(response: 0.28, dampingFraction: 0.78)
    }
    static var audenBouncySpring: Animation {
        .spring(response: 0.36, dampingFraction: 0.64)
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
    func audenGlassButtonStyle(prominent: Bool = false, tint: Color? = nil) -> some View {
        if #available(iOS 26, *) {
            if prominent {
                if let tint {
                    self.buttonStyle(.glassProminent).tint(tint)
                } else {
                    self.buttonStyle(.glassProminent)
                }
            } else {
                if let tint {
                    self.buttonStyle(.glass).tint(tint)
                } else {
                    self.buttonStyle(.glass)
                }
            }
        } else {
            self.buttonStyle(AudenFallbackGlassButtonStyle(prominent: prominent, tint: tint))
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

    /// Unified Apple Music sheet styling with safe iOS 16.4 corner radius gate.
    @ViewBuilder
    func audenSheetStyle(cornerRadius: CGFloat = 32, showDragIndicator: Bool = true) -> some View {
        if #available(iOS 16.4, *) {
            self
                .presentationDragIndicator(showDragIndicator ? .visible : .hidden)
                .presentationCornerRadius(cornerRadius)
        } else {
            self
                .presentationDragIndicator(showDragIndicator ? .visible : .hidden)
        }
    }

    /// Native horizontal scroll content margins on iOS 17+, identity fallback below.
    @ViewBuilder
    func audenHorizontalMargins(_ inset: CGFloat = 20) -> some View {
        if #available(iOS 17, *) {
            self.contentMargins(.horizontal, inset, for: .scrollContent)
        } else {
            self
        }
    }
}

/// Tactile Apple-style press feedback for song/list rows.
public struct AudenRowPressStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(.audenSnappySpring, value: configuration.isPressed)
    }
}

/// Shimmering editorial skeleton placeholder respecting Reduce Motion.
public struct AudenShimmerBox: View {
    public let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var phase: CGFloat = -0.7

    public init(cornerRadius: CGFloat = 12) {
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        let base = colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)
        let gleam = colorScheme == .dark ? Color.white.opacity(0.18) : Color.white.opacity(0.45)
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(base)
            .overlay {
                if !reduceMotion {
                    GeometryReader { geo in
                        LinearGradient(
                            colors: [.clear, gleam, .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .frame(width: max(40, geo.size.width * 0.7))
                        .offset(x: phase * geo.size.width)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .onAppear {
                guard !reduceMotion else { return }
                phase = -0.7
                withAnimation(.linear(duration: 1.25).repeatForever(autoreverses: false)) {
                    phase = 1.4
                }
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
    var tint: Color? = nil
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
                    Capsule().fill(tint ?? Color.accentColor)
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

// MARK: - Apple Music Animation Primitives (iOS 16+ safe, Reduce-Motion aware)

public extension Animation {
    static var audenGentleSpring: Animation {
        .spring(response: 0.50, dampingFraction: 0.86)
    }

    static func audenCardReveal(index: Int) -> Animation {
        let clampedDelay = Double(min(max(index, 0), 10)) * 0.032
        return .spring(response: 0.46, dampingFraction: 0.84).delay(clampedDelay)
    }
}

/// Tactile bouncy button press for toolbar icons, play/skip controls, and pills.
public struct AudenIconBounceButtonStyle: ButtonStyle {
    public let pressedScale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(pressedScale: CGFloat = 0.86) {
        self.pressedScale = pressedScale
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1.0)
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .animation(reduceMotion ? nil : .audenBouncySpring, value: configuration.isPressed)
    }
}

/// Staggered fade + lift + micro-scale entrance on first appearance.
private struct AudenStaggeredAppearModifier: ViewModifier {
    let index: Int
    let offsetY: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    func body(content: Content) -> some View {
        content
            .opacity(reduceMotion || appeared ? 1 : 0)
            .offset(y: reduceMotion || appeared ? 0 : offsetY)
            .scaleEffect(reduceMotion || appeared ? 1.0 : 0.965)
            .onAppear {
                guard !appeared else { return }
                if reduceMotion {
                    appeared = true
                } else {
                    withAnimation(.audenCardReveal(index: index)) {
                        appeared = true
                    }
                }
            }
    }
}

/// Subtle breathing halo pulse behind active cards, DJ orb, or artwork.
private struct AudenPulseGlowModifier: ViewModifier {
    let active: Bool
    let color: Color
    let radius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false

    func body(content: Content) -> some View {
        content
            .shadow(
                color: active ? color.opacity(breathe && !reduceMotion ? 0.52 : 0.24) : .clear,
                radius: breathe && !reduceMotion ? radius : radius * 0.55,
                y: 4
            )
            .onAppear { syncPulse() }
            .onChange(of: active) { _ in syncPulse() }
    }

    private func syncPulse() {
        guard active, !reduceMotion else {
            breathe = false
            return
        }
        breathe = false
        withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
            breathe = true
        }
    }
}

/// Crisp 3-bar Apple Music live audio equalizer indicator.
public struct AudenAnimatedEqualizerBars: View {
    public let isPlaying: Bool
    public let color: Color
    public let barWidth: CGFloat
    public let maxHeight: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(isPlaying: Bool, color: Color = .accentColor, barWidth: CGFloat = 2.6, maxHeight: CGFloat = 14) {
        self.isPlaying = isPlaying
        self.color = color
        self.barWidth = barWidth
        self.maxHeight = maxHeight
    }

    public var body: some View {
        if isPlaying && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: false)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                barsRow(
                    h0: 0.30 + 0.70 * abs(sin(t * 5.2)),
                    h1: 0.30 + 0.70 * abs(sin(t * 6.8 + 1.1)),
                    h2: 0.30 + 0.70 * abs(sin(t * 4.4 + 2.3))
                )
            }
            .frame(height: maxHeight, alignment: .bottom)
        } else {
            barsRow(
                h0: isPlaying ? 0.75 : 0.28,
                h1: isPlaying ? 0.95 : 0.36,
                h2: isPlaying ? 0.58 : 0.24
            )
            .frame(height: maxHeight, alignment: .bottom)
        }
    }

    private func barsRow(h0: Double, h1: Double, h2: Double) -> some View {
        HStack(alignment: .bottom, spacing: max(1.5, barWidth * 0.7)) {
            Capsule(style: .continuous)
                .fill(color)
                .frame(width: barWidth, height: max(3, maxHeight * h0))
            Capsule(style: .continuous)
                .fill(color)
                .frame(width: barWidth, height: max(3, maxHeight * h1))
            Capsule(style: .continuous)
                .fill(color)
                .frame(width: barWidth, height: max(3, maxHeight * h2))
        }
    }
}

/// Reusable animated sliding-pill selector backed by `matchedGeometryEffect`.
public struct AudenSlidingPillSelector<Option: Hashable>: View {
    public let options: [Option]
    @Binding public var selection: Option
    public let label: (Option) -> String
    public let activeTint: Color
    public let inactiveText: Color
    @Namespace private var pillNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    public init(
        options: [Option],
        selection: Binding<Option>,
        activeTint: Color = .accentColor,
        inactiveText: Color = .primary,
        label: @escaping (Option) -> String
    ) {
        self.options = options
        self._selection = selection
        self.activeTint = activeTint
        self.inactiveText = inactiveText
        self.label = label
    }

    public var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.self) { opt in
                let isSelected = (opt == selection)
                Button {
                    guard opt != selection else { return }
                    AudenHaptics.selection()
                    withAnimation(reduceMotion ? nil : .audenGlassSpring) {
                        selection = opt
                    }
                } label: {
                    Text(label(opt))
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .white : inactiveText.opacity(0.78))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(activeTint)
                                    .matchedGeometryEffect(id: "audenSlidingPill", in: pillNamespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(AudenIconBounceButtonStyle(pressedScale: 0.94))
            }
        }
        .padding(4)
        .background(
            Capsule().fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
        )
    }
}

public extension View {
    /// Staggered fade + lift entrance animation for cards, shelves, and rows.
    func audenStaggeredAppear(index: Int, offsetY: CGFloat = 14) -> some View {
        modifier(AudenStaggeredAppearModifier(index: index, offsetY: offsetY))
    }

    /// Subtle breathing glow pulse when an item, orb, or player element is active.
    func audenPulseGlow(active: Bool, color: Color = .accentColor, radius: CGFloat = 16) -> some View {
        modifier(AudenPulseGlowModifier(active: active, color: color, radius: radius))
    }

    /// Numeric countdown/counter animation on iOS 17+, smooth crossfade on iOS 16.
    @ViewBuilder
    func audenNumericTransition<V: Equatable>(value: V) -> some View {
        if #available(iOS 17, *) {
            self
                .contentTransition(.numericText())
                .animation(.audenSnappySpring, value: value)
        } else {
            self.animation(.easeInOut(duration: 0.2), value: value)
        }
    }

    /// Smooth SF Symbol replace transition on iOS 17+, spring scale on iOS 16.
    @ViewBuilder
    func audenSymbolReplace() -> some View {
        if #available(iOS 17, *) {
            self.contentTransition(.symbolEffect(.replace))
        } else {
            self
        }
    }

    /// Tactile SF Symbol bounce on iOS 17+ triggered by an equatable value.
    @ViewBuilder
    func audenSymbolBounce<V: Equatable>(value: V) -> some View {
        if #available(iOS 17, *) {
            self.symbolEffect(.bounce, value: value)
        } else {
            self
        }
    }

    /// Subtle horizontal carousel scroll depth (iOS 17+), identity fallback on iOS 16 or Reduce Motion.
    @ViewBuilder
    func audenScrollDepth(reduceMotion: Bool = false) -> some View {
        if #available(iOS 17, *), !reduceMotion {
            self.scrollTransition(.interactive, axis: .horizontal) { content, phase in
                content
                    .scaleEffect(phase.isIdentity ? 1.0 : 0.955)
                    .opacity(phase.isIdentity ? 1.0 : 0.86)
                    .offset(y: phase.isIdentity ? 0 : 4)
            }
        } else {
            self
        }
    }

    /// Crisp Apple Music top-leading specular glass edge highlight.
    func audenSpecularRim(cornerRadius: CGFloat = 14, opacity: Double = 0.22) -> some View {
        self.overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(opacity),
                            Color.white.opacity(opacity * 0.18),
                            Color.white.opacity(opacity * 0.45)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
        )
    }

    /// Audio-reactive luminous halo around artwork/DJ orb driven by live PCM / track beat pulse.
    func audenReactiveAura(
        active: Bool,
        reactive: Bool,
        videoId: String?,
        color: Color = .accentColor,
        baseRadius: CGFloat = 24,
        reduceMotion: Bool = false
    ) -> some View {
        modifier(AudenReactiveAuraModifier(
            active: active,
            reactive: reactive,
            videoId: videoId,
            color: color,
            baseRadius: baseRadius,
            reduceMotion: reduceMotion
        ))
    }

    /// Subtle upward-lift symbol bounce on iOS 17+, smooth spring scale fallback on iOS 16.
    @ViewBuilder
    func audenTabBounce<V: Equatable>(value: V) -> some View {
        if #available(iOS 17, *) {
            self.symbolEffect(.bounce.up, value: value)
        } else {
            self.animation(.audenBouncySpring, value: value)
        }
    }

    /// Smooth editorial transition when async skeletons resolve to loaded content.
    func audenSmoothReveal() -> some View {
        self.transition(.opacity.combined(with: .scale(scale: 0.985)))
    }
}

public struct AudenReactiveAuraModifier: ViewModifier {
    public let active: Bool
    public let reactive: Bool
    public let videoId: String?
    public let color: Color
    public let baseRadius: CGFloat
    public let reduceMotion: Bool

    @MainActor
    public func body(content: Content) -> some View {
        if active && reactive && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: false)) { _ in
                let pos = AudioPlayerEngine.shared.livePositionSeconds()
                let snap = AudioReactivityMonitor.shared.sample(
                    videoId: videoId,
                    atSeconds: pos,
                    isPlaying: true,
                    enabled: true
                )
                let boost = CGFloat(snap.bass * 0.55 + snap.beatPulse * 0.45)
                content
                    .shadow(
                        color: color.opacity(0.28 + Double(boost) * 0.34),
                        radius: baseRadius + boost * 16.0,
                        y: 10
                    )
            }
        } else {
            content.audenPulseGlow(active: active && !reduceMotion, color: color, radius: baseRadius)
        }
    }
}

public struct AudenAppleHighlightButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Circle()
                    .fill(Color.white.opacity(configuration.isPressed ? 0.16 : 0))
                    .scaleEffect(configuration.isPressed ? 1.28 : 0.84)
                    .padding(-10)
            )
            .scaleEffect(configuration.isPressed ? 0.88 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.70), value: configuration.isPressed)
    }
}

public extension Animation {
    static var audenInteractiveSpring: Animation {
        .spring(response: 0.34, dampingFraction: 0.78)
    }

    static var audenCoverSpring: Animation {
        .spring(response: 0.52, dampingFraction: 0.74)
    }

    static var audenMorphSpring: Animation {
        .spring(response: 0.44, dampingFraction: 0.85)
    }
}

/// Multi-layered Apple Music golden glow bloom, expanding ring, and radial sparkles for favorite taps.
public struct AppleMusicStarBurstOverlay: View {
    public let trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ringScale: CGFloat = 0.35
    @State private var ringOpacity: Double = 0
    @State private var bloomScale: CGFloat = 0.2
    @State private var bloomOpacity: Double = 0
    @State private var particleProgress: CGFloat = 0
    @State private var particleOpacity: Double = 0

    public init(trigger: Int) {
        self.trigger = trigger
    }

    public var body: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(rgb: 0xFFF3B0).opacity(0.95),
                            Color(rgb: 0xFFD60A).opacity(0.55),
                            Color(rgb: 0xFF9F0A).opacity(0.18),
                            .clear
                        ],
                        center: .center,
                        startRadius: 2,
                        endRadius: 24
                    )
                )
                .frame(width: 48, height: 48)
                .scaleEffect(bloomScale)
                .opacity(bloomOpacity)

            Circle()
                .strokeBorder(
                    AngularGradient(
                        colors: [
                            Color(rgb: 0xFFF3B0),
                            Color(rgb: 0xFFD60A),
                            Color(rgb: 0xFF9F0A),
                            Color(rgb: 0xFFD60A),
                            Color(rgb: 0xFFF3B0)
                        ],
                        center: .center
                    ),
                    lineWidth: 2.0
                )
                .frame(width: 30, height: 30)
                .scaleEffect(ringScale)
                .opacity(ringOpacity)

            ForEach(0..<8, id: \.self) { idx in
                let angle = Double(idx) * (.pi / 4.0) + (idx.isMultiple(of: 2) ? 0.0 : 0.14)
                let dist: CGFloat = idx.isMultiple(of: 2) ? 24 : 18
                Group {
                    if idx.isMultiple(of: 2) {
                        Image(systemName: "sparkle")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(Color(rgb: 0xFFF3B0))
                    } else {
                        Circle()
                            .fill(Color(rgb: 0xFFD60A))
                            .frame(width: 3.6, height: 3.6)
                    }
                }
                .offset(
                    x: cos(angle) * (5 + dist * particleProgress),
                    y: sin(angle) * (5 + dist * particleProgress)
                )
                .rotationEffect(.degrees(Double(particleProgress) * (idx.isMultiple(of: 2) ? 45 : -30)))
                .scaleEffect(max(0.15, 1.15 - particleProgress * 0.72))
                .opacity(particleOpacity)
            }
        }
        .allowsHitTesting(false)
        .onChange(of: trigger) { value in
            guard value > 0, !reduceMotion else { return }
            bloomScale = 0.2
            bloomOpacity = 0.92
            ringScale = 0.35
            ringOpacity = 0.90
            particleProgress = 0
            particleOpacity = 1.0

            withAnimation(.easeOut(duration: 0.42)) {
                bloomScale = 1.65
                bloomOpacity = 0
            }
            withAnimation(.timingCurve(0.2, 0.9, 0.25, 1.0, duration: 0.46)) {
                ringScale = 1.55
                ringOpacity = 0
            }
            withAnimation(.easeOut(duration: 0.54)) {
                particleProgress = 1.0
                particleOpacity = 0
            }
        }
    }
}

/// Reusable Apple Music star favorite toggle button with warm ambient glow and elastic pop burst.
public struct AppleMusicStarButton: View {
    public let isLiked: Bool
    public let size: CGFloat
    public let hitSize: CGFloat
    public let inactiveColor: Color
    public let activeColor: Color
    public let trigger: Int
    public let accessibilityLabel: String
    public let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var localBurst = 0
    @State private var popScale: CGFloat = 1.0
    @State private var tiltDegrees: Double = 0

    public init(
        isLiked: Bool,
        size: CGFloat = 17,
        hitSize: CGFloat = 34,
        inactiveColor: Color = Color.white.opacity(0.90),
        activeColor: Color = Color(rgb: 0xFFD60A),
        trigger: Int = 0,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) {
        self.isLiked = isLiked
        self.size = size
        self.hitSize = hitSize
        self.inactiveColor = inactiveColor
        self.activeColor = activeColor
        self.trigger = trigger
        self.accessibilityLabel = accessibilityLabel
        self.action = action
    }

    public var body: some View {
        Button {
            if !isLiked {
                AudenHaptics.medium()
                firePop()
            } else {
                AudenHaptics.selection()
            }
            action()
        } label: {
            ZStack {
                AppleMusicStarBurstOverlay(trigger: localBurst)

                Image(systemName: isLiked ? "star.fill" : "star")
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(isLiked ? activeColor : inactiveColor)
                    .shadow(color: isLiked ? activeColor.opacity(0.58) : Color.black.opacity(0.24), radius: isLiked ? 9 : 3, y: isLiked ? 0 : 1)
                    .shadow(color: isLiked ? Color(rgb: 0xFF9F0A).opacity(0.32) : .clear, radius: isLiked ? 16 : 0)
                    .scaleEffect(popScale * (isLiked ? 1.04 : 1.0))
                    .rotationEffect(.degrees(tiltDegrees))
                    .audenSymbolReplace()
                    .animation(.audenBouncySpring, value: isLiked)
            }
            .frame(width: hitSize, height: hitSize)
            .contentShape(Circle())
        }
        .buttonStyle(AudenCardPressStyle())
        .accessibilityLabel(accessibilityLabel)
        .onChange(of: trigger) { value in
            if value > 0 {
                firePop()
            }
        }
    }

    private func firePop() {
        localBurst += 1
        guard !reduceMotion else { return }
        popScale = 0.72
        tiltDegrees = -10
        withAnimation(.spring(response: 0.24, dampingFraction: 0.45)) {
            popScale = 1.24
            tiltDegrees = 8
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 170_000_000)
            withAnimation(.spring(response: 0.32, dampingFraction: 0.62)) {
                popScale = 1.0
                tiltDegrees = 0
            }
        }
    }
}
