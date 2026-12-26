// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import AVFoundation
import MediaPlayer
import SwiftUI

private enum PlayerPanelMode: Equatable {
    case artwork
    case lyrics
    case queue
}

private struct PlayerCoverSlotKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

public struct NowPlayingSheetView: View {
    @ObservedObject var player: AudioPlayerEngine
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var sysReduceMotion

    @State private var isScrubbing = false
    @State private var dragDismissOffset: CGFloat = 0
    @State private var panelMode: PlayerPanelMode = .artwork
    @State private var showSleepTimer = false
    @State private var showAudioOptions = false
    @State private var showEqualizer = false
    @State private var activeDragAxis: Int = 0 // 0 = undecided, 1 = horizontal skip, 2 = vertical dismiss
    @GestureState private var isPlayerDragAlive = false
    @GestureState private var isHandleDragAlive = false
    @State private var skipDirection: Int = 1
    @State private var coverDragX: CGFloat = 0
    @State private var activeCanvas: CanvasArtwork?
    @State private var actionNotice: String?
    @State private var lyricsChromeHidden = false
    @State private var starBurstTrigger = 0
    @State private var prevBounceTrigger = 0
    @State private var nextBounceTrigger = 0
    @Namespace private var coverNamespace
    @ObservedObject private var lyricsController = ActiveLyricsController.shared
    @ObservedObject private var lyricsPreferences = LyricsPreferences.shared
    @ObservedObject private var favorites = FavoriteSongsStore.shared
    @ObservedObject private var automixEngine = AutomixEngine.shared

    private let onDismiss: (() -> Void)?
    private let interactiveDismissProgress: Binding<CGFloat>?
    private let onInteractiveDragChanged: ((CGFloat) -> Void)?
    private let onInteractiveDragEnded: ((CGFloat, CGFloat) -> Void)?
    private let overrideSafeInsets: EdgeInsets?
    private let presentationProgress: CGFloat

    public init(
        player: AudioPlayerEngine = .shared,
        onDismiss: (() -> Void)? = nil,
        interactiveDismissProgress: Binding<CGFloat>? = nil,
        onInteractiveDragChanged: ((CGFloat) -> Void)? = nil,
        onInteractiveDragEnded: ((CGFloat, CGFloat) -> Void)? = nil,
        overrideSafeInsets: EdgeInsets? = nil,
        presentationProgress: CGFloat = 1.0
    ) {
        self.player = player
        self.onDismiss = onDismiss
        self.interactiveDismissProgress = interactiveDismissProgress
        self.onInteractiveDragChanged = onInteractiveDragChanged
        self.onInteractiveDragEnded = onInteractiveDragEnded
        self.overrideSafeInsets = overrideSafeInsets
        self.presentationProgress = presentationProgress
    }

