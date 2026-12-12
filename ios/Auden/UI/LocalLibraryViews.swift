// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI

public enum LocalLibraryTab: String, CaseIterable, Identifiable {
    case songs = "Canciones"
    case genres = "Géneros"
    case folders = "Carpetas"
    case playlists = "Playlists"

    public var id: String { rawValue }
}

public struct LocalLibraryView: View {
    @ObservedObject private var indexer = LibraryIndexer.shared
    @ObservedObject private var playlistStore = LocalPlaylistsStore.shared
    @ObservedObject private var identifier = TrackIdentifier.shared
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @EnvironmentObject private var player: AudioPlayerEngine
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedTab: LocalLibraryTab = .songs
    @State private var sortOrder: LocalLibrarySort = .recentlyAdded
    @State private var filterText: String = ""
    @State private var showFilePicker = false
    @State private var showFolderPicker = false
    @State private var showNewPlaylistAlert = false
    @State private var newPlaylistTitle = ""
    @State private var trackForPlaylist: TrackRecord?
    @State private var trackForManualLink: TrackRecord?
    @State private var showReviewSheet = false

    public init(initialTab: LocalLibraryTab = .songs) {
        _selectedTab = State(initialValue: initialTab)
    }

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        VStack(spacing: 0) {
            AudenSlidingPillSelector(
                options: LocalLibraryTab.allCases,
                selection: $selectedTab,
                activeTint: accent,
                inactiveText: colors.onBackground,
                label: \.rawValue
            )
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            statusBanner

            Group {
                switch selectedTab {
                case .songs:
                    songsListView
                        .transition(.opacity.combined(with: .move(edge: .leading)))
                case .genres:
                    genresListView
                        .transition(.opacity)
                case .folders:
                    foldersListView
                        .transition(.opacity)
                case .playlists:
                    playlistsListView
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                }

                LyricsBatchProgressBanner()
                    .padding(.vertical, 4)
            }
            .animation(.audenAppleSpring, value: selectedTab)
        }
        .background(colors.background.ignoresSafeArea())
        .navigationTitle("Música local")
        .navigationBarTitleDisplayMode(.inline)
        .audenSoftScrollEdge()
        .searchable(text: $filterText, prompt: "Filtrar canciones, géneros o carpetas")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        Task { await indexer.requestMediaPermissionAndSync() }
                    } label: {
                        Label("Escanear biblioteca y archivos", systemImage: "arrow.clockwise")
                    }
                    Button {
                        showFilePicker = true
                    } label: {
                        Label("Importar archivos de audio", systemImage: "doc.badge.plus")
                    }
                    Button {
                        showFolderPicker = true
                    } label: {
                        Label("Añadir carpeta", systemImage: "folder.badge.plus")
                    }
                    Divider()
                    Button {
                        identifier.start()
                    } label: {
                        Label("Identificar canciones con YTM", systemImage: "sparkle.magnifyingglass")
                    }
                    Button {
                        let songs = indexer.tracks.map { $0.toSong() }
                        LyricsBatchManager.shared.start(songs: songs, title: "Biblioteca local")
                    } label: {
                        Label("Buscar letras en lote", systemImage: "text.quote")
                    }
                    if !identifier.pendingReview.isEmpty {
                        Button {
                            showReviewSheet = true
                        } label: {
                            Label("Revisar sugerencias (\(identifier.pendingReview.count))", systemImage: "checkmark.circle")
                        }
                    }
                    if selectedTab == .songs {
                        Divider()
                        Picker("Ordenar por", selection: $sortOrder) {
                            ForEach(LocalLibrarySort.allCases) { sort in
                                Text(sort.label).tag(sort)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(accent)
                }
            }
        }
        .sheet(isPresented: $showFilePicker) {
            DocumentPickerSheet(allowFolders: false) { urls in
                Task { await indexer.addDocumentURLs(urls) }
            }
            .audenSheetStyle()
        }
        .sheet(isPresented: $showFolderPicker) {
            DocumentPickerSheet(allowFolders: true) { urls in
                Task { await indexer.addDocumentURLs(urls) }
            }
            .audenSheetStyle()
        }
        .sheet(item: $trackForPlaylist) { track in
            AddToLocalPlaylistSheet(song: track.toSong())
                .environmentObject(theme)
                .audenSheetStyle()
        }
        .sheet(item: $trackForManualLink) { track in
            TrackManualLinkSheet(track: track)
                .environmentObject(theme)
                .audenSheetStyle()
        }
        .sheet(isPresented: $showReviewSheet) {
            TrackReviewQueueSheet()
                .environmentObject(theme)
                .audenSheetStyle()
        }
        .alert("Nueva playlist local", isPresented: $showNewPlaylistAlert) {
            TextField("Nombre", text: $newPlaylistTitle)
            Button("Crear") {
                let clean = newPlaylistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    _ = try? playlistStore.create(title: clean)
                }
                newPlaylistTitle = ""
            }
            Button("Cancelar", role: .cancel) { newPlaylistTitle = "" }
        }
    }

    @ViewBuilder
    private var statusBanner: some View {
        if indexer.state == .scanning {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Indexando música local...")
                    .audenFont(.labelMedium)
                    .foregroundStyle(colors.onSurfaceVariant)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .transition(.opacity.combined(with: .move(edge: .top)))
        } else if identifier.progress.running {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Identificando \(identifier.progress.done)/\(identifier.progress.total)...")
                    .audenFont(.labelMedium)
                    .foregroundStyle(accent)
                    .audenNumericTransition(value: identifier.progress.done)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .transition(.opacity.combined(with: .move(edge: .top)))
        } else if !identifier.pendingReview.isEmpty {
            Button {
                showReviewSheet = true
            } label: {
                HStack {
                    Image(systemName: "wand.and.stars")
                        .foregroundStyle(accent)
                    Text("\(identifier.pendingReview.count) coincidencias sugeridas para revisar")
                        .audenFont(.labelMedium)
                        .foregroundStyle(colors.onBackground)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12))
                        .foregroundStyle(colors.onSurfaceVariant)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(colors.surfaceVariant, in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            }
            .buttonStyle(AudenRowPressStyle())
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    private var filteredSongs: [TrackRecord] {
        let base = indexer.sortedTracks(sortOrder)
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.title.lowercased().contains(q)
                || $0.artist.lowercased().contains(q)
                || ($0.album?.lowercased().contains(q) ?? false)
        }
    }

    private var songsListView: some View {
        Group {
            if filteredSongs.isEmpty {
                emptyStateView(
                    icon: "music.note",
                    title: "Sin canciones locales",
                    subtitle: "Importa archivos o carpetas desde Archivos, o concede acceso a la biblioteca del iPhone."
                )
            } else {
                let songs = filteredSongs.map { $0.toSong() }
                List {
                    ForEach(Array(filteredSongs.enumerated()), id: \.element.id) { index, record in
                        let song = record.toSong()
                        HStack(spacing: 10) {
                            SongRowView(
                                song: song,
                                isPlaying: player.currentSong?.localUri == song.localUri && song.localUri != nil,
                                colors: colors,
                                accent: accent
                            ) {
                                router.playContext(
                                    songs: songs,
                                    startIndex: index,
                                    artworkController: artworkController,
                                    source: QueueSource(title: "Música local", type: .browse)
                                )
                            }
                            if record.videoId != nil {
                                Image(systemName: "link.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(accent)
                                    .accessibilityLabel("Vinculada con YouTube Music")
                            }
                        }
                        .audenStaggeredAppear(index: index, offsetY: 8)
                        .contextMenu {
                            Button {
                                player.enqueue(song, playNext: true)
                            } label: {
                                Label("Reproducir siguiente", systemImage: "text.insert")
                            }
                            Button {
                                player.enqueue(song, playNext: false)
                            } label: {
                                Label("Añadir a la cola", systemImage: "text.append")
                            }
                            Button {
                                trackForPlaylist = record
                            } label: {
                                Label("Añadir a playlist local", systemImage: "plus.rectangle.on.folder")
                            }
                            Divider()
                            Button {
                                trackForManualLink = record
                            } label: {
                                Label("Vincular con YouTube Music", systemImage: "link")
                            }
                            if record.videoId != nil, let id = record.id {
                                Button(role: .destructive) {
                                    identifier.unlink(trackId: id)
                                } label: {
                                    Label("Desvincular de YTM", systemImage: "link.badge.plus")
                                }
                            }
                        }
                    }
                    .listRowBackground(colors.surface)
                }
                .scrollContentBackground(.hidden)
                .animation(.audenAppleSpring, value: filteredSongs.count)
                .safeAreaInset(edge: .bottom) { Color.clear.frame(height: AudenLayout.bottomScrollPadding) }
            }
        }
    }

    private var genresListView: some View {
        let groups = indexer.genres.filter {
            filterText.isEmpty || $0.name.localizedCaseInsensitiveContains(filterText)
        }
        return Group {
            if groups.isEmpty {
                emptyStateView(icon: "guitars.fill", title: "Sin géneros", subtitle: "Escanea tu música para agrupar por género.")
            } else {
                List(Array(groups.enumerated()), id: \.element.id) { idx, group in
                    NavigationLink {
                        LocalTrackGroupView(title: group.name, records: group.tracks)
                    } label: {
                        HStack {
                            Image(systemName: "guitars.fill")
                                .foregroundStyle(accent)
                            Text(group.name)
                                .foregroundStyle(colors.onBackground)
                            Spacer()
                            Text("\(group.tracks.count)")
                                .audenFont(.labelMedium)
                                .foregroundStyle(colors.onSurfaceVariant)
                        }
                        .audenStaggeredAppear(index: idx, offsetY: 8)
                    }
                    .listRowBackground(colors.surface)
                }
                .scrollContentBackground(.hidden)
                .safeAreaInset(edge: .bottom) { Color.clear.frame(height: AudenLayout.bottomScrollPadding) }
            }
        }
    }

    private var foldersListView: some View {
        let groups = indexer.folders.filter {
            filterText.isEmpty || $0.displayName.localizedCaseInsensitiveContains(filterText)
        }
        return Group {
            if groups.isEmpty {
                emptyStateView(icon: "folder.fill", title: "Sin carpetas", subtitle: "Añade carpetas desde el menú ⋯ arriba a la derecha.")
            } else {
                List(Array(groups.enumerated()), id: \.element.id) { idx, group in
                    NavigationLink {
                        LocalTrackGroupView(title: group.displayName, records: group.tracks)
                    } label: {
                        HStack {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(group.displayName)
                                    .foregroundStyle(colors.onBackground)
                                Text(group.path)
                                    .audenFont(.labelSmall)
                                    .foregroundStyle(colors.onSurfaceVariant)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text("\(group.tracks.count)")
                                .audenFont(.labelMedium)
                                .foregroundStyle(colors.onSurfaceVariant)
                        }
                        .audenStaggeredAppear(index: idx, offsetY: 8)
                    }
                    .listRowBackground(colors.surface)
                }
                .scrollContentBackground(.hidden)
                .safeAreaInset(edge: .bottom) { Color.clear.frame(height: AudenLayout.bottomScrollPadding) }
            }
        }
    }

    private var playlistsListView: some View {
        let lists = playlistStore.playlists.filter {
            filterText.isEmpty || $0.title.localizedCaseInsensitiveContains(filterText)
        }
        return List {
            Section {
                Button {
                    showNewPlaylistAlert = true
                } label: {
                    Label("Crear playlist local", systemImage: "plus.circle.fill")
                        .foregroundStyle(accent)
                }
                .buttonStyle(AudenRowPressStyle())
            }
            .listRowBackground(colors.surface)

            Section("Playlists en este dispositivo") {
                if lists.isEmpty {
                    Text("Aún no hay playlists locales. Crea una sin necesidad de cuenta.")
                        .audenFont(.bodyMedium)
                        .foregroundStyle(colors.onSurfaceVariant)
                } else {
                    ForEach(Array(lists.enumerated()), id: \.element.id) { idx, pl in
                        NavigationLink {
                            LocalPlaylistDetailView(playlistId: pl.id)
                        } label: {
                            HStack(spacing: 12) {
                                RemoteArtworkView(
                                    urlString: playlistStore.coverURL(for: pl),
                                    px: Song.rowArtPx,
                                    cornerRadius: 8
                                )
                                .frame(width: 50, height: 50)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        if pl.pinned {
                                            Image(systemName: "pin.fill")
                                                .font(.system(size: 11))
                                                .foregroundStyle(accent)
                                        }
                                        Text(pl.title)
                                            .audenFont(.titleMedium)
                                            .foregroundStyle(colors.onBackground)
                                    }
                                    Text("\(pl.songs.count) canciones")
                                        .audenFont(.labelMedium)
                                        .foregroundStyle(colors.onSurfaceVariant)
                                }
                            }
                            .audenStaggeredAppear(index: idx, offsetY: 8)
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Eliminar", role: .destructive) {
                                withAnimation(.audenAppleSpring) {
                                    try? playlistStore.delete(playlistId: pl.id)
                                }
                            }
                            Button(pl.pinned ? "Desfijar" : "Fijar") {
                                withAnimation(.audenAppleSpring) {
                                    try? playlistStore.togglePin(playlistId: pl.id)
                                }
                            }
                            .tint(accent)
                        }
                    }
                }
            }
            .listRowBackground(colors.surface)
        }
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: AudenLayout.bottomScrollPadding) }
    }

    private func emptyStateView(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(colors.onSurfaceVariant)
                .audenPulseGlow(active: true, color: accent.opacity(0.45), radius: 14)
            Text(title)
                .audenFont(.titleLarge)
                .foregroundStyle(colors.onBackground)
            Text(subtitle)
                .audenFont(.bodyMedium)
                .foregroundStyle(colors.onSurfaceVariant)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            HStack(spacing: 10) {
                Button("Escanear") {
                    AudenHaptics.light()
                    Task { await indexer.requestMediaPermissionAndSync() }
                }
                .audenGlassButtonStyle(prominent: true)
                Button("Importar archivos") {
                    AudenHaptics.light()
                    showFilePicker = true
                }
                .audenGlassButtonStyle()
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }
}

