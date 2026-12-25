// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI

/// Layout constants shared by the root screens.
public enum AudenLayout {
    /// Scroll bottom padding. The iOS 26 tab bar and its accessory are native and inset the content
    /// themselves; before iOS 26 the floating pill bar and mini player are overlaid and need room.
    public static var bottomScrollPadding: CGFloat { AudenGlassSupport.isNative ? 24 : 150 }
}

private struct MiniPlayerFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next.width > 1 && next.height > 1 { value = next }
    }
}

private struct MiniArtworkFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next.width > 1 && next.height > 1 { value = next }
    }
}

public struct MainShellView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @EnvironmentObject private var authStore: YtMusicAuthStore
    @ObservedObject private var automixEngine = AutomixEngine.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var glassNamespace
    @State private var isPlayerMounted = false
    @State private var playerRevealProgress: CGFloat = 0
    @State private var playerDragOffset: CGFloat = 0
    @State private var expandDragTranslation: CGFloat = 0
    @State private var isDraggingPlayer = false
    @State private var isDraggingToExpand = false
    @State private var playerDismissTask: Task<Void, Never>?
    @State private var miniPlayerFrame: CGRect = .zero
    @State private var miniArtFrame: CGRect = .zero
    @ObservedObject private var player = AudioPlayerEngine.shared

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }
    private var navAccent: Color { theme.accent.navColor(isLightTheme: !isDark) }
    private var activeDragFraction: CGFloat {
        min(max(playerDragOffset / 340.0, 0), 1)
    }
    private var effectivePlayerProgress: CGFloat {
        guard isPlayerMounted else { return 0 }
        let base = isDraggingToExpand
            ? min(1, max(0, expandDragTranslation / 300.0))
            : playerRevealProgress
        return max(0, min(1, base * (1.0 - activeDragFraction)))
    }
    private var playerBackgroundTint: Color {
        theme.dynamicArtworkTheme
            ? artworkController.palette(isDark: true, fallbackAccent: accent).background
            : Color.black
    }

    public var body: some View {
        ZStack {
            shell
                .allowsHitTesting(!router.isNowPlayingPresented)
                .tint(accent)

            if isPlayerMounted {
                GeometryReader { rootGeo in
                    let screenSize = rootGeo.size
                    let realInsets = AudenDeviceLayout.realSafeAreaInsets(fallback: rootGeo.safeAreaInsets)
                    ZStack(alignment: .topLeading) {
                        Color.black
                            .opacity(Double(effectivePlayerProgress) * 0.48)
                            .frame(width: screenSize.width, height: screenSize.height)
                            .allowsHitTesting(false)

                        playerOverlayPresentation(screenSize: screenSize, safeInsets: realInsets)
                            .allowsHitTesting(router.isNowPlayingPresented)
                    }
                    .frame(width: screenSize.width, height: screenSize.height)
                }
                .ignoresSafeArea()
                .zIndex(50)
                .transition(.identity)
            }
        }
        .coordinateSpace(name: "audenShellRoot")
        .onPreferenceChange(MiniPlayerFrameKey.self) { rect in
            if rect.width > 10 && rect.height > 10 {
                miniPlayerFrame = rect
            }
        }
        .onPreferenceChange(MiniArtworkFrameKey.self) { rect in
            if rect.width > 10 && rect.height > 10 {
                miniArtFrame = rect
            }
        }
        .sheet(isPresented: $router.isAccountSheetPresented) {
            AccountSheetView()
                .environmentObject(router)
                .environmentObject(theme)
                .environmentObject(authStore)
                .audenSheetStyle()
                .preferredColorScheme(theme.mode.colorScheme)
        }
        .sheet(isPresented: Binding(
            get: { automixEngine.promptVisible && !router.isNowPlayingPresented },
            set: { if !$0 { automixEngine.dismissPrompt() } }
        )) {
            AutomixEngineAlertView()
                .presentationDetents([.fraction(0.56), .large])
                .audenSheetStyle()
        }
        .preferredColorScheme(router.isNowPlayingPresented ? .dark : theme.mode.colorScheme)
        .onChange(of: router.isNowPlayingPresented) { isPresented in
            handleNowPlayingPresentationChange(isPresented)
        }
        .onAppear {
            if let restoredSong = AudioPlayerEngine.shared.currentSong,
               let urlStr = restoredSong.artworkAt(Song.cardArtPx) ?? restoredSong.thumbnailUrl,
               let url = URL(string: urlStr) {
                artworkController.load(source: .remote(url))
            } else if artworkController.image == nil {
                artworkController.load(source: .generatedPreset(router.activeCoverPreset))
            }
            if router.isNowPlayingPresented {
                isPlayerMounted = true
                playerRevealProgress = 1
            }
        }
    }

    private func handleNowPlayingPresentationChange(_ isPresented: Bool) {
        playerDismissTask?.cancel()
        let noMotion = reduceMotion || theme.reduceAnimation
        if isPresented {
            let wasMounted = isPlayerMounted
            isDraggingPlayer = false
            isDraggingToExpand = false
            playerDragOffset = 0
            expandDragTranslation = 0
            isPlayerMounted = true
            if noMotion {
                playerRevealProgress = 1
            } else if wasMounted {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
                    playerRevealProgress = 1
                }
            } else {
                playerRevealProgress = 0
                DispatchQueue.main.async {
                    guard router.isNowPlayingPresented else { return }
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
                        playerRevealProgress = 1
                    }
                }
            }
        } else {
            isDraggingPlayer = false
            isDraggingToExpand = false
            expandDragTranslation = 0
            if noMotion {
                playerRevealProgress = 0
                playerDragOffset = 0
                isPlayerMounted = false
            } else {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.88)) {
                    playerRevealProgress = 0
                    playerDragOffset = 0
                }
                playerDismissTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    guard !Task.isCancelled, !router.isNowPlayingPresented else { return }
                    isPlayerMounted = false
                }
            }
        }
    }

    private func handleExpandDragChanged(_ upwardDistance: CGFloat) {
        guard !router.isNowPlayingPresented else { return }
        playerDismissTask?.cancel()
        if !isPlayerMounted {
            playerRevealProgress = 0
            isPlayerMounted = true
        }
        isDraggingToExpand = true
        expandDragTranslation = max(0, upwardDistance)
    }

    private func handleExpandDragEnded(upwardDistance: CGFloat, predictedUpward: CGFloat) {
        let noMotion = reduceMotion || theme.reduceAnimation
        let speed = abs(predictedUpward - upwardDistance)
        let response = max(0.30, min(0.46, 0.44 - Double(speed) / 2600.0))
        if upwardDistance > 75 || predictedUpward > 160 {
            AudenHaptics.light()
            playerRevealProgress = min(1, max(0, expandDragTranslation / 300.0))
            isDraggingToExpand = false
            expandDragTranslation = 0
            router.isNowPlayingPresented = true
            if !noMotion {
                withAnimation(.spring(response: response, dampingFraction: 0.88)) {
                    playerRevealProgress = 1
                }
            } else {
                playerRevealProgress = 1
            }
        } else {
            let start = min(1, max(0, expandDragTranslation / 300.0))
            playerRevealProgress = start
            isDraggingToExpand = false
            expandDragTranslation = 0
            if noMotion {
                playerRevealProgress = 0
                isPlayerMounted = false
            } else {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
                    playerRevealProgress = 0
                }
                playerDismissTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 360_000_000)
                    guard !Task.isCancelled, !router.isNowPlayingPresented else { return }
                    isPlayerMounted = false
                }
            }
        }
    }

    private func handlePlayerDragChanged(_ translationY: CGFloat) {
        isDraggingPlayer = true
        playerDragOffset = max(0, translationY * 0.90)
    }

    private func handlePlayerDragEnded(translationY: CGFloat, predictedEndY: CGFloat) {
        let noMotion = reduceMotion || theme.reduceAnimation
        isDraggingPlayer = false
        let speed = abs(predictedEndY - translationY)
        let response = max(0.30, min(0.44, 0.42 - Double(speed) / 2600.0))
        if translationY > 100 || predictedEndY > 215 {
            AudenHaptics.light()
            let currentP = effectivePlayerProgress
            playerRevealProgress = currentP
            playerDragOffset = 0
            playerDismissTask?.cancel()
            router.isNowPlayingPresented = false
            if noMotion {
                playerRevealProgress = 0
                isPlayerMounted = false
            } else {
                withAnimation(.spring(response: response, dampingFraction: 0.88)) {
                    playerRevealProgress = 0
                }
                playerDismissTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 420_000_000)
                    guard !Task.isCancelled, !router.isNowPlayingPresented else { return }
                    isPlayerMounted = false
                }
            }
        } else {
            withAnimation(noMotion ? nil : .spring(response: response, dampingFraction: 0.86)) {
                playerDragOffset = 0
            }
        }
    }

    @ViewBuilder
    private func playerOverlayPresentation(screenSize: CGSize, safeInsets: EdgeInsets) -> some View {
        let rawT = effectivePlayerProgress
        let t = max(0, min(1, rawT))
        let noMotion = reduceMotion || theme.reduceAnimation
        let isSettled = (t >= 0.996 && !isDraggingPlayer && !isDraggingToExpand)

        let fallbackMiniRect = CGRect(
            x: 16,
            y: screenSize.height - safeInsets.bottom - 122,
            width: max(200, screenSize.width - 32),
            height: 58
        )
        let startRect = (miniPlayerFrame.width > 40 && miniPlayerFrame.height > 24) ? miniPlayerFrame : fallbackMiniRect
        let fallbackMiniArt = CGRect(
            x: startRect.minX + 10,
            y: startRect.midY - 20,
            width: 40,
            height: 40
        )
        let startArtRect = (miniArtFrame.width > 12 && miniArtFrame.height > 12) ? miniArtFrame : fallbackMiniArt

        let fullRect = CGRect(origin: .zero, size: screenSize)
        // Cubic ease-out shaping lets the card bloom smoothly out of the mini player bar
        let shapeT = 1.0 - pow(1.0 - t, 2.2)

        let currentRect = CGRect(
            x: lerp(startRect.minX, fullRect.minX, shapeT),
            y: lerp(startRect.minY, fullRect.minY, t),
            width: lerp(startRect.width, fullRect.width, shapeT),
            height: lerp(startRect.height, fullRect.height, t)
        )
        let cornerRadius: CGFloat = isSettled ? 0 : lerp(min(28, startRect.height * 0.5), 0, shapeT)
        let visOpacity = noMotion ? Double(t) : min(1.0, Double(t) * 3.8)

        let usableHeight = max(screenSize.height - safeInsets.top - safeInsets.bottom, 420)
        let targetCoverRect: CGRect = {
            if theme.fullBleedArtwork {
                let h = AudenDeviceLayout.fullBleedHeroHeight(width: screenSize.width, totalHeight: screenSize.height)
                return CGRect(x: 0, y: 0, width: screenSize.width, height: h)
            } else {
                let side = AudenDeviceLayout.playerCoverSide(width: screenSize.width, usableHeight: usableHeight)
                let topY = safeInsets.top + max(36, (usableHeight - side - 220) * 0.44)
                return CGRect(x: (screenSize.width - side) * 0.5, y: topY, width: side, height: side)
            }
        }()

        let showHeroBridge = !noMotion && !player.shouldShowVideoPlayer && t > 0.01 && t < 0.96

        ZStack(alignment: .topLeading) {
            Group {
                if player.shouldShowVideoPlayer {
                    VideoPlayerSheetView(
                        player: player,
                        overrideSafeInsets: safeInsets,
                        onDismiss: {
                            router.isNowPlayingPresented = false
                        },
                        onInteractiveDragChanged: handlePlayerDragChanged,
                        onInteractiveDragEnded: handlePlayerDragEnded
                    )
                    .transition(.opacity)
                } else {
                    NowPlayingSheetView(
                        player: player,
                        onDismiss: {
                            router.isNowPlayingPresented = false
                        },
                        interactiveDismissProgress: nil,
                        onInteractiveDragChanged: handlePlayerDragChanged,
                        onInteractiveDragEnded: handlePlayerDragEnded,
                        overrideSafeInsets: safeInsets,
                        presentationProgress: t
                    )
                    .transition(.opacity)
                }
            }
            .animation(noMotion ? nil : .easeInOut(duration: 0.24), value: player.shouldShowVideoPlayer)
            .environmentObject(router)
            .environmentObject(theme)
            .environmentObject(artworkController)
            .frame(width: screenSize.width, height: screenSize.height)
            .background(playerBackgroundTint)
            .offset(
                x: isSettled ? 0 : -(currentRect.minX * (1.0 - shapeT) * 0.12),
                y: isSettled ? 0 : -(currentRect.minY * 0.08)
            )
            .frame(width: isSettled ? screenSize.width : currentRect.width,
                   height: isSettled ? screenSize.height : currentRect.height,
                   alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(color: .black.opacity(isSettled ? 0 : Double(sin(Double(t) * .pi)) * 0.42), radius: 28, y: 12)
            .offset(x: isSettled ? 0 : currentRect.minX, y: isSettled ? 0 : currentRect.minY)
            .opacity(visOpacity)

            // Hero Artwork Continuity Bridge soaring smoothly between MiniPlayer art and Player cover
            if showHeroBridge {
                let bridgeCorner = lerp(7.0, theme.fullBleedArtwork ? 0.0 : 14.0, shapeT)
                let bw = max(1, lerp(startArtRect.width, targetCoverRect.width, shapeT))
                let bh = max(1, lerp(startArtRect.height, targetCoverRect.height, shapeT))
                let bx = lerp(startArtRect.midX, targetCoverRect.midX, shapeT)
                let by = lerp(startArtRect.midY, targetCoverRect.midY, shapeT)
                let bridgeAlpha = t > 0.78 ? Double(max(0, (0.96 - t) / 0.18)) : 1.0

                Group {
                    if let song = player.currentSong ?? router.activeSong {
                        RemoteArtworkView(
                            urlString: song.artworkAt(Song.playerArtPx) ?? song.thumbnailUrl,
                            px: Song.playerArtPx,
                            cornerRadius: bridgeCorner
                        )
                    } else if let img = artworkController.image {
                        Image(uiImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .clipShape(RoundedRectangle(cornerRadius: bridgeCorner, style: .continuous))
                    }
                }
                .frame(width: bw, height: bh)
                .shadow(color: .black.opacity(0.28 * Double(shapeT)), radius: 18 * shapeT, y: 8 * shapeT)
                .position(x: bx, y: by)
                .opacity(bridgeAlpha)
                .allowsHitTesting(false)
            }
        }
        .frame(width: screenSize.width, height: screenSize.height, alignment: .topLeading)
    }

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }

    @ViewBuilder
    private var shell: some View {
        if #available(iOS 26, *) {
            nativeShell
        } else {
            legacyShell
        }
    }

    // MARK: iOS 26+ — native Liquid Glass tab bar, minimize on scroll, mini player as bottom accessory

    @available(iOS 26.0, *)
    private var nativeShell: some View {
        let selection = Binding<AppTab>(
            get: { router.selectedTab },
            set: { router.selectTab($0) }
        )
        return TabView(selection: selection) {
            Tab(AppTab.home.title, systemImage: AppTab.home.systemImage, value: AppTab.home) {
                rootStack(.home) { HomeRootView() }
            }
            Tab(AppTab.explore.title, systemImage: AppTab.explore.systemImage, value: AppTab.explore) {
                rootStack(.explore) { ExploreRootView() }
            }
            Tab(AppTab.library.title, systemImage: AppTab.library.systemImage, value: AppTab.library) {
                rootStack(.library) { LibraryRootView() }
            }
            Tab(AppTab.search.title, systemImage: AppTab.search.systemImage, value: AppTab.search, role: .search) {
                rootStack(.search) { SearchRootView() }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory {
            NativeMiniPlayerAccessory(
                player: AudioPlayerEngine.shared,
                onExpandDragChanged: handleExpandDragChanged,
                onExpandDragEnded: handleExpandDragEnded
            )
            .environmentObject(router)
            .environmentObject(theme)
            .environmentObject(artworkController)
        }
    }

    @available(iOS 26.0, *)
    private func rootStack<Root: View>(_ tab: AppTab, @ViewBuilder root: () -> Root) -> some View {
        NavigationStack(path: router.bindingForStack(of: tab)) {
            root()
                .navigationDestination(for: AppRoute.self) { RouteDestinationView(route: $0) }
                .audenSoftScrollEdge()
        }
    }

    // MARK: iOS 16–25 — Android's floating pill bar + pill mini player on the material fallback

    private var legacyShell: some View {
        ZStack(alignment: .bottom) {
            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 8) {
                miniPlayerBar
                floatingBottomBar
            }
            .padding(.horizontal, AudenMetrics.navGutter)
            .padding(.bottom, AudenMetrics.navLift)
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch router.selectedTab {
        case .home:
            NavigationStack(path: router.bindingForStack(of: .home)) {
                HomeRootView()
                    .navigationDestination(for: AppRoute.self) { RouteDestinationView(route: $0) }
            }
        case .explore:
            NavigationStack(path: router.bindingForStack(of: .explore)) {
                ExploreRootView()
                    .navigationDestination(for: AppRoute.self) { RouteDestinationView(route: $0) }
            }
        case .library:
            NavigationStack(path: router.bindingForStack(of: .library)) {
                LibraryRootView()
                    .navigationDestination(for: AppRoute.self) { RouteDestinationView(route: $0) }
            }
        case .search:
            NavigationStack(path: router.bindingForStack(of: .search)) {
                SearchRootView()
                    .navigationDestination(for: AppRoute.self) { RouteDestinationView(route: $0) }
            }
        }
    }

    private var miniPlayerBar: some View {
        MiniPlayerPill(
            player: AudioPlayerEngine.shared,
            colors: colors,
            onExpandDragChanged: handleExpandDragChanged,
            onExpandDragEnded: handleExpandDragEnded
        ) {
            router.isNowPlayingPresented = true
        }
    }

    /// `FloatingBottomBar.kt`: pill, 4pt inset, accent indicator at 14% that stretches 16% while it travels.
    private var floatingBottomBar: some View {
        HStack(spacing: 8) {
            FloatingPillTabBar(
                tabs: AppTab.allCases,
                selected: router.selectedTab,
                accent: navAccent,
                inactive: colors.onSurfaceVariant,
                reduceMotion: reduceMotion || theme.reduceAnimation
            ) { tab in
                AudenHaptics.selection()
                router.selectTab(tab)
            }

            Button {
                AudenHaptics.light()
                router.push(.dj)
            } label: {
                Image(systemName: "waveform.and.mic")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(navAccent)
                    .frame(width: 52, height: 52)
                    .audenGlass(in: Circle(), interactive: true, solidFill: colors.surface)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Auden DJ")
        }
    }
}

// MARK: - Mini player (shared content)

/// Android `MiniPlayer.kt`: 40pt art with 8pt corner, title/artist, 40pt glyph slots with 8pt gap;
/// iOS 26 `.tabViewBottomAccessory` adapts art/slots to Apple Music proportions (`IMG_1382` / `IMG_1376`).
private struct MiniPlayerContent: View {
    @ObservedObject var player: AudioPlayerEngine
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var artworkController: ArtworkController
    let colors: AppThemeColors
    let compact: Bool
    var isNativeAccessory: Bool = false
    var onExpandDragChanged: ((CGFloat) -> Void)? = nil
    var onExpandDragEnded: ((CGFloat, CGFloat) -> Void)? = nil
    let open: () -> Void
    @State private var nextBounceCount = 0
    @State private var skipDirection = 1
    @State private var dragOffsetX: CGFloat = 0
    @State private var dragAxis: Int = 0 // 0 = undecided, 1 = horizontal, 2 = vertical

    private var song: Song? { player.currentSong ?? router.activeSong }

    private var artSide: CGFloat {
        isNativeAccessory ? (compact ? 30 : 36) : AudenMetrics.miniArt
    }

    private var artCorner: CGFloat {
        isNativeAccessory ? 7 : AudenMetrics.miniArtCorner
    }

    private var glyphSlot: CGFloat {
        isNativeAccessory ? 34 : AudenMetrics.miniGlyphSlot
    }

    private var transportGap: CGFloat {
        isNativeAccessory ? 4 : AudenMetrics.miniTransportGap
    }

    private var titleGap: CGFloat {
        isNativeAccessory ? (compact ? 8 : 10) : AudenMetrics.miniTitleGap
    }

    var body: some View {
        HStack(spacing: titleGap) {
            Button(action: open) {
                HStack(spacing: titleGap) {
                    artwork
                        .background(
                            GeometryReader { g in
                                Color.clear.preference(
                                    key: MiniArtworkFrameKey.self,
                                    value: g.frame(in: .named("audenShellRoot"))
                                )
                            }
                        )
                        .audenSpecularRim(cornerRadius: isNativeAccessory ? 8 : 9, opacity: 0.20)
                        .id("art-\(song?.videoId ?? router.activeCoverPreset.rawValue)")
                        .transition(.asymmetric(
                            insertion: .move(edge: skipDirection >= 0 ? .trailing : .leading)
                                .combined(with: .scale(scale: 0.90))
                                .combined(with: .opacity),
                            removal: .move(edge: skipDirection >= 0 ? .leading : .trailing)
                                .combined(with: .scale(scale: 0.90))
                                .combined(with: .opacity)
                        ))
                        .scaleEffect(player.isPlaying ? 1.0 : 0.94)
                        .animation(.audenSnappySpring, value: player.isPlaying)
                    VStack(alignment: .leading, spacing: isNativeAccessory ? 1 : 2) {
                        HStack(spacing: 5) {
                            Text(song?.title ?? router.activeCoverPreset.title)
                                .font(isNativeAccessory ? .system(size: compact ? 13.5 : 14.5, weight: .semibold) : AppTextStyle.titleMedium.font())
                                .foregroundStyle(colors.onBackground)
                                .lineLimit(1)
                            if player.isAutomixBlending && !compact {
                                Text("AutoMix")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        LinearGradient(
                                            colors: [Color(rgb: 0xFF375F), Color(rgb: 0xBF5AF2), Color(rgb: 0x64D2FF)],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        ),
                                        in: Capsule()
                                    )
                                    .shadow(color: Color(rgb: 0xBF5AF2).opacity(0.45), radius: 5)
                                    .transition(.scale(scale: 0.75).combined(with: .opacity))
                            } else if player.isPlaying && !compact {
                                AudenAnimatedEqualizerBars(
                                    isPlaying: true,
                                    color: colors.onBackground.opacity(0.65),
                                    barWidth: 2.0,
                                    maxHeight: 10
                                )
                                .transition(.scale(scale: 0.7).combined(with: .opacity))
                            }
                        }
                        if !compact {
                            Text(song?.artist ?? router.activeCoverPreset.artist)
                                .font(isNativeAccessory ? .system(size: 13, weight: .regular) : AppTextStyle.labelMedium.font())
                                .foregroundStyle(colors.onSurfaceVariant)
                                .lineLimit(1)
                        }
                    }
                    .id(song?.videoId ?? router.activeCoverPreset.rawValue)
                    .transition(.asymmetric(
                        insertion: .move(edge: skipDirection >= 0 ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: skipDirection >= 0 ? .leading : .trailing).combined(with: .opacity)
                    ))
                    Spacer(minLength: 0)
                }
                .offset(x: dragOffsetX * 0.32)
                .contentShape(Rectangle())
            }
            .buttonStyle(MiniPlayerPressStyle())
            .accessibilityLabel("Mini reproductor")

            HStack(spacing: transportGap) {
                Button {
                    AudenHaptics.light()
                    player.togglePlayPause()
                } label: {
                    Group {
                        if player.playbackState == .loading {
                            ProgressView().controlSize(.small)
                        } else if #available(iOS 17, *) {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: isNativeAccessory ? (compact ? 17 : 19) : 20, weight: .semibold))
                                .foregroundStyle(colors.onBackground)
                                .contentTransition(.symbolEffect(.replace))
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: isNativeAccessory ? (compact ? 17 : 19) : 20, weight: .semibold))
                                .foregroundStyle(colors.onBackground)
                        }
                    }
                    .frame(width: glyphSlot, height: glyphSlot)
                    .contentShape(Rectangle())
                }
                .buttonStyle(MiniPlayerPressStyle())
                .accessibilityLabel(player.isPlaying ? "Pausar" : "Reproducir")

                if !compact {
                    Button {
                        AudenHaptics.light()
                        skipDirection = 1
                        nextBounceCount += 1
                        player.nextTrack()
                    } label: {
                        Group {
                            if #available(iOS 17, *) {
                                Image(systemName: "forward.fill")
                                    .symbolEffect(.bounce, value: nextBounceCount)
                            } else {
                                Image(systemName: "forward.fill")
                            }
                        }
                        .font(.system(size: isNativeAccessory ? 16 : 17, weight: .semibold))
                        .foregroundStyle(colors.onBackground)
                        .frame(width: glyphSlot, height: glyphSlot)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(MiniPlayerPressStyle())
                    .accessibilityLabel("Siguiente")
                }
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: song?.videoId)
        .animation(.easeInOut(duration: 0.25), value: player.isAutomixBlending)
        .onAppear { syncArtwork() }
        .onChange(of: song?.videoId) { _ in syncArtwork() }
        .onReceive(player.$timeline) { _ in syncArtwork() }
        .onReceive(player.$currentIndex) { _ in syncArtwork() }
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    if dragAxis == 0 {
                        if abs(value.translation.width) > abs(value.translation.height) * 1.15 {
                            dragAxis = 1
                        } else if value.translation.height < -6 && abs(value.translation.height) > abs(value.translation.width) * 1.1 {
                            dragAxis = 2
                        }
                    }
                    if dragAxis == 1 {
                        dragOffsetX = max(-68, min(68, value.translation.width))
                    } else if dragAxis == 2 {
                        onExpandDragChanged?(max(0, -value.translation.height))
                    }
                }
                .onEnded { value in
                    let axis = dragAxis
                    dragAxis = 0
                    withAnimation(.audenBouncySpring) {
                        dragOffsetX = 0
                    }
                    if axis == 2 {
                        if let onExpandDragEnded {
                            onExpandDragEnded(max(0, -value.translation.height), max(0, -value.predictedEndTranslation.height))
                        } else if value.translation.height < -24 {
                            AudenHaptics.light()
                            open()
                        }
                        return
                    }
                    let dx = abs(value.translation.width)
                    let dy = abs(value.translation.height)
                    if value.translation.height < -24 && dy > dx * 1.15 {
                        AudenHaptics.light()
                        open()
                    } else if dx > 64 && dx > dy * 1.65 {
                        AudenHaptics.light()
                        if value.translation.width < 0 {
                            skipDirection = 1
                            nextBounceCount += 1
                            player.nextTrack()
                        } else {
                            skipDirection = -1
                            player.previousTrack()
                        }
                    }
                }
        )
    }

    private func syncArtwork() {
        if let song,
           let urlStr = song.artworkAt(Song.cardArtPx) ?? song.thumbnailUrl,
           let url = URL(string: urlStr) {
            artworkController.load(source: .remote(url))
        }
    }

    @ViewBuilder
    private var artwork: some View {
        if let song {
            RemoteArtworkView(urlString: song.thumbnailUrl, px: Song.rowArtPx, cornerRadius: artCorner)
                .frame(width: artSide, height: artSide)
                .shadow(color: .black.opacity(isNativeAccessory ? 0.22 : 0), radius: 4, y: 2)
        } else {
            RoundedRectangle(cornerRadius: artCorner, style: .continuous)
                .fill(LinearGradient(colors: router.activeCoverPreset.gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: artSide, height: artSide)
                .overlay(Image(systemName: "music.note").font(.system(size: isNativeAccessory ? 14 : 16, weight: .semibold)).foregroundStyle(.white.opacity(0.9)))
        }
    }
}

