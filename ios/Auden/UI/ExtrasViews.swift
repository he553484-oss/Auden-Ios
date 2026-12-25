// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI
import UniformTypeIdentifiers
import GRDB

public struct ListenTogetherView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var player: AudioPlayerEngine
    @ObservedObject private var party = ListenTogetherClient.shared
    @Environment(\.colorScheme) private var colorScheme

    @State private var codeInput = ""
    @State private var isBusy = false
    @State private var localError: String?

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        List {
            Section("Estado del servidor") {
                HStack {
                    Label(party.effectiveServerBase, systemImage: "server.rack")
                        .audenFont(.labelSmall)
                        .lineLimit(1)
                    Spacer()
                    if let online = party.serverOnline {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(online ? Color.green : colors.accentRed)
                                .frame(width: 8, height: 8)
                                .audenPulseGlow(active: online, color: .green, radius: 6)
                            Text(online ? "En línea (\(party.serverLatencyMs ?? 0) ms)" : "Sin conexión")
                                .audenFont(.labelSmall)
                                .foregroundStyle(online ? .green : colors.accentRed)
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    } else {
                        ProgressView().scaleEffect(0.75)
                    }
                }
                TextField("Apodo en sala", text: $party.nickname)
                TextField("Servidor personalizado (https://...)", text: $party.customServerUrl)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Comprobar conexión") {
                    AudenHaptics.light()
                    Task { await party.probeHealth() }
                }
            }

            if let code = party.partyCode {
                Section("Sala activa: \(code)") {
                    HStack {
                        Text("Estado")
                        Spacer()
                        Text(party.connection == .live ? "En vivo (\(party.roundTripMs) ms)" : "Conectando...")
                            .foregroundStyle(party.connection == .live ? .green : .orange)
                            .audenNumericTransition(value: party.roundTripMs)
                    }

                    if let song = party.playback.track {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title).audenFont(.bodyMedium)
                                Text(song.artist).audenFont(.labelSmall).foregroundStyle(colors.onSurfaceVariant)
                            }
                            Spacer()
                            Button {
                                AudenHaptics.selection()
                                if party.playback.isPlaying { party.sendPause() } else { party.sendPlay() }
                            } label: {
                                Image(systemName: party.playback.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(accent)
                                    .audenSymbolReplace()
                            }
                            .buttonStyle(AudenIconBounceButtonStyle())
                            .accessibilityLabel(party.playback.isPlaying ? "Pausar sala" : "Reproducir sala")
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    if let current = player.currentSong {
                        Button("Compartir canción actual en la sala") {
                            AudenHaptics.light()
                            party.sendTrack(current)
                        }
                    }

                    if party.you?.isHost == true {
                        Toggle("Solo el anfitrión controla", isOn: Binding(
                            get: { party.hostOnlyControl },
                            set: { party.sendHostOnlyControl($0) }
                        ))
                    }

                    ForEach(Array(party.members.enumerated()), id: \.element.memberId) { idx, member in
                        HStack {
                            Text(member.name)
                            if member.isHost == true {
                                Text("Anfitrión")
                                    .audenFont(.labelSmall)
                                    .foregroundStyle(accent)
                            }
                            Spacer()
                            if party.you?.isHost == true && member.memberId != party.you?.memberId {
                                Button("Expulsar", role: .destructive) {
                                    AudenHaptics.medium()
                                    party.kick(memberId: member.memberId)
                                }
                                .audenFont(.labelSmall)
                            }
                        }
                        .audenStaggeredAppear(index: idx, offsetY: 8)
                    }

                    Button("Salir de la sala", role: .destructive) {
                        AudenHaptics.medium()
                        withAnimation(.audenAppleSpring) {
                            party.leaveParty()
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
                Section("Crear o unirse") {
                    Button {
                        Task {
                            isBusy = true; localError = nil
                            do { try await party.createParty() } catch { localError = error.localizedDescription }
                            isBusy = false
                        }
                    } label: {
                        Label("Crear sala nueva", systemImage: "person.2.wave.2.fill")
                    }
                    .disabled(isBusy)

                    HStack {
                        TextField("Código (6 letras/números)", text: $codeInput)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                        Button("Unirse") {
                            Task {
                                isBusy = true; localError = nil
                                do { try await party.joinParty(code: codeInput) } catch { localError = error.localizedDescription }
                                isBusy = false
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                        .disabled(isBusy || codeInput.trimmingCharacters(in: .whitespaces).count < 6)
                    }
                }
            }

            if let err = localError ?? party.errorMessage {
                Section {
                    Text(err).foregroundStyle(colors.accentRed)
                }
                .listRowBackground(colors.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .background(colors.background.ignoresSafeArea())
        .tint(accent)
        .audenSoftScrollEdge()
        .navigationTitle("Escuchar juntos")
        .task { await party.probeHealth() }
    }
}

public struct ScrobblingSettingsView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var service = ScrobblingService.shared
    @State private var lastFmUser = ""
    @State private var lastFmPass = ""
    @State private var apiKey = ScrobblingService.shared.lastFmApiKey
    @State private var apiSecret = ScrobblingService.shared.lastFmSecret
    @State private var lbToken = ScrobblingService.shared.listenBrainzToken
    @State private var errorMsg: String?

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        Form {
            Section("Last.fm / Libre.fm") {
                Toggle("Habilitar scrobbling", isOn: Binding(
                    get: { service.settings.lastFmEnabled },
                    set: { var s = service.settings; s.lastFmEnabled = $0; service.updateSettings(s) }
                ))
                TextField("Endpoint (Last.fm o Libre.fm)", text: Binding(
                    get: { service.settings.lastFmEndpoint },
                    set: { var s = service.settings; s.lastFmEndpoint = $0; service.updateSettings(s) }
                ))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                TextField("API Key", text: $apiKey)
                    .onChange(of: apiKey) { service.lastFmApiKey = $0 }
                SecureField("Shared Secret", text: $apiSecret)
                    .onChange(of: apiSecret) { service.lastFmSecret = $0 }

                if !service.settings.lastFmUsername.isEmpty {
                    HStack {
                        Text("Sesión activa: \(service.settings.lastFmUsername)")
                        Spacer()
                        Button("Cerrar sesión", role: .destructive) { service.signOutLastFm() }
                            .buttonStyle(.borderless)
                    }
                } else {
                    TextField("Usuario", text: $lastFmUser)
                        .textInputAutocapitalization(.never)
                    SecureField("Contraseña", text: $lastFmPass)
                    Button("Conectar cuenta") {
                        Task {
                            errorMsg = nil
                            do {
                                try await service.signInLastFm(username: lastFmUser, password: lastFmPass)
                                lastFmPass = ""
                            } catch {
                                errorMsg = error.localizedDescription
                            }
                        }
                    }
                    .disabled(lastFmUser.isEmpty || lastFmPass.isEmpty)
                }
            }
            .listRowBackground(colors.surface)

            Section("ListenBrainz") {
                Toggle("Habilitar ListenBrainz", isOn: Binding(
                    get: { service.settings.listenBrainzEnabled },
                    set: { var s = service.settings; s.listenBrainzEnabled = $0; service.updateSettings(s) }
                ))
                SecureField("User Token de ListenBrainz", text: $lbToken)
                    .onChange(of: lbToken) { service.listenBrainzToken = $0 }
            }
            .listRowBackground(colors.surface)

            Section("Reglas y cola") {
                VStack(alignment: .leading) {
                    Text("Umbral de scrobble: \(Int(service.settings.delayPercent * 100))%")
                    Slider(value: Binding(
                        get: { service.settings.delayPercent },
                        set: { var s = service.settings; s.delayPercent = $0; service.updateSettings(s) }
                    ), in: 0.25...0.9, step: 0.05)
                }
                HStack {
                    Text("Pendientes en cola")
                    Spacer()
                    Text("\(service.pendingQueue.count)")
                }
                if !service.pendingQueue.isEmpty {
                    Button("Reintentar pendientes") {
                        Task { await service.flushPendingQueue() }
                    }
                }
                if let msg = errorMsg ?? service.lastStatusMessage {
                    Text(msg).font(.caption).foregroundStyle(colors.onSurfaceVariant)
                }
            }
            .listRowBackground(colors.surface)
        }
        .scrollContentBackground(.hidden)
        .background(colors.background.ignoresSafeArea())
        .tint(accent)
        .audenSoftScrollEdge()
        .navigationTitle("Scrobbling")
    }
}

public struct PlaybackSettingsFormView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var player: AudioPlayerEngine
    @EnvironmentObject private var router: AppRouter
    @ObservedObject private var automix = AutomixEngine.shared
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        Form {
            Section("Motor de audio") {
                VStack(alignment: .leading) {
                    Text(String(format: "Velocidad: %.2fx", player.playbackSpeed))
                        .audenNumericTransition(value: player.playbackSpeed)
                    Slider(value: $player.playbackSpeed, in: 0.5...2.0, step: 0.05)
                }

                Picker("Transiciones", selection: Binding(
                    get: { player.crossfadeMode },
                    set: { newMode in
                        AudenHaptics.selection()
                        withAnimation(.audenAppleSpring) {
                            if newMode == .automix {
                                automix.requestOn()
                            } else {
                                player.setCrossfadeMode(newMode)
                            }
                        }
                    }
                )) {
                    ForEach(CrossfadeMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                }

                if player.crossfadeMode != .off {
                    VStack(alignment: .leading) {
                        Text(player.crossfadeMode == .automix
                             ? String(format: "Solapamiento máx. Automix: %.1f s", player.crossfadeSeconds)
                             : String(format: "Duración crossfade: %.1f s", player.crossfadeSeconds))
                            .audenNumericTransition(value: player.crossfadeSeconds)
                        Slider(value: $player.crossfadeSeconds, in: 1...12, step: 0.5)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                Toggle("Saltar silencios", isOn: $player.skipSilenceEnabled)
                Toggle("Reproducción automática (AutoPlay)", isOn: $player.autoplayEnabled)
            }
            .listRowBackground(colors.surface)
            .animation(.audenAppleSpring, value: player.crossfadeMode)

            Section("Motor Automix (modelos ONNX)") {
                switch automix.state {
                case .ready:
                    HStack {
                        Label("Modelos instalados (v\(automix.version))", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Spacer()
                        Text(AutomixEngineAlertView.formatBytes(automix.manifest.totalSize))
                            .font(.caption)
                            .foregroundStyle(colors.onSurfaceVariant)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    Button("Eliminar modelos Automix", role: .destructive) {
                        AudenHaptics.medium()
                        withAnimation(.audenAppleSpring) {
                            automix.delete()
                        }
                    }
                case .downloading(let done, let total):
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Descargando motor Automix...")
                            .font(.subheadline.weight(.medium))
                        ProgressView(value: Double(done), total: Double(max(1, total)))
                            .animation(.linear(duration: 0.2), value: done)
                        HStack {
                            Text("\(AutomixEngineAlertView.formatBytes(done)) / \(AutomixEngineAlertView.formatBytes(total))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(colors.onSurfaceVariant)
                                .audenNumericTransition(value: done)
                            Spacer()
                            Button("Detener", role: .destructive) {
                                AudenHaptics.light()
                                automix.cancel()
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                case .failed(let reason):
                    Text("Error: \(reason)")
                        .font(.caption)
                        .foregroundStyle(.red)
                    Button("Reintentar descarga") {
                        AudenHaptics.medium()
                        automix.start()
                    }
                case .missing:
                    Button {
                        AudenHaptics.light()
                        automix.promptVisible = true
                    } label: {
                        HStack {
                            Text("Descargar motor Automix")
                            Spacer()
                            Text(AutomixEngineAlertView.formatBytes(automix.bytesToFetch()))
                                .font(.caption)
                                .foregroundStyle(colors.onSurfaceVariant)
                        }
                    }
                }
            }
            .listRowBackground(colors.surface)
            .animation(.audenAppleSpring, value: automix.state)

            Section("Auden Sing (Separador vocal IA)") {
                AudenSingSettingsRows()
            }
            .listRowBackground(colors.surface)

            Section("Herramientas") {
                Button("Ecualizador de 10 bandas") { router.push(.equalizer) }
                Button("Scrobbling (Last.fm / ListenBrainz)") { router.push(.accountScrobbling) }
                Button("Escuchar juntos (WebSocket)") { router.push(.listenTogether) }
            }
            .listRowBackground(colors.surface)
        }
        .scrollContentBackground(.hidden)
        .background(colors.background.ignoresSafeArea())
        .tint(accent)
        .audenSoftScrollEdge()
    }
}

public struct AccountsSettingsFormView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var spotify = SpotifyAuthSession.shared
    @ObservedObject private var ytm = YtMusicAuthStore.shared
    @ObservedObject private var playlists = LocalPlaylistsStore.shared
    @EnvironmentObject private var router: AppRouter

    @State private var fishKey = FishVoiceService.shared.configuredApiKey() ?? ""
    @State private var showPlaylistImporter = false
    @State private var showBackupImporter = false
    @State private var exportFormat: PlaylistFileFormat = .m3u8
    @State private var statusBanner: String?

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        Form {
            Section("Cuentas y transferencia") {
                HStack {
                    Text("YouTube Music")
                    Spacer()
                    Text(ytm.isSignedIn ? (ytm.account?.name ?? "Conectado") : "Sin iniciar sesión")
                        .foregroundStyle(colors.onSurfaceVariant)
                }
                Button("Importar desde Spotify (solo lectura)") { router.push(.transfer) }
                Button("Scrobbling (Last.fm / Libre.fm / ListenBrainz)") { router.push(.accountScrobbling) }
                Button("Escuchar juntos") { router.push(.listenTogether) }
            }
            .listRowBackground(colors.surface)

            Section("Playlists M3U8 / XSPF / Auden JSON") {
                Button("Importar archivo (.m3u8 / .xspf / .json)") { showPlaylistImporter = true }
                Picker("Formato de exportación", selection: $exportFormat) {
                    ForEach(PlaylistFileFormat.allCases) { f in Text(f.title).tag(f) }
                }
                ForEach(playlists.playlists) { pl in
                    Button("Exportar \"\(pl.title)\" a Archivos") {
                        do {
                            let url = try PlaylistTransferIO.exportToFilesDirectory(playlist: pl, format: exportFormat)
                            statusBanner = "Exportado: Auden/Playlists/\(url.lastPathComponent)"
                        } catch {
                            statusBanner = error.localizedDescription
                        }
                    }
                }
            }
            .listRowBackground(colors.surface)

            Section("Copia de seguridad completa") {
                Button("Exportar backup JSON a Archivos") {
                    do {
                        let url = try LibraryBackupManager.exportToFilesDirectory()
                        statusBanner = "Backup guardado: Auden/Backups/\(url.lastPathComponent)"
                    } catch {
                        statusBanner = error.localizedDescription
                    }
                }
                Button("Restaurar backup JSON...") { showBackupImporter = true }
            }
            .listRowBackground(colors.surface)

            Section("Auden DJ · Fish Audio") {
                SecureField("FISH_API_KEY", text: $fishKey)
                Button("Guardar clave de voz") {
                    FishVoiceService.shared.setUserApiKey(fishKey)
                    statusBanner = fishKey.isEmpty ? "Clave eliminada (modo solo texto)." : "Clave Fish Audio guardada."
                }
            }
            .listRowBackground(colors.surface)

            if let statusBanner {
                Section { Text(statusBanner).font(.caption).foregroundStyle(colors.onSurfaceVariant) }
                    .listRowBackground(colors.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .background(colors.background.ignoresSafeArea())
        .tint(accent)
        .audenSoftScrollEdge()
        .sheet(isPresented: $showPlaylistImporter) {
            DocumentDataPicker(types: [
                UTType(filenameExtension: "m3u8"),
                UTType(filenameExtension: "m3u"),
                UTType(filenameExtension: "xspf"),
                .xml,
                .json,
                .plainText,
                .data
            ].compactMap { $0 }) { url, data in
                do {
                    let doc = try PlaylistTransferIO.parse(data: data, suggestedName: url.deletingPathExtension().lastPathComponent)
                    let created = try LocalPlaylistsStore.shared.create(title: doc.title, songs: doc.songs, kind: "IMPORTED")
                    statusBanner = "Playlist importada: \(created.title) (\(doc.songs.count) canciones)"
                } catch {
                    statusBanner = error.localizedDescription
                }
            }
            .audenSheetStyle()
        }
        .sheet(isPresented: $showBackupImporter) {
            DocumentDataPicker(types: [.json, .data]) { _, data in
                do {
                    let summary = try LibraryBackupManager.restoreBackup(data: data)
                    statusBanner = "Restaurado: \(summary.tracks) canciones, \(summary.playlists) playlists, \(summary.playEvents) eventos."
                } catch {
                    statusBanner = error.localizedDescription
                }
            }
            .audenSheetStyle()
        }
    }
}

public struct ReplayAndHistoryView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var player: AudioPlayerEngine
    @Environment(\.colorScheme) private var colorScheme
    @State private var eventsCount = 0
    @State private var topTracks: [TrackRecord] = []

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        List {
            Section("Resumen de escucha") {
                HStack {
                    Text("Eventos registrados")
                    Spacer()
                    Text("\(eventsCount)")
                        .monospacedDigit()
                        .audenNumericTransition(value: eventsCount)
                }
                HStack {
                    Text("Playlists locales")
                    Spacer()
                    Text("\(LocalPlaylistsStore.shared.playlists.count)")
                        .monospacedDigit()
                        .audenNumericTransition(value: LocalPlaylistsStore.shared.playlists.count)
                }
            }
            .listRowBackground(colors.surface)

            if !topTracks.isEmpty {
                Section("Canciones en biblioteca") {
                    ForEach(Array(topTracks.enumerated()), id: \.element.title) { idx, rec in
                        Button {
                            AudenHaptics.light()
                            player.playSong(rec.toSong(), source: QueueSource(title: "Historial", type: .history))
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rec.title)
                                    .foregroundStyle(colors.onBackground)
                                Text(rec.artist)
                                    .font(.caption)
                                    .foregroundStyle(colors.onSurfaceVariant)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(AudenRowPressStyle())
                        .audenStaggeredAppear(index: idx, offsetY: 8)
                    }
                }
                .listRowBackground(colors.surface)
                .transition(.opacity)
            }
        }
        .animation(.audenAppleSpring, value: topTracks.count)
        .scrollContentBackground(.hidden)
        .background(colors.background.ignoresSafeArea())
        .tint(accent)
        .audenSoftScrollEdge()
        .navigationTitle("Historial y Replay")
        .task {
            if let result = try? await AudenDb.shared.dbQueue.read({ conn -> (Int, [TrackRecord]) in
                let count = try PlayEventRecord.fetchCount(conn)
                let tracks = try TrackRecord.limit(25).fetchAll(conn)
                return (count, tracks)
            }) {
                eventsCount = result.0
                topTracks = result.1
            }
        }
    }
}

private struct DocumentDataPicker: UIViewControllerRepresentable {
    let types: [UTType]
    let onPicked: (URL, Data) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPicked: onPicked) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPicked: (URL, Data) -> Void
        init(onPicked: @escaping (URL, Data) -> Void) { self.onPicked = onPicked }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first, let data = try? Data(contentsOf: url) else { return }
            onPicked(url, data)
        }
    }
}
