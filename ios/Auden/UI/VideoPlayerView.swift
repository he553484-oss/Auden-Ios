// SPDX-License-Identifier: GPL-3.0-or-later
// Dedicated Music Video Player with portrait theater + live synced lyrics
// and fullscreen cinema mode with floating Apple Music karaoke subtitles.

import AVFoundation
import SwiftUI
import UIKit

// MARK: - AVPlayerLayer Video Surface

public struct VideoPlayerSurfaceView: UIViewRepresentable {
    public let avPlayer: AVPlayer?
    public let fillAspect: Bool

    public init(avPlayer: AVPlayer?, fillAspect: Bool = false) {
        self.avPlayer = avPlayer
        self.fillAspect = fillAspect
    }

    public func makeUIView(context: Context) -> VideoPlayerLayerContainerView {
        let view = VideoPlayerLayerContainerView()
        view.setPlayer(avPlayer, fillAspect: fillAspect)
        return view
    }

    public func updateUIView(_ uiView: VideoPlayerLayerContainerView, context: Context) {
        uiView.setPlayer(avPlayer, fillAspect: fillAspect)
    }

    public static func dismantleUIView(_ uiView: VideoPlayerLayerContainerView, coordinator: ()) {
        uiView.tearDown()
    }
}

public final class VideoPlayerLayerContainerView: UIView {
    override public class var layerClass: AnyClass { AVPlayerLayer.self }

    private var playerLayer: AVPlayerLayer {
        // swiftlint:disable:next force_cast
        layer as! AVPlayerLayer
    }

    private var readyObservation: NSKeyValueObservation?
    private weak var observedPlayer: AVPlayer?

    override public init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        playerLayer.backgroundColor = UIColor.clear.cgColor
        playerLayer.videoGravity = .resizeAspect
        playerLayer.opacity = 0.0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setPlayer(_ player: AVPlayer?, fillAspect: Bool) {
        let desiredGravity: AVLayerVideoGravity = fillAspect ? .resizeAspectFill : .resizeAspect
        if playerLayer.videoGravity != desiredGravity {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.22)
            playerLayer.videoGravity = desiredGravity
            CATransaction.commit()
        }

        if observedPlayer !== player {
            readyObservation?.invalidate()
            readyObservation = nil
            observedPlayer = player
            playerLayer.player = player

            if player == nil {
                playerLayer.opacity = 0.0
                return
            }

            if playerLayer.isReadyForDisplay {
                fadeInIfNeeded()
            } else {
                playerLayer.opacity = 0.0
                readyObservation = playerLayer.observe(\.isReadyForDisplay, options: [.new, .initial]) { [weak self] layer, _ in
                    guard layer.isReadyForDisplay else { return }
                    DispatchQueue.main.async {
                        self?.fadeInIfNeeded()
                    }
                }
            }
        } else if player != nil && playerLayer.isReadyForDisplay && playerLayer.opacity < 0.99 {
            fadeInIfNeeded()
        }
    }

    func tearDown() {
        readyObservation?.invalidate()
        readyObservation = nil
        observedPlayer = nil
        playerLayer.player = nil
        playerLayer.opacity = 0.0
    }

    private func fadeInIfNeeded() {
        guard playerLayer.opacity < 0.99 else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.28)
        playerLayer.opacity = 1.0
        CATransaction.commit()
    }

    deinit {
        readyObservation?.invalidate()
    }
}

// MARK: - Dedicated Video Player Sheet

private enum VideoPanelTab: String, CaseIterable, Hashable {
    case lyrics
    case queue
    case info

    var label: String {
        switch self {
        case .lyrics: return "Letras"
        case .queue: return "Siguiente"
        case .info: return "Info"
        }
    }
}

public struct VideoPlayerSheetView: View {
    @ObservedObject var player: AudioPlayerEngine
    @ObservedObject private var lyrics = ActiveLyricsController.shared
    @ObservedObject private var favorites = FavoriteSongsStore.shared
    @StateObject private var subtitleFocus = LyricFocusDriver()

    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var sysReduceMotion

    private let overrideSafeInsets: EdgeInsets?
    private let onDismiss: (() -> Void)?
    private let onInteractiveDragChanged: ((CGFloat) -> Void)?
    private let onInteractiveDragEnded: ((CGFloat, CGFloat) -> Void)?

    @State private var selectedTab: VideoPanelTab = .lyrics
    @State private var isFullscreenForced = false
    @State private var fillAspect = false
    @State private var showSubtitles = true
    @State private var showHUD = true
    @State private var hudHideTask: Task<Void, Never>?
    @GestureState private var isVideoDragAlive = false