private struct MiniPlayerPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .opacity(configuration.isPressed ? 0.80 : 1.0)
            .animation(.audenBouncySpring, value: configuration.isPressed)
    }
}

private struct MiniProgressHairline: View {
    @ObservedObject var player: AudioPlayerEngine
    let tint: Color
    @State private var fraction: Double = 0
    @State private var mixProgress: Double = 0

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(tint.opacity(0.14))
                    .frame(height: 2)
                if player.isAutomixBlending {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color(rgb: 0xFF375F), Color(rgb: 0xBF5AF2), Color(rgb: 0x64D2FF)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(6, w * CGFloat(max(0.06, mixProgress))), height: 2.5)
                        .shadow(color: Color(rgb: 0xBF5AF2).opacity(0.55), radius: 4)
                } else {
                    Capsule()
                        .fill(tint.opacity(0.68))
                        .frame(width: max(2, w * CGFloat(fraction)), height: 2)
                        .animation(.linear(duration: 0.22), value: fraction)
                }
            }
        }
        .frame(height: player.isAutomixBlending ? 2.5 : 2)
        .onAppear {
            updateFraction(position: player.livePositionSeconds(), total: player.duration)
            mixProgress = player.automixProgressSubject.value
        }
        .onReceive(player.positionSubject) { time in
            updateFraction(position: time, total: player.duration)
        }
        .onReceive(player.$duration) { total in
            updateFraction(position: player.livePositionSeconds(), total: total)
        }
        .onReceive(player.automixProgressSubject) { value in
            mixProgress = value
        }
    }

    private func updateFraction(position: TimeInterval, total: TimeInterval) {
        let next = total > 0.5 ? min(max(position / total, 0), 1) : 0
        if abs(next - fraction) > 0.002 {
            fraction = next
        }
    }
}