    private var effectiveReduceMotion: Bool { theme.reduceAnimation || sysReduceMotion }
    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }
    private var palette: ArtworkPalette {
        theme.dynamicArtworkTheme
            ? artworkController.palette(isDark: isDark, fallbackAccent: accent)
            : ArtworkPalette.fallback(isDark: isDark, accent: accent)
    }

    private var activeSong: Song? { player.currentSong ?? router.activeSong }
    private var isFullBleed: Bool { theme.fullBleedArtwork && panelMode == .artwork }
    private var backdropMode: BackdropPresentationMode {
        if panelMode != .artwork { return .lyricsFluid }
        return theme.fullBleedArtwork ? .fullBleedPlayer : .squarePlayer
    }

    private func closePlayer() {
        interactiveDismissProgress?.wrappedValue = 0
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
        }
    }

    public var body: some View {
        GeometryReader { screenGeo in
            let realInsets = overrideSafeInsets ?? AudenDeviceLayout.realSafeAreaInsets(fallback: screenGeo.safeAreaInsets)
            let fullWidth = screenGeo.size.width
            let fullHeight = screenGeo.size.height
            let usableHeight = max(fullHeight - realInsets.top - realInsets.bottom, 420)
            let horizontalPad = AudenDeviceLayout.playerHorizontalPadding(for: fullWidth)
            let coverSide = AudenDeviceLayout.playerCoverSide(width: fullWidth, usableHeight: usableHeight)
            let dismissProgress = onInteractiveDragChanged == nil ? min(max(dragDismissOffset / 280, 0), 1) : 0
            let isImmersiveLyrics = (panelMode == .lyrics && lyricsChromeHidden)
            let chromeAlpha = min(1, max(0, (presentationProgress - 0.22) / 0.58))
            let chromeOffsetY = (1.0 - chromeAlpha) * 14.0

            ZStack(alignment: .top) {
                FullCoverBlurredBackdrop(
                    image: artworkController.image,
                    blurredImage: artworkController.blurredImage,
                    appleMusicImage: artworkController.appleMusicBackdropImage,
                    opticalMidImage: artworkController.opticalMidBlurImage,
                    opticalDeepImage: artworkController.opticalDeepBlurImage,
                    palette: palette,
                    seed: artworkController.seed,
                    topBandLuminance: artworkController.seed?.topBandLuminance,
                    isDark: isDark,
                    reduceAnimation: effectiveReduceMotion,
                    isPlaying: player.isPlaying,
                    style: theme.effectiveBackdropStyle(forLyrics: panelMode == .lyrics),
                    reactive: theme.reactiveBackdrop,
                    trackId: activeSong?.videoId,
                    player: player,
                    mode: backdropMode
                )
                .frame(width: fullWidth, height: fullHeight)

                VStack(spacing: panelMode == .artwork ? 14 : 12) {
                    VStack(spacing: panelMode == .artwork ? 0 : 8) {
                        Capsule()
                            .fill(Color.white.opacity(isFullBleed ? 0.60 : 0.38))
                            .frame(width: 38, height: 5)
                            .shadow(color: .black.opacity(isFullBleed ? 0.35 : 0), radius: 4, y: 1)
                            .padding(.top, 6)
                            .padding(.bottom, 2)
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                AudenHaptics.light()
                                closePlayer()
                            }
                            .accessibilityLabel("Cerrar reproductor")
                            .accessibilityAddTraits(.isButton)

                        if let mixState = player.activeAutomixState {
                            AutomixLiveBannerView(
                                player: player,
                                state: mixState,
                                reduceMotion: effectiveReduceMotion
                            )
                            .padding(.top, 6)
                            .padding(.bottom, 4)
                            .opacity(isImmersiveLyrics ? 0 : Double(chromeAlpha))
                            .transition(
                                effectiveReduceMotion
                                    ? .identity
                                    : .opacity.combined(with: .move(edge: .top)).combined(with: .scale(scale: 0.94))
                            )
                            .animation(
                                effectiveReduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86),
                                value: player.activeAutomixState != nil
                            )
                        }

                        if panelMode != .artwork {
                            HStack(spacing: 12) {
                                Button {
                                    AudenHaptics.light()
                                    withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.86)) {
                                        lyricsChromeHidden = false
                                        panelMode = .artwork
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        Color.clear
                                            .frame(width: 54, height: 54)
                                            .anchorPreference(key: PlayerCoverSlotKey.self, value: .bounds) { $0 }

                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 5) {
                                                MarqueeText(
                                                    activeSong?.title ?? router.activeCoverPreset.title,
                                                    style: .titleMedium,
                                                    color: .white
                                                )
                                                if activeSong?.isExplicit == true {
                                                    Text("E")
                                                        .font(.system(size: 9, weight: .bold))
                                                        .foregroundStyle(.black)
                                                        .frame(width: 15, height: 15)
                                                        .background(Color.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 3))
                                                }
                                            }
                                            MarqueeText(
                                                activeSong?.artist ?? router.activeCoverPreset.artist,
                                                style: .bodyMedium,
                                                color: .white.opacity(0.72)
                                            )
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .matchedGeometryEffect(id: "playerTitleMeta", in: coverNamespace)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Volver a carátula")

                                trackActionIconsRow
                                    .matchedGeometryEffect(id: "playerActionIcons", in: coverNamespace)
                            }
                            .padding(.top, 2)
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(sheetHandleDismissGesture)

                    if panelMode != .artwork {
                        if panelMode == .lyrics {
                            SyncedLyricsPanelView(
                                player: player,
                                lyrics: lyricsController,
                                preferences: lyricsPreferences,
                                palette: palette,
                                reduceMotion: effectiveReduceMotion,
                                artworkImage: artworkController.image,
                                blurredImage: artworkController.blurredImage,
                                reactiveBackdrop: theme.reactiveBackdrop,
                                immersiveChromeHidden: $lyricsChromeHidden
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(
                                effectiveReduceMotion
                                    ? .identity
                                    : .opacity
                                        .combined(with: .move(edge: .bottom))
                                        .combined(with: .scale(scale: 0.96))
                            )
                        } else {
                            InlineQueuePanelView(
                                player: player,
                                palette: palette,
                                reduceMotion: effectiveReduceMotion
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(
                                effectiveReduceMotion
                                    ? .identity
                                    : .opacity
                                        .combined(with: .move(edge: .bottom))
                                        .combined(with: .scale(scale: 0.96))
                            )
                        }
                    } else if isFullBleed {
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) {
                                toggleFavoriteWithBurst()
                            }
                        trackHeaderRow
                            .opacity(Double(chromeAlpha))
                            .offset(y: chromeOffsetY)
                    } else {
                        Spacer(minLength: 4)

                        Color.clear
                            .frame(width: coverSide, height: coverSide)
                            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .anchorPreference(key: PlayerCoverSlotKey.self, value: .bounds) { $0 }
                            .onTapGesture(count: 2) {
                                toggleFavoriteWithBurst()
                            }

                        Spacer(minLength: 8)

                        trackHeaderRow
                            .opacity(Double(chromeAlpha))
                            .offset(y: chromeOffsetY)
                    }

                    if case .error(let errMsg) = player.playbackState {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.yellow)
                            Text(errMsg)
                                .audenFont(.labelSmall)
                                .foregroundStyle(.white.opacity(0.9))
                                .lineLimit(2)
                            Spacer()
                            Button("Reintentar") {
                                AudenHaptics.light()
                                player.togglePlayPause()
                            }
                            .audenFont(.labelMedium)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.2), in: Capsule())
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                        .transition(effectiveReduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
                    }

                    if let notice = actionNotice {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle.fill")
                                .foregroundStyle(.white.opacity(0.9))
                            Text(notice)
                                .audenFont(.labelSmall)
                                .foregroundStyle(.white.opacity(0.92))
                                .lineLimit(2)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                        .transition(effectiveReduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
                    }

                    if !isImmersiveLyrics {
                        VStack(spacing: 13) {
                            PlayerScrubberView(
                                player: player,
                                isScrubbing: $isScrubbing,
                                reduceMotion: effectiveReduceMotion
                            )

                            transportControls

                            secondaryActionBar
                        }
                        .opacity(Double(chromeAlpha))
                        .offset(y: chromeOffsetY)
                        .transition(effectiveReduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, horizontalPad)
                .padding(.top, realInsets.top)
                .padding(.bottom, realInsets.bottom + (isImmersiveLyrics ? 2 : 8))
                .frame(width: fullWidth, height: fullHeight)
                .animation(effectiveReduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.88), value: isImmersiveLyrics)
                .backgroundPreferenceValue(PlayerCoverSlotKey.self) { slotAnchor in
                    GeometryReader { stageGeo in
                        continuousCoverLayer(
                            anchor: slotAnchor,
                            in: stageGeo,
                            fullWidth: fullWidth,
                            totalHeight: fullHeight
                        )
                    }
                    .frame(width: fullWidth, height: fullHeight)
                    .allowsHitTesting(false)
                }
            }
            .frame(width: fullWidth, height: fullHeight)
            .clipShape(RoundedRectangle(cornerRadius: (onInteractiveDragChanged == nil && dragDismissOffset > 2) ? 38 : 0, style: .continuous))
            .scaleEffect(1.0 - dismissProgress * 0.06, anchor: .top)
            .opacity(1.0 - Double(dismissProgress) * 0.15)
            .offset(y: onInteractiveDragChanged == nil ? dragDismissOffset : 0)
            .gesture(
                DragGesture(minimumDistance: 10, coordinateSpace: .global)
                    .updating($isPlayerDragAlive) { _, state, _ in
                        state = true
                    }
                    .onChanged { value in
                        guard panelMode == .artwork, !isScrubbing else { return }
                        let dx = value.translation.width
                        let dy = value.translation.height
                        if activeDragAxis == 0 {
                            if abs(dx) > 8 || abs(dy) > 8 {
                                if abs(dx) > abs(dy) * 1.25 {
                                    activeDragAxis = 1
                                } else if dy > 0 && dy > abs(dx) * 1.05 {
                                    activeDragAxis = 2
                                }
                            }
                        }
                        if activeDragAxis == 1 {
                            coverDragX = dx
                        } else if activeDragAxis == 2 {
                            if let onInteractiveDragChanged {
                                onInteractiveDragChanged(max(0, dy))
                            } else {
                                dragDismissOffset = max(0, dy * 0.65)
                            }
                        }
                    }
                    .onEnded { value in
                        let axis = activeDragAxis
                        activeDragAxis = 0
                        let dx = value.translation.width
                        let dy = value.translation.height
                        let predictedX = value.predictedEndTranslation.width
                        let predictedY = value.predictedEndTranslation.height

                        if axis == 1 {
                            if abs(dx) > 68 || abs(predictedX) > 155 {
                                AudenHaptics.light()
                                if dx < 0 {
                                    skipDirection = 1
                                    nextBounceTrigger += 1
                                    player.nextTrack()
                                } else {
                                    skipDirection = -1
                                    prevBounceTrigger += 1
                                    player.previousTrack()
                                }
                            }
                            withAnimation(effectiveReduceMotion ? nil : .audenInteractiveSpring) {
                                coverDragX = 0
                            }
                        } else if axis == 2 {
                            if let onInteractiveDragEnded {
                                onInteractiveDragEnded(max(0, dy), max(0, predictedY))
                            } else if dy > 90 || predictedY > 200 {
                                AudenHaptics.light()
                                closePlayer()
                            } else {
                                withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.88)) {
                                    dragDismissOffset = 0
                                }
                            }
                        } else {
                            withAnimation(effectiveReduceMotion ? nil : .audenInteractiveSpring) {
                                coverDragX = 0
                            }
                            if let onInteractiveDragEnded {
                                onInteractiveDragEnded(0, 0)
                            }
                        }
                    }
            )
            .onChange(of: isPlayerDragAlive) { alive in
                if !alive && activeDragAxis != 0 {
                    let wasVertical = (activeDragAxis == 2)
                    activeDragAxis = 0
                    withAnimation(effectiveReduceMotion ? nil : .audenInteractiveSpring) {
                        coverDragX = 0
                    }
                    if wasVertical {
                        if let onInteractiveDragEnded {
                            onInteractiveDragEnded(0, 0)
                        } else {
                            withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.88)) {
                                dragDismissOffset = 0
                            }
                        }
                    }
                }
            }
            .onChange(of: isHandleDragAlive) { alive in
                if !alive {
                    if let onInteractiveDragEnded {
                        onInteractiveDragEnded(0, 0)
                    } else if dragDismissOffset != 0 {
                        withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.88)) {
                            dragDismissOffset = 0
                        }
                    }
                }
            }
        }
        .ignoresSafeArea()
        .onAppear {
            dragDismissOffset = 0
            syncArtwork()
        }
        .task(id: "\(activeSong?.videoId ?? "")-\(theme.animatedCoverArt)") {
            activeCanvas = nil
            guard theme.animatedCoverArt,
                  let song = activeSong,
                  !song.videoId.hasPrefix("local:") else { return }
            // Defer AVPlayer setup so the opening sheet spring runs completely hitch-free
            try? await Task.sleep(nanoseconds: 380_000_000)
            guard !Task.isCancelled else { return }
            let found = await AppleMusicCanvas.shared.search(
                title: song.title,
                artist: song.artist,
                album: song.albumName
            )
            if !Task.isCancelled {
                activeCanvas = found
            }
        }
        .sheet(isPresented: $automixEngine.promptVisible) {
            AutomixEngineAlertView()
                .presentationDetents([.fraction(0.56), .large])
                .audenSheetStyle()
        }
        .sheet(isPresented: $showSleepTimer) {
            SleepTimerSheetView(timer: player.sleepTimer)
                .environmentObject(theme)
                .presentationDetents([.medium, .large])
                .audenSheetStyle()
        }
        .sheet(isPresented: $showAudioOptions) {
            AudioEffectsSheetView(player: player)
                .environmentObject(theme)
                .presentationDetents([.medium, .large])
                .audenSheetStyle()
        }
        .sheet(isPresented: $showEqualizer) {
            NavigationStack {
                EqualizerView(settings: player.equalizerSettings) {
                    player.applyEqualizerCurve()
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Listo") { showEqualizer = false }
                    }
                }
            }
            .environmentObject(theme)
            .tint(accent)
            .audenSheetStyle()
        }
        .onChange(of: player.currentSong?.videoId) { _ in
            syncArtwork()
        }
        .onChange(of: dragDismissOffset) { newOffset in
            interactiveDismissProgress?.wrappedValue = min(max(newOffset / 280, 0), 1)
        }
        .onChange(of: panelMode) { mode in
            if mode != .lyrics && lyricsChromeHidden {
                lyricsChromeHidden = false
            }
        }
        .onChange(of: player.isPlaying) { playing in
            if !playing && lyricsChromeHidden {
                lyricsChromeHidden = false
            }
        }
    }

    private var sheetHandleDismissGesture: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($isHandleDragAlive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                guard !isScrubbing,
                      value.translation.height > 0,
                      abs(value.translation.height) > abs(value.translation.width) * 1.05 else {
                    return
                }
                if let onInteractiveDragChanged {
                    onInteractiveDragChanged(value.translation.height)
                } else {
                    dragDismissOffset = value.translation.height * 0.72
                }
            }
            .onEnded { value in
                let dy = value.translation.height
                let predicted = value.predictedEndTranslation.height
                if let onInteractiveDragEnded {
                    if !isScrubbing {
                        onInteractiveDragEnded(max(0, dy), max(0, predicted))
                    } else {
                        onInteractiveDragEnded(0, 0)
                    }
                    return
                }
                if !isScrubbing && (dy > 90 || predicted > 190) {
                    AudenHaptics.light()
                    closePlayer()
                } else {
                    withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.88)) {
                        dragDismissOffset = 0
                    }
                }
            }
    }

    private func syncArtwork() {
        if let song = activeSong,
           let urlStr = song.artworkAt(Song.cardArtPx) ?? song.thumbnailUrl,
           let url = URL(string: urlStr) {
            artworkController.load(source: .remote(url))
        } else {
            artworkController.load(source: .none)
        }
    }

    private func toggleFavoriteWithBurst(fireExternalBurst: Bool = true) {
        guard let song = activeSong else { return }
        if fireExternalBurst {
            AudenHaptics.light()
        }
        let nowLiked = favorites.toggle(song)
        if nowLiked && fireExternalBurst {
            starBurstTrigger += 1
        }
        Task {
            guard await InnertubeClient.shared.isSignedIn() else { return }
            do {
                try await YtMusicRepository.shared.rate(
                    videoId: song.videoId,
                    status: nowLiked ? .like : .indifferent
                )
            } catch {
                let msg = "No se pudo sincronizar con YouTube Music (guardado en local)"
                await MainActor.run { actionNotice = msg }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                await MainActor.run {
                    if actionNotice == msg { actionNotice = nil }
                }
            }
        }
    }

    private var trackHeaderRow: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    MarqueeText(
                        activeSong?.title ?? router.activeCoverPreset.title,
                        style: .titleLarge,
                        color: .white
                    )
                    if activeSong?.isExplicit == true {
                        Text("E")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 15, height: 15)
                            .background(Color.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 3))
                    }
                }

                Button {
                    if let artistId = activeSong?.artistId {
                        AudenHaptics.light()
                        closePlayer()
                        router.push(.artistDetail(
                            browseId: artistId,
                            name: activeSong?.artist ?? "",
                            thumbnailUrl: nil
                        ))
                    }
                } label: {
                    MarqueeText(
                        activeSong?.artist ?? router.activeCoverPreset.artist,
                        style: .bodyLarge,
                        color: .white.opacity(0.72)
                    )
                }
                .buttonStyle(.plain)
                .disabled(activeSong?.artistId == nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .id("header-\(activeSong?.videoId ?? router.activeCoverPreset.rawValue)")
            .transition(
                effectiveReduceMotion
                    ? .identity
                    : .asymmetric(
                        insertion: .move(edge: skipDirection >= 0 ? .trailing : .leading)
                            .combined(with: .opacity)
                            .combined(with: .scale(scale: 0.96)),
                        removal: .move(edge: skipDirection >= 0 ? .leading : .trailing)
                            .combined(with: .opacity)
                            .combined(with: .scale(scale: 0.96))
                    )
            )
            .animation(effectiveReduceMotion ? nil : .audenMorphSpring, value: activeSong?.videoId)
            .matchedGeometryEffect(id: "playerTitleMeta", in: coverNamespace)

            trackActionIconsRow
                .matchedGeometryEffect(id: "playerActionIcons", in: coverNamespace)
        }
    }

    private var trackActionIconsRow: some View {
        HStack(spacing: 6) {
            if let song = activeSong {
                let isLiked = favorites.contains(song.videoId)
                AppleMusicStarButton(
                    isLiked: isLiked,
                    size: 17,
                    hitSize: 34,
                    inactiveColor: Color.white.opacity(0.90),
                    activeColor: Color(rgb: 0xFFD60A),
                    trigger: starBurstTrigger,
                    accessibilityLabel: isLiked ? "Quitar de favoritos" : "Favorito"
                ) {
                    toggleFavoriteWithBurst(fireExternalBurst: false)
                }
            }

            Menu {
                if let song = activeSong {
                    Section {
                        if let albumId = song.albumId {
                            Button {
                                closePlayer()
                                router.push(.browseDetail(
                                    browseId: albumId,
                                    title: song.albumName ?? "Álbum",
                                    subtitle: song.artist,
                                    thumbnailUrl: song.thumbnailUrl
                                ))
                            } label: {
                                Label("Ir al álbum", systemImage: "square.stack")
                            }
                        }
                        if let artistId = song.artistId {
                            Button {
                                closePlayer()
                                router.push(.artistDetail(
                                    browseId: artistId,
                                    name: song.artist,
                                    thumbnailUrl: nil
                                ))
                            } label: {
                                Label("Ir al artista", systemImage: "person.wave.2")
                            }
                        }
                        if song.isVideo {
                            Button {
                                AudenHaptics.selection()
                                player.toggleVideoAudioMode()
                            } label: {
                                Label("Ver video", systemImage: "play.tv")
                            }
                        }
                        if !song.videoId.hasPrefix("local:") {
                            Button {
                                DownloadManager.shared.enqueue(song)
                            } label: {
                                Label("Descargar canción", systemImage: "arrow.down.circle")
                            }
                        }
                    }
                }

                Section {
                    Button {
                        AudenHaptics.light()
                        withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.86)) {
                            theme.fullBleedArtwork.toggle()
                        }
                    } label: {
                        Label(
                            theme.fullBleedArtwork ? "Portada cuadrada" : "Portada completa",
                            systemImage: theme.fullBleedArtwork ? "square" : "rectangle.expand.vertical"
                        )
                    }
                    Button {
                        AudenHaptics.selection()
                        withAnimation(effectiveReduceMotion ? nil : .easeInOut(duration: 0.25)) {
                            theme.blurredArtworkInLyrics.toggle()
                        }
                    } label: {
                        Label(
                            theme.blurredArtworkInLyrics ? "Quitar portada en Letras" : "Portada desenfocada en Letras",
                            systemImage: theme.blurredArtworkInLyrics ? "photo.fill" : "photo"
                        )
                    }
                    Button {
                        AudenHaptics.selection()
                        player.toggleShuffle()
                    } label: {
                        Label(
                            player.shuffleEnabled ? "Aleatorio activado" : "Aleatorio",
                            systemImage: player.shuffleEnabled ? "checkmark" : "shuffle"
                        )
                    }
                    Button {
                        AudenHaptics.selection()
                        player.repeatMode = player.repeatMode.next
                    } label: {
                        Label("Repetir: \(player.repeatMode.label)", systemImage: player.repeatMode.systemImage)
                    }
                    Button {
                        AudenHaptics.selection()
                        if player.crossfadeMode == .automix {
                            player.setCrossfadeMode(.off)
                        } else {
                            automixEngine.requestOn()
                        }
                    } label: {
                        Label(
                            player.crossfadeMode == .automix ? "Automix activado" : "Automix (transiciones IA)",
                            systemImage: player.crossfadeMode == .automix ? "checkmark" : "waveform.path.ecg"
                        )
                    }
                }

                Section {
                    Button { showEqualizer = true } label: {
                        Label("Ecualizador (10 bandas)", systemImage: "slider.vertical.3")
                    }
                    Button { showAudioOptions = true } label: {
                        Label("Velocidad y Crossfade", systemImage: "gauge.with.dots.needle.67percent")
                    }
                    Button { showSleepTimer = true } label: {
                        Label("Temporizador de apagado", systemImage: "moon.zzz")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white.opacity(0.90))
                    .shadow(color: .black.opacity(0.24), radius: 3, y: 1)
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .accessibilityLabel("Más opciones")
        }
    }

    @ViewBuilder
    private func continuousCoverLayer(
        anchor: Anchor<CGRect>?,
        in stageGeo: GeometryProxy,
        fullWidth: CGFloat,
        totalHeight: CGFloat
    ) -> some View {
        let heroHeight = AudenDeviceLayout.fullBleedHeroHeight(width: fullWidth, totalHeight: totalHeight)
        let targetRect: CGRect = {
            if isFullBleed {
                return CGRect(x: 0, y: 0, width: fullWidth, height: heroHeight)
            } else if let anchor {
                return stageGeo[anchor]
            } else {
                let side = min(fullWidth * 0.68, 280)
                return CGRect(x: (fullWidth - side) * 0.5, y: 120, width: side, height: side)
            }
        }()

        let isCompact = panelMode != .artwork
        let cornerRadius: CGFloat = isFullBleed ? 0 : (isCompact ? 9 : 14)
        let coverScale: CGFloat = {
            if isCompact { return 1.0 }
            if isFullBleed { return player.isPlaying ? 1.035 : 1.0 }
            return player.isPlaying ? 1.0 : 0.78
        }()
        let dragOffsetX: CGFloat = (effectiveReduceMotion || isCompact)
            ? 0
            : coverDragX * (isFullBleed ? 0.14 : 0.45)
        let dragTiltDegrees: Double = (effectiveReduceMotion || isCompact || isFullBleed)
            ? 0
            : Double(coverDragX) / 20.0

        ZStack {
            continuousCoverView(
                width: max(targetRect.width, 1),
                height: max(targetRect.height, 1),
                cornerRadius: cornerRadius,
                isFullBleed: isFullBleed,
                isCompactHeader: isCompact
            )
            .opacity((!isCompact && player.activeAutomixState != nil) ? 0.0 : 1.0)
            .scaleEffect(coverScale, anchor: isFullBleed ? .top : .center)
            .offset(x: dragOffsetX)
            .rotation3DEffect(.degrees(dragTiltDegrees), axis: (x: 0, y: 1, z: 0), perspective: 0.65)
            .position(x: targetRect.midX, y: targetRect.midY)
            .animation(
                effectiveReduceMotion ? nil : .spring(response: 0.54, dampingFraction: 0.86),
                value: panelMode
            )
            .animation(
                effectiveReduceMotion ? nil : .spring(response: 0.54, dampingFraction: 0.86),
                value: theme.fullBleedArtwork
            )
            .animation(
                effectiveReduceMotion ? nil : .audenCoverSpring,
                value: player.isPlaying
            )
            .animation(
                effectiveReduceMotion ? nil : .audenInteractiveSpring,
                value: coverDragX
            )

            if !isCompact, let mixState = player.activeAutomixState {
                AutomixArtworkMorphView(
                    player: player,
                    state: mixState,
                    targetRect: targetRect,
                    cornerRadius: cornerRadius,
                    isFullBleed: isFullBleed,
                    accent: palette.accent,
                    reduceMotion: effectiveReduceMotion
                )
                .transition(.opacity)
            }
        }
        .animation(effectiveReduceMotion ? nil : .easeInOut(duration: 0.28), value: player.activeAutomixState != nil)
    }

    @ViewBuilder
    private func continuousCoverView(
        width: CGFloat,
        height: CGFloat,
        cornerRadius: CGFloat,
        isFullBleed bleed: Bool,
        isCompactHeader compact: Bool
    ) -> some View {
        let artUrl = activeSong?.artworkAt(Song.playerArtPx) ?? activeSong?.thumbnailUrl
        let needsBarCrop = bleed && (artUrl?.contains("ytimg.com") == true)
        let canvasVideoURL: URL? = {
            guard theme.animatedCoverArt, let canvas = activeCanvas else { return nil }
            let raw = bleed ? (canvas.portraitUrl ?? canvas.url) : canvas.url
            return URL(string: raw)
        }()

        let isOpticalFullBleed = bleed && theme.playerBackdropStyle == .blurredArtwork

        ZStack {
            if isOpticalFullBleed {
                // 1:1 spatially aligned deep optical blur flowing smoothly into backdrop (`photo-2.jpg`)
                if let deep = artworkController.opticalDeepBlurImage ?? artworkController.blurredImage {
                    Image(uiImage: deep)
                        .resizable()
                        .scaledToFill()
                        .scaleEffect(needsBarCrop ? 1.34 : 1.0, anchor: .center)
                        .frame(width: width, height: height, alignment: .top)
                        .clipped()
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .white, location: 0.0),
                                    .init(color: .white, location: 0.72),
                                    .init(color: .white.opacity(0.50), location: 0.92),
                                    .init(color: .clear, location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }

                // Shallow depth-of-field mid optical blur across top feather and bottom text transition (`photo-2.jpg`)
                if let mid = artworkController.opticalMidBlurImage ?? artworkController.softBlurImage {
                    Image(uiImage: mid)
                        .resizable()
                        .scaledToFill()
                        .scaleEffect(needsBarCrop ? 1.34 : 1.0, anchor: .center)
                        .frame(width: width, height: height, alignment: .center)
                        .clipped()
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .white, location: 0.00),
                                    .init(color: .white.opacity(0.88), location: 0.14),
                                    .init(color: .clear, location: 0.25),
                                    .init(color: .clear, location: 0.46),
                                    .init(color: .white.opacity(0.95), location: 0.62),
                                    .init(color: .white.opacity(0.60), location: 0.76),
                                    .init(color: .clear, location: 0.86)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }
            } else if let soft = artworkController.softBlurImage {
                Image(uiImage: soft)
                    .resizable()
                    .scaledToFill()
                    .scaleEffect(needsBarCrop ? 1.34 : 1.0, anchor: .center)
                    .frame(width: width, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .opacity(bleed ? 0.94 : 0.0)
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .white, location: 0.0),
                                .init(color: .white, location: 0.60),
                                .init(color: .white.opacity(0.62), location: 0.84),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }

            ZStack {
                if let song = activeSong {
                    ZStack {
                        if artworkController.activeSourceMatches(song: activeSong),
                           let cachedCover = artworkController.image {
                            Image(uiImage: cachedCover)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        }
                        RemoteArtworkView(
                            urlString: song.artworkAt(Song.playerArtPx) ?? song.thumbnailUrl,
                            px: Song.playerArtPx,
                            cornerRadius: 0
                        )
                    }
                    .scaleEffect(needsBarCrop ? 1.34 : 1.0, anchor: .center)
                    .frame(width: width, height: height)
                    .clipped()
                } else {
                    LinearGradient(
                        colors: router.activeCoverPreset.gradientColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(width: width, height: height)
                    .overlay(
                        Image(systemName: "music.note")
                            .font(.system(size: compact ? 22 : (bleed ? 86 : 74), weight: .semibold))
                            .foregroundStyle(.white.opacity(0.88))
                    )
                }

                if let videoURL = canvasVideoURL {
                    CanvasArtworkPlayerView(
                        primaryURL: videoURL,
                        fallbackURL: (activeCanvas?.fallbackUrl ?? activeCanvas?.url).flatMap(URL.init(string:)),
                        isPlaying: player.isPlaying && panelMode == .artwork
                    )
                    .frame(width: width, height: height)
                    .clipped()
                    .transition(.opacity)
                    .allowsHitTesting(false)
                }
            }
            .id(activeSong?.videoId ?? router.activeCoverPreset.rawValue)
            .transition(effectiveReduceMotion ? .identity : .opacity)
            .animation(effectiveReduceMotion ? nil : .easeInOut(duration: 0.34), value: activeSong?.videoId)
            .animation(effectiveReduceMotion ? nil : .easeInOut(duration: 0.35), value: activeCanvas?.url)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .mask(
                isOpticalFullBleed
                    ? LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.00),
                            .init(color: .white.opacity(0.35), location: 0.10),
                            .init(color: .white, location: 0.21),
                            .init(color: .white, location: 0.50),
                            .init(color: .white.opacity(0.35), location: 0.62),
                            .init(color: .clear, location: 0.74)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    : LinearGradient(
                        stops: [
                            .init(color: .white, location: 0.0),
                            .init(color: .white, location: 0.54),
                            .init(color: .white.opacity(bleed ? 0.36 : 1.0), location: 0.80),
                            .init(color: .white.opacity(bleed ? 0.0 : 1.0), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
            )
            .overlay(alignment: .top) {
                LinearGradient(
                    colors: [.black.opacity(bleed ? (isOpticalFullBleed ? 0.24 : 0.38) : 0.0), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 110)
                .allowsHitTesting(false)
            }
        }
        .frame(width: width, height: height)
        .audenSpecularRim(cornerRadius: cornerRadius, opacity: bleed ? 0.0 : (compact ? 0.16 : 0.24))
        .audenReactiveAura(
            active: player.isPlaying && !bleed && !compact,
            reactive: theme.reactiveBackdrop,
            videoId: activeSong?.videoId,
            color: palette.accent,
            baseRadius: 28,
            reduceMotion: effectiveReduceMotion
        )
        .shadow(
            color: .black.opacity(bleed ? 0.0 : (compact ? 0.32 : (player.isPlaying ? 0.50 : 0.24))),
            radius: bleed ? 0 : (compact ? 8 : (player.isPlaying ? 30 : 12)),
            y: bleed ? 0 : (compact ? 4 : (player.isPlaying ? 18 : 6))
        )
    }

    private var transportControls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 48) {
                Button {
                    AudenHaptics.light()
                    skipDirection = -1
                    prevBounceTrigger += 1
                    player.previousTrack()
                } label: {
                    Group {
                        if #available(iOS 17, *) {
                            Image(systemName: "backward.fill")
                                .symbolEffect(.bounce, value: prevBounceTrigger)
                        } else {
                            Image(systemName: "backward.fill")
                        }
                    }
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
                }
                .buttonStyle(AppleMusicTransportButtonStyle())
                .accessibilityLabel("Anterior")

                Button {
                    AudenHaptics.medium()
                    player.togglePlayPause()
                } label: {
                    Group {
                        if player.playbackState == .loading {
                            ProgressView().tint(.white).scaleEffect(1.2)
                        } else if #available(iOS 17, *) {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 44, weight: .semibold))
                                .foregroundStyle(.white)
                                .contentTransition(.symbolEffect(.replace))
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 44, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 60, height: 60)
                }
                .buttonStyle(AppleMusicTransportButtonStyle())
                .accessibilityLabel(player.isPlaying ? "Pausar" : "Reproducir")

                Button {
                    AudenHaptics.light()
                    skipDirection = 1
                    nextBounceTrigger += 1
                    player.nextTrack()
                } label: {
                    Group {
                        if #available(iOS 17, *) {
                            Image(systemName: "forward.fill")
                                .symbolEffect(.bounce, value: nextBounceTrigger)
                        } else {
                            Image(systemName: "forward.fill")
                        }
                    }
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
                }
                .buttonStyle(AppleMusicTransportButtonStyle())
                .accessibilityLabel("Siguiente")
            }
            .padding(.vertical, 2)

            AppleMusicVolumeRow(reduceMotion: effectiveReduceMotion)
        }
    }

    private var secondaryActionBar: some View {
        HStack {
            Spacer()

            Button {
                AudenHaptics.selection()
                withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.86)) {
                    panelMode = (panelMode == .lyrics) ? .artwork : .lyrics
                }
            } label: {
                Image(systemName: "quote.bubble.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(panelMode == .lyrics ? Color.black.opacity(0.80) : Color.white.opacity(0.68))
                    .frame(width: 42, height: 42)
                    .background(
                        Circle()
                            .fill(panelMode == .lyrics ? Color.white.opacity(0.76) : Color.clear)
                            .scaleEffect(panelMode == .lyrics ? 1.0 : 0.72)
                    )
                    .audenSymbolBounce(value: panelMode == .lyrics)
                    .animation(effectiveReduceMotion ? nil : .audenBouncySpring, value: panelMode)
            }
            .buttonStyle(AudenIconBounceButtonStyle())
            .accessibilityLabel(panelMode == .lyrics ? "Ocultar letras" : "Mostrar letras")

            Spacer()

            VStack(spacing: 2) {
                AirPlayRoutePickerView(tintColor: UIColor.white.withAlphaComponent(0.70))
                    .frame(width: 42, height: 34)
                if player.outputMonitor.currentRoute.isExternal {
                    Text(player.outputMonitor.currentRoute.name)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                        .frame(maxWidth: 88)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(effectiveReduceMotion ? nil : .audenSnappySpring, value: player.outputMonitor.currentRoute.name)
            .accessibilityLabel("Dispositivo de salida: \(player.outputMonitor.currentRoute.name)")

            Spacer()

            Button {
                AudenHaptics.selection()
                withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.86)) {
                    panelMode = (panelMode == .queue) ? .artwork : .queue
                }
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(panelMode == .queue ? Color.black.opacity(0.80) : Color.white.opacity(0.68))
                    .frame(width: 42, height: 42)
                    .background(
                        Circle()
                            .fill(panelMode == .queue ? Color.white.opacity(0.76) : Color.clear)
                            .scaleEffect(panelMode == .queue ? 1.0 : 0.72)
                    )
                    .audenSymbolBounce(value: panelMode == .queue)
                    .animation(effectiveReduceMotion ? nil : .audenBouncySpring, value: panelMode)
            }
            .buttonStyle(AudenIconBounceButtonStyle())
            .accessibilityLabel(panelMode == .queue ? "Ocultar cola" : "Cola de reproducción")

            Spacer()
        }
        .padding(.top, 2)
    }
}

