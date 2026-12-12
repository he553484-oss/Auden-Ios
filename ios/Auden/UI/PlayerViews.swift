// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import MediaPlayer
import SwiftUI

private enum PlayerPanelMode: Equatable {
    case artwork
    case lyrics
    case queue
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

    public init(player: AudioPlayerEngine = .shared) {
        self.player = player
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

    public var body: some View {
        GeometryReader { screenGeo in
            let fullWidth = screenGeo.size.width
            let fullHeight = screenGeo.size.height + screenGeo.safeAreaInsets.top + screenGeo.safeAreaInsets.bottom
            let dismissProgress = min(max(dragDismissOffset / 280, 0), 1)
            let isImmersiveLyrics = (panelMode == .lyrics && lyricsChromeHidden)

            ZStack(alignment: .top) {
                FullCoverBlurredBackdrop(
                    image: artworkController.image,
                    blurredImage: artworkController.blurredImage,
                    palette: palette,
                    topBandLuminance: artworkController.seed?.topBandLuminance,
                    isDark: isDark,
                    reduceAnimation: effectiveReduceMotion,
                    isPlaying: player.isPlaying
                )
                .ignoresSafeArea()

                if isFullBleed {
                    fullBleedArtworkLayer(width: fullWidth, totalHeight: fullHeight)
                        .id("fullbleed-\(activeSong?.videoId ?? router.activeCoverPreset.rawValue)")
                        .transition(effectiveReduceMotion ? .identity : .opacity)
                        .animation(effectiveReduceMotion ? nil : .easeInOut(duration: 0.35), value: activeSong?.videoId)
                        .ignoresSafeArea()
                        .gesture(artworkSkipGesture)
                }

                VStack(spacing: panelMode == .artwork ? 16 : 12) {
                    VStack(spacing: panelMode == .artwork ? 0 : 8) {
                        Capsule()
                            .fill(Color.white.opacity(isFullBleed ? 0.56 : 0.38))
                            .frame(width: 38, height: 5)
                            .shadow(color: .black.opacity(isFullBleed ? 0.35 : 0), radius: 4, y: 1)
                            .padding(.top, max(10, screenGeo.safeAreaInsets.top + 4))
                            .padding(.bottom, panelMode == .artwork ? 0 : 2)
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                AudenHaptics.light()
                                dismiss()
                            }
                            .accessibilityLabel("Cerrar reproductor")
                            .accessibilityAddTraits(.isButton)

                        if panelMode != .artwork {
                            HStack(spacing: 12) {
                                Button {
                                    AudenHaptics.light()
                                    withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.88)) {
                                        lyricsChromeHidden = false
                                        panelMode = .artwork
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        if let song = activeSong {
                                            RemoteArtworkView(
                                                urlString: song.artworkAt(120) ?? song.thumbnailUrl,
                                                px: 120,
                                                cornerRadius: 8
                                            )
                                            .matchedGeometryEffect(id: "playerCover", in: coverNamespace)
                                            .frame(width: 48, height: 48)
                                            .shadow(color: .black.opacity(0.32), radius: 8, y: 4)
                                        }
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 5) {
                                                MarqueeText(
                                                    activeSong?.title ?? router.activeCoverPreset.title,
                                                    style: .titleMedium,
                                                    color: .white
                                                )
                                                if activeSong?.isExplicit == true {
                                                    Text("E")
                                                        .font(.system(size: 10, weight: .bold))
                                                        .foregroundStyle(.black)
                                                        .padding(.horizontal, 4)
                                                        .padding(.vertical, 1)
                                                        .background(Color.white.opacity(0.76), in: RoundedRectangle(cornerRadius: 3))
                                                }
                                            }
                                            MarqueeText(
                                                activeSong?.artist ?? router.activeCoverPreset.artist,
                                                style: .bodyMedium,
                                                color: .white.opacity(0.72)
                                            )
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Volver a carátula")

                                trackActionIconsRow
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
                                immersiveChromeHidden: $lyricsChromeHidden
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(effectiveReduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
                        } else {
                            InlineQueuePanelView(
                                player: player,
                                palette: palette
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(effectiveReduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
                        }
                    } else if isFullBleed {
                        Spacer(minLength: screenGeo.size.height * 0.38)
                        trackHeaderRow
                    } else {
                        Spacer(minLength: 4)

                        coverArtwork
                            .matchedGeometryEffect(id: "playerCover", in: coverNamespace)
                            .id(activeSong?.videoId ?? router.activeCoverPreset.rawValue)
                            .transition(
                                effectiveReduceMotion
                                    ? .identity
                                    : .asymmetric(
                                        insertion: .move(edge: skipDirection >= 0 ? .trailing : .leading)
                                            .combined(with: .opacity)
                                            .combined(with: .scale(scale: 0.92)),
                                        removal: .move(edge: skipDirection >= 0 ? .leading : .trailing)
                                            .combined(with: .opacity)
                                            .combined(with: .scale(scale: 0.92))
                                    )
                            )
                            .scaleEffect(player.isPlaying ? 1.0 : 0.84)
                            .offset(x: effectiveReduceMotion ? 0 : coverDragX * 0.45)
                            .rotation3DEffect(
                                .degrees(effectiveReduceMotion ? 0 : Double(coverDragX) / 22.0),
                                axis: (x: 0, y: 1, z: 0),
                                perspective: 0.65
                            )
                            .animation(effectiveReduceMotion ? nil : .spring(response: 0.44, dampingFraction: 0.78), value: player.isPlaying)
                            .animation(effectiveReduceMotion ? nil : .spring(response: 0.44, dampingFraction: 0.86), value: activeSong?.videoId)
                            .gesture(artworkSkipGesture)

                        Spacer(minLength: 8)

                        trackHeaderRow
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
                        .transition(.opacity)
                    }

                    if !isImmersiveLyrics {
                        VStack(spacing: 14) {
                            PlayerScrubberView(
                                player: player,
                                isScrubbing: $isScrubbing,
                                reduceMotion: effectiveReduceMotion
                            )

                            transportControls

                            secondaryActionBar
                        }
                        .transition(effectiveReduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 26)
                .padding(.bottom, max(18, screenGeo.safeAreaInsets.bottom + (isImmersiveLyrics ? 2 : 8)))
                .animation(effectiveReduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.88), value: isImmersiveLyrics)
            }
            .clipShape(RoundedRectangle(cornerRadius: dragDismissOffset > 2 ? 38 : 0, style: .continuous))
            .scaleEffect(1.0 - dismissProgress * 0.06, anchor: .top)
            .opacity(1.0 - Double(dismissProgress) * 0.15)
            .offset(y: dragDismissOffset)
            .gesture(
                DragGesture(minimumDistance: 20)
                    .onChanged { value in
                        if panelMode == .artwork && !isScrubbing && value.translation.height > 0 && abs(value.translation.height) > abs(value.translation.width) * 1.2 {
                            dragDismissOffset = value.translation.height * 0.65
                        }
                    }
                    .onEnded { value in
                        let predicted = value.predictedEndTranslation.height
                        if panelMode == .artwork && !isScrubbing && (value.translation.height > 110 || predicted > 220) {
                            AudenHaptics.light()
                            dismiss()
                        } else {
                            withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86)) {
                                dragDismissOffset = 0
                            }
                        }
                    }
            )
        }
        .ignoresSafeArea()
        .onAppear { syncArtwork() }
        .task(id: "\(activeSong?.videoId ?? "")-\(theme.animatedCoverArt)") {
            activeCanvas = nil
            guard theme.animatedCoverArt,
                  let song = activeSong,
                  !song.videoId.hasPrefix("local:") else { return }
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
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showSleepTimer) {
            SleepTimerSheetView(timer: player.sleepTimer)
                .environmentObject(theme)
        }
        .sheet(isPresented: $showAudioOptions) {
            AudioEffectsSheetView(player: player)
                .environmentObject(theme)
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
        }
        .onChange(of: player.currentSong?.videoId) { _ in
            syncArtwork()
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
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                if !isScrubbing && value.translation.height > 0 && abs(value.translation.height) > abs(value.translation.width) * 1.15 {
                    dragDismissOffset = value.translation.height * 0.7
                }
            }
            .onEnded { value in
                let predicted = value.predictedEndTranslation.height
                if !isScrubbing && (value.translation.height > 90 || predicted > 190) {
                    AudenHaptics.light()
                    dismiss()
                } else {
                    withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86)) {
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
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.white.opacity(0.76), in: RoundedRectangle(cornerRadius: 3))
                    }
                }

                Button {
                    if let artistId = activeSong?.artistId {
                        AudenHaptics.light()
                        dismiss()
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

            trackActionIconsRow
        }
    }

    private var trackActionIconsRow: some View {
        HStack(spacing: 10) {
            if let song = activeSong {
                let isLiked = favorites.contains(song.videoId)
                Button {
                    AudenHaptics.light()
                    let nowLiked = favorites.toggle(song)
                    if nowLiked {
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
                } label: {
                    ZStack {
                        if !effectiveReduceMotion {
                            StarBurstOverlay(trigger: starBurstTrigger)
                        }
                        Image(systemName: isLiked ? "star.fill" : "star")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(isLiked ? Color(rgb: 0xFFD60A) : Color.white.opacity(0.92))
                            .scaleEffect(isLiked ? 1.08 : 1.0)
                            .animation(.spring(response: 0.30, dampingFraction: 0.56), value: isLiked)
                    }
                    .frame(width: 32, height: 32)
                    .background(
                        isLiked ? Color.white.opacity(0.16) : Color.clear,
                        in: Circle()
                    )
                }
                .accessibilityLabel(isLiked ? "Quitar de favoritos" : "Favorito")
            }

            Menu {
                Button {
                    player.toggleShuffle()
                } label: {
                    Label(player.shuffleEnabled ? "Desactivar aleatorio" : "Aleatorio", systemImage: "shuffle")
                }
                Button {
                    player.repeatMode = player.repeatMode.next
                } label: {
                    Label("Repetir: \(player.repeatMode.label)", systemImage: player.repeatMode.systemImage)
                }
                Button {
                    if player.crossfadeMode == .automix {
                        player.setCrossfadeMode(.off)
                    } else {
                        automixEngine.requestOn()
                    }
                } label: {
                    Label(
                        player.crossfadeMode == .automix ? "Desactivar Automix" : "Automix (transiciones IA)",
                        systemImage: "waveform.path.ecg"
                    )
                }
                Divider()
                Button {
                    AudenHaptics.light()
                    withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.88)) {
                        theme.fullBleedArtwork.toggle()
                    }
                } label: {
                    Label(
                        theme.fullBleedArtwork ? "Portada cuadrada" : "Portada completa",
                        systemImage: theme.fullBleedArtwork ? "square" : "rectangle.expand.vertical"
                    )
                }
                Button { showEqualizer = true } label: {
                    Label("Ecualizador (10 bandas)", systemImage: "slider.vertical.3")
                }
                Button { showAudioOptions = true } label: {
                    Label("Velocidad, Crossfade y Silencios", systemImage: "gauge.with.dots.needle.67percent")
                }
                Button { showSleepTimer = true } label: {
                    Label("Temporizador de apagado", systemImage: "moon.zzz")
                }
                if let song = activeSong {
                    if let albumId = song.albumId {
                        Button {
                            dismiss()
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
                            dismiss()
                            router.push(.artistDetail(
                                browseId: artistId,
                                name: song.artist,
                                thumbnailUrl: nil
                            ))
                        } label: {
                            Label("Ir al artista", systemImage: "person.wave.2")
                        }
                    }
                    if !song.videoId.hasPrefix("local:") {
                        Divider()
                        Button {
                            DownloadManager.shared.enqueue(song)
                        } label: {
                            Label("Descargar canción", systemImage: "arrow.down.circle")
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: 32, height: 32)
                    .background(Color.white.opacity(0.16), in: Circle())
            }
            .accessibilityLabel("Más opciones")
        }
    }

    private var artworkSkipGesture: some Gesture {
        DragGesture(minimumDistance: 22)
            .onChanged { value in
                if abs(value.translation.width) > abs(value.translation.height) * 1.1 {
                    coverDragX = value.translation.width
                }
            }
            .onEnded { value in
                let dx = value.translation.width
                let predicted = value.predictedEndTranslation.width
                if abs(dx) > abs(value.translation.height) * 1.1 && (abs(dx) > 58 || abs(predicted) > 140) {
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
                withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.82)) {
                    coverDragX = 0
                }
            }
    }

    @ViewBuilder
    private func fullBleedArtworkLayer(width: CGFloat, totalHeight: CGFloat) -> some View {
        let heroHeight = min(totalHeight * 0.68, max(width * 1.18, totalHeight * 0.58))
        ZStack {
            if let song = activeSong {
                let artUrl = song.artworkAt(Song.playerArtPx) ?? song.thumbnailUrl
                let needsBarCrop = artUrl?.contains("ytimg.com") == true
                RemoteArtworkView(
                    urlString: artUrl,
                    px: Song.playerArtPx,
                    cornerRadius: 0
                )
                .scaleEffect(needsBarCrop ? 1.34 : 1.0, anchor: .center)
                .frame(width: width, height: heroHeight)
                .clipped()
            } else {
                LinearGradient(
                    colors: router.activeCoverPreset.gradientColors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .frame(width: width, height: heroHeight)
                .overlay(
                    Image(systemName: "music.note")
                        .font(.system(size: 86, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                )
            }

            if theme.animatedCoverArt,
               let canvas = activeCanvas,
               let videoURL = URL(string: canvas.portraitUrl ?? canvas.url) {
                CanvasArtworkPlayerView(
                    primaryURL: videoURL,
                    fallbackURL: (canvas.fallbackUrl ?? canvas.url).flatMap(URL.init(string:)),
                    isPlaying: player.isPlaying && panelMode == .artwork
                )
                .frame(width: width, height: heroHeight)
                .clipped()
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .frame(width: width, height: heroHeight, alignment: .top)
        .clipped()
        .scaleEffect(player.isPlaying ? 1.03 : 1.0, anchor: .top)
        .animation(effectiveReduceMotion ? nil : .spring(response: 0.46, dampingFraction: 0.78), value: player.isPlaying)
        .animation(effectiveReduceMotion ? nil : .easeInOut(duration: 0.35), value: activeCanvas?.url)
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .white, location: 0.0),
                    .init(color: .white, location: 0.54),
                    .init(color: .white.opacity(0.45), location: 0.80),
                    .init(color: .clear, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .overlay(alignment: .top) {
            LinearGradient(
                colors: [.black.opacity(0.32), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 84)
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var coverArtwork: some View {
        if let song = activeSong {
            ZStack {
                RemoteArtworkView(
                    urlString: song.artworkAt(Song.playerArtPx) ?? song.thumbnailUrl,
                    px: Song.playerArtPx,
                    cornerRadius: 16
                )
                if theme.animatedCoverArt,
                   let canvas = activeCanvas,
                   let videoURL = URL(string: canvas.url) {
                    CanvasArtworkPlayerView(
                        primaryURL: videoURL,
                        fallbackURL: canvas.fallbackUrl.flatMap(URL.init(string:)),
                        isPlaying: player.isPlaying && panelMode == .artwork
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .allowsHitTesting(false)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 344, maxHeight: 344)
            .shadow(color: .black.opacity(player.isPlaying ? 0.50 : 0.25), radius: player.isPlaying ? 28 : 14, y: player.isPlaying ? 16 : 8)
        } else {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: router.activeCoverPreset.gradientColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 344, maxHeight: 344)
                .overlay(
                    Image(systemName: "music.note")
                        .font(.system(size: 74, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                )
                .shadow(color: .black.opacity(player.isPlaying ? 0.50 : 0.25), radius: player.isPlaying ? 28 : 14, y: player.isPlaying ? 16 : 8)
        }
    }

    private var transportControls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 38) {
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
                    .font(.system(size: 32, weight: .semibold))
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
                                .font(.system(size: 46, weight: .semibold))
                                .foregroundStyle(.white)
                                .contentTransition(.symbolEffect(.replace))
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 46, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 64, height: 64)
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
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(.white)
                }
                .buttonStyle(AppleMusicTransportButtonStyle())
                .accessibilityLabel("Siguiente")
            }
            .padding(.vertical, 4)

            AppleMusicVolumeRow()
        }
    }

    private var secondaryActionBar: some View {
        HStack {
            Spacer()

            Button {
                AudenHaptics.selection()
                withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.88)) {
                    panelMode = (panelMode == .lyrics) ? .artwork : .lyrics
                }
            } label: {
                Image(systemName: "quote.bubble.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(panelMode == .lyrics ? Color.black.opacity(0.78) : Color.white.opacity(0.68))
                    .frame(width: 42, height: 42)
                    .background(
                        Circle()
                            .fill(panelMode == .lyrics ? Color.white.opacity(0.68) : Color.clear)
                    )
                    .animation(effectiveReduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8), value: panelMode)
            }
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
                }
            }
            .accessibilityLabel("Dispositivo de salida: \(player.outputMonitor.currentRoute.name)")

            Spacer()

            Button {
                AudenHaptics.selection()
                withAnimation(effectiveReduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.88)) {
                    panelMode = (panelMode == .queue) ? .artwork : .queue
                }
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(panelMode == .queue ? Color.black.opacity(0.78) : Color.white.opacity(0.68))
                    .frame(width: 42, height: 42)
                    .background(
                        Circle()
                            .fill(panelMode == .queue ? Color.white.opacity(0.68) : Color.clear)
                    )
                    .animation(effectiveReduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8), value: panelMode)
            }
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

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !player.isPlaying || isScrubbing)) { _ in
            let total = max(player.duration, 1)
            let liveTime = isScrubbing
                ? scrubPosition
                : (player.isPlaying ? player.livePositionSeconds() : syncedTime)
            let fraction = min(max(liveTime / total, 0), 1)
            VStack(spacing: 6) {
                GeometryReader { geo in
                    let barHeight: CGFloat = isScrubbing ? 10 : 6.5
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.22))
                            .frame(height: barHeight)
                        Capsule()
                            .fill(Color.white.opacity(isScrubbing ? 0.96 : 0.62))
                            .frame(width: max(barHeight, geo.size.width * CGFloat(fraction)), height: barHeight)
                            .shadow(color: .white.opacity(isScrubbing ? 0.35 : 0), radius: 6)
                    }
                    .frame(height: 22)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if !isScrubbing { AudenHaptics.selection() }
                                isScrubbing = true
                                let pct = min(max(value.location.x / max(1, geo.size.width), 0), 1)
                                scrubPosition = Double(pct) * total
                            }
                            .onEnded { value in
                                let pct = min(max(value.location.x / max(1, geo.size.width), 0), 1)
                                let target = Double(pct) * total
                                isScrubbing = false
                                syncedTime = target
                                player.seek(to: target)
                            }
                    )
                    .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.78), value: isScrubbing)
                }
                .frame(height: 22)

                HStack {
                    Text(Self.formatTime(liveTime))
                        .foregroundStyle(.white.opacity(isScrubbing ? 0.95 : 0.48))
                        .scaleEffect(isScrubbing && !reduceMotion ? 1.06 : 1.0, anchor: .leading)
                    Spacer()
                    if let statusLabel = player.activeTransitionLabel ?? player.activeStreamInfo,
                       player.playbackState != .idle {
                        Text(statusLabel)
                            .lineLimit(1)
                            .foregroundStyle(player.isAutomixBlending ? Color.white.opacity(0.72) : Color.white.opacity(0.45))
                        Spacer()
                    }
                    Text("−" + Self.formatTime(max(0, player.duration - liveTime)))
                        .foregroundStyle(.white.opacity(isScrubbing ? 0.95 : 0.48))
                        .scaleEffect(isScrubbing && !reduceMotion ? 1.06 : 1.0, anchor: .trailing)
                }
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.78), value: isScrubbing)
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
                    .frame(height: 38)
                    .background(
                        Capsule()
                            .fill(isAutomixOn ? Color.white.opacity(0.68) : Color.white.opacity(0.14))
                    )
                }
                .buttonStyle(.plain)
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
                List {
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
            }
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
                .frame(height: 38)
                .background(
                    Capsule()
                        .fill(active ? Color.white.opacity(0.68) : Color.white.opacity(0.14))
                )
        }
        .buttonStyle(.plain)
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

