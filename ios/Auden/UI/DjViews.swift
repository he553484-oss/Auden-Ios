// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI

public struct DjHubView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var player: AudioPlayerEngine
    @EnvironmentObject private var artworkController: ArtworkController
    @ObservedObject private var dj = DjSessionManager.shared
    @Environment(\.colorScheme) private var colorScheme

    @State private var promptText = ""
    @State private var apiKeyInput = FishVoiceService.shared.configuredApiKey() ?? ""
    @State private var showVoiceSheet = false
    @State private var savedToast: String?

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                askBar
                    .audenStaggeredAppear(index: 0, offsetY: 10)

                if dj.isRunning || dj.currentScriptText != nil {
                    liveDjCard
                        .transition(.opacity.combined(with: .scale(scale: 0.96)).combined(with: .move(edge: .top)))
                }

                if let err = dj.speechError {
                    HStack(spacing: 8) {
                        Image(systemName: "text.bubble")
                            .foregroundStyle(accent)
                        Text(err.localizedDescription)
                            .audenFont(.labelSmall)
                            .foregroundStyle(colors.onSurfaceVariant)
                        Spacer()
                        Button("Configurar") { showVoiceSheet = true }
                            .audenFont(.labelMedium)
                            .foregroundStyle(accent)
                    }
                    .padding(12)
                    .background(colors.surfaceVariant.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if let prob = dj.problem {
                    Text(problemText(prob))
                        .audenFont(.bodyMedium)
                        .foregroundStyle(colors.accentRed)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(colors.surfaceVariant.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                        .transition(.opacity)
                }

                if dj.home.sections.isEmpty {
                    emptyState
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else {
                    ForEach(Array(dj.home.sections.enumerated()), id: \.element.0.rawValue) { sIdx, pair in
                        sectionView(pair.0, cards: pair.1)
                            .audenStaggeredAppear(index: sIdx + 1, offsetY: 14)
                    }
                }

                if !dj.savedSets.isEmpty {
                    savedSetsSection
                        .audenStaggeredAppear(index: 4, offsetY: 12)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, AudenLayout.bottomScrollPadding)
            .animation(.audenAppleSpring, value: dj.isRunning)
            .animation(.audenAppleSpring, value: dj.currentScriptText)
        }
        .background(colors.background.ignoresSafeArea())
        .tint(accent)
        .navigationTitle("Auden DJ")
        .audenSoftScrollEdge()
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    AudenHaptics.light()
                    showVoiceSheet = true
                } label: {
                    Image(systemName: "waveform.and.mic")
                }
                .buttonStyle(AudenIconBounceButtonStyle())
                .accessibilityLabel("Voz y clave Fish Audio")
            }
        }
        .task {
            await dj.refreshHome()
        }
        .sheet(isPresented: $showVoiceSheet) {
            voiceSettingsSheet
                .presentationDetents([.medium])
                .audenSheetStyle()
        }
        .overlay(alignment: .bottom) {
            if let toast = savedToast {
                Text(toast)
                    .audenFont(.labelMedium)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .audenGlass(in: Capsule(), solidFill: colors.surface)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.audenBouncySpring, value: savedToast)
    }

    private var askBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("Pídele algo al DJ (ej. rock de los 90, algo tranquilo...)", text: $promptText)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(colors.surfaceVariant, in: RoundedRectangle(cornerRadius: 12))
                    .submitLabel(.go)
                    .onSubmit {
                        AudenHaptics.light()
                        let text = promptText
                        promptText = ""
                        Task { await dj.steer(rawRequest: text) }
                    }

                Button {
                    AudenHaptics.medium()
                    let text = promptText
                    promptText = ""
                    Task {
                        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            await dj.start()
                        } else {
                            await dj.steer(rawRequest: text)
                        }
                    }
                } label: {
                    if dj.isBusy {
                        ProgressView().frame(width: 24, height: 24)
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 16, weight: .semibold))
                    }
                }
                .audenGlassButtonStyle(prominent: true)
            }

            AudenGlassContainer(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(["Rock de los 90", "Algo tranquilo", "Descubrir", "Favoritas"], id: \.self) { chip in
                            Button(chip) {
                                AudenHaptics.selection()
                                Task { await dj.steer(rawRequest: chip) }
                            }
                            .audenFont(.labelSmall)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .audenGlass(in: Capsule(), interactive: true, solidFill: colors.surfaceVariant)
                            .foregroundStyle(colors.onSurface)
                            .buttonStyle(AudenCardPressStyle())
                        }
                    }
                }
            }
        }
    }

    private var liveDjCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    AudenAnimatedEqualizerBars(isPlaying: dj.isRunning, color: accent, barWidth: 2.5, maxHeight: 14)
                    Text(dj.activeThemeTitle ?? "Sesión DJ")
                        .audenFont(.titleMedium)
                        .foregroundStyle(accent)
                }
                Spacer()
                if dj.isRunning {
                    Button("Detener") {
                        AudenHaptics.light()
                        dj.stop()
                    }
                    .audenFont(.labelMedium)
                    .foregroundStyle(colors.accentRed)
                    .buttonStyle(AudenIconBounceButtonStyle())
                }
            }

            if let script = dj.currentScriptText {
                Text("“\(script)”")
                    .audenFont(.bodyMedium)
                    .foregroundStyle(colors.onSurface)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(script)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            AudenGlassContainer(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        AudenHaptics.light()
                        Task { await dj.moreLikeThis() }
                    } label: {
                        Label("Más de esto", systemImage: "hand.thumbsup")
                            .audenFont(.labelMedium)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .audenGlassButtonStyle()

                    Button {
                        AudenHaptics.light()
                        Task { await dj.lessLikeThis() }
                    } label: {
                        Label("Menos de esto", systemImage: "hand.thumbsdown")
                            .audenFont(.labelMedium)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .audenGlassButtonStyle()

                    Spacer()

                    Button {
                        AudenHaptics.selection()
                        if let created = dj.saveActiveSetAsLocalPlaylist() {
                            savedToast = "Playlist guardada: \(created.title)"
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { savedToast = nil }
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .audenGlassButtonStyle()
                    .accessibilityLabel("Guardar set como playlist local")
                }
            }
        }
        .padding(14)
        .audenGlass(
            in: RoundedRectangle(cornerRadius: 20, style: .continuous),
            tint: accent.opacity(0.10),
            solidFill: colors.surface
        )
        .audenSpecularRim(cornerRadius: 20, opacity: 0.20)
        .audenReactiveAura(
            active: dj.isRunning,
            reactive: theme.reactiveBackdrop,
            videoId: player.currentSong?.videoId,
            color: accent,
            baseRadius: 18,
            reduceMotion: theme.reduceAnimation
        )
    }

    private func sectionView(_ section: DjSection, cards: [DjSetCard]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(section.title)
                    .audenFont(.titleMedium)
                    .foregroundStyle(colors.onBackground)
                Spacer()
                if section == .explore || section == .comeBack {
                    Button {
                        AudenHaptics.selection()
                        withAnimation(.audenBouncySpring) {
                            dj.regenerateSection(section == .explore ? "theme-artist" : "lost-artist")
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption)
                            .foregroundStyle(colors.onSurfaceVariant)
                    }
                    .buttonStyle(AudenIconBounceButtonStyle())
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(cards.enumerated()), id: \.element.id) { idx, card in
                        Button {
                            AudenHaptics.light()
                            Task { await dj.start(card: card) }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(accent.opacity(0.16))
                                    if let firstCover = card.covers.first, let url = URL(string: firstCover) {
                                        AsyncImage(url: url) { phase in
                                            if case .success(let image) = phase {
                                                image.resizable().scaledToFill()
                                            } else {
                                                Image(systemName: iconFor(card.kind))
                                                    .font(.system(size: 26))
                                                    .foregroundStyle(accent)
                                            }
                                        }
                                    } else {
                                        Image(systemName: iconFor(card.kind))
                                            .font(.system(size: 26))
                                            .foregroundStyle(accent)
                                    }
                                }
                                .frame(width: 144, height: 108)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                                Text(card.title)
                                    .audenFont(.labelMedium)
                                    .foregroundStyle(colors.onSurface)
                                    .lineLimit(1)
                                Text(card.subtitle)
                                    .audenFont(.labelSmall)
                                    .foregroundStyle(colors.onSurfaceVariant)
                                    .lineLimit(1)
                            }
                            .frame(width: 144, alignment: .leading)
                            .audenStaggeredAppear(index: idx, offsetY: 12)
                        }
                        .buttonStyle(AudenCardPressStyle())
                    }
                }
                .padding(.horizontal, { () -> CGFloat in
                    if #available(iOS 17, *) { return 0 }
                    return 16
                }())
            }
            .audenHorizontalMargins(16)
            .padding(.horizontal, -16)
        }
    }

    private var savedSetsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sets recientes y guardados")
                .audenFont(.titleMedium)
                .foregroundStyle(colors.onBackground)

            ForEach(Array(dj.savedSets.prefix(8).enumerated()), id: \.element.id) { idx, entry in
                HStack(spacing: 12) {
                    Button {
                        AudenHaptics.light()
                        Task { await dj.start(rawRequest: entry.title) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title)
                                .audenFont(.bodyMedium)
                                .foregroundStyle(colors.onSurface)
                            if !entry.subtitle.isEmpty {
                                Text(entry.subtitle)
                                    .audenFont(.labelSmall)
                                    .foregroundStyle(colors.onSurfaceVariant)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .audenStaggeredAppear(index: idx, offsetY: 8)
                    }
                    .buttonStyle(AudenRowPressStyle())

                    Button {
                        AudenHaptics.selection()
                        withAnimation(.audenBouncySpring) {
                            dj.toggleSaveEntry(entry.id)
                        }
                    } label: {
                        Image(systemName: entry.saved ? "bookmark.fill" : "bookmark")
                            .foregroundStyle(entry.saved ? accent : colors.onSurfaceVariant)
                            .audenSymbolReplace()
                    }
                    .buttonStyle(AudenIconBounceButtonStyle())
                }
                .padding(.vertical, 6)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "radio")
                .font(.system(size: 38))
                .foregroundStyle(accent)
                .audenPulseGlow(active: true, color: accent, radius: 14)
            Text("Necesitas al menos unas canciones locales o escuchadas")
                .audenFont(.titleMedium)
                .multilineTextAlignment(.center)
            Text("Puedes escribir directamente lo que quieres escuchar arriba (ej. artista, género o estado de ánimo).")
                .audenFont(.labelSmall)
                .foregroundStyle(colors.onSurfaceVariant)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    private var voiceSettingsSheet: some View {
        NavigationStack {
            Form {
                Section("Idioma y locutor") {
                    Picker("Idioma de Auden DJ", selection: $dj.preferredLanguage) {
                        Text("Español (Cara)").tag("es")
                        Text("English (Wendy)").tag("en")
                    }
                    .pickerStyle(.segmented)
                }
                .listRowBackground(colors.surface)

                Section {
                    SecureField("FISH_API_KEY (opcional)", text: $apiKeyInput)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("Guardar clave") {
                        FishVoiceService.shared.setUserApiKey(apiKeyInput)
                        showVoiceSheet = false
                    }
                } header: {
                    Text("Fish Audio (voz hablada)")
                } footer: {
                    Text("Sin clave API o sin crédito, Auden DJ sigue armando sets y mostrando sus comentarios hablados en pantalla.")
                }
                .listRowBackground(colors.surface)
            }
            .scrollContentBackground(.hidden)
            .background(colors.background.ignoresSafeArea())
            .tint(accent)
            .audenSoftScrollEdge()
            .navigationTitle("Voz de Auden DJ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { showVoiceSheet = false }
                }
            }
        }
    }

    private func iconFor(_ kind: DjCardKind) -> String {
        switch kind {
        case .quickMix: return "shuffle"
        case .surprise: return "sparkles"
        case .favorites: return "heart.fill"
        case .forget, .lostArtist, .lostAlbum: return "clock.arrow.circlepath"
        case .discoverNear, .discoverArtist, .discoverFar: return "safari"
        case .moment: return "sun.max.fill"
        case .themeArtist: return "music.mic"
        case .themeGenre: return "guitars"
        case .themeDecade: return "calendar"
        case .themeAlbum: return "opticaldisc"
        }
    }

    private func problemText(_ prob: DjProblem) -> String {
        switch prob {
        case .tooFewSongs: return "Agrega más música a tu biblioteca o reproduce algunas canciones para desbloquear sets personalizados."
        case .noPlayer: return "No se pudo iniciar la reproducción."
        case .nothingMatched: return "No encontré canciones que coincidan exactamente con esa petición."
        }
    }
}
