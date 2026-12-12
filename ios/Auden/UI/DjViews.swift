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

                if dj.isRunning || dj.currentScriptText != nil {
                    liveDjCard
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
                }

                if let prob = dj.problem {
                    Text(problemText(prob))
                        .audenFont(.bodyMedium)
                        .foregroundStyle(colors.accentRed)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(colors.surfaceVariant.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                }

                if dj.home.sections.isEmpty {
                    emptyState
                } else {
                    ForEach(dj.home.sections, id: \.0.rawValue) { section, cards in
                        sectionView(section, cards: cards)
                    }
                }

                if !dj.savedSets.isEmpty {
                    savedSetsSection
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, AudenLayout.bottomScrollPadding)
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
            }
        }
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
                Label(dj.activeThemeTitle ?? "Sesión DJ", systemImage: "dot.radiowaves.left.and.right")
                    .audenFont(.titleMedium)
                    .foregroundStyle(accent)
                Spacer()
                if dj.isRunning {
                    Button("Detener") {
                        AudenHaptics.light()
                        dj.stop()
                    }
                    .audenFont(.labelMedium)
                    .foregroundStyle(colors.accentRed)
                }
            }

            if let script = dj.currentScriptText {
                Text("“\(script)”")
                    .audenFont(.bodyMedium)
                    .foregroundStyle(colors.onSurface)
                    .fixedSize(horizontal: false, vertical: true)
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
                        dj.regenerateSection(section == .explore ? "theme-artist" : "lost-artist")
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption)
                            .foregroundStyle(colors.onSurfaceVariant)
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(cards) { card in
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

            ForEach(dj.savedSets.prefix(8)) { entry in
                HStack(spacing: 12) {
                    Button {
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
                    }
                    .buttonStyle(AudenRowPressStyle())

                    Button {
                        dj.toggleSaveEntry(entry.id)
                    } label: {
                        Image(systemName: entry.saved ? "bookmark.fill" : "bookmark")
                            .foregroundStyle(entry.saved ? accent : colors.onSurfaceVariant)
                    }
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