/// Pill mini player for iOS < 26 (Android: `RoundedCornerShape(percent = 50)`, 0.5dp white 10% border).
private struct MiniPlayerPill: View {
    @ObservedObject var player: AudioPlayerEngine
    let colors: AppThemeColors
    var onExpandDragChanged: ((CGFloat) -> Void)? = nil
    var onExpandDragEnded: ((CGFloat, CGFloat) -> Void)? = nil
    let open: () -> Void

    var body: some View {
        MiniPlayerContent(
            player: player,
            colors: colors,
            compact: false,
            onExpandDragChanged: onExpandDragChanged,
            onExpandDragEnded: onExpandDragEnded,
            open: open
        )
        .padding(.horizontal, AudenMetrics.miniPadH)
        .padding(.vertical, AudenMetrics.miniPadV)
        .overlay(alignment: .bottom) {
            MiniProgressHairline(player: player, tint: colors.onBackground)
                .padding(.horizontal, 22)
                .padding(.bottom, 2)
        }
        .audenGlass(
            in: Capsule(),
            solidFill: colors.surface,
            edgeWidth: AudenMetrics.miniEdgeWidth,
            edgeOpacity: AudenMetrics.miniEdgeOpacity
        )
        .audenSpecularRim(cornerRadius: 32, opacity: 0.22)
        .background(
            GeometryReader { g in
                Color.clear.preference(
                    key: MiniPlayerFrameKey.self,
                    value: g.frame(in: .named("audenShellRoot"))
                )
            }
        )
    }
}