    @State private var seekBadgeSeconds: Int?
    @State private var seekBadgeIsForward = true
    @State private var seekBadgeTask: Task<Void, Never>?

    @State private var isScrubbing = false
    @State private var actionNotice: String?

    @State private var showSleepTimer = false
    @State private var showAudioEffects = false
    @State private var showEqualizer = false

    @State private var localDragOffset: CGFloat = 0

    public init(
        player: AudioPlayerEngine,
        overrideSafeInsets: EdgeInsets? = nil,
        onDismiss: (() -> Void)? = nil,
        onInteractiveDragChanged: ((CGFloat) -> Void)? = nil,
        onInteractiveDragEnded: ((CGFloat, CGFloat) -> Void)? = nil
    ) {
        self.player = player
        self.overrideSafeInsets = overrideSafeInsets
        self.onDismiss = onDismiss
        self.onInteractiveDragChanged = onInteractiveDragChanged
        self.onInteractiveDragEnded = onInteractiveDragEnded
    }

    private var effectiveReduceMotion: Bool { theme.reduceAnimation || sysReduceMotion }
    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }
    private var activeSong: Song? { player.currentSong ?? router.activeSong }

    private var palette: ArtworkPalette {
        theme.dynamicArtworkTheme
            ? artworkController.palette(isDark: isDark, fallbackAccent: accent)
            : ArtworkPalette.fallback(isDark: isDark, accent: accent)
    }

    private var durationSeconds: TimeInterval {
        max(player.duration, Double(activeSong?.durationMillis ?? 0) / 1000.0, 1)
    }

    private var isBuffering: Bool {
        player.playbackState == .loading
    }

    private func closePlayer() {
        hudHideTask?.cancel()
        seekBadgeTask?.cancel()
        if let onDismiss {
            onDismiss()
        } else {
            router.isNowPlayingPresented = false
        }
    }

    public var body: some View {
        GeometryReader { geo in
            let realInsets = overrideSafeInsets ?? AudenDeviceLayout.realSafeAreaInsets(fallback: geo.safeAreaInsets)
            let isLandscape = geo.size.width > geo.size.height
            let cinemaMode = isFullscreenForced || isLandscape
            let fullWidth = geo.size.width
            let fullHeight = geo.size.height

            ZStack(alignment: .top) {
                FullCoverBlurredBackdrop(
                    image: artworkController.image,
                    blurredImage: artworkController.blurredImage,
                    appleMusicImage: artworkController.appleMusicBackdropImage,
                    palette: palette,
                    seed: artworkController.seed,
                    topBandLuminance: artworkController.seed?.topBandLuminance,
                    isDark: true,
                    reduceAnimation: effectiveReduceMotion,
                    isPlaying: player.isPlaying,
                    style: theme.effectiveBackdropStyle(forLyrics: true),
                    reactive: theme.reactiveBackdrop,
                    trackId: activeSong?.videoId,
                    player: player,
                    mode: .lyricsFluid
                )
                .frame(width: fullWidth, height: fullHeight)

                if cinemaMode {
                    cinemaBody(fullSize: geo.size, safeInsets: realInsets, isLandscape: isLandscape)
                        .transition(.opacity)
                } else {
                    portraitBody(fullWidth: fullWidth, safeInsets: realInsets)
                        .transition(.opacity)
                }

                if let notice = actionNotice {
                    Text(notice)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .audenGlass(in: Capsule(), tint: Color.black.opacity(0.45))
                        .padding(.top, realInsets.top + 52)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            .frame(width: fullWidth, height: fullHeight)
            .offset(y: onInteractiveDragChanged == nil ? localDragOffset : 0)
            .animation(effectiveReduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.88), value: cinemaMode)
        }
        .ignoresSafeArea()
        .onAppear {
            syncArtwork()
            syncSubtitleDriver(visible: true)
            scheduleHUDAutoHide()
        }
        .onDisappear {
            hudHideTask?.cancel()
            seekBadgeTask?.cancel()
            subtitleFocus.stop()
        }
        .onChange(of: isVideoDragAlive) { alive in
            if !alive {
                if let onInteractiveDragEnded {
                    onInteractiveDragEnded(0, 0)
                } else if localDragOffset != 0 {
                    withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.88)) {
                        localDragOffset = 0
                    }
                }
            }
        }
        .onChange(of: activeSong?.videoId) { _ in
            syncArtwork()
            syncSubtitleDriver(visible: true)
            showHUDTemporarily()
        }
        .onChange(of: lyrics.lines) { _ in
            syncSubtitleDriver(visible: true)
        }
        .onChange(of: lyrics.effectiveOffsetMs) { _ in
            syncSubtitleDriver(visible: true)
        }
        .onChange(of: player.isPlaying) { playing in
            syncSubtitleDriver(visible: true)
            if playing {
                scheduleHUDAutoHide()
            } else {
                hudHideTask?.cancel()
                withAnimation(effectiveReduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    showHUD = true
                }
            }
        }
        .sheet(isPresented: $showSleepTimer) {
            SleepTimerSheetView(timer: player.sleepTimer)
                .environmentObject(theme)
        }
        .sheet(isPresented: $showAudioEffects) {
            AudioEffectsSheetView(player: player)
                .environmentObject(theme)
        }
        .sheet(isPresented: $showEqualizer) {
            NavigationStack {
                EqualizerView(settings: player.equalizerSettings) {
                    player.applyEqualizerCurve()
                }
                .navigationTitle("Ecualizador")
                .navigationBarTitleDisplayMode(.inline)
            }
            .environmentObject(theme)
        }
    }

    // MARK: - Portrait Theater + Lyrics

    private func portraitBody(fullWidth: CGFloat, safeInsets: EdgeInsets) -> some View {
        let hPad = AudenDeviceLayout.playerHorizontalPadding(for: fullWidth)
        let stageWidth = max(240, fullWidth)
        let stageHeight = stageWidth * (9.0 / 16.0)

        return VStack(spacing: 0) {
            // Top bar + drag handle
            VStack(spacing: 6) {
                Capsule()
                    .fill(Color.white.opacity(0.45))
                    .frame(width: 38, height: 5)
                    .padding(.top, 6)

                HStack(spacing: 10) {
                    Button {
                        AudenHaptics.light()
                        closePlayer()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .audenGlass(in: Circle(), interactive: true)
                    }
                    .buttonStyle(AudenCardPressStyle())
                    .accessibilityLabel("Cerrar reproductor de video")

                    HStack(spacing: 5) {
                        Image(systemName: "play.tv.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text("VIDEO")
                            .font(.system(size: 10, weight: .heavy))
                            .tracking(0.8)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .audenGlass(in: Capsule(), tint: Color.white.opacity(0.14))

                    Spacer()

                    Button {
                        AudenHaptics.selection()
                        player.toggleVideoAudioMode()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "waveform")
                                .font(.system(size: 12, weight: .semibold))
                            Text("Audio")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .audenGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(AudenCardPressStyle())
                    .accessibilityLabel("Cambiar a modo audio")

                    Button {
                        AudenHaptics.light()
                        withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)) {
                            isFullscreenForced = true
                            showHUDTemporarily()
                        }
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .audenGlass(in: Circle(), interactive: true)
                    }
                    .buttonStyle(AudenCardPressStyle())
                    .accessibilityLabel("Pantalla completa")

                    AirPlayRoutePickerView(tintColor: UIColor.white.withAlphaComponent(0.92))
                        .frame(width: 34, height: 34)
                        .audenGlass(in: Circle(), interactive: true)

                    moreOptionsMenu
                }
                .padding(.horizontal, hPad)
                .padding(.bottom, 8)
            }
            .padding(.top, safeInsets.top)
            .contentShape(Rectangle())
            .gesture(dismissDragGesture)

            // 16:9 Theater Stage
            videoStage(width: stageWidth, height: stageHeight, cinema: false)
                .frame(width: stageWidth, height: stageHeight)
                .clipShape(RoundedRectangle(cornerRadius: 0))
                .shadow(color: .black.opacity(0.38), radius: 16, y: 8)
                .simultaneousGesture(dismissDragGesture)

            // Track Metadata + Favorite Star
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        MarqueeText(
                            activeSong?.title ?? router.activeCoverPreset.title,
                            style: .titleMedium,
                            color: .white
                        )
                        if activeSong?.isExplicit == true {
                            Text("E")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.black)
                                .frame(width: 14, height: 14)
                                .background(Color.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 3))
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
                            style: .bodyMedium,
                            color: .white.opacity(0.72)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(activeSong?.artistId == nil)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let song = activeSong {
                    let isLiked = favorites.contains(song.videoId)
                    AppleMusicStarButton(
                        isLiked: isLiked,
                        size: 18,
                        hitSize: 36,
                        inactiveColor: Color.white.opacity(0.90),
                        activeColor: Color(rgb: 0xFFD60A),
                        accessibilityLabel: isLiked ? "Quitar de favoritos" : "Favorito"
                    ) {
                        toggleFavorite(song)
                    }
                }
            }
            .padding(.horizontal, hPad)
            .padding(.top, 14)

            // Compact Scrubber + Transport Row
            VideoScrubberView(
                player: player,
                durationSeconds: durationSeconds,
                isScrubbing: $isScrubbing,
                onCommitSeek: { scheduleHUDAutoHide() }
            )
            .padding(.horizontal, hPad)
            .padding(.top, 10)

            HStack(spacing: 26) {
                Button {
                    AudenHaptics.selection()
                    player.toggleShuffle()
                } label: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(player.shuffleEnabled ? palette.accent : .white.opacity(0.65))
                }
                .buttonStyle(AudenCardPressStyle())
                .accessibilityLabel("Aleatorio")

                Button {
                    AudenHaptics.light()
                    player.previousTrack()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .buttonStyle(AudenCardPressStyle())
                .accessibilityLabel("Anterior")

                Button {
                    AudenHaptics.medium()
                    player.togglePlayPause()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .audenGlass(in: Circle(), interactive: true, tint: Color.white.opacity(0.16))
                }
                .buttonStyle(AudenCardPressStyle())
                .accessibilityLabel(player.isPlaying ? "Pausar" : "Reproducir")

                Button {
                    AudenHaptics.light()
                    player.nextTrack()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .buttonStyle(AudenCardPressStyle())
                .accessibilityLabel("Siguiente")

                Button {
                    AudenHaptics.selection()
                    player.repeatMode = player.repeatMode.next
                } label: {
                    Image(systemName: player.repeatMode.systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(player.repeatMode == .off ? .white.opacity(0.65) : palette.accent)
                }
                .buttonStyle(AudenCardPressStyle())
                .accessibilityLabel("Repetir")
            }
            .padding(.top, 4)

            // Tab selector: Letras | Siguiente | Info
            AudenSlidingPillSelector(
                options: VideoPanelTab.allCases,
                selection: $selectedTab,
                activeTint: palette.accent,
                inactiveText: .white
            ) { $0.label }
            .padding(.horizontal, hPad)
            .padding(.top, 12)
            .padding(.bottom, 6)

            // Tab Content
            Group {
                switch selectedTab {
                case .lyrics:
                    SyncedLyricsPanelView(
                        player: player,
                        lyrics: lyrics,
                        palette: palette,
                        reduceMotion: effectiveReduceMotion,
                        artworkImage: artworkController.image,
                        blurredImage: artworkController.blurredImage,
                        reactiveBackdrop: theme.reactiveBackdrop
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .queue:
                    upcomingQueueView(hPad: hPad, bottomInset: safeInsets.bottom)
                case .info:
                    videoInfoView(hPad: hPad, bottomInset: safeInsets.bottom)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, selectedTab == .lyrics ? max(safeInsets.bottom, 6) : 0)
        }
    }

    // MARK: - Fullscreen Cinema Mode + Floating Karaoke Subtitles

    private func cinemaBody(fullSize: CGSize, safeInsets: EdgeInsets, isLandscape: Bool) -> some View {
        ZStack {
            Color.black.ignoresSafeArea()

            videoStage(width: fullSize.width, height: fullSize.height, cinema: true)
                .frame(width: fullSize.width, height: fullSize.height)

            if showSubtitles && !lyrics.lines.isEmpty {
                VStack {
                    Spacer()
                    floatingKaraokeSubtitles(maxWidth: min(fullSize.width - max(safeInsets.leading, safeInsets.trailing) * 2 - 40, isLandscape ? 720 : fullSize.width - 40))
                        .padding(.bottom, showHUD ? max(safeInsets.bottom, 18) + 86 : max(safeInsets.bottom, 22))
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            if showHUD {
                VStack {
                    // Top Cinema Chrome
                    HStack(spacing: 10) {
                        Button {
                            AudenHaptics.light()
                            withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.88)) {
                                if isFullscreenForced {
                                    isFullscreenForced = false
                                } else {
                                    closePlayer()
                                }
                            }
                        } label: {
                            Image(systemName: isFullscreenForced ? "arrow.down.right.and.arrow.up.left" : "chevron.down")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .audenGlass(in: Circle(), interactive: true, tint: Color.black.opacity(0.35))
                        }
                        .buttonStyle(AudenCardPressStyle())
                        .accessibilityLabel("Salir de pantalla completa")

                        VStack(alignment: .leading, spacing: 1) {
                            Text(activeSong?.title ?? "")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(activeSong?.artist ?? "")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.75))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Button {
                            AudenHaptics.selection()
                            withAnimation(effectiveReduceMotion ? nil : .easeInOut(duration: 0.2)) {
                                showSubtitles.toggle()
                            }
                            scheduleHUDAutoHide()
                        } label: {
                            Image(systemName: showSubtitles ? "quote.bubble.fill" : "quote.bubble")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(showSubtitles ? palette.accent : .white)
                                .frame(width: 36, height: 36)
                                .audenGlass(in: Circle(), interactive: true, tint: Color.black.opacity(0.35))
                        }
                        .buttonStyle(AudenCardPressStyle())
                        .accessibilityLabel(showSubtitles ? "Ocultar subtítulos" : "Mostrar subtítulos")

                        Button {
                            AudenHaptics.selection()
                            fillAspect.toggle()
                            scheduleHUDAutoHide()
                        } label: {
                            Image(systemName: fillAspect ? "arrow.down.right.and.arrow.up.left.rectangle" : "arrow.up.left.and.arrow.down.right.rectangle")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .audenGlass(in: Circle(), interactive: true, tint: Color.black.opacity(0.35))
                        }
                        .buttonStyle(AudenCardPressStyle())
                        .accessibilityLabel(fillAspect ? "Ajustar video" : "Llenar pantalla")

                        Button {
                            AudenHaptics.selection()
                            player.toggleVideoAudioMode()
                        } label: {
                            Image(systemName: "waveform")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .audenGlass(in: Circle(), interactive: true, tint: Color.black.opacity(0.35))
                        }
                        .buttonStyle(AudenCardPressStyle())
                        .accessibilityLabel("Modo audio")

                        AirPlayRoutePickerView(tintColor: .white)
                            .frame(width: 36, height: 36)
                            .audenGlass(in: Circle(), interactive: true, tint: Color.black.opacity(0.35))
                    }
                    .padding(.top, max(safeInsets.top, 14))
                    .padding(.horizontal, max(safeInsets.leading, safeInsets.trailing, 18))
                    .padding(.bottom, 16)
                    .background(
                        LinearGradient(
                            colors: [.black.opacity(0.72), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    Spacer()

                    // Bottom Scrubber Bar
                    VStack(spacing: 6) {
                        VideoScrubberView(
                            player: player,
                            durationSeconds: durationSeconds,
                            isScrubbing: $isScrubbing,
                            onCommitSeek: { scheduleHUDAutoHide() }
                        )
                    }
                    .padding(.horizontal, max(safeInsets.leading, safeInsets.trailing, 20))
                    .padding(.top, 24)
                    .padding(.bottom, max(safeInsets.bottom, 18))
                    .background(
                        LinearGradient(
                            colors: [.clear, .black.opacity(0.76)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
                .transition(.opacity)
            }
        }
        .frame(width: fullSize.width, height: fullSize.height)
    }

    // MARK: - Video Stage & Double-Tap Seek

    private func videoStage(width: CGFloat, height: CGFloat, cinema: Bool) -> some View {
        ZStack {
            // Thumbnail poster underlay while video buffer initializes
            if let song = activeSong {
                RemoteArtworkView(
                    urlString: song.artworkAt(Song.playerArtPx) ?? song.thumbnailUrl,
                    px: Song.playerArtPx,
                    cornerRadius: 0
                )
                .frame(width: width, height: height)
                .clipped()
                .opacity(player.activeVideoPlayer == nil ? 1.0 : 0.45)
            } else {
                Color.black
            }

            VideoPlayerSurfaceView(
                avPlayer: player.activeVideoPlayer,
                fillAspect: fillAspect
            )
            .frame(width: width, height: height)

            // Split tap zones: double-tap left/right seeks ±10s, single-tap toggles HUD
            HStack(spacing: 0) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        seekRelative(by: -10)
                    }
                    .onTapGesture(count: 1) {
                        toggleHUD()
                    }
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        seekRelative(by: 10)
                    }
                    .onTapGesture(count: 1) {
                        toggleHUD()
                    }
            }

            if isBuffering {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(.white)
                    .scaleEffect(1.2)
                    .padding(14)
                    .audenGlass(in: Circle(), tint: Color.black.opacity(0.38))
                    .allowsHitTesting(false)
            }

            if let delta = seekBadgeSeconds {
                HStack {
                    if seekBadgeIsForward { Spacer() }
                    VStack(spacing: 4) {
                        Image(systemName: seekBadgeIsForward ? "goforward.10" : "gobackward.10")
                            .font(.system(size: 24, weight: .bold))
                        Text(delta > 0 ? "+\(delta)s" : "\(delta)s")
                            .font(.system(size: 12, weight: .bold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .audenGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), tint: Color.black.opacity(0.45))
                    .padding(.horizontal, 36)
                    if !seekBadgeIsForward { Spacer() }
                }
                .allowsHitTesting(false)
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }

            if showHUD && !isBuffering {
                HStack(spacing: cinema ? 42 : 28) {
                    Button {
                        seekRelative(by: -10)
                    } label: {
                        Image(systemName: "gobackward.10")
                            .font(.system(size: cinema ? 24 : 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: cinema ? 50 : 42, height: cinema ? 50 : 42)
                            .audenGlass(in: Circle(), interactive: true, tint: Color.black.opacity(0.36))
                    }
                    .buttonStyle(AudenCardPressStyle())
                    .accessibilityLabel("Retroceder 10 segundos")

                    Button {
                        AudenHaptics.medium()
                        player.togglePlayPause()
                        scheduleHUDAutoHide()
                    } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: cinema ? 30 : 24, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: cinema ? 64 : 54, height: cinema ? 64 : 54)
                            .audenGlass(in: Circle(), interactive: true, tint: Color.black.opacity(0.40))
                    }
                    .buttonStyle(AudenCardPressStyle())
                    .accessibilityLabel(player.isPlaying ? "Pausar video" : "Reproducir video")

                    Button {
                        seekRelative(by: 10)
                    } label: {
                        Image(systemName: "goforward.10")
                            .font(.system(size: cinema ? 24 : 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: cinema ? 50 : 42, height: cinema ? 50 : 42)
                            .audenGlass(in: Circle(), interactive: true, tint: Color.black.opacity(0.36))
                    }
                    .buttonStyle(AudenCardPressStyle())
                    .accessibilityLabel("Adelantar 10 segundos")
                }
                .transition(.opacity)
            }

            if showHUD && !cinema {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            AudenHaptics.selection()
                            fillAspect.toggle()
                            scheduleHUDAutoHide()
                        } label: {
                            Image(systemName: fillAspect ? "arrow.down.right.and.arrow.up.left.rectangle" : "arrow.up.left.and.arrow.down.right.rectangle")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(7)
                                .audenGlass(in: Circle(), interactive: true, tint: Color.black.opacity(0.42))
                        }
                        .buttonStyle(AudenCardPressStyle())
                        .accessibilityLabel(fillAspect ? "Ajustar imagen" : "Llenar encuadre")
                        .padding(10)
                    }
                }
                .transition(.opacity)
            }
        }
    }

    // MARK: - Floating Karaoke Subtitles

    private func floatingKaraokeSubtitles(maxWidth: CGFloat) -> some View {
        let activeIdx = subtitleFocus.activeRows.first
        let currentLine = activeIdx.flatMap { idx in
            lyrics.lines.indices.contains(idx) ? lyrics.lines[idx] : nil
        }
        let nextLine: LyricLine? = {
            guard let idx = activeIdx else { return lyrics.lines.first { !$0.isGap } }
            guard idx + 1 < lyrics.lines.count else { return nil }
            return lyrics.lines[(idx + 1)...].first { !$0.isGap }
        }()

        return VStack(spacing: 6) {
            if let line = currentLine, !line.isGap {
                if line.isWordSynced {
                    SweptLyricCanvasView(
                        line: line,
                        player: player,
                        textColor: .white,
                        accentGlow: palette.accent,
                        alignment: .center,
                        fontSize: 22,
                        offsetMs: Int64(lyrics.effectiveOffsetMs),
                        isActive: true,
                        isPast: false,
                        isPlaying: player.isPlaying,
                        pausedPositionMs: player.livePositionMs(),
                        reduceMotion: effectiveReduceMotion,
                        isNearFocus: true
                    )
                    .frame(maxWidth: maxWidth)
                    .shadow(color: .black.opacity(0.75), radius: 8, y: 2)
                } else {
                    Text(line.text)
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .shadow(color: .black.opacity(0.78), radius: 8, y: 2)
                        .frame(maxWidth: maxWidth)
                }
            }

            if let upcoming = nextLine {
                Text(upcoming.text)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.56))
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.7), radius: 6, y: 1)
                    .frame(maxWidth: maxWidth)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(
            LinearGradient(
                colors: [.clear, .black.opacity(0.52), .black.opacity(0.62), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .blur(radius: 10)
        )
    }

    // MARK: - Secondary Tabs

    private func upcomingQueueView(hPad: CGFloat, bottomInset: CGFloat) -> some View {
        let startIdx = min(max(0, player.currentIndex + 1), player.timeline.count)
        let upcomingIndices = startIdx..<player.timeline.count
        return ScrollView {
            LazyVStack(spacing: 8) {
                if upcomingIndices.isEmpty {
                    Text("No hay más elementos en la cola.")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                        .padding(.vertical, 36)
                } else {
                    ForEach(Array(upcomingIndices), id: \.self) { idx in
                        let item = player.timeline[idx]
                        Button {
                            AudenHaptics.light()
                            player.jumpToQueueItem(at: idx)
                        } label: {
                            HStack(spacing: 12) {
                                RemoteArtworkView(
                                    urlString: item.artworkAt(160) ?? item.thumbnailUrl,
                                    px: 160,
                                    cornerRadius: 8
                                )
                                .frame(width: item.isVideo ? 64 : 44, height: 44)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(item.artist)
                                        .font(.system(size: 12))
                                        .foregroundStyle(.white.opacity(0.68))
                                        .lineLimit(1)
                                }
                                Spacer()
                                if item.isVideo {
                                    Image(systemName: "play.tv")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.72))
                                }
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, hPad)
            .padding(.top, 8)
            .padding(.bottom, max(bottomInset, 24))
        }
    }

    private func videoInfoView(hPad: CGFloat, bottomInset: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let song = activeSong {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(song.title)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.white)
                        Text(song.artist)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white.opacity(0.76))
                        if let album = song.albumName, !album.isEmpty {
                            Text(album)
                                .font(.system(size: 13))
                                .foregroundStyle(.white.opacity(0.62))
                        }
                    }

                    if let streamInfo = player.activeStreamInfo, !streamInfo.isEmpty {
                        infoBadgeRow(icon: "film", title: "Flujo", value: streamInfo)
                    }

                    infoBadgeRow(
                        icon: "waveform.and.mic",
                        title: "Sincronización de letras",
                        value: syncStatusLabel
                    )

                    Button {
                        AudenHaptics.medium()
                        lyrics.resyncWithAudio(force: true)
                    } label: {
                        HStack(spacing: 8) {
                            if lyrics.isAudioAligning {
                                ProgressView()
                                    .progressViewStyle(.circular)
                                    .tint(.white)
                                    .scaleEffect(0.85)
                            } else {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 14, weight: .semibold))
                            }
                            Text(lyrics.isAudioAligning ? "Sincronizando con audio IA…" : "Resincronizar letras con audio IA")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .audenGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true, tint: palette.accent.opacity(0.42))
                    }
                    .buttonStyle(AudenCardPressStyle())
                    .disabled(lyrics.isAudioAligning || lyrics.lines.isEmpty)
                }
            }
            .padding(.horizontal, hPad)
            .padding(.top, 10)
            .padding(.bottom, max(bottomInset, 24))
        }
    }

    private func infoBadgeRow(icon: String, title: String, value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(palette.accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                Text(value)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
            }
            Spacer()
        }
        .padding(12)
        .audenGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var syncStatusLabel: String {
        if lyrics.isAudioAligning { return "Analizando audio con IA…" }
        if lyrics.isNativeWordSynced { return "Sincronización nativa palabra por palabra" }
        if lyrics.isAudioAligned { return "Sincronizado con motor IA de Auden" }
        if lyrics.isAutoEstimated { return "Estimación automática de tiempos" }
        if lyrics.lines.isEmpty { return "Sin letras disponibles" }
        return lyrics.lines.contains { $0.timeMs > 0 } ? "Sincronizado por línea" : "Letra sin tiempos"
    }

    private var moreOptionsMenu: some View {
        Menu {
            if let song = activeSong {
                if let artistId = song.artistId {
                    Button {
                        closePlayer()
                        router.push(.artistDetail(browseId: artistId, name: song.artist, thumbnailUrl: nil))
                    } label: {
                        Label("Ir al artista", systemImage: "person.wave.2")
                    }
                }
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
                if !song.videoId.hasPrefix("local:") {
                    Button {
                        DownloadManager.shared.enqueue(song)
                    } label: {
                        Label("Descargar audio", systemImage: "arrow.down.circle")
                    }
                }
            }

            Section {
                Button {
                    lyrics.resyncWithAudio(force: true)
                } label: {
                    Label("Sincronizar letras con IA", systemImage: "sparkles")
                }
                Button {
                    showEqualizer = true
                } label: {
                    Label("Ecualizador", systemImage: "slider.vertical.3")
                }
                Button {
                    showAudioEffects = true
                } label: {
                    Label("Velocidad y Crossfade", systemImage: "dial.medium")
                }
                Button {
                    showSleepTimer = true
                } label: {
                    Label("Temporizador de apagado", systemImage: "moon.zzz")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .audenGlass(in: Circle(), interactive: true)
        }
        .accessibilityLabel("Más opciones de video")
    }

    // MARK: - Gestures & Helpers

    private var dismissDragGesture: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($isVideoDragAlive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                guard !isScrubbing,
                      !isFullscreenForced,
                      value.translation.height > 0,
                      abs(value.translation.height) > abs(value.translation.width) * 1.05 else {
                    return
                }
                if let onInteractiveDragChanged {
                    onInteractiveDragChanged(value.translation.height)
                } else {
                    localDragOffset = value.translation.height * 0.72
                }
            }
            .onEnded { value in
                let dy = value.translation.height
                let predicted = value.predictedEndTranslation.height
                if let onInteractiveDragEnded {
                    onInteractiveDragEnded(isScrubbing || isFullscreenForced ? 0 : dy, isScrubbing || isFullscreenForced ? 0 : predicted)
                    return
                }
                if !isScrubbing && !isFullscreenForced && (dy > 90 || predicted > 190) {
                    AudenHaptics.light()
                    closePlayer()
                } else {
                    withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.88)) {
                        localDragOffset = 0
                    }
                }
            }
    }

    private func toggleHUD() {
        withAnimation(effectiveReduceMotion ? nil : .easeInOut(duration: 0.22)) {
            showHUD.toggle()
        }
        if showHUD {
            scheduleHUDAutoHide()
        } else {
            hudHideTask?.cancel()
        }
    }

    private func showHUDTemporarily() {
        withAnimation(effectiveReduceMotion ? nil : .easeInOut(duration: 0.2)) {
            showHUD = true
        }
        scheduleHUDAutoHide()
    }

    private func scheduleHUDAutoHide() {
        hudHideTask?.cancel()
        guard player.isPlaying else { return }
        hudHideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled, player.isPlaying, !isScrubbing else { return }
            withAnimation(effectiveReduceMotion ? nil : .easeInOut(duration: 0.28)) {
                showHUD = false
            }
        }
    }

    private func seekRelative(by delta: TimeInterval) {
        AudenHaptics.light()
        let target = min(max(player.livePositionSeconds() + delta, 0), durationSeconds)
        player.seek(to: target)
        seekBadgeIsForward = delta >= 0
        withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72)) {
            seekBadgeSeconds = Int(delta)
        }
        seekBadgeTask?.cancel()
        seekBadgeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 850_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(effectiveReduceMotion ? nil : .easeOut(duration: 0.22)) {
                seekBadgeSeconds = nil
            }
        }
        scheduleHUDAutoHide()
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

    private func syncSubtitleDriver(visible: Bool) {
        subtitleFocus.configure(
            player: player,
            lines: lyrics.lines,
            offsetMs: Int64(lyrics.effectiveOffsetMs),
            isPlaying: player.isPlaying,
            isVisible: visible
        )
    }

    private func toggleFavorite(_ song: Song) {
        let nowLiked = favorites.toggle(song)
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

    fileprivate static func formatTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}