private struct PlayerScrubberView: View {
    @ObservedObject var player: AudioPlayerEngine
    @Binding var isScrubbing: Bool
    let reduceMotion: Bool

    @State private var scrubPosition: TimeInterval = 0
    @State private var syncedTime: TimeInterval = 0
    @State private var hitEdge = false
    @State private var edgeOverscroll: CGFloat = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !player.isPlaying || isScrubbing)) { _ in
            let total = max(player.duration, 1)
            let liveTime = isScrubbing
                ? scrubPosition
                : (player.isPlaying ? player.livePositionSeconds() : syncedTime)
            let fraction = min(max(liveTime / total, 0), 1)
            VStack(spacing: 6) {
                GeometryReader { geo in
                    let barHeight: CGFloat = isScrubbing ? 11.5 : 7
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.22))
                            .frame(height: barHeight)
                        Capsule()
                            .fill(Color.white.opacity(isScrubbing ? 0.96 : 0.72))
                            .frame(width: max(barHeight, geo.size.width * CGFloat(fraction)), height: barHeight)
                            .shadow(color: .white.opacity(isScrubbing ? 0.35 : 0), radius: 6)
                    }
                    .frame(height: 22)
                    .scaleEffect(
                        x: reduceMotion ? 1.0 : (1.0 + min(0.032, abs(edgeOverscroll) * 0.003)),
                        y: isScrubbing ? 1.04 : 1.0,
                        anchor: edgeOverscroll < 0 ? .trailing : .leading
                    )
                    .offset(x: reduceMotion ? 0 : edgeOverscroll * 0.35)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if !isScrubbing { AudenHaptics.selection() }
                                isScrubbing = true
                                let rawPct = value.location.x / max(1, geo.size.width)
                                if rawPct < 0 {
                                    edgeOverscroll = max(-10, CGFloat(rawPct) * 30)
                                } else if rawPct > 1 {
                                    edgeOverscroll = min(10, CGFloat(rawPct - 1) * 30)
                                } else {
                                    edgeOverscroll = 0
                                }
                                let atEdge = rawPct <= 0.004 || rawPct >= 0.996
                                if atEdge && !hitEdge {
                                    hitEdge = true
                                    AudenHaptics.light()
                                } else if !atEdge {
                                    hitEdge = false
                                }
                                let pct = min(max(rawPct, 0), 1)
                                scrubPosition = Double(pct) * total
                            }
                            .onEnded { value in
                                let pct = min(max(value.location.x / max(1, geo.size.width), 0), 1)
                                let target = Double(pct) * total
                                isScrubbing = false
                                hitEdge = false
                                syncedTime = target
                                withAnimation(reduceMotion ? nil : .audenInteractiveSpring) {
                                    edgeOverscroll = 0
                                }
                                player.seek(to: target)
                            }
                    )
                    .animation(reduceMotion ? nil : .audenSnappySpring, value: isScrubbing)
                }
                .frame(height: 22)

                HStack {
                    Text(Self.formatTime(liveTime))
                        .foregroundStyle(.white.opacity(isScrubbing ? 0.95 : 0.50))
                        .scaleEffect(isScrubbing && !reduceMotion ? 1.06 : 1.0, anchor: .leading)
                        .audenNumericTransition(value: reduceMotion ? 0 : Int(liveTime))
                    Spacer()
                    if let statusLabel = player.activeTransitionLabel ?? player.activeStreamInfo,
                       player.playbackState != .idle {
                        Text(statusLabel)
                            .lineLimit(1)
                            .foregroundStyle(player.isAutomixBlending ? Color.white.opacity(0.76) : Color.white.opacity(0.46))
                            .id(statusLabel)
                            .transition(.opacity.combined(with: .scale(scale: 0.92)))
                        Spacer()
                    }
                    Text("−" + Self.formatTime(max(0, player.duration - liveTime)))
                        .foregroundStyle(.white.opacity(isScrubbing ? 0.95 : 0.50))
                        .scaleEffect(isScrubbing && !reduceMotion ? 1.06 : 1.0, anchor: .trailing)
                        .audenNumericTransition(value: reduceMotion ? 0 : Int(max(0, player.duration - liveTime)))
                }
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .animation(reduceMotion ? nil : .audenSnappySpring, value: isScrubbing)
                .animation(reduceMotion ? nil : .audenSnappySpring, value: player.activeTransitionLabel ?? player.activeStreamInfo)
            }
        }
        .onAppear {
            syncedTime = player.livePositionSeconds()
        }
        .onReceive(player.positionSubject) { pos in
            if !isScrubbing {
                syncedTime = pos
            }
        }
    }

    private static func formatTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let hrs = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hrs > 0 {
            return String(format: "%d:%02d:%02d", hrs, mins, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }
}