/// Content of `.tabViewBottomAccessory` (iOS 26): the system draws the glass and morphs it with the tab bar.
@available(iOS 26.0, *)
private struct NativeMiniPlayerAccessory: View {
    @ObservedObject var player: AudioPlayerEngine
    var onExpandDragChanged: ((CGFloat) -> Void)? = nil
    var onExpandDragEnded: ((CGFloat, CGFloat) -> Void)? = nil
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        MiniPlayerContent(
            player: player,
            colors: .resolve(isDark: theme.isDark(systemScheme: colorScheme)),
            compact: placement == .inline,
            isNativeAccessory: true,
            onExpandDragChanged: onExpandDragChanged,
            onExpandDragEnded: onExpandDragEnded
        ) {
            AudenHaptics.light()
            router.isNowPlayingPresented = true
        }
        .padding(.horizontal, placement == .inline ? 8 : 12)
        .background(
            GeometryReader { g in
                Color.clear.preference(
                    key: MiniPlayerFrameKey.self,
                    value: g.frame(in: .named("audenShellRoot"))
                )
            }
        )
    }
}

// MARK: - Floating pill tab bar (iOS < 26)

private struct FloatingPillTabBar: View {
    let tabs: [AppTab]
    let selected: AppTab
    let accent: Color
    let inactive: Color
    let reduceMotion: Bool
    let onSelect: (AppTab) -> Void