public struct LocalTrackGroupView: View {
    public let title: String
    public let records: [TrackRecord]

    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @EnvironmentObject private var player: AudioPlayerEngine
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        let songs = records.map { $0.toSong() }
        List {
            ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                SongRowView(
                    song: song,
                    isPlaying: player.currentSong?.localUri == song.localUri && song.localUri != nil,
                    colors: colors,
                    accent: accent
                ) {
                    router.playContext(
                        songs: songs,
                        startIndex: index,
                        artworkController: artworkController,
                        source: QueueSource(title: title, type: .browse)
                    )
                }
                .audenStaggeredAppear(index: index, offsetY: 8)
                .listRowBackground(colors.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .background(colors.background.ignoresSafeArea())
        .tint(accent)
        .navigationTitle(title)
        .audenSoftScrollEdge()
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: AudenLayout.bottomScrollPadding) }
    }
}

public struct LocalPlaylistDetailView: View {
    public let playlistId: String

    @ObservedObject private var playlistStore = LocalPlaylistsStore.shared
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @EnvironmentObject private var player: AudioPlayerEngine
    @Environment(\.colorScheme) private var colorScheme
    @State private var showRenameAlert = false
    @State private var renameText = ""

    public init(playlistId: String) {
        self.playlistId = playlistId
    }

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }
    private var playlist: LocalPlaylist? { playlistStore.playlist(id: playlistId) }

    public var body: some View {
        Group {
            if let playlist {
                List {
                    Section {
                        VStack(spacing: 14) {
                            RemoteArtworkView(
                                urlString: playlistStore.coverURL(for: playlist),
                                px: Song.headerArtPx,
                                cornerRadius: 16
                            )
                            .frame(width: 190, height: 190)
                            .shadow(radius: 14)
                            .audenStaggeredAppear(index: 0, offsetY: 10)

                            Text(playlist.title)
                                .audenFont(.headlineMedium)
                                .foregroundStyle(colors.onBackground)

                            Button {
                                AudenHaptics.medium()
                                if !playlist.songs.isEmpty {
                                    router.playContext(
                                        songs: playlist.songs,
                                        startIndex: 0,
                                        artworkController: artworkController,
                                        source: QueueSource(title: playlist.title, type: .browse, id: playlist.id)
                                    )
                                }
                            } label: {
                                Label("Reproducir", systemImage: "play.fill")
                                    .audenFont(.titleMedium)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 24)
                                    .padding(.vertical, 10)
                                    .background(accent, in: Capsule())
                            }
                            .buttonStyle(AudenCardPressStyle())
                            .disabled(playlist.songs.isEmpty)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                    .listRowBackground(Color.clear)

                    Section("Canciones (\(playlist.songs.count))") {
                        ForEach(Array(playlist.songs.enumerated()), id: \.offset) { index, song in
                            SongRowView(
                                song: song,
                                isPlaying: player.currentSong?.videoId == song.videoId,
                                colors: colors,
                                accent: accent
                            ) {
                                router.playContext(
                                    songs: playlist.songs,
                                    startIndex: index,
                                    artworkController: artworkController,
                                    source: QueueSource(title: playlist.title, type: .browse, id: playlist.id)
                                )
                            }
                            .audenStaggeredAppear(index: index, offsetY: 8)
                        }
                        .onMove { source, destination in
                            try? playlistStore.moveSongs(in: playlist.id, from: source, to: destination)
                        }
                        .onDelete { offsets in
                            for index in offsets.sorted(by: >) {
                                try? playlistStore.removeSong(at: index, from: playlist.id)
                            }
                        }
                    }
                    .listRowBackground(colors.surface)
                }
                .scrollContentBackground(.hidden)
                .background(colors.background.ignoresSafeArea())
                .tint(accent)
                .navigationTitle(playlist.title)
                .navigationBarTitleDisplayMode(.inline)
                .audenSoftScrollEdge()
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        EditButton()
                        Menu {
                            if (playlist.sourceId ?? "").hasPrefix("spotify:playlist:") {
                                Button {
                                    Task { _ = try? await SpotifyMatchesStore.shared.refreshPlaylistAdditively(playlistId: playlist.id) }
                                } label: {
                                    Label("Actualizar desde Spotify", systemImage: "arrow.triangle.2.circlepath")
                                }
                            }
                            Button {
                                renameText = playlist.title
                                showRenameAlert = true
                            } label: {
                                Label("Renombrar playlist", systemImage: "pencil")
                            }
                            Section("Exportar") {
                                ForEach(PlaylistFileFormat.allCases) { fmt in
                                    Button {
                                        _ = try? PlaylistTransferIO.exportToFilesDirectory(playlist: playlist, format: fmt)
                                    } label: {
                                        Label("Exportar \(fmt.title)", systemImage: "square.and.arrow.up")
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("Opciones de playlist")
                    }
                }
                .alert("Renombrar playlist", isPresented: $showRenameAlert) {
                    TextField("Título", text: $renameText)
                    Button("Guardar") {
                        try? playlistStore.rename(playlistId: playlist.id, title: renameText)
                    }
                    Button("Cancelar", role: .cancel) {}
                }
            } else {
                Text("Playlist no encontrada")
                    .foregroundStyle(colors.onSurfaceVariant)
            }
        }
    }
}

private struct AddToLocalPlaylistSheet: View {
    let song: Song
    @ObservedObject private var playlistStore = LocalPlaylistsStore.shared
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var newName = ""

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    var body: some View {
        NavigationStack {
            List {
                Section("Crear nueva") {
                    HStack {
                        TextField("Nombre de la playlist", text: $newName)
                        Button("Crear") {
                            let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !clean.isEmpty else { return }
                            _ = try? playlistStore.create(title: clean, songs: [song])
                            dismiss()
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(accent)
                    }
                }
                .listRowBackground(colors.surface)

                Section("Playlists existentes") {
                    ForEach(playlistStore.playlists) { pl in
                        Button {
                            try? playlistStore.addSongs([song], to: pl.id)
                            dismiss()
                        } label: {
                            HStack {
                                Text(pl.title).foregroundStyle(colors.onBackground)
                                Spacer()
                                Text("\(pl.songs.count)").foregroundStyle(colors.onSurfaceVariant)
                            }
                        }
                    }
                }
                .listRowBackground(colors.surface)
            }
            .scrollContentBackground(.hidden)
            .background(colors.background.ignoresSafeArea())
            .tint(accent)
            .navigationTitle("Añadir a playlist")
            .navigationBarTitleDisplayMode(.inline)
            .audenSoftScrollEdge()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cerrar") { dismiss() }
                }
            }
        }
    }
}

private struct TrackManualLinkSheet: View {
    let track: TrackRecord
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var query: String = ""
    @State private var candidates: [Song] = []
    @State private var isSearching = false

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    var body: some View {
        NavigationStack {
            List {
                if isSearching {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    ForEach(candidates) { song in
                        SongRowView(song: song, isPlaying: false, colors: colors, accent: accent) {
                            if let id = track.id {
                                TrackIdentifier.shared.linkManually(trackId: id, to: song)
                            }
                            dismiss()
                        }
                        .listRowBackground(colors.surface)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(colors.background.ignoresSafeArea())
            .tint(accent)
            .navigationTitle("Vincular «\(track.title)»")
            .navigationBarTitleDisplayMode(.inline)
            .audenSoftScrollEdge()
            .searchable(text: $query)
            .onSubmit(of: .search) { Task { await runSearch() } }
            .task {
                query = "\(track.title) \(track.artist)"
                await runSearch()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cerrar") { dismiss() }
                }
            }
        }
    }

    private func runSearch() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearching = true
        defer { isSearching = false }
        if let page = try? await YtMusicRepository.shared.searchPage(query: q, filter: .songs) {
            candidates = page.rows.compactMap {
                if case .track(let s) = $0 { return s }
                if case .topTrack(let s) = $0 { return s }
                return nil
            }
        }
    }
}

private struct TrackReviewQueueSheet: View {
    @ObservedObject private var identifier = TrackIdentifier.shared
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    var body: some View {
        NavigationStack {
            List {
                ForEach(identifier.pendingReview) { record in
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(record.title) — \(record.artist)")
                            .audenFont(.titleMedium)
                            .foregroundStyle(colors.onBackground)
                        Text("Sugerencia: \(record.suggestedTitle ?? "") · \(record.suggestedArtist ?? "")")
                            .audenFont(.bodyMedium)
                            .foregroundStyle(accent)
                        HStack(spacing: 10) {
                            Button {
                                AudenHaptics.selection()
                                if let id = record.id { identifier.acceptSuggestion(trackId: id) }
                            } label: {
                                Text("Aceptar")
                                    .audenFont(.labelMedium)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(accent, in: Capsule())
                            }
                            .buttonStyle(.borderless)

                            Button(role: .destructive) {
                                AudenHaptics.light()
                                if let id = record.id { identifier.rejectSuggestion(trackId: id) }
                            } label: {
                                Text("Rechazar")
                                    .audenFont(.labelMedium)
                                    .foregroundStyle(colors.accentRed)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(colors.surfaceVariant, in: Capsule())
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(colors.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(colors.background.ignoresSafeArea())
            .tint(accent)
            .navigationTitle("Coincidencias sugeridas")
            .navigationBarTitleDisplayMode(.inline)
            .audenSoftScrollEdge()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Listo") { dismiss() }
                }
            }
        }
    }
}