private struct UpcomingQueueEntry: Identifiable {
    let offset: Int
    let song: Song
    var id: String { song.queueEntryId ?? "\(offset)::\(song.videoId)" }
}

private struct AutoMixGlyph: View {
    let active: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(active ? Color.black.opacity(0.18) : Color.white.opacity(0.18))
                .overlay(
                    Circle()
                        .strokeBorder(active ? Color.black.opacity(0.45) : Color.white.opacity(0.55), lineWidth: 1.8)
                )
                .frame(width: 12, height: 12)
                .offset(x: -3.5)
            Circle()
                .fill(active ? Color.black.opacity(0.82) : Color.white)
                .frame(width: 12, height: 12)
                .offset(x: 3.5)
        }
        .frame(width: 24, height: 16)
    }
}

private struct InlineQueuePanelView: View {
    @ObservedObject var player: AudioPlayerEngine
    let palette: ArtworkPalette
    var reduceMotion: Bool = false
    @ObservedObject private var automixEngine = AutomixEngine.shared

    var body: some View {
        let offsetBase = max(0, player.currentIndex + 1)
        let upcoming: [UpcomingQueueEntry] = player.timeline
            .enumerated()
            .dropFirst(offsetBase)
            .map { UpcomingQueueEntry(offset: $0.offset, song: $0.element) }
        let hasUserQueue = upcoming.contains { $0.song.queueTier == .userQueue }
        let isAutomixOn = player.crossfadeMode == .automix

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                pillButton(active: player.shuffleEnabled, label: "Aleatorio") {
                    AudenHaptics.selection()
                    player.toggleShuffle()
                } content: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 16, weight: .semibold))
                }

                pillButton(active: player.repeatMode != .off, label: player.repeatMode.label) {
                    AudenHaptics.selection()
                    player.repeatMode = player.repeatMode.next
                } content: {
                    Image(systemName: player.repeatMode.systemImage)
                        .font(.system(size: 16, weight: .semibold))
                }

                pillButton(active: player.autoplayEnabled, label: "Autoplay") {
                    AudenHaptics.selection()
                    player.autoplayEnabled.toggle()
                } content: {
                    Image(systemName: "infinity")
                        .font(.system(size: 16, weight: .semibold))
                }

                Button {
                    AudenHaptics.selection()
                    if isAutomixOn {
                        player.setCrossfadeMode(.off)
                    } else {
                        automixEngine.requestOn()
                    }
                } label: {
                    ZStack {
                        AutoMixGlyph(active: isAutomixOn)
                        if case .downloading(let done, let total) = automixEngine.state {
                            let pct = total > 0 ? min(1.0, max(0.05, Double(done) / Double(total))) : 0.25
                            Circle()
                                .trim(from: 0, to: pct)
                                .stroke(isAutomixOn ? Color.black.opacity(0.65) : Color.white.opacity(0.9), lineWidth: 2)
                                .rotationEffect(.degrees(-90))
                                .frame(width: 24, height: 24)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(
                        Capsule()
                            .fill(isAutomixOn ? Color.white.opacity(0.76) : Color.white.opacity(0.14))
                    )
                }
                .buttonStyle(AudenCardPressStyle())
                .accessibilityLabel(isAutomixOn ? "Desactivar AutoMix" : "Activar AutoMix")
            }

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Seguir reproduciendo")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                    Text(
                        hasUserQueue
                            ? "Canciones añadidas a continuación"
                            : (player.autoplayEnabled
                                ? "Reproduciendo automáticamente música similar"
                                : "Cola de reproducción")
                    )
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
                }

                Spacer()

                if hasUserQueue {
                    Button("Vaciar") {
                        AudenHaptics.light()
                        player.clearUserQueue()
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.82))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.14), in: Capsule())
                }
            }

            if upcoming.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(palette.onBackgroundVariant.opacity(0.75))
                    Text("No hay canciones siguientes en la cola")
                        .audenFont(.titleMedium)
                        .foregroundStyle(palette.onBackground)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                queueList(upcoming: upcoming, offsetBase: offsetBase)
            }
        }
        .animation(reduceMotion ? nil : .audenAppleSpring, value: upcoming.map(\.id))
    }

    @ViewBuilder
    private func queueList(upcoming: [UpcomingQueueEntry], offsetBase: Int) -> some View {
        let baseList = List {
            ForEach(upcoming) { entry in
                HStack(spacing: 12) {
                    RemoteArtworkView(
                        urlString: entry.song.thumbnailUrl,
                        px: Song.rowArtPx,
                        cornerRadius: 7
                    )
                    .frame(width: 48, height: 48)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(entry.song.title)
                                .font(.system(size: 15.5, weight: .medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if entry.song.isExplicit == true {
                                Text("E")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.82))
                                    .frame(width: 15, height: 15)
                                    .background(Color.white.opacity(0.24), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                            }
                        }
                        Text(entry.song.artist)
                            .font(.system(size: 13.5, weight: .regular))
                            .foregroundStyle(.white.opacity(0.64))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white.opacity(0.38))
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    AudenHaptics.light()
                    player.jumpToQueueItem(at: entry.offset)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        AudenHaptics.light()
                        player.removeQueueItem(at: entry.offset)
                    } label: {
                        Label("Quitar", systemImage: "trash")
                    }
                }
                .contextMenu {
                    Button {
                        player.jumpToQueueItem(at: entry.offset)
                    } label: {
                        Label("Reproducir ahora", systemImage: "play.fill")
                    }
                    Button(role: .destructive) {
                        player.removeQueueItem(at: entry.offset)
                    } label: {
                        Label("Quitar de la cola", systemImage: "trash")
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
            }
            .onMove { fromOffsets, toOffset in
                let shifted = IndexSet(fromOffsets.map { offsetBase + $0 })
                player.moveQueueItem(from: shifted, to: offsetBase + toOffset)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0.0),
                    .init(color: .black, location: 0.88),
                    .init(color: .black.opacity(0.05), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )

        if #available(iOS 17, *) {
            baseList.contentMargins(.top, 0, for: .scrollContent)
        } else {
            baseList
        }
    }

    private func pillButton<Icon: View>(
        active: Bool,
        label: String,
        action: @escaping () -> Void,
        @ViewBuilder content: () -> Icon
    ) -> some View {
        Button(action: action) {
            content()
                .foregroundStyle(active ? Color.black.opacity(0.82) : Color.white)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(
                    Capsule()
                        .fill(active ? Color.white.opacity(0.76) : Color.white.opacity(0.14))
                )
        }
        .buttonStyle(AudenCardPressStyle())
        .accessibilityLabel(label)
    }
}