    @Namespace private var indicatorSpace
    @Environment(\.colorScheme) private var colorScheme
    @State private var tabBounceCounts: [AppTab: Int] = [:]

    var body: some View {
        HStack(spacing: AudenMetrics.tabGap) {
            ForEach(tabs) { tab in
                let isSelected = selected == tab
                Button {
                    tabBounceCounts[tab, default: 0] += 1
                    onSelect(tab)
                } label: {
                    VStack(spacing: 1) {
                        Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage)
                            .font(.system(size: 22, weight: isSelected ? .semibold : .regular))
                            .audenTabBounce(value: tabBounceCounts[tab, default: 0])
                            .scaleEffect(isSelected ? 1.07 : 1.0)
                            .frame(height: AudenMetrics.tabIconSize)
                        Text(tab.title)
                            .font(.system(size: AudenMetrics.tabLabelSize, weight: .medium))
                            .tracking(AudenMetrics.tabLabelTracking)
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? accent : inactive)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(accent.opacity(AudenMetrics.indicatorOpacity))
                                .matchedGeometryEffect(id: "indicator", in: indicatorSpace)
                        }
                    }
                }
                .buttonStyle(AudenIconBounceButtonStyle(pressedScale: 0.90))
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(AudenMetrics.pillInset)
        .animation(reduceMotion ? nil : .audenGlassSpring, value: selected)
        .audenGlass(in: Capsule(), solidFill: colorScheme == .dark ? Color(rgb: 0x0D0D0F) : Color(rgb: 0xF7F7F9))
        .audenSpecularRim(cornerRadius: 32, opacity: 0.24)
    }
}

