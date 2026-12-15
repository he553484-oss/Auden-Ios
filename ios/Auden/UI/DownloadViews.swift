// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI

// MARK: - Inline Track Download Indicator Button

public struct TrackDownloadButton: View {
    public let song: Song
    public var fromCollection: String?
    public var albumArtist: String?
    public var trackNumber: Int?
    public var year: Int?
    public var tint: Color = .accentColor

    private let manager = DownloadManager.shared
    @State private var isDownloaded = false
    @State private var downloadState: DownloadProgressState?

    public init(
        song: Song,
        fromCollection: String? = nil,
        albumArtist: String? = nil,
        trackNumber: Int? = nil,
        year: Int? = nil,
        tint: Color = .accentColor
    ) {
        self.song = song
        self.fromCollection = fromCollection
        self.albumArtist = albumArtist
        self.trackNumber = trackNumber
        self.year = year
        self.tint = tint
    }

    public var body: some View {
        Button {
            AudenHaptics.selection()
            if isDownloaded {
                // Already downloaded
            } else if case .failed = downloadState {
                manager.retry(videoId: song.videoId)
            } else if case .running = downloadState {
                manager.cancel(videoId: song.videoId)
            } else if case .queued = downloadState {
                manager.cancel(videoId: song.videoId)
            } else if case .retrying = downloadState {
                manager.cancel(videoId: song.videoId)
            } else {
                manager.enqueue(
                    song,
                    fromCollection: fromCollection,
                    albumArtist: albumArtist,
                    trackNumber: trackNumber,
                    year: year
                )
            }
            syncState()
        } label: {
            Group {
                if isDownloaded {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                } else {
                    switch downloadState {
                    case .running(let fraction):
                        ZStack {
                            Circle()
                                .stroke(tint.opacity(0.25), lineWidth: 2.5)
                            Circle()
                                .trim(from: 0, to: CGFloat(min(max(fraction, 0.05), 1)))
                                .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .animation(.linear(duration: 0.2), value: fraction)
                        }
                        .frame(width: 20, height: 20)
                        .transition(.scale(scale: 0.75).combined(with: .opacity))
                    case .queued, .retrying:
                        Image(systemName: "clock.arrow.circlepath")
                            .foregroundStyle(tint)
                            .transition(.scale.combined(with: .opacity))
                    case .failed:
                        Image(systemName: "exclamationmark.arrow.circlepath")
                            .foregroundStyle(.red)
                            .transition(.scale.combined(with: .opacity))
                    case .done:
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    case .none:
                        Image(systemName: "arrow.down.circle")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .font(.system(size: 19))
            .frame(width: 30, height: 30)
        }
        .buttonStyle(AudenIconBounceButtonStyle())
        .audenSymbolBounce(value: isDownloaded)
        .shadow(color: isDownloaded ? Color.accentColor.opacity(0.32) : .clear, radius: isDownloaded ? 8 : 0)
        .accessibilityLabel(isDownloaded ? "Descargado" : "Descargar canción")
        .animation(.audenBouncySpring, value: downloadState)
        .animation(.audenBouncySpring, value: isDownloaded)
        .onAppear { syncState() }
        .onChange(of: song.videoId) { _ in syncState() }
        .onReceive(manager.stateChangeSubject) { changedId in
            if changedId == song.videoId || changedId == "*" {
                syncState()
            }
        }
    }

    private func syncState() {
        let nextDownloaded = manager.isDownloaded(song.videoId)
        let nextState = manager.activeState(for: song.videoId)
        if nextDownloaded != isDownloaded { isDownloaded = nextDownloaded }
        if nextState != downloadState { downloadState = nextState }
    }
}

// MARK: - Download Manager Sheet

public struct DownloadManagerSheet: View {
    @ObservedObject private var manager = DownloadManager.shared
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var artworkController: ArtworkController
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var searchText = ""
    public let embedded: Bool

    public init(embedded: Bool = false) {
        self.embedded = embedded
    }

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    private var filteredDownloads: [DownloadedTrackRecord] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return manager.downloadedTracks }
        return manager.downloadedTracks.filter { rec in
            rec.relativePath.lowercased().contains(q) ||
                rec.songJson.lowercased().contains(q)
        }
    }

    public var body: some View {
        Group {
            if embedded {
                downloadsList
            } else {
                NavigationStack {
                    downloadsList
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Listo") {
                                    manager.markQueueSeen()
                                    dismiss()
                                }
                            }
                        }
                }
                .audenSheetStyle()
            }
        }
    }

    private var downloadsList: some View {
        List {
                if !manager.queueItems.isEmpty {
                    Section {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(manager.isPaused ? "Cola en pausa" : "Descargando (\(manager.busyCount) pendientes)")
                                    .audenFont(.titleMedium)
                                    .audenNumericTransition(value: manager.busyCount)
                                ProgressView(value: manager.overallFraction)
                                    .tint(accent)
                                    .animation(.linear(duration: 0.2), value: manager.overallFraction)
                            }
                            Spacer()
                            Button {
                                AudenHaptics.light()
                                manager.togglePause()
                            } label: {
                                Image(systemName: manager.isPaused ? "play.circle.fill" : "pause.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(accent)
                                    .audenSymbolReplace()
                            }
                            .buttonStyle(AudenIconBounceButtonStyle())
                        }

                        ForEach(Array(manager.queueItems.enumerated()), id: \.element.id) { idx, item in
                            queueRow(item)
                                .audenStaggeredAppear(index: idx, offsetY: 8)
                        }

                        if manager.queueItems.contains(where: { $0.state.isSettled }) {
                            Button("Limpiar completados/fallidos") {
                                withAnimation(.audenAppleSpring) {
                                    manager.clearSettledFromSession()
                                }
                            }
                            .audenFont(.labelMedium)
                        }
                    } header: {
                        Text("Cola de descargas")
                    }
                    .listRowBackground(colors.surface)
                }

                Section {
                    LabeledContent("Ubicación en Archivos") {
                        Text("En mi iPhone/Auden/Downloads")
                            .audenFont(.labelSmall)
                            .foregroundStyle(colors.onSurfaceVariant)
                    }
                    LabeledContent("Total almacenado") {
                        Text("\(manager.downloadedTracks.count) pistas · \(Self.formatBytes(manager.totalDownloadedBytes))")
                            .audenFont(.labelMedium).monospacedDigit()
                            .audenNumericTransition(value: manager.downloadedTracks.count)
                    }
                } header: {
                    Text("Almacenamiento")
                }
                .listRowBackground(colors.surface)

                Section("Canciones descargadas") {
                    if filteredDownloads.isEmpty {
                        Text("No hay descargas guardadas todavía.")
                            .foregroundStyle(colors.onSurfaceVariant)
                    } else {
                        ForEach(Array(filteredDownloads.enumerated()), id: \.element.id) { idx, rec in
                            downloadedRow(rec)
                                .audenStaggeredAppear(index: idx, offsetY: 8)
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        withAnimation(.audenAppleSpring) {
                                            manager.deleteDownload(videoId: rec.videoId)
                                        }
                                    } label: {
                                        Label("Eliminar", systemImage: "trash")
                                    }
                                }
                        }
                    }
                }
                .listRowBackground(colors.surface)
            }
            .animation(.audenAppleSpring, value: manager.queueItems.count + manager.downloadedTracks.count)
            .scrollContentBackground(.hidden)
            .background(colors.background.ignoresSafeArea())
            .tint(accent)
            .audenSoftScrollEdge()
            .searchable(text: $searchText, prompt: "Buscar descargas")
            .navigationTitle("Descargas")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                manager.markQueueSeen()
            }
    }

    @ViewBuilder
    private func queueRow(_ item: DownloadSessionItem) -> some View {
        HStack(spacing: 12) {
            RemoteArtworkView(urlString: item.song.artworkAt(120), px: 120, cornerRadius: 8)
                .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.song.title)
                    .audenFont(.titleMedium)
                    .lineLimit(1)
                Text(statusDescription(item.state))
                    .audenFont(.labelSmall)
                    .foregroundStyle(statusColor(item.state))
                    .lineLimit(2)
                if case .running(let fraction) = item.state {
                    ProgressView(value: fraction)
                        .tint(accent)
                        .animation(.linear(duration: 0.2), value: fraction)
                }
            }

            Spacer()

            if case .failed = item.state {
                Button {
                    AudenHaptics.light()
                    manager.retry(videoId: item.videoId)
                } label: {
                    Image(systemName: "arrow.clockwise.circle")
                        .font(.title3)
                        .foregroundStyle(accent)
                }
                .buttonStyle(AudenIconBounceButtonStyle())
            }

            if !item.state.isSettled {
                Button {
                    AudenHaptics.light()
                    manager.cancel(videoId: item.videoId)
                } label: {
                    Image(systemName: "xmark.circle")
                        .font(.title3)
                        .foregroundStyle(colors.onSurfaceVariant)
                }
                .buttonStyle(AudenIconBounceButtonStyle())
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func downloadedRow(_ rec: DownloadedTrackRecord) -> some View {
        let song = (rec.songJson.data(using: .utf8).flatMap { try? JSONDecoder().decode(Song.self, from: $0) })
            ?? Song(videoId: rec.videoId, title: DownloadLayout.fileName(of: rec.relativePath), artist: rec.albumArtist ?? "")
        let playableURL = DownloadManager.downloadsRootURL.appendingPathComponent(rec.relativePath)

        Button {
            let localSong = Song(
                videoId: song.videoId,
                title: song.title,
                artist: song.artist,
                thumbnailUrl: song.thumbnailUrl,
                durationText: song.durationText,
                artistId: song.artistId,
                artists: song.artists,
                albumId: song.albumId,
                albumName: song.albumName,
                localUri: playableURL.absoluteString,
                localPath: playableURL.path,
                trackNumber: song.trackNumber
            )
            router.selectSong(
                localSong,
                artworkController: artworkController,
                source: QueueSource(title: "Descargas", type: .browse, id: "downloads")
            )
            dismiss()
        } label: {
            HStack(spacing: 12) {
                RemoteArtworkView(urlString: song.artworkAt(120), px: 120, cornerRadius: 8)
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .audenFont(.titleMedium)
                        .foregroundStyle(colors.onBackground)
                        .lineLimit(1)
                    Text("\(song.artist) · \(rec.format.uppercased()) · \(Self.formatBytes(rec.bytes))")
                        .audenFont(.labelSmall)
                        .foregroundStyle(colors.onSurfaceVariant)
                        .lineLimit(1)
                    Text(rec.relativePath)
                        .font(.caption2)
                        .foregroundStyle(colors.onSurfaceVariant.opacity(0.75))
                        .lineLimit(1)
                }
                Spacer()
                if rec.lyricsRelativePath != nil {
                    Image(systemName: "quote.bubble.fill")
                        .font(.caption)
                        .foregroundStyle(accent)
                }
            }
        }
        .buttonStyle(AudenRowPressStyle())
    }

    private func statusDescription(_ state: DownloadProgressState) -> String {
        switch state {
        case .queued: return "En cola"
        case .running(let fraction): return "Descargando \(Int((fraction * 100).rounded()))%"
        case .retrying(let attempt, let wait): return "Reintento \(attempt) en \(wait)s..."
        case .done: return "Completado"
        case .failed(let reason): return reason
        }
    }

    private func statusColor(_ state: DownloadProgressState) -> Color {
        switch state {
        case .failed: return .red
        case .done: return .green
        case .running: return accent
        default: return colors.onSurfaceVariant
        }
    }

    private static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - Download Settings View