private struct VideoScrubberView: View {
    @ObservedObject var player: AudioPlayerEngine
    let durationSeconds: TimeInterval
    @Binding var isScrubbing: Bool
    let onCommitSeek: () -> Void

    @State private var currentTime: TimeInterval = 0
    @State private var scrubPosition: TimeInterval = 0

    private var safeDuration: TimeInterval { max(durationSeconds, 1) }
    private var displayPosition: TimeInterval {
        min(max(isScrubbing ? scrubPosition : currentTime, 0), safeDuration)
    }

    var body: some View {
        VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { displayPosition },
                    set: { newVal in
                        scrubPosition = newVal
                        if !isScrubbing { isScrubbing = true }
                    }
                ),
                in: 0...safeDuration
            ) { editing in
                if editing {
                    scrubPosition = displayPosition
                }
                isScrubbing = editing
                if !editing {
                    currentTime = scrubPosition
                    player.seek(to: scrubPosition)
                    onCommitSeek()
                }
            }
            .tint(.white)

            HStack {
                Text(VideoPlayerSheetView.formatTime(displayPosition))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.74))
                    .monospacedDigit()
                Spacer()
                Text("-" + VideoPlayerSheetView.formatTime(max(0, safeDuration - displayPosition)))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.74))
                    .monospacedDigit()
            }
        }
        .onAppear {
            currentTime = player.livePositionSeconds()
        }
        .onReceive(player.positionSubject) { pos in
            if !isScrubbing {
                currentTime = pos
            }
        }
    }
}