private struct AppleMusicTransportButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Circle()
                    .fill(Color.white.opacity(configuration.isPressed ? 0.16 : 0))
                    .scaleEffect(configuration.isPressed ? 1.25 : 0.85)
                    .padding(-12)
            )
            .scaleEffect(configuration.isPressed ? 0.84 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

@MainActor
private final class SystemVolumeController: ObservableObject {
    @Published var volume: Float
    private var observation: NSKeyValueObservation?
    weak var hiddenSlider: UISlider?
    var isDragging = false

    init() {
        let session = AVAudioSession.sharedInstance()
        self.volume = session.outputVolume
        self.observation = session.observe(\.outputVolume, options: [.initial, .new]) { [weak self] session, _ in
            let newVal = session.outputVolume
            Task { @MainActor [weak self] in
                guard let self, !self.isDragging else { return }
                self.volume = newVal
            }
        }
    }

    deinit {
        observation?.invalidate()
    }

    func setVolume(_ rawValue: Float) {
        let clamped = min(max(rawValue, 0), 1)
        volume = clamped
        guard let slider = hiddenSlider else { return }
        slider.value = clamped
        slider.sendActions(for: .valueChanged)
    }
}

private struct HiddenSystemVolumeBridge: UIViewRepresentable {
    let onSliderReady: (UISlider) -> Void

    func makeUIView(context: Context) -> MPVolumeView {
        let vol = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        vol.showsRouteButton = false
        DispatchQueue.main.async { [weak vol] in
            guard let vol else { return }
            if let slider = vol.subviews.compactMap({ $0 as? UISlider }).first {
                onSliderReady(slider)
            }
        }
        return vol
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        DispatchQueue.main.async { [weak uiView] in
            guard let uiView else { return }
            if let slider = uiView.subviews.compactMap({ $0 as? UISlider }).first {
                onSliderReady(slider)
            }
        }
    }
}

private struct AppleMusicVolumeRow: View {
    let reduceMotion: Bool
    @StateObject private var controller = SystemVolumeController()
    @State private var isDragging = false
    @State private var edgeNudge: CGFloat = 0
    @State private var hitEdge = false

    var body: some View {
        ZStack {
            HiddenSystemVolumeBridge { slider in
                controller.hiddenSlider = slider
            }
            .frame(width: 1, height: 1)
            .opacity(0.001)
            .allowsHitTesting(false)

            HStack(spacing: 12) {
                Image(systemName: "speaker.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(isDragging ? 0.92 : 0.58))
                    .scaleEffect(isDragging && !reduceMotion ? 1.18 : 1.0)

                GeometryReader { geo in
                    let barHeight: CGFloat = isDragging ? 11.5 : 7
                    let fraction = CGFloat(min(max(controller.volume, 0), 1))
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.22))
                            .frame(height: barHeight)
                        Capsule()
                            .fill(Color.white.opacity(isDragging ? 0.96 : 0.72))
                            .frame(width: max(barHeight, geo.size.width * fraction), height: barHeight)
                            .shadow(color: .white.opacity(isDragging ? 0.35 : 0), radius: 6)
                    }
                    .frame(height: 22)
                    .scaleEffect(
                        x: reduceMotion ? 1.0 : (1.0 + min(0.032, abs(edgeNudge) * 0.008)),
                        y: isDragging ? 1.04 : 1.0,
                        anchor: edgeNudge < 0 ? .trailing : .leading
                    )
                    .offset(x: reduceMotion ? 0 : edgeNudge * 0.65)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if !isDragging {
                                    isDragging = true
                                    controller.isDragging = true
                                    AudenHaptics.selection()
                                }
                                let raw = value.location.x / max(1, geo.size.width)
                                if raw < 0 {
                                    edgeNudge = max(-5, raw * 16)
                                    if !hitEdge {
                                        hitEdge = true
                                        AudenHaptics.light()
                                    }
                                } else if raw > 1 {
                                    edgeNudge = min(5, (raw - 1) * 16)
                                    if !hitEdge {
                                        hitEdge = true
                                        AudenHaptics.light()
                                    }
                                } else {
                                    edgeNudge = 0
                                    hitEdge = false
                                }
                                controller.setVolume(Float(raw))
                            }
                            .onEnded { value in
                                let raw = value.location.x / max(1, geo.size.width)
                                controller.setVolume(Float(raw))
                                isDragging = false
                                controller.isDragging = false
                                hitEdge = false
                                withAnimation(reduceMotion ? nil : .audenInteractiveSpring) {
                                    edgeNudge = 0
                                }
                            }
                    )
                }
                .frame(height: 22)

                let trailingIcon: String = controller.volume <= 0.01
                    ? "speaker.slash.fill"
                    : (controller.volume < 0.34
                       ? "speaker.wave.1.fill"
                       : (controller.volume < 0.68 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"))
                Image(systemName: trailingIcon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(isDragging ? 0.92 : 0.58))
                    .scaleEffect(isDragging && !reduceMotion ? 1.18 : 1.0)
                    .audenSymbolReplace()
            }
            .animation(reduceMotion ? nil : .audenSnappySpring, value: isDragging)
        }
    }
}

