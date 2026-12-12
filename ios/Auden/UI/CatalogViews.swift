// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI
import UIKit

// MARK: - Shared Components

public struct RemoteArtworkView: View {
    public let urlString: String?
    public let px: Int
    public let cornerRadius: CGFloat
    public let isCircle: Bool

    public init(urlString: String?, px: Int = Song.cardArtPx, cornerRadius: CGFloat = 12, isCircle: Bool = false) {
        self.urlString = urlString
        self.px = px
        self.cornerRadius = cornerRadius
        self.isCircle = isCircle
    }

    private var resolvedURL: URL? {
        guard let raw = ArtworkURLHelper.artworkAt(urlString, px: px) ?? urlString else { return nil }
        return URL(string: raw)
    }

    public var body: some View {
        Group {
            if let resolvedURL {
                CachedRemoteArtworkImage(
                    url: resolvedURL,
                    targetPx: px,
                    isCircle: isCircle
                )
            } else {
                placeholder
            }
        }
        .clipShape(isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)))
    }

    private var placeholder: some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.18))
            .overlay(
                Image(systemName: isCircle ? "person.fill" : "music.note")
                    .foregroundStyle(.secondary)
            )
    }
}

private struct CachedRemoteArtworkImage: View {
    let url: URL
    let targetPx: Int
    let isCircle: Bool

    @State private var loadedKey: String?
    @State private var loadedImage: UIImage?

    private var cacheKey: String {
        AudenImageCache.shared.cacheKey(for: url, targetPx: targetPx)
    }

    private var currentImage: UIImage? {
        if loadedKey == cacheKey, let loadedImage {
            return loadedImage
        }
        return AudenImageCache.shared.cachedImage(for: url, targetPx: targetPx)
    }

    var body: some View {
        Group {
            if let uiImage = currentImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Rectangle()
                    .fill(Color.secondary.opacity(0.18))
                    .overlay(
                        Image(systemName: isCircle ? "person.fill" : "music.note")
                            .foregroundStyle(.secondary)
                    )
            }
        }
        .task(id: cacheKey) {
            let key = cacheKey
            if AudenImageCache.shared.cachedImage(for: url, targetPx: targetPx) != nil {
                return
            }
            if let img = await AudenImageCache.shared.image(for: url, targetPx: targetPx), !Task.isCancelled {
                loadedKey = key
                loadedImage = img
            }
        }
    }
}

private struct AnyShape: Shape {
    private let builder: (CGRect) -> Path
    init<S: Shape>(_ shape: S) {
        builder = { shape.path(in: $0) }
    }
    func path(in rect: CGRect) -> Path { builder(rect) }
}

public struct SongRowView: View {
    public let song: Song
    public let isPlaying: Bool
    public let colors: AppThemeColors
    public let accent: Color
    public let onTap: () -> Void

    public init(song: Song, isPlaying: Bool, colors: AppThemeColors, accent: Color, onTap: @escaping () -> Void) {
        self.song = song
        self.isPlaying = isPlaying
        self.colors = colors
        self.accent = accent
        self.onTap = onTap
    }

    public var body: some View {
        HStack(spacing: 8) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    RemoteArtworkView(urlString: song.thumbnailUrl, px: Song.rowArtPx, cornerRadius: 8)
                        .frame(width: 50, height: 50)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(isPlaying ? accent : .clear, lineWidth: 2)
                        )

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(song.title)
                                .audenFont(.titleMedium)
                                .foregroundStyle(isPlaying ? accent : colors.onBackground)
                                .lineLimit(1)
                            if song.isExplicit == true {
                                Text("E")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(colors.onSurfaceVariant)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(colors.surfaceVariant, in: RoundedRectangle(cornerRadius: 3))
                            }
                        }
                        Text(song.artist)
                            .audenFont(.bodyMedium)
                            .foregroundStyle(colors.onSurfaceVariant)
                            .lineLimit(1)
                    }

                    Spacer()

                    if let duration = song.durationText {
                        Text(duration)
                            .audenFont(.labelMedium)
                            .foregroundStyle(colors.onSurfaceVariant)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !song.videoId.hasPrefix("local:") && !song.videoId.hasPrefix("file:") {
                TrackDownloadButton(song: song, tint: accent)
            }
        }
    }
}