private struct AppleMusicVolumeRow: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
            SystemVolumeSliderRepresentable()
                .frame(height: 24)
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
        }
    }
}

private struct SystemVolumeSliderRepresentable: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let container = UIView(frame: .zero)
        let vol = MPVolumeView(frame: .zero)
        vol.showsRouteButton = false
        vol.tintColor = .white
        vol.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(vol)
        NSLayoutConstraint.activate([
            vol.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            vol.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            vol.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            vol.heightAnchor.constraint(equalToConstant: 24)
        ])
        for sub in vol.subviews {
            if let slider = sub as? UISlider {
                slider.minimumTrackTintColor = UIColor.white.withAlphaComponent(0.85)
                slider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.24)
                slider.setThumbImage(UIImage(), for: .normal)
            }
        }
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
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
                    palette: palette,
                    topBandLuminance: artworkController.seed?.topBandLuminance,
                    isDark: true,
                    reduceAnimation: theme.reduceAnimation,
                    isPlaying: false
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
                            }

                            HStack(spacing: 10) {
                                queueModeButton(
                                    icon: "shuffle",
                                    label: "Aleatorio",
                                    active: player.shuffleEnabled
                                ) {
                                    AudenHaptics.selection()
                                    player.toggleShuffle()
                                }
                                queueModeButton(
                                    icon: player.repeatMode.systemImage,
                                    label: player.repeatMode.label,
                                    active: player.repeatMode != .off
                                ) {
                                    AudenHaptics.selection()
                                    player.repeatMode = player.repeatMode.next
                                }
                                queueModeButton(
                                    icon: "infinity",
                                    label: "Autoplay",
                                    active: player.autoplayEnabled
                                ) {
                                    AudenHaptics.selection()
                                    player.autoplayEnabled.toggle()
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
                            ForEach(userQueued, id: \.offset) { entry in
                                queueRow(song: entry.element, offset: entry.offset)
                                    .swipeActions {
                                        Button("Quitar", role: .destructive) {
                                            player.removeQueueItem(at: entry.offset)
                                        }
                                    }
                            }
                        } header: {
                            HStack {
                                Text("Siguiente en la cola").foregroundStyle(.white)
                                Spacer()
                                Button("Vaciar") { player.clearUserQueue() }
                                    .audenFont(.labelMedium)
                                    .foregroundStyle(.white.opacity(0.78))
                            }
                        }
                        .listRowBackground(Color.white.opacity(0.06))
                    }

                    if !contextQueued.isEmpty {
                        Section {
                            ForEach(contextQueued, id: \.offset) { entry in
                                queueRow(song: entry.element, offset: entry.offset)
                            }
                        } header: {
                            Text("A continuación").foregroundStyle(.white)
                        }
                        .listRowBackground(Color.white.opacity(0.06))
                    }

                    if !autoplayQueued.isEmpty {
                        Section {
                            ForEach(autoplayQueued, id: \.offset) { entry in
                                queueRow(song: entry.element, offset: entry.offset)
                            }
                        } header: {
                            Text("Reproducción automática").foregroundStyle(.white)
                        }
                        .listRowBackground(Color.white.opacity(0.06))
                    }
                }
                .scrollContentBackground(.hidden)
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
        }
        .buttonStyle(.plain)
    }

    private func queueRow(song: Song, offset: Int) -> some View {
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
        }
        .buttonStyle(.plain)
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
                        Text("Se detendrá en ~\(mins) min (con fade-out de 30s)")
                            .foregroundStyle(accent)
                    }
                    .listRowBackground(colors.surface)
                } else if timer.afterTrack {
                    Section("Activo") {
                        Text("Se detendrá al terminar esta canción")
                            .foregroundStyle(accent)
                    }
                    .listRowBackground(colors.surface)
                }

                Section("Temporizador") {
                    ForEach(SleepTimerManager.presetsMinutes, id: \.self) { mins in
                        Button {
                            timer.start(minutes: mins)
                            dismiss()
                        } label: {
                            HStack {
                                Text("\(mins) minutos")
                                Spacer()
                                if timer.selectedMinutes == mins {
                                    Image(systemName: "checkmark").foregroundStyle(accent)
                                }
                            }
                        }
                    }

                    Button {
                        timer.startAfterTrack()
                        dismiss()
                    } label: {
                        HStack {
                            Text("Al terminar la canción actual")
                            Spacer()
                            if timer.afterTrack {
                                Image(systemName: "checkmark").foregroundStyle(accent)
                            }
                        }
                    }
                }
                .listRowBackground(colors.surface)

                Section("Personalizado (\(Int(customMinutes)) min)") {
                    Slider(value: $customMinutes, in: 5...Double(SleepTimerManager.maxMinutes), step: 5)
                        .tint(accent)
                    Button("Iniciar \(Int(customMinutes)) min") {
                        timer.start(minutes: Int(customMinutes))
                        dismiss()
                    }
                }
                .listRowBackground(colors.surface)

                if timer.isRunning {
                    Section {
                        Button("Cancelar temporizador", role: .destructive) {
                            timer.cancel()
                            dismiss()
                        }
                    }
                    .listRowBackground(colors.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(colors.background.ignoresSafeArea())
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

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        NavigationStack {
            Form {
                Section("Velocidad de reproducción") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Velocidad")
                            Spacer()
                            Text(String(format: "%.2gx", player.playbackSpeed))
                                .foregroundStyle(accent)
                                .monospacedDigit()
                        }
                        Slider(value: $player.playbackSpeed, in: 0.5...2.0, step: 0.05)
                            .tint(accent)
                        HStack {
                            ForEach([Float(0.75), 1.0, 1.25, 1.5], id: \.self) { preset in
                                Button("\(String(format: "%.2g", preset))x") {
                                    player.playbackSpeed = preset
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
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
                                        player.setCrossfadeMode(.automix)
                                    } else {
                                        dismiss()
                                        Task { @MainActor in
                                            try? await Task.sleep(nanoseconds: 280_000_000)
                                            automixEngine.requestOn()
                                        }
                                    }
                                } else {
                                    player.setCrossfadeMode(mode)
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
                            }
                            Slider(value: $player.crossfadeSeconds, in: 0...12, step: 1)
                                .tint(accent)
                        }
                    } else if player.crossfadeMode == .automix || automixEngine.state != .missing {
                        HStack {
                            Text("Motor Automix IA")
                            Spacer()
                            switch automixEngine.state {
                            case .ready:
                                Label("Listo", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                    .font(.caption.weight(.semibold))
                            case .downloading(let done, let total):
                                let pct = total > 0 ? Int((Double(done) / Double(total)) * 100) : 0
                                Text("Descargando \(pct)%")
                                    .foregroundStyle(accent)
                                    .font(.caption.weight(.semibold))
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
                                .font(.caption.weight(.semibold))
                            }
                        }
                    }

                    Toggle("Saltar silencios", isOn: $player.skipSilenceEnabled)
                    Toggle("Reproducción automática", isOn: $player.autoplayEnabled)
                }
                .listRowBackground(colors.surface)
            }
            .scrollContentBackground(.hidden)
            .background(colors.background.ignoresSafeArea())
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
            Section {
                Toggle("Activar ecualizador", isOn: $settings.enabled)
                Picker("Modo", selection: $settings.tabMode) {
                    ForEach(EqualizerTabMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }
            .listRowBackground(colors.surface)

            if settings.tabMode == .manual {
                Section("Preajustes (\(settings.matchingPreset.displayName))") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(EqualizerPreset.allCases.filter { $0 != .custom }) { preset in
                                let selected = settings.matchingPreset == preset
                                Button(preset.displayName) {
                                    settings.applyPreset(preset)
                                }
                                .audenFont(.labelMedium)
                                .foregroundStyle(selected ? .white : colors.onBackground)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(selected ? accent : colors.surfaceVariant, in: Capsule())
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .listRowBackground(colors.surface)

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
                        }
                    }
                }
                .listRowBackground(colors.surface)
            } else {
                Section("Tono") {
                    Stepper("Calidez / Brillo: \(settings.toneX)", value: $settings.toneX, in: -EqLayout.toneSteps...EqLayout.toneSteps)
                    Stepper("Contorno medios: \(settings.toneY)", value: $settings.toneY, in: -EqLayout.toneSteps...EqLayout.toneSteps)
                    Toggle("Rango enfocado (Q alto)", isOn: $settings.toneFocused)
                }
                .listRowBackground(colors.surface)
            }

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
        .scrollContentBackground(.hidden)
        .background(colors.background.ignoresSafeArea())
        .navigationTitle("Ecualizador")
        .onChange(of: settings.enabled) { _ in onCurveChanged() }
        .onChange(of: settings.tabMode) { _ in onCurveChanged() }
        .onChange(of: settings.bandsDb) { _ in onCurveChanged() }
        .onChange(of: settings.toneX) { _ in onCurveChanged() }
        .onChange(of: settings.toneY) { _ in onCurveChanged() }
        .onChange(of: settings.toneFocused) { _ in onCurveChanged() }
        .onChange(of: settings.balance) { _ in onCurveChanged() }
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

private struct StarBurstOverlay: View {
    let trigger: Int
    @State private var burstProgress: CGFloat = 0
    @State private var burstOpacity: Double = 0

    var body: some View {
        ZStack {
            ForEach(0..<6, id: \.self) { idx in
                let angle = Double(idx) * (.pi / 3.0)
                Circle()
                    .fill(Color(rgb: 0xFFD60A))
                    .frame(width: 4, height: 4)
                    .offset(
                        x: cos(angle) * (6 + 13 * burstProgress),
                        y: sin(angle) * (6 + 13 * burstProgress)
                    )
                    .scaleEffect(max(0.2, 1.15 - burstProgress * 0.65))
                    .opacity(burstOpacity)
            }
        }
        .allowsHitTesting(false)
        .onChange(of: trigger) { value in
            guard value > 0 else { return }
            burstProgress = 0
            burstOpacity = 1.0
            withAnimation(.easeOut(duration: 0.45)) {
                burstProgress = 1.0
                burstOpacity = 0.0
            }
        }
    }
}
