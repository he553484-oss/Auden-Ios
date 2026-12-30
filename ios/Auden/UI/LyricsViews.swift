// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).
// Word-synced lyrics animation inspired by am-lyrics / BitChord.

import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Row Press Style

private struct LyricRowPressStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.968 : 1.0)
            .opacity(configuration.isPressed ? 0.82 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82), value: configuration.isPressed)
    }
}

// MARK: - Synced Lyrics Panel

public struct SyncedLyricsPanelView: View {
    let player: AudioPlayerEngine
    @ObservedObject var lyrics: ActiveLyricsController
    @ObservedObject var preferences: LyricsPreferences
    let palette: ArtworkPalette
    let reduceMotion: Bool
    let artworkImage: UIImage?
    let blurredImage: UIImage?
    let reactiveBackdrop: Bool
    @Binding private var immersiveChromeHidden: Bool

    @State private var showProviders = false
    @State private var showOffset = false
    @State private var showSourcesSettings = false
    @State private var showFileImporter = false
    @State private var showShareSheet = false
    @State private var showSingPanel = false
    @State private var isScrubbingSing = false
    @State private var singAutoCollapseTask: Task<Void, Never>?
    @State private var shareInitialLineIndex: Int?
    @State private var suppressNextTap = false
    @State private var userPausedAutoScroll = false
    @State private var autoResumeTask: Task<Void, Never>?
    @State private var idleChromeTask: Task<Void, Never>?
    @State private var lastScrolledLineId: Int?
    @State private var isPlaying: Bool = false
    @State private var pausedPositionMs: Int64 = 0
    @State private var lastSubjectPosMs: Int64 = -1
    @StateObject private var focusDriver = LyricFocusDriver()

    @MainActor
    public init(
        player: AudioPlayerEngine? = nil,
        lyrics: ActiveLyricsController? = nil,
        preferences: LyricsPreferences? = nil,
        palette: ArtworkPalette,
        reduceMotion: Bool = false,
        artworkImage: UIImage? = nil,
        blurredImage: UIImage? = nil,
        reactiveBackdrop: Bool = true,
        immersiveChromeHidden: Binding<Bool> = .constant(false)
    ) {
        self.player = player ?? AudioPlayerEngine.shared
        self.lyrics = lyrics ?? ActiveLyricsController.shared
        self.preferences = preferences ?? LyricsPreferences.shared
        self.palette = palette
        self.reduceMotion = reduceMotion
        self.artworkImage = artworkImage
        self.blurredImage = blurredImage
        self.reactiveBackdrop = reactiveBackdrop
        self._immersiveChromeHidden = immersiveChromeHidden
    }