public struct HomeShelfSectionView: View {
    public let shelf: HomeShelf
    public let colors: AppThemeColors
    public let accent: Color
    public let isFeatured: Bool
    public let onSelectItem: (ShelfItem) -> Void
    public let onShowAll: () -> Void

    public init(
        shelf: HomeShelf,
        colors: AppThemeColors,
        accent: Color,
        isFeatured: Bool = false,
        onSelectItem: @escaping (ShelfItem) -> Void,
        onShowAll: @escaping () -> Void
    ) {
        self.shelf = shelf
        self.colors = colors
        self.accent = accent
        self.isFeatured = isFeatured
        self.onSelectItem = onSelectItem
        self.onShowAll = onShowAll
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                AudenHaptics.light()
                onShowAll()
            } label: {
                HStack(spacing: 5) {
                    VStack(alignment: .leading, spacing: 2) {
                        if !shelf.subtitle.isEmpty {
                            Text(shelf.subtitle)
                                .audenFont(.labelMedium)
                                .foregroundStyle(colors.onSurfaceVariant)
                        }
                        HStack(spacing: 4) {
                            Text(shelf.title)
                                .audenFont(.headlineMedium)
                                .foregroundStyle(colors.onBackground)
                            if shelf.items.count > 4 {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(colors.onSurfaceVariant)
                            }
                        }
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(shelf.items.count <= 4)

            if shelf.layout == .list {
                let columns = stride(from: 0, to: min(shelf.items.count, 16), by: 4).map {
                    Array(shelf.items[$0..<min($0 + 4, shelf.items.count)])
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                            VStack(spacing: 10) {
                                ForEach(column) { item in
                                    Button {
                                        AudenHaptics.light()
                                        onSelectItem(item)
                                    } label: {
                                        HStack(spacing: 12) {
                                            RemoteArtworkView(
                                                urlString: item.thumbnailUrl,
                                                px: Song.rowArtPx,
                                                cornerRadius: 8,
                                                isCircle: item.isArtist
                                            )
                                            .frame(width: 50, height: 50)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(item.title)
                                                    .audenFont(.titleMedium)
                                                    .foregroundStyle(colors.onBackground)
                                                    .lineLimit(1)
                                                Text(item.subtitle)
                                                    .audenFont(.bodyMedium)
                                                    .foregroundStyle(colors.onSurfaceVariant)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                            Image(systemName: item.browseId != nil ? "chevron.right" : "play.fill")
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(colors.onSurfaceVariant)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .frame(width: columns.count > 1 ? 304 : 330, alignment: .topLeading)
                        }
                    }
                }
            } else if isFeatured && shelf.layout != .video {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(shelf.items) { item in
                            Button {
                                AudenHaptics.light()
                                onSelectItem(item)
                            } label: {
                                ZStack(alignment: .bottomLeading) {
                                    RemoteArtworkView(
                                        urlString: item.thumbnailUrl,
                                        px: Song.playerArtPx,
                                        cornerRadius: 14,
                                        isCircle: false
                                    )
                                    .frame(width: 214, height: 284)

                                    LinearGradient(
                                        colors: [.clear, Color.black.opacity(0.28), Color.black.opacity(0.84)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.title)
                                            .audenFont(.titleMedium)
                                            .fontWeight(.bold)
                                            .foregroundStyle(.white)
                                            .lineLimit(2)
                                        if !item.subtitle.isEmpty {
                                            Text(item.subtitle)
                                                .audenFont(.labelMedium)
                                                .foregroundStyle(.white.opacity(0.78))
                                                .lineLimit(1)
                                        }
                                    }
                                    .padding(14)
                                }
                                .frame(width: 214, height: 284)
                                .shadow(color: .black.opacity(0.24), radius: 10, y: 5)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else {
                let cardWidth: CGFloat = shelf.layout == .video ? 220 : 156
                let cardHeight: CGFloat = shelf.layout == .video ? 124 : 156
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(shelf.items) { item in
                            Button {
                                AudenHaptics.light()
                                onSelectItem(item)
                            } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    RemoteArtworkView(
                                        urlString: item.thumbnailUrl,
                                        px: Song.cardArtPx,
                                        cornerRadius: 12,
                                        isCircle: item.isArtist
                                    )
                                    .frame(width: cardWidth, height: cardHeight)
                                    .shadow(color: .black.opacity(0.18), radius: 6, y: 3)

                                    Text(item.title)
                                        .audenFont(.titleMedium)
                                        .foregroundStyle(colors.onBackground)
                                        .lineLimit(1)
                                    if !item.subtitle.isEmpty {
                                        Text(item.subtitle)
                                            .audenFont(.labelMedium)
                                            .foregroundStyle(colors.onSurfaceVariant)
                                            .lineLimit(1)
                                    }
                                }
                                .frame(width: cardWidth, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Home Feed

@MainActor
public final class HomeFeedViewModel: ObservableObject {
    @Published public private(set) var shelves: [HomeShelf] = []
    @Published public private(set) var isLoading = false
    @Published public private(set) var isLoadingMore = false
    @Published public private(set) var errorMessage: String?
    @Published public var homeSettings: HomeSettings {
        didSet {
            saveSettings()
            recomputeComposed()
        }
    }

    private var remoteShelves: [HomeShelf] = []
    private var localShelves: [LocalShelf] = []
    private var continuationToken: String?
    private let defaults = UserDefaults.standard
    private let weightKey = "auden.home.localWeight"

    public init() {
        let weight = UserDefaults.standard.object(forKey: "auden.home.localWeight") as? Int ?? HomeSettings.defaultWeight
        self.homeSettings = HomeSettings(localWeight: weight)
    }

    public func loadIfNeeded() async {
        guard shelves.isEmpty && !isLoading else { return }
        await reload()
    }

    public func reload() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        self.localShelves = LocalPlaylistsStore.shared.buildLocalShelves(localTracks: LibraryIndexer.shared.tracks)

        do {
            async let feedTask = YtMusicRepository.shared.home()
            async let recentTask = YtMusicRepository.shared.homeRecentlyPlayed()
            let feed = try await feedTask
            let recent = await recentTask

            var merged: [HomeShelf] = []
            if let recent { merged.append(recent) }
            merged.append(contentsOf: feed.shelves)

            for browseId in YtMusicRepository.homeSupplementBrowseIds {
                if let supp = try? await YtMusicRepository.shared.homeSupplement(browseId: browseId) {
                    let unique = supp.withoutRepeats(of: merged)
                    merged.append(contentsOf: unique)
                }
            }

            self.remoteShelves = merged
            self.continuationToken = feed.continuation
            recomputeComposed()
        } catch {
            if localShelves.isEmpty {
                self.errorMessage = error.localizedDescription
            } else {
                recomputeComposed()
            }
        }
    }

    public func loadMoreIfNeeded() async {
        guard let token = continuationToken, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let next = try? await YtMusicRepository.shared.moreHome(token: token) {
            let unique = next.shelves.withoutRepeats(of: remoteShelves)
            remoteShelves.append(contentsOf: unique)
            continuationToken = next.continuation
            recomputeComposed()
        }
    }

    public func setLocalShelves(_ shelves: [LocalShelf]) {
        self.localShelves = shelves
        recomputeComposed()
    }

    private func recomputeComposed() {
        shelves = HomeComposer.compose(
            remote: remoteShelves,
            local: localShelves,
            settings: homeSettings,
            online: true
        )
    }

    private func saveSettings() {
        defaults.set(homeSettings.localWeight, forKey: weightKey)
    }
}

// MARK: - Explore Feed

@MainActor
public final class ExploreFeedViewModel: ObservableObject {
    @Published public private(set) var moodSections: [MoodGenreSection] = []
    @Published public private(set) var newReleases: [HomeShelf] = []
    @Published public private(set) var chartSongs: [Song] = []
    @Published public private(set) var isLoading = false
    @Published public private(set) var errorMessage: String?

    public init() {}

    public func loadIfNeeded() async {
        guard moodSections.isEmpty && newReleases.isEmpty && !isLoading else { return }
        await reload()
    }

    public func reload() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            async let moods = YtMusicRepository.shared.moodAndGenres()
            async let releases = YtMusicRepository.shared.homeSupplement(browseId: "FEmusic_new_releases")
            async let charts = YtMusicRepository.shared.charts()

            self.moodSections = (try? await moods) ?? []
            self.newReleases = (try? await releases) ?? []
            self.chartSongs = (try? await charts) ?? []
            if moodSections.isEmpty && newReleases.isEmpty && chartSongs.isEmpty {
                self.errorMessage = "No se pudo cargar Explorar."
            }
        }
    }
}

// MARK: - Search

@MainActor
public final class SearchViewModel: ObservableObject {
    @Published public var query: String = ""
    @Published public var filter: SearchFilter = .all
    @Published public private(set) var suggestions: [String] = []
    @Published public private(set) var typeaheadResults: [SearchResult] = []
    @Published public private(set) var results: [SearchResult] = []
    @Published public private(set) var isLoading = false
    @Published public private(set) var isLoadingMore = false
    @Published public private(set) var errorMessage: String?

    private var continuationToken: String?
    private var suggestTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?

    public init() {}

    public func onQueryChanged(_ newValue: String) {
        suggestTask?.cancel()
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            suggestions = []
            typeaheadResults = []
            return
        }
        suggestTask = Task {
            try? await Task.sleep(nanoseconds: 240_000_000)
            guard !Task.isCancelled else { return }
            async let textSug = try? YtMusicRepository.shared.searchSuggestions(input: trimmed)
            async let entitySug = try? YtMusicRepository.shared.searchTypeahead(input: trimmed)
            self.suggestions = (await textSug) ?? []
            self.typeaheadResults = (await entitySug)?.rows.prefix(5).map { $0 } ?? []
        }
    }

    public func submitSearch(_ customQuery: String? = nil) {
        if let customQuery { query = customQuery }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        searchTask?.cancel()
        searchTask = Task {
            isLoading = true
            errorMessage = nil
            defer { isLoading = false }
            do {
                let page = try await YtMusicRepository.shared.searchPage(query: trimmed, filter: filter)
                self.results = page.rows
                self.continuationToken = page.continuation
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    public func loadMoreIfNeeded() async {
        guard let token = continuationToken, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let next = try? await YtMusicRepository.shared.searchContinuation(token: token, filter: filter) {
            let existing = Set(results.map(\.dedupKey))
            let fresh = next.rows.filter { !existing.contains($0.dedupKey) }
            results.append(contentsOf: fresh)
            continuationToken = next.continuation
        }
    }
}

// MARK: - Library

@MainActor
public final class LibraryViewModel: ObservableObject {
    @Published public private(set) var libraryPage: LibraryPageData?
    @Published public private(set) var isLoading = false
    @Published public private(set) var errorMessage: String?

    public init() {}

    public func reload() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let page = try await YtMusicRepository.shared.libraryPage()
            libraryPage = page
            FavoriteSongsStore.shared.mergeSyncedLikes(page.likedSongs)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Detail Views (Album, Playlist, Artist, Mood, ShowAll)

public struct BrowseDetailView: View {
    public let browseId: String
    public let initialTitle: String
    public let initialSubtitle: String
    public let initialThumbnail: String?

    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @Environment(\.colorScheme) private var colorScheme

    @State private var page: SongPage?
    @State private var songs: [Song] = []
    @State private var continuation: String?
    @State private var libraryState: LibraryState?
    @State private var isLoading = true
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var streamProbeText: String?

    public init(browseId: String, initialTitle: String, initialSubtitle: String, initialThumbnail: String?) {
        self.browseId = browseId
        self.initialTitle = initialTitle
        self.initialSubtitle = initialSubtitle
        self.initialThumbnail = initialThumbnail
    }

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }
    private var palette: ArtworkPalette {
        theme.dynamicArtworkTheme
            ? artworkController.palette(isDark: isDark, fallbackAccent: accent)
            : ArtworkPalette.fallback(isDark: isDark, accent: accent)
    }

    private var displayTitle: String { page?.header?.title ?? initialTitle }
    private var displaySubtitle: String { page?.header?.subtitle ?? initialSubtitle }
    private var displayThumb: String? { page?.header?.thumbnailUrl ?? initialThumbnail }

    public var body: some View {
        ZStack {
            FullCoverBlurredBackdrop(
                image: artworkController.image,
                blurredImage: artworkController.blurredImage,
                palette: palette,
                topBandLuminance: artworkController.seed?.topBandLuminance,
                isDark: isDark,
                reduceAnimation: theme.reduceAnimation,
                isPlaying: false
            )

            ScrollView {
                VStack(spacing: 18) {
                    RemoteArtworkView(urlString: displayThumb, px: Song.headerArtPx, cornerRadius: 12)
                        .frame(width: 268, height: 268)
                        .shadow(color: .black.opacity(0.42), radius: 18, y: 10)

                    VStack(spacing: 4) {
                        Text(displayTitle)
                            .audenFont(.headlineMedium)
                            .foregroundStyle(palette.onBackground)
                            .multilineTextAlignment(.center)
                        if !displaySubtitle.isEmpty {
                            Text(displaySubtitle)
                                .audenFont(.bodyMedium)
                                .foregroundStyle(palette.onBackgroundVariant)
                                .multilineTextAlignment(.center)
                        }
                    }

                    HStack(spacing: 12) {
                        Button {
                            AudenHaptics.medium()
                            if let first = songs.first {
                                selectAndProbe(first)
                            }
                        } label: {
                            Label("Reproducir", systemImage: "play.fill")
                                .audenFont(.titleMedium)
                                .foregroundStyle(palette.onBackground)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .audenGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous), interactive: true, solidFill: palette.elevated)
                        }
                        .buttonStyle(.plain)
                        .disabled(songs.isEmpty)

                        Button {
                            AudenHaptics.medium()
                            if !AudioPlayerEngine.shared.shuffleEnabled {
                                AudioPlayerEngine.shared.toggleShuffle()
                            }
                            if let pick = songs.randomElement() {
                                selectAndProbe(pick)
                            }
                        } label: {
                            Label("Aleatorio", systemImage: "shuffle")
                                .audenFont(.titleMedium)
                                .foregroundStyle(palette.onBackground)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .audenGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous), interactive: true, solidFill: palette.elevated)
                        }
                        .buttonStyle(.plain)
                        .disabled(songs.isEmpty)
                    }
                    .frame(maxWidth: 420)

                    LyricsBatchProgressBanner()

                    if let streamProbeText {
                        Text(streamProbeText)
                            .audenFont(.labelMedium)
                            .foregroundStyle(palette.accent)
                            .multilineTextAlignment(.center)
                    }

                    if isLoading {
                        ProgressView().tint(palette.onBackground).padding(.top, 24)
                    } else if let errorMessage {
                        VStack(spacing: 10) {
                            Text(errorMessage)
                                .audenFont(.bodyMedium)
                                .foregroundStyle(palette.onBackgroundVariant)
                                .multilineTextAlignment(.center)
                            Button("Reintentar") {
                                AudenHaptics.light()
                                Task { await loadPage() }
                            }
                            .audenGlassButtonStyle()
                        }
                        .padding()
                    } else if songs.isEmpty {
                        Text("No hay canciones disponibles en esta colección.")
                            .audenFont(.bodyMedium)
                            .foregroundStyle(palette.onBackgroundVariant)
                            .padding(.top, 24)
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(songs) { song in
                                SongRowView(
                                    song: song,
                                    isPlaying: router.activeSong?.videoId == song.videoId,
                                    colors: AppThemeColors(
                                        primary: palette.onBackground,
                                        onPrimary: palette.background,
                                        background: palette.background,
                                        onBackground: palette.onBackground,
                                        surface: palette.elevated,
                                        onSurface: palette.onBackground,
                                        surfaceVariant: palette.elevated,
                                        onSurfaceVariant: palette.onBackgroundVariant,
                                        outline: palette.divider,
                                        accentRed: AppThemeColors.dark.accentRed
                                    ),
                                    accent: palette.accent
                                ) {
                                    selectAndProbe(song)
                                }
                            }

                            if continuation != nil {
                                Button {
                                    Task { await loadMore() }
                                } label: {
                                    if isLoadingMore {
                                        ProgressView().tint(palette.onBackground)
                                    } else {
                                        Text("Cargar más canciones")
                                            .audenFont(.labelMedium)
                                            .foregroundStyle(palette.accent)
                                    }
                                }
                                .padding(.vertical, 10)
                            }
                        }
                    }

                    if let desc = page?.description, !desc.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Acerca de")
                                .audenFont(.titleMedium)
                                .foregroundStyle(palette.onBackground)
                            Text(desc)
                                .audenFont(.bodyMedium)
                                .foregroundStyle(palette.onBackgroundVariant)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(palette.elevated.opacity(0.65), in: RoundedRectangle(cornerRadius: 14))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, AudenLayout.bottomScrollPadding)
            }
        }
        .navigationTitle(displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .audenSoftScrollEdge()
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let lib = libraryState {
                    Button {
                        AudenHaptics.selection()
                        toggleSave(lib)
                    } label: {
                        Image(systemName: lib.saved ? "checkmark" : "plus")
                    }
                    .accessibilityLabel(lib.saved ? "Quitar de biblioteca" : "Guardar en biblioteca")
                }

                if !songs.isEmpty {
                    Menu {
                        Button {
                            AudenHaptics.light()
                            DownloadManager.shared.enqueueAll(
                                songs,
                                collectionTitle: displayTitle,
                                albumArtist: displaySubtitle.isEmpty ? nil : displaySubtitle
                            )
                        } label: {
                            Label("Descargar todo", systemImage: "arrow.down.circle")
                        }
                        Button {
                            AudenHaptics.light()
                            LyricsBatchManager.shared.start(songs: songs, title: displayTitle)
                        } label: {
                            Label("Buscar letras en lote", systemImage: "text.quote")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Más opciones de colección")
                }
            }
        }
        .task(id: browseId) {
            await loadPage()
        }
    }

    private func loadPage() async {
        isLoading = true
        errorMessage = nil
        if let thumb = initialThumbnail,
           let url = URL(string: ArtworkURLHelper.artworkAt(thumb, px: Song.cardArtPx) ?? thumb) {
            artworkController.load(source: .remote(url))
        }
        do {
            let loaded = try await YtMusicRepository.shared.browseSongs(browseId: browseId)
            self.page = loaded
            self.songs = loaded.songs
            self.continuation = loaded.continuation
            self.libraryState = loaded.library
            if let thumb = loaded.header?.thumbnailUrl,
               let url = URL(string: ArtworkURLHelper.artworkAt(thumb, px: Song.cardArtPx) ?? thumb) {
                artworkController.load(source: .remote(url))
            }
        } catch {
            self.errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func loadMore() async {
        guard let token = continuation, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let next = try? await YtMusicRepository.shared.moreSongs(token: token) {
            let known = Set(songs.map(\.videoId))
            songs.append(contentsOf: next.songs.filter { !known.contains($0.videoId) })
            continuation = next.continuation
        }
    }

    private func toggleSave(_ current: LibraryState) {
        let nextSaved = !current.saved
        libraryState = LibraryState(playlistId: current.playlistId, saved: nextSaved)
        Task {
            if (try? await YtMusicRepository.shared.setSaved(playlistId: current.playlistId, saved: nextSaved)) == nil {
                libraryState = current
            }
        }
    }

    private func selectAndProbe(_ song: Song) {
        let idx = songs.firstIndex(where: { $0.videoId == song.videoId }) ?? 0
        router.playContext(
            songs: songs,
            startIndex: idx,
            artworkController: artworkController,
            source: QueueSource(title: displayTitle, type: .browse, id: browseId)
        )
    }
}

public struct ArtistDetailView: View {
    public let browseId: String
    public let initialName: String
    public let initialThumbnail: String?

    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @Environment(\.colorScheme) private var colorScheme

    @State private var artistPage: ArtistPageData?
    @State private var subscription: SubscriptionState?
    @State private var isLoading = true
    @State private var errorMessage: String?

    public init(browseId: String, initialName: String, initialThumbnail: String?) {
        self.browseId = browseId
        self.initialName = initialName
        self.initialThumbnail = initialThumbnail
    }

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }
    private var palette: ArtworkPalette {
        theme.dynamicArtworkTheme
            ? artworkController.palette(isDark: isDark, fallbackAccent: accent)
            : ArtworkPalette.fallback(isDark: isDark, accent: accent)
    }

    public var body: some View {
        ZStack {
            FullCoverBlurredBackdrop(
                image: artworkController.image,
                blurredImage: artworkController.blurredImage,
                palette: palette,
                topBandLuminance: artworkController.seed?.topBandLuminance,
                isDark: isDark,
                reduceAnimation: theme.reduceAnimation,
                isPlaying: false
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(spacing: 12) {
                        RemoteArtworkView(
                            urlString: artistPage?.thumbnailUrl ?? initialThumbnail,
                            px: Song.headerArtPx,
                            cornerRadius: 100,
                            isCircle: true
                        )
                        .frame(width: 184, height: 184)
                        .shadow(color: .black.opacity(0.38), radius: 20, y: 10)

                        Text(artistPage?.name ?? initialName)
                            .audenFont(.displayLarge)
                            .foregroundStyle(palette.onBackground)
                            .multilineTextAlignment(.center)

                        if let stats = artistPage?.monthlyListenerCount ?? artistPage?.subscriberCountText {
                            Text(stats)
                                .audenFont(.bodyMedium)
                                .foregroundStyle(palette.onBackgroundVariant)
                        }

                        AudenGlassContainer(spacing: 18) {
                            HStack(spacing: 18) {
                                if let topSongs = artistPage?.songs, !topSongs.isEmpty {
                                    Button {
                                        AudenHaptics.medium()
                                        router.playContext(
                                            songs: topSongs,
                                            startIndex: 0,
                                            artworkController: artworkController,
                                            source: QueueSource(title: artistPage?.name ?? initialName, type: .browse, id: browseId)
                                        )
                                    } label: {
                                        Image(systemName: "play.fill")
                                            .font(.system(size: 26, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .frame(width: 70, height: 70)
                                            .audenGlass(in: Circle(), interactive: true, tint: palette.accent, solidFill: palette.accent)
                                    }
                                    .accessibilityLabel("Reproducir artista")
                                }

                                if let sub = subscription {
                                    Button {
                                        AudenHaptics.selection()
                                        let next = !sub.subscribed
                                        subscription = SubscriptionState(channelId: sub.channelId, subscribed: next)
                                        Task {
                                            if (try? await YtMusicRepository.shared.setSubscribed(channelId: sub.channelId, subscribed: next)) == nil {
                                                subscription = sub
                                            }
                                        }
                                    } label: {
                                        Text(sub.subscribed ? "Suscrito" : "Suscribirse")
                                            .audenFont(.titleMedium)
                                            .foregroundStyle(palette.onBackground)
                                            .padding(.horizontal, 22)
                                            .frame(height: 52)
                                            .audenGlass(
                                                in: Capsule(),
                                                interactive: true,
                                                tint: sub.subscribed ? nil : palette.accent.opacity(0.45),
                                                solidFill: palette.elevated
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)

                    if isLoading {
                        ProgressView().tint(palette.onBackground).frame(maxWidth: .infinity)
                    } else if let errorMessage {
                        Text(errorMessage).foregroundStyle(palette.onBackgroundVariant)
                    } else if let artistPage {
                        if !artistPage.songs.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Canciones populares")
                                    .audenFont(.headlineMedium)
                                    .foregroundStyle(palette.onBackground)

                                let rowColors = AppThemeColors(
                                    primary: palette.onBackground,
                                    onPrimary: palette.background,
                                    background: palette.background,
                                    onBackground: palette.onBackground,
                                    surface: palette.elevated,
                                    onSurface: palette.onBackground,
                                    surfaceVariant: palette.elevated,
                                    onSurfaceVariant: palette.onBackgroundVariant,
                                    outline: palette.divider,
                                    accentRed: AppThemeColors.dark.accentRed
                                )

                                ForEach(artistPage.songs.prefix(10)) { song in
                                    SongRowView(
                                        song: song,
                                        isPlaying: router.activeSong?.videoId == song.videoId,
                                        colors: rowColors,
                                        accent: palette.accent
                                    ) {
                                        router.selectSong(song, artworkController: artworkController)
                                    }
                                }
                            }
                        }

                        let sectionColors = AppThemeColors(
                            primary: palette.onBackground,
                            onPrimary: palette.background,
                            background: palette.background,
                            onBackground: palette.onBackground,
                            surface: palette.elevated,
                            onSurface: palette.onBackground,
                            surfaceVariant: palette.elevated,
                            onSurfaceVariant: palette.onBackgroundVariant,
                            outline: palette.divider,
                            accentRed: AppThemeColors.dark.accentRed
                        )

                        ForEach(artistPage.sections) { shelf in
                            HomeShelfSectionView(
                                shelf: shelf,
                                colors: sectionColors,
                                accent: palette.accent,
                                onSelectItem: { router.openShelfItem($0, artworkController: artworkController) },
                                onShowAll: { router.push(.shelfShowAll(shelf)) }
                            )
                        }

                        if let desc = artistPage.description, !desc.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Acerca del artista")
                                    .audenFont(.titleMedium)
                                    .foregroundStyle(palette.onBackground)
                                Text(desc)
                                    .audenFont(.bodyMedium)
                                    .foregroundStyle(palette.onBackgroundVariant)
                            }
                            .padding(14)
                            .background(palette.elevated.opacity(0.65), in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, AudenLayout.bottomScrollPadding)
            }
        }
        .navigationTitle(artistPage?.name ?? initialName)
        .navigationBarTitleDisplayMode(.inline)
        .audenSoftScrollEdge()
        .task(id: browseId) {
            isLoading = true
            do {
                async let pageTask = YtMusicRepository.shared.artistPage(browseId: browseId)
                async let applePhotoTask = AppleArtistPhotos.shared.photoURL(for: initialName, px: Song.headerArtPx)
                var page = try await pageTask
                if let applePhoto = await applePhotoTask {
                    page = ArtistPageData(
                        songs: page.songs,
                        moreSongsBrowseId: page.moreSongsBrowseId,
                        sections: page.sections,
                        thumbnailUrl: applePhoto,
                        name: page.name,
                        description: page.description,
                        subscriberCountText: page.subscriberCountText,
                        monthlyListenerCount: page.monthlyListenerCount,
                        subscription: page.subscription,
                        radio: page.radio,
                        shuffle: page.shuffle
                    )
                }
                self.artistPage = page
                self.subscription = page.subscription
                if let thumb = page.thumbnailUrl ?? initialThumbnail,
                   let url = URL(string: ArtworkURLHelper.artworkAt(thumb, px: Song.cardArtPx) ?? thumb) {
                    artworkController.load(source: .remote(url))
                }
            } catch {
                self.errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }
}

public struct MoodDetailView: View {
    public let mood: MoodGenre

    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @Environment(\.colorScheme) private var colorScheme
    @State private var shelves: [HomeShelf] = []
    @State private var isLoading = true

    public init(mood: MoodGenre) {
        self.mood = mood
    }

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                } else {
                    ForEach(shelves) { shelf in
                        HomeShelfSectionView(
                            shelf: shelf,
                            colors: colors,
                            accent: accent,
                            onSelectItem: { router.openShelfItem($0, artworkController: artworkController) },
                            onShowAll: { router.push(.shelfShowAll(shelf)) }
                        )
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, AudenLayout.bottomScrollPadding)
        }
        .background(colors.background.ignoresSafeArea())
        .navigationTitle(mood.title)
        .audenSoftScrollEdge()
        .task(id: mood.id) {
            isLoading = true
            shelves = (try? await YtMusicRepository.shared.moodGenreShelves(browseId: mood.browseId, params: mood.params)) ?? []
            isLoading = false
        }
    }
}

public struct ShelfShowAllView: View {
    public let shelf: HomeShelf

    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @Environment(\.colorScheme) private var colorScheme

    public init(shelf: HomeShelf) {
        self.shelf = shelf
    }

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }

    public var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                ForEach(shelf.items) { item in
                    Button {
                        AudenHaptics.light()
                        router.openShelfItem(item, artworkController: artworkController)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            RemoteArtworkView(
                                urlString: item.thumbnailUrl,
                                px: Song.cardArtPx,
                                cornerRadius: 12,
                                isCircle: item.isArtist
                            )
                            .aspectRatio(1, contentMode: .fit)
                            Text(item.title)
                                .audenFont(.titleMedium)
                                .foregroundStyle(colors.onBackground)
                                .lineLimit(1)
                            if !item.subtitle.isEmpty {
                                Text(item.subtitle)
                                    .audenFont(.labelMedium)
                                    .foregroundStyle(colors.onSurfaceVariant)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, AudenLayout.bottomScrollPadding)
        }
        .background(colors.background.ignoresSafeArea())
        .navigationTitle(shelf.title)
        .audenSoftScrollEdge()
    }
}