private struct AccountSheetView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var authStore: YtMusicAuthStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var showLoginSheet = false

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    var body: some View {
        NavigationStack {
            List {
                Section("Sesión de YouTube Music") {
                    if authStore.isSignedIn {
                        HStack(spacing: 14) {
                            RemoteArtworkView(
                                urlString: authStore.account?.thumbnailUrl,
                                px: 160,
                                cornerRadius: 28,
                                isCircle: true
                            )
                            .frame(width: 56, height: 56)
                            .overlay(Circle().strokeBorder(colors.outline.opacity(0.65), lineWidth: 1))
                            .audenPulseGlow(active: true, color: accent, radius: 10)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(authStore.account?.name ?? "Cuenta conectada")
                                    .audenFont(.titleLarge)
                                    .foregroundStyle(colors.onBackground)
                                if let email = authStore.account?.email, !email.isEmpty {
                                    Text(email)
                                        .audenFont(.bodyMedium)
                                        .foregroundStyle(colors.onSurfaceVariant)
                                        .lineLimit(1)
                                } else {
                                    Text("YouTube Music conectado")
                                        .audenFont(.labelMedium)
                                        .foregroundStyle(accent)
                                }
                            }
                        }
                        .padding(.vertical, 4)

                        if !authStore.channels.isEmpty {
                            ForEach(authStore.channels) { channel in
                                Button {
                                    AudenHaptics.selection()
                                    Task { await authStore.selectChannel(channel) }
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(channel.name)
                                                .foregroundStyle(colors.onBackground)
                                            if !channel.subtitle.isEmpty {
                                                Text(channel.subtitle)
                                                    .audenFont(.labelMedium)
                                                    .foregroundStyle(colors.onSurfaceVariant)
                                            }
                                        }
                                        Spacer()
                                        if authStore.selectedChannel?.key == channel.key {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(accent)
                                                .transition(.scale.combined(with: .opacity))
                                        }
                                    }
                                    .animation(.audenBouncySpring, value: authStore.selectedChannel?.key)
                                }
                            }
                        }

                        Button("Cerrar sesión", role: .destructive) {
                            Task { await authStore.signOut() }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 14) {
                                Image(systemName: "person.crop.circle.fill")
                                    .font(.system(size: 48))
                                    .foregroundStyle(accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Conecta YouTube Music")
                                        .audenFont(.titleMedium)
                                        .foregroundStyle(colors.onBackground)
                                    Text("Sincroniza playlists, Me gusta, historial y recomendaciones.")
                                        .audenFont(.labelSmall)
                                        .foregroundStyle(colors.onSurfaceVariant)
                                }
                            }
                            Button {
                                AudenHaptics.light()
                                showLoginSheet = true
                            } label: {
                                Label("Iniciar sesión", systemImage: "person.badge.key.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .audenGlassButtonStyle(prominent: true)
                        }
                        .padding(.vertical, 4)
                    }
                }
                .listRowBackground(colors.surface)

                Section("Cuenta y Funciones") {
                    accountNavRow(index: 0, title: "Ajustes", icon: "gearshape.fill", tileColor: Color(rgb: 0x636366), route: .settings)
                    accountNavRow(index: 1, title: "Tema y color de acento", icon: "paintbrush.fill", tileColor: accent, route: .settingsSection(.appearance))
                    accountNavRow(index: 2, title: "Auden DJ", icon: "waveform.and.mic", tileColor: Color(rgb: 0x8E44AD), route: .dj)
                    accountNavRow(index: 3, title: "Fuentes de música", icon: "server.rack", tileColor: Color(rgb: 0x0A84FF), route: .sources)
                    accountNavRow(index: 4, title: "Descargas", icon: "arrow.down.circle.fill", tileColor: Color(rgb: 0x30D158), route: .downloads)
                    accountNavRow(index: 5, title: "Last.fm y ListenBrainz", icon: "antenna.radiowaves.left.and.right", tileColor: Color(rgb: 0xFF9F0A), route: .accountScrobbling)
                    accountNavRow(index: 6, title: "Transferir desde Spotify", icon: "arrow.triangle.2.circlepath", tileColor: Color(rgb: 0x1DB954), route: .transfer)
                }
                .listRowBackground(colors.surface)
            }
            .scrollContentBackground(.hidden)
            .background(colors.background.ignoresSafeArea())
            .tint(accent)
            .navigationTitle("Cuenta")
            .navigationBarTitleDisplayMode(.inline)
            .audenSoftScrollEdge()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Listo") { dismiss() }
                }
            }
            .sheet(isPresented: $showLoginSheet) {
                YtMusicLoginSheet { cookie, channel in
                    Task {
                        await authStore.saveCapturedSession(cookieHeader: cookie, pageChannel: channel)
                    }
                }
                .audenSheetStyle()
            }
        }
    }

    private func accountNavRow(index: Int, title: String, icon: String, tileColor: Color, route: AppRoute) -> some View {
        Button {
            AudenHaptics.light()
            dismiss()
            router.push(route)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(tileColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(title)
                    .foregroundStyle(colors.onBackground)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(colors.onSurfaceVariant.opacity(0.6))
            }
            .audenStaggeredAppear(index: index, offsetY: 10)
        }
        .buttonStyle(AudenRowPressStyle())
    }
}