    private var hasSyncedTiming: Bool {
        lyrics.lines.contains { $0.timeMs > 0 }
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            contentBody
                .simultaneousGesture(
                    TapGesture()
                        .onEnded {
                            if showSingPanel {
                                singAutoCollapseTask?.cancel()
                                withAnimation(reduceMotion ? nil : .audenSnappySpring) {
                                    showSingPanel = false
                                }
                                return
                            }
                            if immersiveChromeHidden {
                                revealImmersiveChrome()
                            } else {
                                resetImmersiveTimer()
                            }
                        }
                )

            if showSingPanel {
                AppleMusicSingVerticalBar(
                    player: player,
                    accent: palette.accent,
                    reduceMotion: reduceMotion,
                    onInteractionChanged: { dragging in
                        isScrubbingSing = dragging
                        if dragging {
                            singAutoCollapseTask?.cancel()
                            idleChromeTask?.cancel()
                        } else {
                            scheduleSingAutoCollapse()
                            resetImmersiveTimer()
                        }
                    }
                ) {
                    singAutoCollapseTask?.cancel()
                    withAnimation(reduceMotion ? nil : .audenSnappySpring) {
                        showSingPanel = false
                    }
                }
                .padding(.trailing, 8)
                .padding(.bottom, 58)
                .transition(
                    reduceMotion
                        ? .identity
                        : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.90, anchor: .bottomTrailing))
                )
                .zIndex(5)
            }

            HStack(spacing: 8) {
                if lyrics.isAudioAligning {
                    HStack(spacing: 6) {
                        ProgressView()
                            .scaleEffect(0.72)
                            .tint(.white)
                        Text("Sincronizando audio…")
                            .audenFont(.labelMedium)
                            .foregroundStyle(.white.opacity(0.92))
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .audenGlass(in: Capsule(), interactive: false, solidFill: Color.white.opacity(0.16))
                    .audenSpecularRim(cornerRadius: 20, opacity: 0.18)
                    .transition(.scale(scale: 0.88).combined(with: .opacity))
                } else if !lyrics.isNativeWordSynced && lyrics.isAudioAligned && !userPausedAutoScroll {
                    HStack(spacing: 5) {
                        Image(systemName: "waveform.and.mic")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Sync IA")
                            .audenFont(.labelMedium)
                    }
                    .foregroundStyle(.white.opacity(0.88))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .audenGlass(in: Capsule(), interactive: false, solidFill: Color.white.opacity(0.14))
                    .audenSpecularRim(cornerRadius: 20, opacity: 0.16)
                    .transition(.scale(scale: 0.88).combined(with: .opacity))
                }

                if userPausedAutoScroll && hasSyncedTiming {
                    Button {
                        AudenHaptics.light()
                        autoResumeTask?.cancel()
                        userPausedAutoScroll = false
                        lastScrolledLineId = nil
                        revealImmersiveChrome()
                    } label: {
                        Label("Sincronizar", systemImage: "arrow.up.arrow.down.circle.fill")
                            .audenFont(.labelMedium)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .audenGlass(in: Capsule(), interactive: true, solidFill: Color.white.opacity(0.18))
                            .audenSpecularRim(cornerRadius: 20, opacity: 0.22)
                    }
                    .buttonStyle(AudenIconBounceButtonStyle(pressedScale: 0.94))
                    .transition(.scale(scale: 0.88).combined(with: .opacity))
                }

                AppleMusicSingButton(
                    player: player,
                    isPanelOpen: showSingPanel,
                    compact: true,
                    reduceMotion: reduceMotion
                ) {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84)) {
                        if !player.singEnabled {
                            player.toggleSingMode()
                            showSingPanel = true
                            scheduleSingAutoCollapse()
                        } else if !showSingPanel {
                            showSingPanel = true
                            scheduleSingAutoCollapse()
                        } else {
                            singAutoCollapseTask?.cancel()
                            player.toggleSingMode()
                            showSingPanel = false
                        }
                    }
                    resetImmersiveTimer()
                }
                .audenGlass(in: Circle(), interactive: true, solidFill: Color.white.opacity(0.16))

                floatingControlsMenuButton
            }
            .padding(.trailing, 8)
            .padding(.bottom, 8)
            .opacity(immersiveChromeHidden && !showSingPanel ? 0 : 1)
            .scaleEffect(immersiveChromeHidden && !showSingPanel ? 0.86 : 1.0)
            .allowsHitTesting(!immersiveChromeHidden || showSingPanel)
            .animation(reduceMotion ? nil : .audenInteractiveSpring, value: lyrics.isAudioAligning)
            .animation(reduceMotion ? nil : .audenInteractiveSpring, value: lyrics.isAudioAligned)
            .animation(reduceMotion ? nil : .audenInteractiveSpring, value: userPausedAutoScroll)
            .animation(reduceMotion ? nil : .audenMorphSpring, value: immersiveChromeHidden)
            .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84), value: showSingPanel)
        }
        .onAppear {
            let nowPlaying = player.isPlaying
            isPlaying = nowPlaying
            pausedPositionMs = player.livePositionMs()
            lastSubjectPosMs = pausedPositionMs
            syncFocusDriver(isPlaying: nowPlaying, visible: true)
            resetImmersiveTimer()
        }
        .onDisappear {
            autoResumeTask?.cancel()
            idleChromeTask?.cancel()
            singAutoCollapseTask?.cancel()
            immersiveChromeHidden = false
            focusDriver.stop()
        }
        .onReceive(player.$playbackState) { state in
            let nowPlaying = (state == .playing)
            if isPlaying != nowPlaying {
                isPlaying = nowPlaying
            }
            if !nowPlaying {
                pausedPositionMs = player.livePositionMs()
                revealImmersiveChrome()
            } else {
                resetImmersiveTimer()
            }
            syncFocusDriver(isPlaying: nowPlaying, visible: true)
        }
        .onReceive(player.positionSubject) { time in
            let ms = Int64((time * 1000.0).rounded())
            if !isPlaying {
                pausedPositionMs = ms
                focusDriver.syncNow()
            } else if abs(ms - lastSubjectPosMs) > 600 {
                focusDriver.syncNow()
            }
            lastSubjectPosMs = ms
        }
        .onReceive(lyrics.$lines) { incomingLines in
            pausedPositionMs = player.livePositionMs()
            lastScrolledLineId = nil
            syncFocusDriver(isPlaying: isPlaying, visible: true, overrideLines: incomingLines)
            resetImmersiveTimer()
        }
        .onChange(of: lyrics.effectiveOffsetMs) { _ in
            pausedPositionMs = player.livePositionMs()
            syncFocusDriver(isPlaying: isPlaying, visible: true)
            revealImmersiveChrome()
        }
        .onChange(of: showProviders) { open in if !open { resetImmersiveTimer() } else { idleChromeTask?.cancel() } }
        .onChange(of: showOffset) { open in if !open { resetImmersiveTimer() } else { idleChromeTask?.cancel() } }
        .onChange(of: showSourcesSettings) { open in if !open { resetImmersiveTimer() } else { idleChromeTask?.cancel() } }
        .onChange(of: showFileImporter) { open in if !open { resetImmersiveTimer() } else { idleChromeTask?.cancel() } }
        .onChange(of: showShareSheet) { open in if !open { resetImmersiveTimer() } else { idleChromeTask?.cancel() } }
        .sheet(isPresented: $showProviders) {
            LyricsProviderSheet(lyrics: lyrics, preferences: preferences, accent: palette.accent)
                .presentationDetents([.medium, .large])
                .audenSheetStyle()
        }
        .sheet(isPresented: $showOffset) {
            LyricsOffsetSheet(lyrics: lyrics, preferences: preferences, accent: palette.accent)
                .audenSheetStyle()
        }
        .sheet(isPresented: $showSourcesSettings) {
            LyricsSourcesSettingsSheet(preferences: preferences, accent: palette.accent)
                .audenSheetStyle()
        }
        .sheet(isPresented: $showFileImporter) {
            LyricsFilePicker { url in
                lyrics.importLyricsFile(url: url)
            }
            .audenSheetStyle()
        }
        .sheet(isPresented: $showShareSheet) {
            if let song = player.currentSong {
                LyricsShareSheetView(
                    song: song,
                    lines: lyrics.lines,
                    initialLineIndex: shareInitialLineIndex,
                    palette: palette,
                    artworkImage: artworkImage,
                    blurredImage: blurredImage
                )
                .audenSheetStyle()
            }
        }
    }

    private func revealImmersiveChrome() {
        if immersiveChromeHidden {
            withAnimation(reduceMotion ? nil : .spring(response: 0.40, dampingFraction: 0.86)) {
                immersiveChromeHidden = false
            }
        }
        resetImmersiveTimer()
    }

    private func scheduleSingAutoCollapse() {
        singAutoCollapseTask?.cancel()
        singAutoCollapseTask = Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard showSingPanel && !isScrubbingSing else { return }
                withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) {
                    showSingPanel = false
                }
            }
        }
    }

    private func resetImmersiveTimer() {
        idleChromeTask?.cancel()
        let canAutoHide = isPlaying
            && hasSyncedTiming
            && !userPausedAutoScroll
            && !showProviders
            && !showOffset
            && !showSourcesSettings
            && !showFileImporter
            && !showShareSheet
            && !showSingPanel
            && !isScrubbingSing
        guard canAutoHide else {
            if immersiveChromeHidden && !isPlaying {
                withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)) {
                    immersiveChromeHidden = false
                }
            }
            return
        }
        idleChromeTask = Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard isPlaying && hasSyncedTiming && !userPausedAutoScroll && !showSingPanel && !isScrubbingSing else { return }
                withAnimation(reduceMotion ? nil : .spring(response: 0.52, dampingFraction: 0.88)) {
                    immersiveChromeHidden = true
                }
            }
        }
    }

    private func syncFocusDriver(isPlaying: Bool, visible: Bool, overrideLines: [LyricLine]? = nil) {
        focusDriver.configure(
            player: player,
            lines: overrideLines ?? lyrics.lines,
            offsetMs: Int64(lyrics.effectiveOffsetMs),
            isPlaying: isPlaying,
            isVisible: visible
        )
    }

    private func scheduleAutoScrollResume() {
        autoResumeTask?.cancel()
        autoResumeTask = Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(reduceMotion ? nil : .timingCurve(0.41, 0, 0.12, 0.99, duration: 0.42)) {
                    userPausedAutoScroll = false
                    lastScrolledLineId = nil
                }
                resetImmersiveTimer()
            }
        }
    }

    private var edgeFadeMask: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0.0),
                .init(color: .black, location: 0.08),
                .init(color: .black, location: 0.80),
                .init(color: .clear, location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    @ViewBuilder
    private var contentBody: some View {
        if lyrics.isLoading && lyrics.lines.isEmpty {
            LyricsSkeletonView(baseColor: palette.onBackground, reduceMotion: reduceMotion)
                .mask(edgeFadeMask)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if lyrics.lines.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "quote.bubble")
                    .font(.system(size: 38))
                    .foregroundStyle(palette.onBackgroundVariant.opacity(0.75))
                Text(lyrics.statusError ?? "Sin letras disponibles")
                    .audenFont(.titleMedium)
                    .foregroundStyle(palette.onBackground)
                    .multilineTextAlignment(.center)

                HStack(spacing: 10) {
                    Button("Elegir proveedor") {
                        showProviders = true
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.accent)

                    Button("Cargar .lrc/.ttml") {
                        showFileImporter = true
                    }
                    .buttonStyle(.bordered)
                    .tint(palette.onBackground)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if hasSyncedTiming {
            let lines = lyrics.lines
            let activeRows = focusDriver.activeRows
            let focusIndex = activeRows.first
            let hasDuet = lines.contains { $0.alignment == .end }

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        Color.clear.frame(height: 22)
                        ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                            let isActive = activeRows.contains(idx)
                            let isPast = focusIndex.map { idx < $0 } ?? false
                            let distance = focusIndex.map { abs(idx - $0) } ?? 0

                            Button {
                                if suppressNextTap {
                                    suppressNextTap = false
                                    return
                                }
                                AudenHaptics.light()
                                autoResumeTask?.cancel()
                                userPausedAutoScroll = false
                                lastScrolledLineId = nil
                                let targetMs = max(Int64(0), line.timeMs - Int64(lyrics.effectiveOffsetMs))
                                player.seek(to: Double(targetMs) / 1000.0)
                                pausedPositionMs = targetMs
                                focusDriver.syncNow()
                                revealImmersiveChrome()
                            } label: {
                                syncedLineRow(
                                    line: line,
                                    allLines: lines,
                                    isActive: isActive,
                                    isPast: isPast,
                                    distance: distance,
                                    hasDuet: hasDuet
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(LyricRowPressStyle(reduceMotion: reduceMotion))
                            .simultaneousGesture(
                                LongPressGesture(minimumDuration: 0.45)
                                    .onEnded { _ in
                                        suppressNextTap = true
                                        AudenHaptics.medium()
                                        revealImmersiveChrome()
                                        shareInitialLineIndex = idx
                                        showShareSheet = true
                                        Task { @MainActor in
                                            try? await Task.sleep(nanoseconds: 300_000_000)
                                            suppressNextTap = false
                                        }
                                    }
                            )
                            .id(idx)
                        }
                        Color.clear.frame(height: 140)
                    }
                    .padding(.horizontal, 2)
                }
                .mask(edgeFadeMask)
                .simultaneousGesture(
                    DragGesture()
                        .onChanged { _ in
                            if !userPausedAutoScroll {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)) {
                                    userPausedAutoScroll = true
                                }
                            }
                            revealImmersiveChrome()
                            scheduleAutoScrollResume()
                        }
                        .onEnded { _ in
                            scheduleAutoScrollResume()
                        }
                )
                .onChange(of: focusDriver.scrollTarget) { target in
                    guard let target, !userPausedAutoScroll, lastScrolledLineId != target else { return }
                    lastScrolledLineId = target
                    withAnimation(reduceMotion ? nil : .timingCurve(0.41, 0, 0.12, 0.99, duration: 0.42)) {
                        proxy.scrollTo(target, anchor: UnitPoint(x: 0.5, y: 0.30))
                    }
                }
                .onChange(of: userPausedAutoScroll) { paused in
                    guard !paused, let target = focusDriver.scrollTarget else { return }
                    lastScrolledLineId = target
                    withAnimation(reduceMotion ? nil : .timingCurve(0.41, 0, 0.12, 0.99, duration: 0.42)) {
                        proxy.scrollTo(target, anchor: UnitPoint(x: 0.5, y: 0.30))
                    }
                }
                .onAppear {
                    if let initial = focusDriver.scrollTarget {
                        lastScrolledLineId = initial
                        proxy.scrollTo(initial, anchor: UnitPoint(x: 0.5, y: 0.30))
                    }
                }
            }
        } else {
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { idx, line in
                        if line.isGap {
                            Color.clear.frame(height: 10)
                        } else if isGeniusSectionHeader(line.text) {
                            Text(line.text)
                                .audenFont(.labelMedium).fontWeight(.bold)
                                .foregroundStyle(palette.accent)
                                .padding(.top, 8)
                        } else {
                            Text(line.text)
                                .font(.system(size: 32, weight: .bold))
                                .lineSpacing(4)
                                .foregroundStyle(palette.onBackground.opacity(0.92))
                                .fixedSize(horizontal: false, vertical: true)
                                .contentShape(Rectangle())
                                .onLongPressGesture(minimumDuration: 0.45) {
                                    AudenHaptics.medium()
                                    shareInitialLineIndex = idx
                                    showShareSheet = true
                                }
                        }
                    }
                }
                .padding(.vertical, 20)
                .padding(.horizontal, 8)
            }
            .mask(edgeFadeMask)
        }
    }

    private static let falloffAlphaPhone: [Double] = [1.0, 0.50, 0.34, 0.22, 0.14, 0.09]
    private static let falloffBlur: [CGFloat] = [0.0, 1.5, 2.8, 4.0]

    @ViewBuilder
    private func syncedLineRow(
        line: LyricLine,
        allLines: [LyricLine],
        isActive: Bool,
        isPast: Bool,
        distance: Int,
        hasDuet: Bool
    ) -> some View {
        let isRight = line.alignment == .end
        let hAlign: HorizontalAlignment = isRight ? .trailing : .leading
        let frameAlign: Alignment = isRight ? .trailing : .leading
        let lyricAnim: Animation? = reduceMotion ? nil : .timingCurve(0.41, 0, 0.12, 0.99, duration: 0.40)

        if line.isGap {
            let nextIdx = (allLines.firstIndex(where: { $0.id == line.id }) ?? 0) + 1
            let gapEndMs = nextIdx < allLines.count ? allLines[nextIdx].timeMs : (line.timeMs + 4_000)
            let gapDuration = Float(max(1, gapEndMs - line.timeMs))
            ZStack(alignment: frameAlign) {
                if isActive {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlaying)) { _ in
                        let pos = player.livePositionMs() + Int64(lyrics.effectiveOffsetMs)
                        let progress = Float(max(0, pos - line.timeMs)) / gapDuration
                        InstrumentalDotsView(
                            progress: progress,
                            color: palette.onBackground,
                            videoId: player.currentSong?.videoId,
                            reactive: reactiveBackdrop,
                            timeSec: TimeInterval(pos) / 1000.0
                        )
                        .padding(.horizontal, 8)
                    }
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36, alignment: frameAlign)
            .animation(lyricAnim, value: isActive)
        } else {
            let rowAlpha: Double = userPausedAutoScroll
                ? (isActive ? 1.0 : 0.80)
                : Self.falloffAlphaPhone[min(distance, Self.falloffAlphaPhone.count - 1)]
            let rowBlur: CGFloat = (reduceMotion || userPausedAutoScroll || isActive || distance >= Self.falloffBlur.count)
                ? 0
                : Self.falloffBlur[distance]
            let rowScale: CGFloat = isActive ? 1.0 : 0.975

            rowBody(
                line: line,
                isActive: isActive,
                isPast: isPast,
                distance: distance,
                hAlign: hAlign,
                isRight: isRight
            )
            .padding(.leading, (hasDuet && isRight) ? 44 : 0)
            .padding(.trailing, (hasDuet && !isRight) ? 44 : 0)
            .frame(maxWidth: .infinity, alignment: frameAlign)
            .opacity(rowAlpha)
            .scaleEffect(rowScale, anchor: isRight ? .trailing : .leading)
            .offset(y: isActive && !reduceMotion ? -2.5 : 0)
            .blur(radius: rowBlur)
            .animation(lyricAnim, value: isActive)
            .animation(lyricAnim, value: distance)
            .animation(lyricAnim, value: userPausedAutoScroll)
            .animation(lyricAnim, value: lyrics.isAudioAligned)
        }
    }

    @ViewBuilder
    private func rowBody(
        line: LyricLine,
        isActive: Bool,
        isPast: Bool,
        distance: Int,
        hAlign: HorizontalAlignment,
        isRight: Bool
    ) -> some View {
        let offset = Int64(lyrics.effectiveOffsetMs)
        let nearFocus = isActive || distance <= 2

        VStack(alignment: hAlign, spacing: 6) {
            if line.isWordSynced {
                SweptLyricCanvasView(
                    line: line,
                    player: player,
                    textColor: palette.onBackground,
                    accentGlow: palette.accent,
                    alignment: hAlign,
                    fontSize: 32,
                    offsetMs: offset,
                    isActive: isActive,
                    isPast: isPast,
                    isPlaying: isPlaying,
                    pausedPositionMs: pausedPositionMs,
                    reduceMotion: reduceMotion,
                    isNearFocus: nearFocus
                )
            } else {
                let litAlpha: Double = (isActive || isPast) ? 1.0 : 0.44
                Text(line.text)
                    .font(.system(size: 32, weight: .bold))
                    .lineSpacing(4)
                    .foregroundStyle(palette.onBackground.opacity(litAlpha))
                    .multilineTextAlignment(isRight ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
            }

            if let bg = line.background {
                if bg.isWordSynced {
                    SweptLyricCanvasView(
                        line: bg,
                        player: player,
                        textColor: palette.onBackground.opacity(0.76),
                        accentGlow: palette.accent,
                        alignment: hAlign,
                        fontSize: 22,
                        offsetMs: offset,
                        isActive: isActive,
                        isPast: isPast,
                        isPlaying: isPlaying,
                        pausedPositionMs: pausedPositionMs,
                        reduceMotion: reduceMotion,
                        isNearFocus: nearFocus
                    )
                } else {
                    Text(bg.text)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(palette.onBackground.opacity((isActive || isPast) ? 0.72 : 0.42))
                        .multilineTextAlignment(isRight ? .trailing : .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 8)
                }
            }
        }
    }

    private var syncBadgeInfo: (label: String, icon: String, tint: Color)? {
        guard hasSyncedTiming else { return nil }
        if lyrics.isNativeWordSynced {
            return ("Sincronía: Sílaba", "waveform.path.ecg", palette.accent)
        } else if lyrics.isAudioAligned {
            return ("Sincronía: Auto · Audio", "waveform.badge.magnifyingglass", .green)
        } else if lyrics.isAutoEstimated {
            return ("Sincronía: Auto · Ritmo", "sparkles", .orange)
        } else {
            return ("Sincronía: Línea", "text.alignleft", palette.onBackgroundVariant)
        }
    }

    /// Single compact floating circular glass controls button (IMG_1373) replacing cluttered bottom bar over lyrics.
    private var floatingControlsMenuButton: some View {
        Menu {
            if let badge = syncBadgeInfo {
                Label(badge.label, systemImage: badge.icon)
            }
            Divider()
            Button {
                AudenHaptics.light()
                showProviders = true
            } label: {
                Label("Proveedor: \(lyrics.currentSource?.label ?? "Auto")", systemImage: "text.bubble")
            }

            let offsetSec = Double(lyrics.effectiveOffsetMs) / 1000.0
            let offsetLabel = lyrics.effectiveOffsetMs == 0 ? "Sincronía (0.0 s)" : String(format: "Sincronía (%+.1f s)", offsetSec)
            Button {
                AudenHaptics.light()
                showOffset = true
            } label: {
                Label(offsetLabel, systemImage: "timer")
            }

            if !lyrics.isNativeWordSynced && player.currentSong != nil {
                Button {
                    AudenHaptics.light()
                    lyrics.resyncWithAudio(force: true)
                } label: {
                    Label("Re-sincronizar con audio", systemImage: "waveform.and.magnifyingglass")
                }
            }

            if !lyrics.lines.isEmpty && player.currentSong != nil {
                Button {
                    AudenHaptics.light()
                    shareInitialLineIndex = focusDriver.activeRows.first
                    showShareSheet = true
                } label: {
                    Label("Compartir letra", systemImage: "square.and.arrow.up")
                }
            }

            Divider()

            Button {
                AudenHaptics.light()
                showFileImporter = true
            } label: {
                Label("Importar .lrc / .ttml", systemImage: "doc.badge.plus")
            }

            Button {
                AudenHaptics.light()
                showSourcesSettings = true
            } label: {
                Label("Configurar fuentes de letras", systemImage: "slider.horizontal.3")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .audenGlass(in: Circle(), interactive: true, solidFill: Color.white.opacity(0.18))
                .audenSpecularRim(cornerRadius: 22, opacity: 0.22)
        }
        .buttonStyle(AudenAppleHighlightButtonStyle())
        .accessibilityLabel("Controles de letras")
    }
}

// MARK: - Instrumental Break Indicator

private struct InstrumentalDotsView: View {
    let progress: Float
    let color: Color
    var videoId: String? = nil
    var reactive: Bool = true
    var timeSec: TimeInterval = 0

    var body: some View {
        let clamped = max(0, min(1, progress))
        let fadeIn: Double = clamped < 0.08 ? Double(clamped / 0.08) : 1.0
        let snap: AudioEnergySnapshot = reactive
            ? AudioReactivityMonitor.shared.sample(videoId: videoId, atSeconds: timeSec, isPlaying: true, enabled: true)
            : .idle
        let finishPop: CGFloat = clamped > 0.88
            ? CGFloat(1.0 + sin(Double((clamped - 0.88) / 0.12) * .pi) * 0.24)
            : 1.0
        let beatScale = CGFloat(1.0 + snap.beatPulse * 0.14)

        HStack(spacing: 9) {
            ForEach(0..<3, id: \.self) { idx in
                let phase = Double(clamped) * 3.0 - Double(idx) * 0.36
                let wave = max(0.0, sin(max(0.0, min(1.0, phase)) * .pi))
                let bandBoost: Double = idx == 0 ? Double(snap.bass) : (idx == 1 ? Double(snap.mid) : Double(snap.treble))
                let breath = (0.34 + 0.66 * wave) * fadeIn * (0.88 + bandBoost * 0.22)
                Circle()
                    .fill(color.opacity(min(1.0, breath)))
                    .frame(width: 11, height: 11)
                    .scaleEffect((0.80 + CGFloat(wave) * 0.38) * finishPop * beatScale)
                    .offset(y: CGFloat(-wave * 3.8))
                    .shadow(color: color.opacity(0.24 * wave), radius: 5)
            }
        }
    }
}

private struct LyricsSkeletonView: View {
    let baseColor: Color
    let reduceMotion: Bool

    @State private var pulse = false

    private static let blocks: [[CGFloat]] = [
        [0.97, 0.54],
        [0.92, 0.99, 0.41],
        [0.68],
        [0.95, 0.73],
        [0.89, 0.96, 0.37]
    ]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 28) {
                ForEach(Array(Self.blocks.enumerated()), id: \.offset) { blockIdx, lines in
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { lineIdx, widthFraction in
                            GeometryReader { geo in
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(baseColor.opacity(reduceMotion ? 0.16 : (pulse ? 0.24 : 0.11)))
                                    .frame(width: max(48, geo.size.width * widthFraction), height: 26)
                            }
                            .frame(height: 26)
                            .animation(
                                reduceMotion
                                    ? nil
                                    : .easeInOut(duration: 1.05)
                                        .repeatForever(autoreverses: true)
                                        .delay(Double(blockIdx * 3 + lineIdx) * 0.055),
                                value: pulse
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 36)
        }
        .onAppear {
            guard !reduceMotion else { return }
            pulse = true
        }
    }
}

// MARK: - Provider Chooser Sheet

public struct LyricsProviderSheet: View {
    @ObservedObject var lyrics: ActiveLyricsController
    @ObservedObject var preferences: LyricsPreferences
    public var colors: AppThemeColors?
    public var accent: Color?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    public init(
        lyrics: ActiveLyricsController,
        preferences: LyricsPreferences,
        colors: AppThemeColors? = nil,
        accent: Color? = nil
    ) {
        self.lyrics = lyrics
        self.preferences = preferences
        self.colors = colors
        self.accent = accent
    }

    private var resolvedColors: AppThemeColors { colors ?? .resolve(isDark: colorScheme == .dark) }
    private var resolvedAccent: Color { accent ?? .accentColor }

    public var body: some View {
        NavigationStack {
            List {
                ForEach(Array(LyricsSource.ordered(preferences.sourceOrder).enumerated()), id: \.element.id) { idx, source in
                    let state = lyrics.providerStates[source] ?? .notFetched
                    let isCurrent = lyrics.currentSource == source
                    let isStored = lyrics.storedProviders.contains(source)
                    let isDownloading = lyrics.downloadingProviders.contains(source)

                    HStack(spacing: 12) {
                        Button {
                            AudenHaptics.selection()
                            withAnimation(.audenSnappySpring) {
                                lyrics.selectProvider(source)
                            }
                            if state == .found { dismiss() }
                        } label: {
                            HStack(spacing: 12) {
                                stateBadge(state: state, isCurrent: isCurrent)
                                    .animation(.audenSnappySpring, value: isCurrent)
                                    .animation(.audenSnappySpring, value: state)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(source.label)
                                        .audenFont(.titleMedium)
                                        .foregroundStyle(resolvedColors.onBackground)
                                    Text(source.detail)
                                        .audenFont(.labelSmall)
                                        .foregroundStyle(resolvedColors.onSurfaceVariant)
                                        .lineLimit(2)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(AudenRowPressStyle())

                        if isDownloading {
                            ProgressView()
                                .frame(width: 28, height: 28)
                                .transition(.scale.combined(with: .opacity))
                        } else if isStored {
                            Button(role: .destructive) {
                                AudenHaptics.light()
                                withAnimation(.audenBouncySpring) {
                                    lyrics.removeStoredProvider(source)
                                }
                            } label: {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                    .font(.title3)
                                    .audenSymbolReplace()
                            }
                            .buttonStyle(AudenIconBounceButtonStyle())
                            .accessibilityLabel("Eliminar letra guardada de \(source.label)")
                        } else {
                            Button {
                                AudenHaptics.light()
                                withAnimation(.audenBouncySpring) {
                                    lyrics.downloadProvider(source)
                                }
                            } label: {
                                Image(systemName: "arrow.down.circle")
                                    .foregroundStyle(resolvedColors.onSurfaceVariant)
                                    .font(.title3)
                                    .audenSymbolReplace()
                            }
                            .buttonStyle(AudenIconBounceButtonStyle())
                            .accessibilityLabel("Guardar letra de \(source.label)")
                        }
                    }
                    .padding(.vertical, 4)
                    .animation(.audenBouncySpring, value: isStored)
                    .animation(.audenSnappySpring, value: isDownloading)
                    .audenStaggeredAppear(index: idx, offsetY: 8)
                    .listRowBackground(resolvedColors.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(resolvedColors.background.ignoresSafeArea())
            .tint(resolvedAccent)
            .navigationTitle("Proveedor de letras")
            .navigationBarTitleDisplayMode(.inline)
            .audenSoftScrollEdge()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Recargar") {
                        AudenHaptics.light()
                        lyrics.refresh(forceNetwork: true)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Listo") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func stateBadge(state: LyricsProviderState, isCurrent: Bool) -> some View {
        if isCurrent {
            Image(systemName: "checkmark")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(resolvedAccent)
                .frame(width: 24)
                .transition(.scale.combined(with: .opacity))
        } else {
            switch state {
            case .fetching:
                ProgressView()
                    .frame(width: 24)
            case .found:
                Image(systemName: "waveform")
                    .font(.system(size: 14))
                    .foregroundStyle(.green)
                    .frame(width: 24)
            case .notFound:
                Image(systemName: "xmark")
                    .font(.system(size: 13))
                    .foregroundStyle(resolvedColors.onSurfaceVariant.opacity(0.6))
                    .frame(width: 24)
            case .notFetched:
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13))
                    .foregroundStyle(resolvedColors.onSurfaceVariant)
                    .frame(width: 24)
            }
        }
    }
}

// MARK: - Offset Sheet

public struct LyricsOffsetSheet: View {
    @ObservedObject var lyrics: ActiveLyricsController
    @ObservedObject var preferences: LyricsPreferences
    public var colors: AppThemeColors?
    public var accent: Color?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    public init(
        lyrics: ActiveLyricsController,
        preferences: LyricsPreferences,
        colors: AppThemeColors? = nil,
        accent: Color? = nil
    ) {
        self.lyrics = lyrics
        self.preferences = preferences
        self.colors = colors
        self.accent = accent
    }

    private var resolvedColors: AppThemeColors { colors ?? .resolve(isDark: colorScheme == .dark) }
    private var resolvedAccent: Color { accent ?? .accentColor }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 14) {
                        let offsetSec = Double(lyrics.effectiveOffsetMs) / 1000.0
                        Text(String(format: "%+.1f s (%d ms)", offsetSec, lyrics.effectiveOffsetMs))
                            .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(resolvedColors.onBackground)
                            .audenNumericTransition(value: lyrics.effectiveOffsetMs)
                            .frame(maxWidth: .infinity)

                        HStack(spacing: 8) {
                            stepButton(delta: -500, label: "-0.5s")
                            stepButton(delta: -100, label: "-0.1s")
                            Button {
                                AudenHaptics.selection()
                                withAnimation(.audenSnappySpring) {
                                    lyrics.setOffset(0)
                                }
                            } label: {
                                Text("0")
                                    .audenFont(.labelMedium).monospacedDigit()
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .foregroundStyle(lyrics.effectiveOffsetMs == 0 ? .white : resolvedColors.onBackground)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(
                                        Capsule().fill(lyrics.effectiveOffsetMs == 0 ? resolvedAccent : resolvedColors.surfaceVariant)
                                    )
                            }
                            .buttonStyle(AudenCardPressStyle())
                            .animation(.audenSnappySpring, value: lyrics.effectiveOffsetMs == 0)
                            stepButton(delta: 100, label: "+0.1s")
                            stepButton(delta: 500, label: "+0.5s")
                        }
                        .frame(maxWidth: .infinity)

                        Slider(
                            value: Binding(
                                get: { Double(lyrics.effectiveOffsetMs) },
                                set: { lyrics.setOffset(Int(($0 / 100.0).rounded() * 100)) }
                            ),
                            in: -5000...5000,
                            step: 100
                        )
                        .tint(resolvedAccent)
                    }
                    .padding(.vertical, 6)
                } header: {
                    Text("Desfase de tiempo")
                } footer: {
                    Text("Usa valores positivos si la letra aparece tarde, o negativos si se adelanta.")
                }
                .listRowBackground(resolvedColors.surface)

                Section {
                    Toggle(
                        "Solo para esta canción",
                        isOn: Binding(
                            get: { lyrics.isPerSongMode },
                            set: { lyrics.setPerSongOffsetMode($0) }
                        )
                    )
                } footer: {
                    Text("Si se desactiva, el desfase se aplica globalmente a toda tu biblioteca.")
                }
                .listRowBackground(resolvedColors.surface)
            }
            .scrollContentBackground(.hidden)
            .background(resolvedColors.background.ignoresSafeArea())
            .tint(resolvedAccent)
            .navigationTitle("Sincronización de letras")
            .navigationBarTitleDisplayMode(.inline)
            .audenSoftScrollEdge()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Listo") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func stepButton(delta: Int, label: String) -> some View {
        Button {
            AudenHaptics.selection()
            withAnimation(.audenSnappySpring) {
                lyrics.setOffset(max(-10_000, min(10_000, lyrics.effectiveOffsetMs + delta)))
            }
        } label: {
            Text(label)
                .audenFont(.labelMedium).monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(resolvedColors.onBackground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(resolvedColors.surfaceVariant, in: Capsule())
        }
        .buttonStyle(AudenCardPressStyle())
    }
}

// MARK: - Sources Priority & Preferences Sheet

public struct LyricsSourcesSettingsSheet: View {
    @ObservedObject var preferences: LyricsPreferences
    public var colors: AppThemeColors?
    public var accent: Color?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var isReordering = false

    public init(
        preferences: LyricsPreferences,
        colors: AppThemeColors? = nil,
        accent: Color? = nil
    ) {
        self.preferences = preferences
        self.colors = colors
        self.accent = accent
    }

    private var resolvedColors: AppThemeColors { colors ?? .resolve(isDark: colorScheme == .dark) }
    private var resolvedAccent: Color { accent ?? .accentColor }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Priorizar sincronización por palabra", isOn: $preferences.prioritizeSyllableSync)
                } footer: {
                    Text("Espera a proveedores con sílabas/palabras en vez de aceptar primero una letra línea por línea.")
                }
                .listRowBackground(resolvedColors.surface)

                Section {
                    ForEach(Array(preferences.sourceOrder.enumerated()), id: \.element.id) { idx, source in
                        HStack(spacing: 12) {
                            Button {
                                AudenHaptics.selection()
                                withAnimation(.audenBouncySpring) {
                                    preferences.toggleSource(source)
                                }
                            } label: {
                                Image(systemName: preferences.enabledSources.contains(source) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(preferences.enabledSources.contains(source) ? resolvedAccent : resolvedColors.onSurfaceVariant)
                                    .font(.title3)
                                    .audenSymbolReplace()
                            }
                            .buttonStyle(AudenIconBounceButtonStyle())
                            .accessibilityLabel(
                                preferences.enabledSources.contains(source)
                                    ? "Desactivar fuente \(source.label)"
                                    : "Activar fuente \(source.label)"
                            )

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(source.label)
                                        .audenFont(.titleMedium)
                                        .foregroundStyle(resolvedColors.onBackground)
                                    if source.wordSynced {
                                        Text("Palabra")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(resolvedAccent.opacity(0.18), in: Capsule())
                                    }
                                }
                                Text(source.detail)
                                    .audenFont(.labelSmall)
                                    .foregroundStyle(resolvedColors.onSurfaceVariant)
                            }
                        }
                        .audenStaggeredAppear(index: idx, offsetY: 8)
                        .deleteDisabled(true)
                    }
                    .onMove { indices, destination in
                        preferences.moveSources(from: indices, to: destination)
                    }
                } header: {
                    Text("Fuentes y prioridad")
                } footer: {
                    Text("Toca «Ordenar» arriba para cambiar la prioridad, o el círculo para activar proveedores.")
                }
                .listRowBackground(resolvedColors.surface)
            }
            .environment(\.editMode, .constant(isReordering ? .active : .inactive))
            .scrollContentBackground(.hidden)
            .background(resolvedColors.background.ignoresSafeArea())
            .tint(resolvedAccent)
            .navigationTitle("Fuentes de letras")
            .navigationBarTitleDisplayMode(.inline)
            .audenSoftScrollEdge()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(isReordering ? "Listo" : "Ordenar") {
                        AudenHaptics.selection()
                        withAnimation(.audenAppleSpring) {
                            isReordering.toggle()
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Listo") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Batch Progress Banner

public struct LyricsBatchProgressBanner: View {
    @ObservedObject var batch: LyricsBatchManager

    @MainActor
    public init(batch: LyricsBatchManager? = nil) {
        self.batch = batch ?? LyricsBatchManager.shared
    }

    public var body: some View {
        Group {
            if batch.isRunning {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "text.quote")
                        Text("Buscando letras: \(batch.batchTitle)")
                            .audenFont(.labelMedium).fontWeight(.semibold)
                            .lineLimit(1)
                        Spacer()
                        Text("\(batch.completedCount)/\(batch.totalCount) · \(batch.foundCount) enc.")
                            .audenFont(.labelSmall).monospacedDigit()
                            .foregroundStyle(.secondary)
                            .audenNumericTransition(value: batch.completedCount)
                        Button("Cancelar") {
                            AudenHaptics.light()
                            batch.cancel()
                        }
                        .audenFont(.labelSmall)
                        .accessibilityLabel("Cancelar búsqueda de letras en lote")
                    }
                    ProgressView(value: Double(batch.completedCount), total: Double(max(1, batch.totalCount)))
                        .animation(.linear(duration: 0.2), value: batch.completedCount)
                }
                .padding(12)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 16)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.audenAppleSpring, value: batch.isRunning)
    }
}

// MARK: - .lrc / .ttml Document Picker

public struct LyricsFilePicker: UIViewControllerRepresentable {
    public let onPick: (URL) -> Void

    public init(onPick: @escaping (URL) -> Void) {
        self.onPick = onPick
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    public func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        var types: [UTType] = [.plainText, .text, .xml]
        if let lrcType = UTType(filenameExtension: "lrc") { types.append(lrcType) }
        if let ttmlType = UTType(filenameExtension: "ttml") { types.append(ttmlType) }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    public func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    public final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }

        public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first {
                onPick(first)
            }
        }
    }
}