public struct DownloadSettingsFormView: View {
    let colors: AppThemeColors
    let accent: Color

    @ObservedObject private var settings = DownloadSettings.shared
    @ObservedObject private var manager = DownloadManager.shared
    @State private var showManagerSheet = false
    @State private var relocatedMessage: String?

    public init(colors: AppThemeColors, accent: Color) {
        self.colors = colors
        self.accent = accent
    }

    public var body: some View {
        List {
            Section {
                Button {
                    AudenHaptics.light()
                    showManagerSheet = true
                } label: {
                    HStack {
                        Label("Gestor de descargas y archivos", systemImage: "arrow.down.circle.fill")
                        Spacer()
                        Text("\(manager.downloadedTracks.count)")
                            .foregroundStyle(colors.onSurfaceVariant)
                            .audenNumericTransition(value: manager.downloadedTracks.count)
                    }
                }
                .buttonStyle(AudenRowPressStyle())
            } header: {
                Text("Estado")
            }
            .listRowBackground(colors.surface)

            Section {
                Stepper("Descargas simultáneas: \(settings.maxConcurrency)", value: $settings.maxConcurrency, in: 1...6)
                    .audenNumericTransition(value: settings.maxConcurrency)
                Toggle("Descargar solo con Wi-Fi", isOn: $settings.wifiOnly)
                Picker("Calidad máxima de audio", selection: $settings.maxKbps) {
                    Text("Máxima disponible (M4A)").tag(0)
                    Text("Alta (256 kbps)").tag(256)
                    Text("Estándar (128 kbps)").tag(128)
                }
            } header: {
                Text("Red y rendimiento")
            }
            .listRowBackground(colors.surface)

            Section {
                Picker("Plantilla predefinida", selection: $settings.folderTemplate) {
                    Text("Artista / Álbum / Pista - Título").tag(DownloadLayout.defaultTemplate)
                    Text("Álbum / Pista - Título").tag("{album}/{track} - {title}")
                    Text("Plana (Artista - Título)").tag(DownloadLayout.flatTemplate)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Plantilla personalizada")
                        .audenFont(.labelMedium)
                    TextField("{albumArtist}/{album}/{track} - {title}", text: $settings.folderTemplate)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote.monospaced())
                    Text("Vista previa: \(DownloadLayout.preview(template: settings.folderTemplate))")
                        .font(.caption2)
                        .foregroundStyle(DownloadLayout.isValid(template: settings.folderTemplate) ? colors.onSurfaceVariant : .red)
                }

                Button("Reorganizar descargas existentes") {
                    AudenHaptics.medium()
                    withAnimation(.audenAppleSpring) {
                        manager.relocateExistingToTemplate()
                        relocatedMessage = "Carpetas actualizadas"
                    }
                }
                .buttonStyle(AudenRowPressStyle())
                if let relocatedMessage {
                    Text(relocatedMessage)
                        .font(.caption)
                        .foregroundStyle(.green)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            } header: {
                Text("Organización en app Archivos")
            } footer: {
                Text("Tokens válidos: {albumArtist}, {artist}, {album}, {title}, {year}, {track}, {disc}, {videoId}.")
            }
            .listRowBackground(colors.surface)
            .animation(.audenAppleSpring, value: settings.folderTemplate)
            .animation(.audenAppleSpring, value: relocatedMessage != nil)

            Section {
                Toggle("Guardar cover.jpg en carpeta", isOn: $settings.saveCoverJpg)
                Toggle("Guardar letras junto a la pista (.lrc/.ttml)", isOn: $settings.saveLyricsSidecar)
                Toggle("Normalizar contenedor M4A (AVAssetExportSession)", isOn: $settings.remuxWithAVFoundation)
            } header: {
                Text("Metadatos y extras")
            } footer: {
                Text("iOS no incluye FFmpeg; las descargas priorizan flujos AAC/M4A nativos con tags iTunes completos (álbum, pista, disco, año, enlace, carátula y letras) y AVAssetExportSession como respaldo.")
            }
            .listRowBackground(colors.surface)
        }
        .scrollContentBackground(.hidden)
        .background(colors.background.ignoresSafeArea())
        .tint(accent)
        .audenSoftScrollEdge()
        .sheet(isPresented: $showManagerSheet) {
            DownloadManagerSheet()
                .audenSheetStyle()
        }
    }
}