public struct QueueSheetView: View {
    @ObservedObject var player: AudioPlayerEngine
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }
    private var palette: ArtworkPalette {
        theme.dynamicArtworkTheme
            ? artworkController.palette(isDark: true, fallbackAccent: accent)
            : ArtworkPalette.fallback(isDark: true, accent: accent)
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                FullCoverBlurredBackdrop(
                    image: artworkController.image,
                    blurredImage: artworkController.blurredImage,
                    appleMusicImage: artworkController.appleMusicBackdropImage,
                    palette: palette,
                    seed: artworkController.seed,
                    topBandLuminance: artworkController.seed?.topBandLuminance,
                    isDark: true,
                    reduceAnimation: theme.reduceAnimation,
                    isPlaying: false,
                    style: theme.playerBackdropStyle,
                    reactive: false,
                    trackId: player.currentSong?.videoId,
                    player: player
                )

                List {
                    if let current = player.currentSong {
                        Section {
                            HStack(spacing: 12) {
                                RemoteArtworkView(urlString: current.thumbnailUrl, px: Song.rowArtPx, cornerRadius: 8)
                                    .frame(width: 48, height: 48)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(current.title)
                                        .audenFont(.titleMedium)
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(current.artist)
                                        .audenFont(.bodyMedium)
                                        .foregroundStyle(.white.opacity(0.70))
                                        .lineLimit(1)
                                }
                                Spacer()
                                PlayingWaveformBarsView(tint: .white)
                            }
                            .audenStaggeredAppear(index: 0, offsetY: 10)

                            HStack(spacing: 10) {
                                queueModeButton(
                                    icon: "shuffle",
                                    label: "Aleatorio",
                                    active: player.shuffleEnabled
                                ) {
                                    AudenHaptics.selection()
                                    withAnimation(.audenBouncySpring) { player.toggleShuffle() }
                                }
                                queueModeButton(
                                    icon: player.repeatMode.systemImage,
                                    label: player.repeatMode.label,
                                    active: player.repeatMode != .off
                                ) {
                                    AudenHaptics.selection()
                                    withAnimation(.audenBouncySpring) { player.repeatMode = player.repeatMode.next }
                                }
                                queueModeButton(
                                    icon: "infinity",
                                    label: "Autoplay",
                                    active: player.autoplayEnabled
                                ) {
                                    AudenHaptics.selection()
                                    withAnimation(.audenBouncySpring) { player.autoplayEnabled.toggle() }
                                }
                            }
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }

                    let upcoming = Array(player.timeline.enumerated().dropFirst(max(0, player.currentIndex + 1)))
                    let userQueued = upcoming.filter { $0.element.queueTier == .userQueue }
                    let contextQueued = upcoming.filter { $0.element.queueTier == .context }
                    let autoplayQueued = upcoming.filter { $0.element.queueTier == .autoplay }

                    if !userQueued.isEmpty {
                        Section {
                            ForEach(Array(userQueued.enumerated()), id: \.element.offset) { rowIdx, entry in
                                queueRow(song: entry.element, offset: entry.offset, index: rowIdx)
                                    .swipeActions {
                                        Button("Quitar", role: .destructive) {
                                            withAnimation(.audenAppleSpring) {
                                                player.removeQueueItem(at: entry.offset)
                                            }
                                        }
                                    }
                            }
                        } header: {
                            HStack {
                                Text("Siguiente en la cola").foregroundStyle(.white)
                                Spacer()
                                Button("Vaciar") {
                                    withAnimation(.audenAppleSpring) { player.clearUserQueue() }
                                }
                                .audenFont(.labelMedium)
                                .foregroundStyle(.white.opacity(0.78))
                            }
                        }
                        .listRowBackground(Color.white.opacity(0.06))
                    }

                    if !contextQueued.isEmpty {
                        Section {
                            ForEach(Array(contextQueued.enumerated()), id: \.element.offset) { rowIdx, entry in
                                queueRow(song: entry.element, offset: entry.offset, index: rowIdx)
                            }
                        } header: {
                            Text("A continuación").foregroundStyle(.white)
                        }
                        .listRowBackground(Color.white.opacity(0.06))
                    }

                    if !autoplayQueued.isEmpty {
                        Section {
                            ForEach(Array(autoplayQueued.enumerated()), id: \.element.offset) { rowIdx, entry in
                                queueRow(song: entry.element, offset: entry.offset, index: rowIdx)
                            }
                        } header: {
                            Text("Reproducción automática").foregroundStyle(.white)
                        }
                        .listRowBackground(Color.white.opacity(0.06))
                    }
                }
                .scrollContentBackground(.hidden)
                .animation(.audenAppleSpring, value: player.timeline.count)
            }
            .navigationTitle("Cola")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Listo") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
        }
    }

    private func queueModeButton(icon: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(label).lineLimit(1)
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(active ? .black : .white.opacity(0.88))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                active ? Color.white : Color.white.opacity(0.14),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .animation(.audenBouncySpring, value: active)
        }
        .buttonStyle(AudenIconBounceButtonStyle(pressedScale: 0.93))
    }

    private func queueRow(song: Song, offset: Int, index: Int) -> some View {
        Button {
            AudenHaptics.light()
            player.jumpToQueueItem(at: offset)
        } label: {
            HStack(spacing: 12) {
                RemoteArtworkView(urlString: song.thumbnailUrl, px: Song.rowArtPx, cornerRadius: 6)
                    .frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .audenFont(.titleMedium)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(song.artist)
                        .audenFont(.bodyMedium)
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                }
                Spacer()
                if let dur = song.durationText {
                    Text(dur)
                        .audenFont(.labelSmall)
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            .contentShape(Rectangle())
            .audenStaggeredAppear(index: index, offsetY: 10)
        }
        .buttonStyle(AudenRowPressStyle())
    }
}

