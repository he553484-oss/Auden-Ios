// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI
import WebKit

public struct SpotifyTransferView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var router: AppRouter
    @ObservedObject private var auth = SpotifyAuthSession.shared
    @ObservedObject private var store = SpotifyMatchesStore.shared
    @ObservedObject private var localPlaylists = LocalPlaylistsStore.shared
    @Environment(\.colorScheme) private var colorScheme

    @State private var linkInput = ""
    @State private var selectedSection = 0 // 0 link/playlists, 1 albums, 2 artists
    @State private var playlists: [SpotifyPlaylistItem] = []
    @State private var albums: [SpotifyAlbumItem] = []
    @State private var artists: [SpotifyArtistItem] = []
    @State private var isLoadingLibrary = false
    @State private var errorMessage: String?
    @State private var showLoginSheet = false
    @State private var manualTarget: SpotifyTrackItem?
    @State private var manualCandidates: [Song] = []
    @State private var isSearchingManual = false
    @State private var activeTargetPlaylistId: String?

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                accountCard
                    .audenStaggeredAppear(index: 0, offsetY: 10)
                linkImportCard
                    .audenStaggeredAppear(index: 1, offsetY: 10)

                if store.isImporting {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: Double(store.progressDone), total: Double(max(1, store.progressTotal)))
                            .tint(accent)
                            .animation(.linear(duration: 0.2), value: store.progressDone)
                        Text("Emparejando canciones \(store.progressDone)/\(store.progressTotal)...")
                            .audenFont(.labelSmall)
                            .foregroundStyle(colors.onSurfaceVariant)
                            .audenNumericTransition(value: store.progressDone)
                    }
                    .padding(12)
                    .background(colors.surface, in: RoundedRectangle(cornerRadius: 12))
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if let summary = store.lastSummary {
                    Text(summary)
                        .audenFont(.labelSmall)
                        .foregroundStyle(accent)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(colors.surface, in: RoundedRectangle(cornerRadius: 12))
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if !store.unmatchedItems.isEmpty {
                    unmatchedReviewCard
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if !linkedLocalPlaylists.isEmpty {
                    linkedPlaylistsCard
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if auth.isSignedIn {
                    spotifyLibrarySection
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }

                if let err = errorMessage {
                    Text(err)
                        .audenFont(.labelSmall)
                        .foregroundStyle(colors.accentRed)
                        .transition(.opacity)
                }
            }
            .animation(.audenAppleSpring, value: store.isImporting)
            .animation(.audenAppleSpring, value: store.unmatchedItems.count)
            .animation(.audenAppleSpring, value: linkedLocalPlaylists.count)
            .animation(.audenAppleSpring, value: auth.isSignedIn)
            .animation(.audenAppleSpring, value: store.lastSummary != nil)
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, AudenLayout.bottomScrollPadding)
        }
        .background(colors.background.ignoresSafeArea())
        .tint(accent)
        .navigationTitle("Importar desde Spotify")
        .audenSoftScrollEdge()
        .sheet(isPresented: $showLoginSheet) {
            SpotifyLoginSheet { spdc in
                auth.setSpdcCookie(spdc)
                showLoginSheet = false
                Task { await loadLibrary() }
            }
            .audenSheetStyle()
        }
        .sheet(item: $manualTarget) { track in
            manualPickerSheet(for: track)
                .audenSheetStyle()
        }
        .task(id: auth.isSignedIn) {
            if auth.isSignedIn && playlists.isEmpty {
                await loadLibrary()
            }
        }
    }

    private var linkedLocalPlaylists: [LocalPlaylist] {
        localPlaylists.playlists.filter { ($0.sourceId ?? "").hasPrefix("spotify:playlist:") }
    }

    private var accountCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "music.note.list")
                .font(.title2)
                .foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(auth.isSignedIn ? "Spotify conectado (solo lectura)" : "Conectar cuenta de Spotify")
                    .audenFont(.titleMedium)
                    .foregroundStyle(colors.onSurface)
                Text(auth.isSignedIn ? "Lee tus playlists, álbumes y artistas sin modificar Spotify." : "O pega arriba cualquier enlace público sin iniciar sesión.")
                    .audenFont(.labelSmall)
                    .foregroundStyle(colors.onSurfaceVariant)
            }
            Spacer()
            if auth.isSignedIn {
                Button("Salir") {
                    AudenHaptics.light()
                    auth.signOut()
                    playlists = []
                    albums = []
                    artists = []
                }
                .audenGlassButtonStyle()
            } else {
                Button("Iniciar sesión") {
                    AudenHaptics.light()
                    showLoginSheet = true
                }
                .audenGlassButtonStyle(prominent: true)
            }
        }
        .padding(14)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var linkImportCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Importar por enlace público")
                .audenFont(.titleMedium)
            HStack(spacing: 8) {
                TextField("https://open.spotify.com/playlist/...", text: $linkInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(10)
                    .background(colors.surfaceVariant, in: RoundedRectangle(cornerRadius: 12))
                Button("Importar") {
                    AudenHaptics.medium()
                    let raw = linkInput
                    Task { await importByLink(raw) }
                }
                .audenGlassButtonStyle(prominent: true)
                .disabled(linkInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isImporting)
            }
        }
        .padding(14)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var unmatchedReviewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sin coincidencia (\(store.unmatchedItems.count)) · Corrección manual")
                .audenFont(.titleMedium)
            ForEach(store.unmatchedItems) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).audenFont(.bodyMedium)
                        Text(item.artist).audenFont(.labelSmall).foregroundStyle(colors.onSurfaceVariant)
                    }
                    Spacer()
                    Button("Elegir") {
                        manualTarget = item
                        Task {
                            isSearchingManual = true
                            manualCandidates = await store.searchManualCandidates(for: item)
                            isSearchingManual = false
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(14)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private var linkedPlaylistsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Playlists vinculadas (auto-actualización aditiva)")
                    .audenFont(.titleMedium)
                Spacer()
                Button("Actualizar todo") {
                    Task {
                        for pl in linkedLocalPlaylists {
                            _ = try? await store.refreshPlaylistAdditively(playlistId: pl.id)
                        }
                    }
                }
                .audenFont(.labelMedium)
                .foregroundStyle(accent)
            }

            ForEach(linkedLocalPlaylists) { pl in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pl.title).audenFont(.bodyMedium)
                        Text("\(pl.songs.count) canciones").audenFont(.labelSmall).foregroundStyle(colors.onSurfaceVariant)
                    }
                    Spacer()
                    Button {
                        Task { _ = try? await store.refreshPlaylistAdditively(playlistId: pl.id) }
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Actualizar playlist desde Spotify")
                }
            }
        }
        .padding(14)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private var spotifyLibrarySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            AudenSlidingPillSelector(
                options: [0, 1, 2],
                selection: $selectedSection,
                activeTint: accent,
                inactiveText: colors.onBackground
            ) { idx in
                idx == 0 ? "Playlists" : (idx == 1 ? "Álbumes" : "Artistas")
            }

            if isLoadingLibrary {
                ProgressView("Leyendo tu biblioteca de Spotify...")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                    .transition(.opacity)
            } else if selectedSection == 0 {
                ForEach(Array(playlists.enumerated()), id: \.element.id) { idx, pl in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pl.name).audenFont(.bodyMedium)
                            if let owner = pl.owner {
                                Text(owner).audenFont(.labelSmall).foregroundStyle(colors.onSurfaceVariant)
                            }
                        }
                        Spacer()
                        Button("Importar") {
                            AudenHaptics.medium()
                            Task { await importLibraryPlaylist(pl) }
                        }
                        .audenGlassButtonStyle(prominent: true, tint: accent)
                        .disabled(store.isImporting)
                    }
                    .padding(.vertical, 4)
                    .audenStaggeredAppear(index: idx, offsetY: 8)
                }
            } else if selectedSection == 1 {
                ForEach(Array(albums.enumerated()), id: \.element.id) { idx, al in
                    Button {
                        AudenHaptics.light()
                        router.push(.browseDetail(browseId: "search:\(al.name) \(al.artist)", title: al.name, subtitle: al.artist, thumbnailUrl: al.imageUrl))
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(al.name).audenFont(.bodyMedium).foregroundStyle(colors.onSurface)
                                Text(al.artist).audenFont(.labelSmall).foregroundStyle(colors.onSurfaceVariant)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(colors.onSurfaceVariant)
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(AudenRowPressStyle())
                    .audenStaggeredAppear(index: idx, offsetY: 8)
                }
            } else {
                ForEach(Array(artists.enumerated()), id: \.element.id) { idx, ar in
                    HStack {
                        Text(ar.name).audenFont(.bodyMedium)
                        Spacer()
                        Text("Seguido").audenFont(.labelSmall).foregroundStyle(colors.onSurfaceVariant)
                    }
                    .padding(.vertical, 4)
                    .audenStaggeredAppear(index: idx, offsetY: 8)
                }
            }
        }
        .padding(14)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: 14))
        .animation(.audenAppleSpring, value: selectedSection)
        .animation(.audenAppleSpring, value: isLoadingLibrary)
    }

    private func manualPickerSheet(for item: SpotifyTrackItem) -> some View {
        NavigationStack {
            List {
                Section("Buscando en YouTube Music") {
                    Text("\(item.title) — \(item.artist)")
                        .audenFont(.titleMedium)
                        .foregroundStyle(colors.onBackground)
                }
                .listRowBackground(colors.surface)

                if isSearchingManual {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(manualCandidates) { cand in
                        Button {
                            store.overrideMatch(spotifyTrack: item, with: cand, playlistId: activeTargetPlaylistId)
                            manualTarget = nil
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(cand.title)
                                    .audenFont(.bodyMedium)
                                    .foregroundStyle(colors.onBackground)
                                Text("\(cand.artist)\(cand.albumName.map { " · \($0)" } ?? "")")
                                    .audenFont(.labelSmall)
                                    .foregroundStyle(colors.onSurfaceVariant)
                            }
                        }
                        .listRowBackground(colors.surface)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(colors.background.ignoresSafeArea())
            .tint(accent)
            .navigationTitle("Corregir coincidencia")
            .navigationBarTitleDisplayMode(.inline)
            .audenSoftScrollEdge()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { manualTarget = nil }
                }
            }
        }
    }

    private func importByLink(_ raw: String) async {
        errorMessage = nil
        do {
            if let deezer = DeezerImporter.parse(input: raw) {
                let collection = try await DeezerImporter.fetchCollection(link: raw)
                let pl = SpotifyPlaylistItem(
                    id: "deezer:\(deezer.type):\(deezer.id)",
                    name: collection.title,
                    owner: "Deezer",
                    imageUrl: nil
                )
                let created = try await store.importPlaylist(pl, tracks: collection.tracks)
                activeTargetPlaylistId = created.id
                linkInput = ""
                return
            }

            let fetched = try await SpotifyClient.shared.fetchPublicPlaylist(input: raw)
            let created = try await store.importPlaylist(fetched.playlist, tracks: fetched.tracks)
            activeTargetPlaylistId = created.id
            linkInput = ""
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func importLibraryPlaylist(_ pl: SpotifyPlaylistItem) async {
        errorMessage = nil
        do {
            let tracks = try await SpotifyClient.shared.playlistTracks(playlistId: pl.id)
            let created = try await store.importPlaylist(pl, tracks: tracks)
            activeTargetPlaylistId = created.id
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadLibrary() async {
        isLoadingLibrary = true
        errorMessage = nil
        defer { isLoadingLibrary = false }
        do {
            async let pls = SpotifyClient.shared.playlists()
            async let albs = SpotifyClient.shared.albums()
            async let arts = SpotifyClient.shared.artists()
            (playlists, albums, artists) = try await (pls, albs, arts)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

public struct SpotifyLoginSheet: UIViewRepresentable {
    public let onConnected: (String) -> Void

    public init(onConnected: @escaping (String) -> Void) {
        self.onConnected = onConnected
    }

    public func makeCoordinator() -> Coordinator { Coordinator(onConnected: onConnected) }

    public func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        wv.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148 Safari/604.1"
        wv.load(URLRequest(url: URL(string: "https://accounts.spotify.com/login?continue=https%3A%2F%2Fopen.spotify.com%2F")!))
        return wv
    }

    public func updateUIView(_ uiView: WKWebView, context: Context) {}

    public final class Coordinator: NSObject, WKNavigationDelegate {
        let onConnected: (String) -> Void
        private var finished = false

        init(onConnected: @escaping (String) -> Void) {
            self.onConnected = onConnected
        }

        public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !finished, let url = webView.url?.absoluteString, url.hasPrefix("https://open.spotify.com") else { return }
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.finished,
                      let spdc = cookies.first(where: { $0.name == "sp_dc" && $0.domain.contains("spotify.com") })?.value,
                      !spdc.isEmpty else { return }
                self.finished = true
                DispatchQueue.main.async {
                    self.onConnected(spdc)
                }
            }
        }
    }
}
