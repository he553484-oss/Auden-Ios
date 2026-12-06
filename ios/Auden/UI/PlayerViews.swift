// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI

public struct NowPlayingSheetView: View {
    @ObservedObject var player: AudioPlayerEngine
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var sysReduceMotion

    @State private var isScrubbing = false
    @State private var scrubPosition: TimeInterval = 0
    @State private var dragDismissOffset: CGFloat = 0
    @State private var showLyrics = false
    @State private var showQueue = false
    @State private var showSleepTimer = false
    @State private var showAudioOptions = false
    @State private var showEqualizer = false
    @ObservedObject private var lyricsController = ActiveLyricsController.shared
    @ObservedObject private var lyricsPreferences = LyricsPreferences.shared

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
    private var displayedTime: TimeInterval { isScrubbing ? scrubPosition : player.currentTime }

    public var body: some View {
        ZStack {
            FullCoverBlurredBackdrop(
                image: artworkController.image,
                palette: palette,
                topBandLuminance: artworkController.seed?.topBandLuminance,
                isDark: isDark,
                reduceAnimation: effectiveReduceMotion
            )

            VStack(spacing: showLyrics ? 12 : 18) {
                Capsule()
                    .fill(palette.onBackgroundVariant.opacity(0.45))
                    .frame(width: 40, height: 5)
                    .padding(.top, 10)
                    .onTapGesture {
                        AudenHaptics.light()
                        dismiss()
                    }
                    .accessibilityLabel("Cerrar reproductor")
                    .accessibilityAddTraits(.isButton)

                if showLyrics {
                    HStack(spacing: 12) {
                        if let song = activeSong {
                            RemoteArtworkView(
                                urlString: song.artworkAt(120) ?? song.thumbnailUrl,
                                px: 120,
                                cornerRadius: 8
                            )
                            .frame(width: 44, height: 44)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(activeSong?.title ?? router.activeCoverPreset.title)
                                .audenFont(.titleMedium)
                                .foregroundStyle(palette.onBackground)
                                .lineLimit(1)
                            Text(activeSong?.artist ?? router.activeCoverPreset.artist)
                                .audenFont(.bodyMedium)
                                .foregroundStyle(palette.onBackgroundVariant)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                    .padding(.top, 4)

                    SyncedLyricsPanelView(
                        player: player,
                        lyrics: lyricsController,
                        preferences: lyricsPreferences,
                        palette: palette,
                        reduceMotion: effectiveReduceMotion
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Spacer(minLength: 4)

                    coverArtwork
                        .id(activeSong?.videoId ?? router.activeCoverPreset.rawValue)
                        .transition(effectiveReduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.94)))
                        .scaleEffect(player.isPlaying ? 1.0 : 0.92)
                        .animation(effectiveReduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.78), value: player.isPlaying)
                        .animation(effectiveReduceMotion ? nil : .easeInOut(duration: 0.32), value: activeSong?.videoId)
                        .gesture(
                            DragGesture(minimumDistance: 28)
                                .onEnded { value in
                                    if abs(value.translation.width) > abs(value.translation.height) * 1.4 {
                                        if value.translation.width < -52 {
                                            AudenHaptics.light()
                                            player.nextTrack()
                                        } else if value.translation.width > 52 {
                                            AudenHaptics.light()
                                            player.previousTrack()
                                        }
                                    }
                                }
                        )

                    VStack(alignment: .leading, spacing: 4) {
                        Text(activeSong?.title ?? router.activeCoverPreset.title)
                            .audenFont(.titleLarge)
                            .foregroundStyle(palette.onBackground)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Text(activeSong?.artist ?? router.activeCoverPreset.artist)
                            .audenFont(.bodyLarge)
                            .foregroundStyle(palette.onBackgroundVariant)
                            .lineLimit(1)

                        if let streamInfo = player.activeStreamInfo {
                            Text(streamInfo)
                                .audenFont(.labelSmall)
                                .foregroundStyle(palette.accent)
                                .padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                }

                scrubberSection

                transportControls

                secondaryActionBar

                if !showLyrics {
                    outputDeviceFooter
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .offset(y: dragDismissOffset)
        .gesture(
            DragGesture(minimumDistance: 24)
                .onChanged { value in
                    if !isScrubbing && value.translation.height > 0 && abs(value.translation.height) > abs(value.translation.width) * 1.2 {
                        dragDismissOffset = value.translation.height * 0.55
                    }
                }
                .onEnded { value in
                    if !isScrubbing && value.translation.height > 110 {
                        AudenHaptics.light()
                        dismiss()
                    } else {
                        withAnimation(effectiveReduceMotion ? nil : .audenGlassSpring) {
                            dragDismissOffset = 0
                        }
                    }
                }
        )
        .sheet(isPresented: $showQueue) {
            QueueSheetView(player: player)
                .environmentObject(theme)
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
            if let song = player.currentSong,
               let urlStr = song.artworkAt(Song.cardArtPx),
               let url = URL(string: urlStr) {
                artworkController.load(source: .remote(url))
            }
        }
    }

    @ViewBuilder
    private var coverArtwork: some View {
        if let song = activeSong {
            RemoteArtworkView(
                urlString: song.artworkAt(Song.playerArtPx) ?? song.thumbnailUrl,
                px: Song.playerArtPx,
                cornerRadius: 22
            )
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 320, maxHeight: 320)
            .shadow(color: .black.opacity(0.42), radius: 26, y: 14)
        } else {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: router.activeCoverPreset.gradientColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 320, maxHeight: 320)
                .overlay(
                    Image(systemName: "music.note")
                        .font(.system(size: 74, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                )
                .shadow(color: .black.opacity(0.42), radius: 26, y: 14)
        }
    }

    private var scrubberSection: some View {
        VStack(spacing: 6) {
            Slider(
                value: Binding(
                    get: { displayedTime },
                    set: { scrubPosition = $0 }
                ),
                in: 0...max(player.duration, 1),
                onEditingChanged: { editing in
                    isScrubbing = editing
                    if !editing {
                        player.seek(to: scrubPosition)
                    }
                }
            )
            .tint(palette.onBackground)

            HStack {
                Text(formatTime(displayedTime))
                Spacer()
                if player.playbackSpeed != 1.0 {
                    Text(String(format: "%.2gx", player.playbackSpeed))
                        .foregroundStyle(palette.accent)
                    Spacer()
                }
                Text("-" + formatTime(max(0, player.duration - displayedTime)))
            }
            .audenFont(.labelSmall).monospacedDigit()
            .foregroundStyle(palette.onBackgroundVariant)
        }
    }

    private var transportControls: some View {
        HStack(spacing: 28) {
            Button {
                player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(player.shuffleEnabled ? palette.accent : palette.onBackgroundVariant)
            }
            .accessibilityLabel("Aleatorio")

            Button {
                player.previousTrack()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(palette.onBackground)
            }
            .accessibilityLabel("Anterior")

            Button {
                AudenHaptics.medium()
                player.togglePlayPause()
            } label: {
                Group {
                    if player.playbackState == .loading {
                        ProgressView().tint(palette.onBackground)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 40, weight: .semibold))
                            .foregroundStyle(palette.onBackground)
                    }
                }
                .frame(width: 60, height: 60)
            }
            .accessibilityLabel(player.isPlaying ? "Pausar" : "Reproducir")

            Button {
                player.nextTrack()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(palette.onBackground)
            }
            .accessibilityLabel("Siguiente")

            Button {
                player.repeatMode = player.repeatMode.next
            } label: {
                Image(systemName: player.repeatMode.systemImage)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(player.repeatMode == .off ? palette.onBackgroundVariant : palette.accent)
            }
            .accessibilityLabel("Repetir")
        }
    }

    private var secondaryActionBar: some View {
        AudenGlassContainer(spacing: 12) {
        HStack(spacing: 12) {
            Button {
                AudenHaptics.selection()
                withAnimation(theme.reduceAnimation ? nil : .audenGlassSpring) {
                    showLyrics.toggle()
                }
            } label: {
                Image(systemName: showLyrics ? "quote.bubble.fill" : "quote.bubble")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(showLyrics ? palette.accent : palette.onBackground)
                    .frame(width: 44, height: 44)
                    .audenGlass(in: Circle(), interactive: true, solidFill: palette.elevated)
            }
            .accessibilityLabel(showLyrics ? "Ocultar letras" : "Mostrar letras")

            Button {
                showEqualizer = true
            } label: {
                Label("EQ", systemImage: "slider.vertical.3")
                    .audenFont(.labelMedium)
                    .foregroundStyle(player.equalizerSettings.enabled ? palette.accent : palette.onBackground)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .audenGlass(in: Capsule(), interactive: true, solidFill: palette.elevated)
            }

            Button {
                showAudioOptions = true
            } label: {
                Label("Audio", systemImage: "gauge.with.dots.needle.67percent")
                    .audenFont(.labelMedium)
                    .foregroundStyle((player.playbackSpeed != 1.0 || player.crossfadeSeconds > 0 || player.skipSilenceEnabled) ? palette.accent : palette.onBackground)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .audenGlass(in: Capsule(), interactive: true, solidFill: palette.elevated)
            }

            Button {
                showSleepTimer = true
            } label: {
                Image(systemName: player.sleepTimer.isRunning ? "moon.zzz.fill" : "moon.zzz")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(player.sleepTimer.isRunning ? palette.accent : palette.onBackground)
                    .frame(width: 44, height: 44)
                    .audenGlass(in: Circle(), interactive: true, solidFill: palette.elevated)
            }
            .accessibilityLabel("Temporizador de apagado")

            Button {
                showQueue = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(palette.onBackground)
                    .frame(width: 44, height: 44)
                    .audenGlass(in: Circle(), interactive: true, solidFill: palette.elevated)
            }
            .accessibilityLabel("Cola de reproducción")
        }
        }
    }

    private var outputDeviceFooter: some View {
        HStack(spacing: 8) {
            Image(systemName: player.outputMonitor.currentRoute.symbolName)
                .font(.system(size: 13, weight: .semibold))
            Text(player.outputMonitor.currentRoute.name)
                .audenFont(.labelMedium)
                .lineLimit(1)
            AirPlayRoutePickerView(tintColor: UIColor(palette.onBackgroundVariant))
                .frame(width: 24, height: 24)
        }
        .foregroundStyle(palette.onBackgroundVariant)
        .padding(.top, 4)
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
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

public struct QueueSheetView: View {
    @ObservedObject var player: AudioPlayerEngine
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        NavigationStack {
            List {
                if let current = player.currentSong {
                    Section("Reproduciendo ahora") {
                        SongRowView(song: current, isPlaying: true, colors: colors, accent: accent) {}
                    }
                    .listRowBackground(colors.surface)
                }

                let upcoming = Array(player.timeline.enumerated().dropFirst(max(0, player.currentIndex + 1)))
                let userQueued = upcoming.filter { $0.element.queueTier == .userQueue }
                let contextQueued = upcoming.filter { $0.element.queueTier == .context }
                let autoplayQueued = upcoming.filter { $0.element.queueTier == .autoplay }

                if !userQueued.isEmpty {
                    Section {
                        ForEach(userQueued, id: \.offset) { entry in
                            SongRowView(song: entry.element, isPlaying: false, colors: colors, accent: accent) {
                                player.jumpToQueueItem(at: entry.offset)
                            }
                            .swipeActions {
                                Button("Quitar", role: .destructive) {
                                    player.removeQueueItem(at: entry.offset)
                                }
                            }
                        }
                    } header: {
                        HStack {
                            Text("Siguiente en la cola")
                            Spacer()
                            Button("Vaciar") { player.clearUserQueue() }
                                .audenFont(.labelMedium)
                                .foregroundStyle(accent)
                        }
                    }
                    .listRowBackground(colors.surface)
                }

                if !contextQueued.isEmpty {
                    Section("A continuación") {
                        ForEach(contextQueued, id: \.offset) { entry in
                            SongRowView(song: entry.element, isPlaying: false, colors: colors, accent: accent) {
                                player.jumpToQueueItem(at: entry.offset)
                            }
                        }
                    }
                    .listRowBackground(colors.surface)
                }

                if !autoplayQueued.isEmpty {
                    Section("Reproducción automática") {
                        ForEach(autoplayQueued, id: \.offset) { entry in
                            SongRowView(song: entry.element, isPlaying: false, colors: colors, accent: accent) {
                                player.jumpToQueueItem(at: entry.offset)
                            }
                        }
                    }
                    .listRowBackground(colors.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(colors.background.ignoresSafeArea())
            .navigationTitle("Cola")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Listo") { dismiss() }
                }
            }
        }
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
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Crossfade")
                            Spacer()
                            Text(player.crossfadeSeconds < 1 ? "Gapless" : "\(Int(player.crossfadeSeconds))s")
                                .foregroundStyle(accent)
                        }
                        Slider(value: $player.crossfadeSeconds, in: 0...12, step: 1)
                            .tint(accent)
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