public struct SleepTimerSheetView: View {
    @ObservedObject var timer: SleepTimerManager
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var customMinutes: Double = 30

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        NavigationStack {
            List {
                if let rem = timer.remainingSecondsDisplay {
                    Section("Activo") {
                        let mins = Int(ceil(rem / 60))
                        HStack(spacing: 8) {
                            Image(systemName: "moon.zzz.fill")
                                .foregroundStyle(accent)
                            Text("Se detendrá en ~\(mins) min (con fade-out de 30s)")
                                .foregroundStyle(accent)
                                .audenNumericTransition(value: mins)
                        }
                    }
                    .listRowBackground(colors.surface)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                } else if timer.afterTrack {
                    Section("Activo") {
                        Label("Se detendrá al terminar esta canción", systemImage: "music.note")
                            .foregroundStyle(accent)
                    }
                    .listRowBackground(colors.surface)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                Section("Temporizador") {
                    ForEach(Array(SleepTimerManager.presetsMinutes.enumerated()), id: \.element) { idx, mins in
                        Button {
                            AudenHaptics.selection()
                            timer.start(minutes: mins)
                            dismiss()
                        } label: {
                            HStack {
                                Text("\(mins) minutos")
                                Spacer()
                                if timer.selectedMinutes == mins {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(accent)
                                        .transition(.scale.combined(with: .opacity))
                                }
                            }
                            .audenStaggeredAppear(index: idx, offsetY: 8)
                        }
                        .buttonStyle(AudenRowPressStyle())
                    }

                    Button {
                        AudenHaptics.selection()
                        timer.startAfterTrack()
                        dismiss()
                    } label: {
                        HStack {
                            Text("Al terminar la canción actual")
                            Spacer()
                            if timer.afterTrack {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(accent)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                    }
                    .buttonStyle(AudenRowPressStyle())
                }
                .listRowBackground(colors.surface)

                Section("Personalizado (\(Int(customMinutes)) min)") {
                    Slider(value: $customMinutes, in: 5...Double(SleepTimerManager.maxMinutes), step: 5)
                        .tint(accent)
                    Button("Iniciar \(Int(customMinutes)) min") {
                        AudenHaptics.medium()
                        timer.start(minutes: Int(customMinutes))
                        dismiss()
                    }
                    .audenNumericTransition(value: Int(customMinutes))
                }
                .listRowBackground(colors.surface)

                if timer.isRunning {
                    Section {
                        Button("Cancelar temporizador", role: .destructive) {
                            AudenHaptics.light()
                            timer.cancel()
                            dismiss()
                        }
                    }
                    .listRowBackground(colors.surface)
                }
            }
            .animation(.audenAppleSpring, value: timer.isRunning)
            .scrollContentBackground(.hidden)
            .background(colors.background.ignoresSafeArea())
            .tint(accent)
            .audenSoftScrollEdge()
            .navigationTitle("Temporizador")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cerrar") { dismiss() }
                }
            }
        }
    }
}

public struct AudioEffectsSheetView: View {
    @ObservedObject var player: AudioPlayerEngine
    @ObservedObject private var automixEngine = AutomixEngine.shared
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var speedPillNamespace

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        NavigationStack {
            Form {
                Section("Velocidad de reproducción") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Velocidad")
                            Spacer()
                            Text(String(format: "%.2gx", player.playbackSpeed))
                                .foregroundStyle(accent)
                                .monospacedDigit()
                                .audenNumericTransition(value: player.playbackSpeed)
                        }
                        Slider(value: $player.playbackSpeed, in: 0.5...2.0, step: 0.05)
                            .tint(accent)
                        HStack(spacing: 8) {
                            ForEach([Float(0.75), 1.0, 1.25, 1.5], id: \.self) { preset in
                                let selected = abs(player.playbackSpeed - preset) < 0.01
                                Button {
                                    AudenHaptics.selection()
                                    withAnimation(.audenGlassSpring) {
                                        player.playbackSpeed = preset
                                    }
                                } label: {
                                    Text("\(String(format: "%.2g", preset))x")
                                        .audenFont(.labelMedium).monospacedDigit()
                                        .foregroundStyle(selected ? .white : colors.onBackground)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background {
                                            if selected {
                                                Capsule()
                                                    .fill(accent)
                                                    .matchedGeometryEffect(id: "speedPill", in: speedPillNamespace)
                                            } else {
                                                Capsule().fill(colors.surfaceVariant)
                                            }
                                        }
                                }
                                .buttonStyle(AudenIconBounceButtonStyle(pressedScale: 0.93))
                            }
                        }
                        .animation(.audenGlassSpring, value: player.playbackSpeed)
                    }
                    .padding(.vertical, 2)
                }
                .listRowBackground(colors.surface)

                Section("Transiciones y Silencios") {
                    Picker(
                        "Modo de transición",
                        selection: Binding(
                            get: { player.crossfadeMode },
                            set: { mode in
                                if mode == .automix {
                                    if automixEngine.state == .ready {
                                        withAnimation(.audenAppleSpring) {
                                            player.setCrossfadeMode(.automix)
                                        }
                                    } else {
                                        dismiss()
                                        Task { @MainActor in
                                            try? await Task.sleep(nanoseconds: 280_000_000)
                                            automixEngine.requestOn()
                                        }
                                    }
                                } else {
                                    withAnimation(.audenAppleSpring) {
                                        player.setCrossfadeMode(mode)
                                    }
                                }
                            }
                        )
                    ) {
                        ForEach(CrossfadeMode.allCases, id: \.self) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }

                    if player.crossfadeMode == .standard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Duración del crossfade")
                                Spacer()
                                Text(player.crossfadeSeconds < 1 ? "Gapless" : "\(Int(player.crossfadeSeconds))s")
                                    .foregroundStyle(accent)
                                    .audenNumericTransition(value: Int(player.crossfadeSeconds))
                            }
                            Slider(value: $player.crossfadeSeconds, in: 0...12, step: 1)
                                .tint(accent)
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    } else if player.crossfadeMode == .automix || automixEngine.state != .missing {
                        HStack {
                            Text("Motor Automix IA")
                            Spacer()
                            switch automixEngine.state {
                            case .ready:
                                Label("Listo", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                    .font(.caption.weight(.semibold))
                                    .transition(.scale.combined(with: .opacity))
                            case .downloading(let done, let total):
                                let pct = total > 0 ? Int((Double(done) / Double(total)) * 100) : 0
                                Text("Descargando \(pct)%")
                                    .foregroundStyle(accent)
                                    .font(.caption.weight(.semibold))
                                    .audenNumericTransition(value: pct)
                            case .failed(let msg):
                                Text(msg)
                                    .foregroundStyle(.red)
                                    .font(.caption)
                                    .lineLimit(1)
                            case .missing:
                                Button("Descargar (~31 MB)") {
                                    automixEngine.enableWhenReady = true
                                    automixEngine.start()
                                }
                                .buttonStyle(.borderless)
                                .font(.caption.weight(.semibold))
                            }
                        }
                        .transition(.opacity)
                    }

                    Toggle("Saltar silencios", isOn: $player.skipSilenceEnabled)
                    Toggle("Reproducción automática", isOn: $player.autoplayEnabled)
                }
                .listRowBackground(colors.surface)
            }
            .animation(.audenAppleSpring, value: player.crossfadeMode)
            .scrollContentBackground(.hidden)
            .background(colors.background.ignoresSafeArea())
            .tint(accent)
            .audenSoftScrollEdge()
            .navigationTitle("Opciones de audio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Listo") { dismiss() }
                }
            }
        }
    }
}

public struct EqualizerView: View {
    @ObservedObject var settings: EqualizerSettings
    public let onCurveChanged: () -> Void

    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var presetPillNamespace

    @MainActor
    public init(settings: EqualizerSettings? = nil, onCurveChanged: (() -> Void)? = nil) {
        self.settings = settings ?? AudioPlayerEngine.shared.equalizerSettings
        self.onCurveChanged = onCurveChanged ?? { AudioPlayerEngine.shared.applyEqualizerCurve() }
    }

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        Form {
            modeSection
            liveCurveSection

            if settings.tabMode == .manual {
                presetsSection
                bandsSection
            } else {
                toneSection
            }

            balanceSection
        }
        .animation(.audenAppleSpring, value: settings.tabMode)
        .scrollContentBackground(.hidden)
        .background(colors.background.ignoresSafeArea())
        .tint(accent)
        .audenSoftScrollEdge()
        .navigationTitle("Ecualizador")
        .onChange(of: settings.enabled) { _ in onCurveChanged() }
        .onChange(of: settings.tabMode) { _ in onCurveChanged() }
        .onChange(of: settings.bandsDb) { _ in onCurveChanged() }
        .onChange(of: settings.toneX) { _ in onCurveChanged() }
        .onChange(of: settings.toneY) { _ in onCurveChanged() }
        .onChange(of: settings.toneFocused) { _ in onCurveChanged() }
        .onChange(of: settings.balance) { _ in onCurveChanged() }
    }

    @ViewBuilder
    private var modeSection: some View {
        Section {
            Toggle("Activar ecualizador", isOn: $settings.enabled.animation(.audenSnappySpring))
            Picker("Modo", selection: $settings.tabMode.animation(.audenGlassSpring)) {
                ForEach(EqualizerTabMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
        .listRowBackground(colors.surface)
    }

    @ViewBuilder
    private var liveCurveSection: some View {
        Section("Curva en vivo") {
            HStack(alignment: .center, spacing: 6) {
                ForEach(0..<EqLayout.manualCount, id: \.self) { idx in
                    bandColumn(for: idx)
                }
            }
            .animation(.audenBouncySpring, value: settings.bandsDb)
            .animation(.audenSnappySpring, value: settings.enabled)
            .padding(.vertical, 4)
        }
        .listRowBackground(colors.surface)
    }

    @ViewBuilder
    private func bandColumn(for idx: Int) -> some View {
        let barH: CGFloat = bandBarHeight(for: idx)
        let label: String = EqLayout.manualLabels[idx]
        let fillColor: Color = settings.enabled ? accent : colors.onSurfaceVariant.opacity(0.35)
        let labelFont: Font = Font.system(size: 8.5, weight: .semibold).monospacedDigit()
        VStack(spacing: 4) {
            Spacer(minLength: 0)
            Capsule(style: .continuous)
                .fill(fillColor)
                .frame(height: barH)
            Text(label)
                .font(labelFont)
                .foregroundStyle(colors.onSurfaceVariant)
                .lineLimit(1)
        }
        .frame(height: 68)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var presetsSection: some View {
        Section("Preajustes (\(settings.matchingPreset.displayName))") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(EqualizerPreset.allCases.filter { $0 != .custom }) { preset in
                        presetPillButton(preset)
                    }
                }
            }
        }
        .listRowBackground(colors.surface)
    }

    @ViewBuilder
    private func presetPillButton(_ preset: EqualizerPreset) -> some View {
        let selected = settings.matchingPreset == preset
        Button {
            AudenHaptics.selection()
            withAnimation(.audenGlassSpring) {
                settings.applyPreset(preset)
            }
        } label: {
            Text(preset.displayName)
                .audenFont(.labelMedium)
                .foregroundStyle(selected ? .white : colors.onBackground)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background {
                    if selected {
                        Capsule()
                            .fill(accent)
                            .matchedGeometryEffect(id: "eqPresetPill", in: presetPillNamespace)
                    } else {
                        Capsule().fill(colors.surfaceVariant)
                    }
                }
        }
        .buttonStyle(AudenIconBounceButtonStyle(pressedScale: 0.93))
    }

    @ViewBuilder
    private var bandsSection: some View {
        Section("Bandas (dB)") {
            ForEach(0..<EqLayout.manualCount, id: \.self) { index in
                HStack(spacing: 12) {
                    Text(EqLayout.manualLabels[index])
                        .audenFont(.labelMedium).monospacedDigit()
                        .frame(width: 44, alignment: .leading)
                    Slider(
                        value: Binding(
                            get: { Double(settings.bandsDb[index]) },
                            set: { settings.bandsDb[index] = Float($0) }
                        ),
                        in: Double(-EqLayout.manualRangeDb)...Double(EqLayout.manualRangeDb),
                        step: 0.5
                    )
                    .tint(accent)
                    Text(String(format: "%+.1f", settings.bandsDb[index]))
                        .audenFont(.labelSmall).monospacedDigit()
                        .foregroundStyle(colors.onSurfaceVariant)
                        .frame(width: 44, alignment: .trailing)
                        .audenNumericTransition(value: settings.bandsDb[index])
                }
            }
        }
        .listRowBackground(colors.surface)
    }

    @ViewBuilder
    private var toneSection: some View {
        Section("Tono") {
            Stepper("Calidez / Brillo: \(settings.toneX)", value: $settings.toneX, in: -EqLayout.toneSteps...EqLayout.toneSteps)
            Stepper("Contorno medios: \(settings.toneY)", value: $settings.toneY, in: -EqLayout.toneSteps...EqLayout.toneSteps)
            Toggle("Rango enfocado (Q alto)", isOn: $settings.toneFocused)
        }
        .listRowBackground(colors.surface)
    }

    @ViewBuilder
    private var balanceSection: some View {
        Section("Balance y Ganancia") {
            HStack {
                Text("I")
                Slider(value: Binding(get: { Double(settings.balance) }, set: { settings.balance = Float($0) }), in: -1...1, step: 0.05)
                    .tint(accent)
                Text("D")
            }
            LabeledContent("Preamp automático", value: String(format: "%.1f dB", settings.activeCurve.preampDb))
        }
        .listRowBackground(colors.surface)
    }

    private func bandBarHeight(for idx: Int) -> CGFloat {
        let range = CGFloat(EqLayout.manualRangeDb)
        let db = CGFloat(settings.bandsDb[idx])
        let norm = (db + range) / (2.0 * range)
        return max(8, 52 * norm)
    }
}

public struct PlayingWaveformBarsView: View {
    @ObservedObject private var player = AudioPlayerEngine.shared
    @Environment(\.accessibilityReduceMotion) private var sysReduceMotion
    public let tint: Color

    public init(tint: Color = .white) {
        self.tint = tint
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !player.isPlaying || sysReduceMotion)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate * 5.2
            let playing = player.isPlaying && !sysReduceMotion
            let heights: [CGFloat] = playing
                ? [
                    5.0 + 10.0 * CGFloat(abs(sin(t))),
                    5.0 + 11.0 * CGFloat(abs(sin(t * 1.35 + 1.1))),
                    5.0 + 9.5 * CGFloat(abs(sin(t * 0.88 + 2.3)))
                ]
                : [5.0, 9.0, 6.0]
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<3, id: \.self) { idx in
                    Capsule()
                        .fill(tint)
                        .frame(width: 2.8, height: heights[idx])
                }
            }
            .frame(height: 16)
        }
    }
}
