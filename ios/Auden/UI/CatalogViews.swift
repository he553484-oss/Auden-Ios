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
        let content = Group {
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
        if isCircle {
            content.clipShape(Circle())
        } else {
            content.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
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
    @State private var revealed = false

    private var cacheKey: String {
        AudenImageCache.shared.cacheKey(for: url, targetPx: targetPx)
    }

    var body: some View {
        let memHit = AudenImageCache.shared.cachedImage(for: url, targetPx: targetPx)
        let resolvedImage = (loadedKey == cacheKey ? loadedImage : nil) ?? memHit
        let isInstant = memHit != nil || revealed

        Group {
            if let uiImage = resolvedImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .opacity(isInstant ? 1 : 0.01)
                    .scaleEffect(isInstant ? 1.0 : 0.97)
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
            if loadedKey == key, loadedImage != nil {
                revealed = true
                return
            }
            if AudenImageCache.shared.cachedImage(for: url, targetPx: targetPx) != nil {
                revealed = true
                return
            }
            revealed = false
            if let img = await AudenImageCache.shared.image(for: url, targetPx: targetPx), !Task.isCancelled {
                loadedKey = key
                loadedImage = img
                withAnimation(.easeOut(duration: 0.22)) {
                    revealed = true
                }
            }
        }
    }
}

public struct AudenCardPressStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.955 : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(.audenSnappySpring, value: configuration.isPressed)
    }
}

private struct HeroNavCollapsePreferenceKey: PreferenceKey {
    static var defaultValue: Bool = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

private extension View {
    @ViewBuilder
    func audenHorizontalSnapTarget() -> some View {
        if #available(iOS 17, *) {
            self.scrollTargetLayout()
        } else {
            self
        }
    }

    @ViewBuilder
    func audenHorizontalSnapBehavior() -> some View {
        if #available(iOS 17, *) {
            self.scrollTargetBehavior(.viewAligned)
        } else {
            self
        }
    }

    @ViewBuilder
    func audenShelfContentInset(_ inset: CGFloat) -> some View {
        if #available(iOS 17, *) {
            self
        } else {
            self.padding(.horizontal, inset)
        }
    }

    @ViewBuilder
    func audenEditorialScrollEffect() -> some View {
        if #available(iOS 17, *) {
            self.visualEffect { content, proxy in
                let frame = proxy.frame(in: .scrollView(axis: .horizontal))
                let midX = frame.midX
                let distance = abs(midX - 150)
                let factor = max(0.0, min(1.0, distance / 420.0))
                return content
                    .scaleEffect(1.0 - factor * 0.04)
            }
        } else {
            self
        }
    }
}

public struct SongRowView: View {
    public let song: Song
    public let isPlaying: Bool
    public let colors: AppThemeColors
    public let accent: Color
    public let onTap: () -> Void
    @ObservedObject private var favorites = FavoriteSongsStore.shared

    public init(song: Song, isPlaying: Bool, colors: AppThemeColors, accent: Color, onTap: @escaping () -> Void) {
        self.song = song
        self.isPlaying = isPlaying
        self.colors = colors
        self.accent = accent
        self.onTap = onTap
    }

    public var body: some View {
        let isLiked = favorites.contains(song.videoId)
        let isRemote = !song.videoId.hasPrefix("local:") && !song.videoId.hasPrefix("file:")
        HStack(spacing: 8) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    ZStack {
                        RemoteArtworkView(urlString: song.thumbnailUrl, px: Song.rowArtPx, cornerRadius: 8)
                            .frame(width: 50, height: 50)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(isPlaying ? accent : .clear, lineWidth: 2)
                            )
                        if isPlaying {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.black.opacity(0.42))
                                .transition(.opacity)
                            PlayingWaveformBarsView(tint: .white)
                                .transition(.scale(scale: 0.7).combined(with: .opacity))
                        }
                    }
                    .frame(width: 50, height: 50)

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
                .animation(.audenSnappySpring, value: isPlaying)
            }
            .buttonStyle(AudenRowPressStyle())
            .contextMenu {
                Button {
                    AudenHaptics.light()
                    onTap()
                } label: {
                    Label("Reproducir ahora", systemImage: "play.fill")
                }
                Button {
                    AudenHaptics.light()
                    AudioPlayerEngine.shared.enqueue(song, playNext: true)
                } label: {
                    Label("Reproducir a continuación", systemImage: "text.insert")
                }
                Button {
                    AudenHaptics.light()
                    AudioPlayerEngine.shared.enqueue(song, playNext: false)
                } label: {
                    Label("Agregar a la cola", systemImage: "text.append")
                }
                Button {
                    AudenHaptics.selection()
                    _ = favorites.toggle(song)
                } label: {
                    Label(isLiked ? "Quitar de favoritos" : "Favorito", systemImage: isLiked ? "star.slash" : "star")
                }
                if isRemote {
                    Button {
                        AudenHaptics.light()
                        DownloadManager.shared.enqueue(song)
                    } label: {
                        Label("Descargar", systemImage: "arrow.down.circle")
                    }
                }
            }

            if isRemote {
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
    public let horizontalInset: CGFloat
    public let onSelectItem: (ShelfItem) -> Void
    public let onShowAll: () -> Void
    @ObservedObject private var favorites = FavoriteSongsStore.shared

    public init(
        shelf: HomeShelf,
        colors: AppThemeColors,
        accent: Color,
        isFeatured: Bool = false,
        horizontalInset: CGFloat = 20,
        onSelectItem: @escaping (ShelfItem) -> Void,
        onShowAll: @escaping () -> Void
    ) {
        self.shelf = shelf
        self.colors = colors
        self.accent = accent
        self.isFeatured = isFeatured
        self.horizontalInset = horizontalInset
        self.onSelectItem = onSelectItem
        self.onShowAll = onShowAll
    }

    public var body: some View {
        let screenWidth = UIScreen.main.bounds.width
        let featuredSize = AudenDeviceLayout.featuredCardSize(for: screenWidth)
        let standardSide = AudenDeviceLayout.standardCardSide(for: screenWidth)
        let listColumnWidth = min(334, max(292, screenWidth - horizontalInset * 2 - 42))

        VStack(alignment: .leading, spacing: 12) {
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
            .buttonStyle(AudenRowPressStyle())
            .disabled(shelf.items.count <= 4)
            .padding(.horizontal, horizontalInset)

            if shelf.layout == .list {
                let columns = stride(from: 0, to: min(shelf.items.count, 16), by: 4).map {
                    Array(shelf.items[$0..<min($0 + 4, shelf.items.count)])
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(Array(columns.enumerated()), id: \.offset) { colIdx, column in
                            VStack(spacing: 10) {
                                ForEach(Array(column.enumerated()), id: \.element.id) { rowIdx, item in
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
                                        .audenStaggeredAppear(index: colIdx * 2 + rowIdx, offsetY: 10)
                                    }
                                    .buttonStyle(AudenCardPressStyle())
                                    .contextMenu {
                                        shelfItemContextMenu(for: item)
                                    }
                                }
                            }
                            .frame(width: columns.count > 1 ? listColumnWidth : max(300, screenWidth - horizontalInset * 2), alignment: .topLeading)
                        }
                    }
                    .audenShelfContentInset(horizontalInset)
                    .audenHorizontalSnapTarget()
                }
                .audenHorizontalMargins(horizontalInset)
                .audenHorizontalSnapBehavior()
            } else if isFeatured && shelf.layout != .video {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(Array(shelf.items.enumerated()), id: \.element.id) { itemIdx, item in
                            Button {
                                AudenHaptics.light()
                                onSelectItem(item)
                            } label: {
                                ZStack(alignment: .topTrailing) {
                                    ZStack(alignment: .bottomLeading) {
                                        RemoteArtworkView(
                                            urlString: item.thumbnailUrl,
                                            px: Song.playerArtPx,
                                            cornerRadius: 18,
                                            isCircle: false
                                        )
                                        .frame(width: featuredSize.width, height: featuredSize.height)

                                        Rectangle()
                                            .fill(.ultraThinMaterial)
                                            .opacity(0.28)
                                            .mask(
                                                LinearGradient(
                                                    stops: [
                                                        .init(color: .clear, location: 0.45),
                                                        .init(color: .white, location: 0.78),
                                                        .init(color: .white, location: 1.0)
                                                    ],
                                                    startPoint: .top,
                                                    endPoint: .bottom
                                                )
                                            )

                                        LinearGradient(
                                            stops: [
                                                .init(color: .clear, location: 0.40),
                                                .init(color: Color.black.opacity(0.32), location: 0.66),
                                                .init(color: Color.black.opacity(0.84), location: 1.0)
                                            ],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                                        VStack(alignment: .leading, spacing: 3) {
                                            if !shelf.title.isEmpty {
                                                Text(shelf.title)
                                                    .font(.system(size: 11.5, weight: .semibold))
                                                    .foregroundStyle(.white.opacity(0.78))
                                                    .lineLimit(1)
                                            }
                                            Text(item.title)
                                                .font(.system(size: 21, weight: .bold))
                                                .foregroundStyle(.white)
                                                .lineLimit(2)
                                            if !item.subtitle.isEmpty {
                                                Text(item.subtitle)
                                                    .font(.system(size: 13.5, weight: .regular))
                                                    .foregroundStyle(.white.opacity(0.86))
                                                    .lineLimit(2)
                                            }
                                        }
                                        .padding(16)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }

                                    HStack(spacing: 3) {
                                        Image(systemName: "music.note")
                                            .font(.system(size: 11, weight: .bold))
                                        Text("Auden")
                                            .font(.system(size: 13, weight: .bold))
                                    }
                                    .foregroundStyle(.white.opacity(0.90))
                                    .shadow(color: .black.opacity(0.38), radius: 4, y: 1)
                                    .padding(14)
                                }
                                .frame(width: featuredSize.width, height: featuredSize.height)
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .audenSpecularRim(cornerRadius: 18, opacity: 0.20)
                                .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
                                .audenEditorialScrollEffect()
                                .audenScrollDepth()
                                .audenStaggeredAppear(index: itemIdx, offsetY: 16)
                            }
                            .buttonStyle(AudenCardPressStyle())
                            .contextMenu {
                                shelfItemContextMenu(for: item)
                            }
                        }
                    }
                    .audenShelfContentInset(horizontalInset)
                    .audenHorizontalSnapTarget()
                }
                .audenHorizontalMargins(horizontalInset)
                .audenHorizontalSnapBehavior()
            } else {
                let cardWidth: CGFloat = shelf.layout == .video ? 224 : standardSide
                let cardHeight: CGFloat = shelf.layout == .video ? 126 : standardSide
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(Array(shelf.items.enumerated()), id: \.element.id) { itemIdx, item in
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
                                    .shadow(color: .black.opacity(0.18), radius: 8, y: 4)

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
                                .audenScrollDepth()
                                .audenStaggeredAppear(index: itemIdx, offsetY: 14)
                            }
                            .buttonStyle(AudenCardPressStyle())
                            .contextMenu {
                                shelfItemContextMenu(for: item)
                            }
                        }
                    }
                    .audenShelfContentInset(horizontalInset)
                    .audenHorizontalSnapTarget()
                }
                .audenHorizontalMargins(horizontalInset)
                .audenHorizontalSnapBehavior()
            }
        }
    }

    @ViewBuilder
    private func shelfItemContextMenu(for item: ShelfItem) -> some View {
        Button {
            AudenHaptics.light()
            onSelectItem(item)
        } label: {
            Label(item.browseId != nil ? "Abrir" : "Reproducir", systemImage: item.browseId != nil ? "arrow.up.forward.square" : "play.fill")
        }
        if let song = songFromShelfItem(item) {
            let isLiked = favorites.contains(song.videoId)
            Button {
                AudenHaptics.light()
                AudioPlayerEngine.shared.enqueue(song, playNext: true)
            } label: {
                Label("Reproducir a continuación", systemImage: "text.insert")
            }
            Button {
                AudenHaptics.light()
                AudioPlayerEngine.shared.enqueue(song, playNext: false)
            } label: {
                Label("Agregar a la cola", systemImage: "text.append")
            }
            Button {
                AudenHaptics.selection()
                _ = favorites.toggle(song)
            } label: {
                Label(isLiked ? "Quitar de favoritos" : "Favorito", systemImage: isLiked ? "star.slash" : "star")
            }
            if !song.videoId.hasPrefix("local:") && !song.videoId.hasPrefix("file:") {
                Button {
                    AudenHaptics.light()
                    DownloadManager.shared.enqueue(song)
                } label: {
                    Label("Descargar", systemImage: "arrow.down.circle")
                }
            }
        }
    }

    private func songFromShelfItem(_ item: ShelfItem) -> Song? {
        guard item.videoId != nil || item.localUri != nil else { return nil }
        let vid = item.videoId ?? item.localUri ?? ""
        guard !vid.isEmpty else { return nil }
        return Song(
            videoId: vid,
            title: item.title,
            artist: InnertubeParser.artistFromSubtitle(item.subtitle),
            thumbnailUrl: item.thumbnailUrl,
            isVideo: item.isVideo,
            localUri: item.localUri,
            localPath: item.localUri.flatMap { URL(string: $0)?.isFileURL == true ? URL(string: $0)?.path : nil }
        )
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

    public nonisolated static var defaultSnapshotURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("AudenHomeSnapshot.json")
    }

    public nonisolated static func saveSnapshot(_ shelves: [HomeShelf], to url: URL) {
        let capped = Array(shelves.prefix(20))
        guard let data = try? JSONEncoder().encode(capped) else { return }
        try? data.write(to: url, options: .atomic)
    }

    public nonisolated static func loadSnapshot(from url: URL) -> [HomeShelf]? {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([HomeShelf].self, from: data),
              !decoded.isEmpty else {
            return nil
        }
        return decoded
    }

    public init() {
        let weight = UserDefaults.standard.object(forKey: "auden.home.localWeight") as? Int ?? HomeSettings.defaultWeight
        self.homeSettings = HomeSettings(localWeight: weight)
    }

    public func loadIfNeeded() async {
        guard shelves.isEmpty && !isLoading else { return }
        self.localShelves = LocalPlaylistsStore.shared.buildLocalShelves(localTracks: LibraryIndexer.shared.tracks)
        let cachedSnapshot = await Task.detached(priority: .userInitiated) {
            Self.loadSnapshot(from: Self.defaultSnapshotURL)
        }.value
        if let cached = cachedSnapshot {
            self.remoteShelves = cached
            recomputeComposed()
            prewarmShelfArtwork(cached, limit: 16)
        }
        await reload(forceRefresh: false)
    }

    public func reload() async {
        await reload(forceRefresh: true)
    }

    public func reload(forceRefresh: Bool) async {
        let hadShelves = !shelves.isEmpty
        if !hadShelves {
            isLoading = true
        }
        errorMessage = nil
        defer { isLoading = false }

        self.localShelves = LocalPlaylistsStore.shared.buildLocalShelves(localTracks: LibraryIndexer.shared.tracks)

        do {
            async let feedTask = YtMusicRepository.shared.home(forceRefresh: forceRefresh)
            async let recentTask = YtMusicRepository.shared.homeRecentlyPlayed()
            let feed = try await feedTask
            let recent = await recentTask

            var merged: [HomeShelf] = []
            if let recent { merged.append(recent) }
            merged.append(contentsOf: feed.shelves)

            // Publish primary Home shelves immediately without blocking on supplements.
            self.remoteShelves = merged
            self.continuationToken = feed.continuation
            recomputeComposed()
            self.isLoading = false
            prewarmShelfArtwork(merged, limit: 18)

            // Fetch all Home supplements in parallel and merge in original order.
            let browseIds = YtMusicRepository.homeSupplementBrowseIds
            let supplements = await withTaskGroup(of: (Int, [HomeShelf]).self) { group in
                for (index, browseId) in browseIds.enumerated() {
                    group.addTask {
                        let shelves = (try? await YtMusicRepository.shared.homeSupplement(browseId: browseId, forceRefresh: forceRefresh)) ?? []
                        return (index, shelves)
                    }
                }
                var collected: [(Int, [HomeShelf])] = []
                for await pair in group {
                    collected.append(pair)
                }
                return collected.sorted { $0.0 < $1.0 }.flatMap(\.1)
            }

            if !supplements.isEmpty {
                let unique = supplements.withoutRepeats(of: merged)
                if !unique.isEmpty {
                    merged.append(contentsOf: unique)
                    self.remoteShelves = merged
                    recomputeComposed()
                    prewarmShelfArtwork(unique, limit: 12)
                }
            }

            let snapshot = merged
            Task.detached(priority: .utility) {
                Self.saveSnapshot(snapshot, to: Self.defaultSnapshotURL)
            }
        } catch {
            if !hadShelves && localShelves.isEmpty {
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
            prewarmShelfArtwork(unique, limit: 12)
        }
    }

    public func setLocalShelves(_ shelves: [LocalShelf]) {
        self.localShelves = shelves
        recomputeComposed()
    }

    private func prewarmShelfArtwork(_ shelves: [HomeShelf], limit: Int) {
        var seen = Set<String>()
        var urls: [URL] = []
        urls.reserveCapacity(limit)
        for shelf in shelves {
            for item in shelf.items {
                guard let raw = ArtworkURLHelper.artworkAt(item.thumbnailUrl, px: Song.cardArtPx) ?? item.thumbnailUrl,
                      seen.insert(raw).inserted,
                      let url = URL(string: raw) else {
                    continue
                }
                urls.append(url)
                if urls.count >= limit {
                    AudenImageCache.shared.prewarm(urls: urls, targetPx: Song.cardArtPx)
                    return
                }
            }
        }
        if !urls.isEmpty {
            AudenImageCache.shared.prewarm(urls: urls, targetPx: Song.cardArtPx)
        }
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
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            if let combined = try? await YtMusicRepository.shared.searchSuggestionsAndTypeahead(input: trimmed),
               !Task.isCancelled {
                self.suggestions = combined.suggestions
                self.typeaheadResults = Array(combined.typeahead.rows.prefix(5))
            }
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
                let thumbURLs = page.rows.prefix(10).compactMap { row -> URL? in
                    let rawThumb: String?
                    switch row {
                    case .topTrack(let s), .track(let s): rawThumb = s.thumbnailUrl
                    case .browse(let b): rawThumb = b.thumbnailUrl
                    }
                    guard let raw = ArtworkURLHelper.artworkAt(rawThumb, px: Song.rowArtPx) ?? rawThumb else {
                        return nil
                    }
                    return URL(string: raw)
                }
                if !thumbURLs.isEmpty {
                    AudenImageCache.shared.prewarm(urls: thumbURLs, targetPx: Song.rowArtPx)
                }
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
    @StateObject private var detailArtwork = ArtworkController()
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var favorites = FavoriteSongsStore.shared
    @ObservedObject private var downloadManager = DownloadManager.shared

    @State private var page: SongPage?
    @State private var songs: [Song] = []
    @State private var continuation: String?
    @State private var libraryState: LibraryState?
    @State private var isLoading = true
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var streamProbeText: String?
    @State private var isDescriptionExpanded = false
    @State private var showCollapsedNavTitle = false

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
            ? detailArtwork.palette(isDark: isDark, fallbackAccent: accent)
            : ArtworkPalette.fallback(isDark: isDark, accent: accent)
    }

    private var displayTitle: String { page?.header?.title ?? initialTitle }
    private var displaySubtitle: String { page?.header?.subtitle ?? initialSubtitle }
    private var displayThumb: String? { page?.header?.thumbnailUrl ?? initialThumbnail }

    private var allDownloaded: Bool {
        let remote = songs.filter { !$0.videoId.hasPrefix("local:") && !$0.videoId.hasPrefix("file:") }
        return !remote.isEmpty && remote.allSatisfy { downloadManager.isDownloaded($0.videoId) }
    }

    private var shareURL: URL {
        if browseId.hasPrefix("VL"),
           let u = URL(string: "https://music.youtube.com/playlist?list=\(browseId.dropFirst(2))") {
            return u
        }
        return URL(string: "https://music.youtube.com/browse/\(browseId)")
            ?? URL(string: "https://music.youtube.com")!
    }

    private var primaryArtistId: String? {
        songs.first(where: { $0.artistId != nil })?.artistId
    }

    public var body: some View {
        let fixedHeroHeight = AudenDeviceLayout.detailHeroHeight(width: UIScreen.main.bounds.width, isArtist: false)
        ScrollView(showsIndicators: false) {
            VStack(spacing: 16) {
                GeometryReader { geo in
                    let minY = geo.frame(in: .global).minY
                    let stretch = max(0, minY)
                    let baseHeight = AudenDeviceLayout.detailHeroHeight(width: geo.size.width, isArtist: false)
                    let heroArt = RemoteArtworkView(
                        urlString: displayThumb,
                        px: Song.headerArtPx,
                        cornerRadius: 0
                    )
                    .frame(width: geo.size.width, height: baseHeight + stretch)
                    .clipped()

                    ZStack(alignment: .bottom) {
                        heroArt
                            .blur(radius: 16, opaque: true)

                        heroArt
                            .mask(
                                LinearGradient(
                                    stops: [
                                        .init(color: .white, location: 0.0),
                                        .init(color: .white, location: 0.50),
                                        .init(color: .white.opacity(0.28), location: 0.78),
                                        .init(color: .clear, location: 0.96)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )

                        LinearGradient(
                            colors: [.black.opacity(0.36), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 110)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .allowsHitTesting(false)

                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.34),
                                .init(color: palette.background.opacity(0.68), location: 0.72),
                                .init(color: palette.background, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )

                        VStack(spacing: 14) {
                            VStack(spacing: 4) {
                                Text(displayTitle)
                                    .font(.system(size: 26, weight: .bold))
                                    .foregroundStyle(isDark ? .white : palette.onBackground)
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)

                                if !displaySubtitle.isEmpty {
                                    if let artistId = primaryArtistId {
                                        Button {
                                            AudenHaptics.light()
                                            router.push(.artistDetail(
                                                browseId: artistId,
                                                name: displaySubtitle,
                                                thumbnailUrl: nil
                                            ))
                                        } label: {
                                            Text(displaySubtitle)
                                                .font(.system(size: 17, weight: .regular))
                                                .foregroundStyle((isDark ? Color.white : palette.onBackground).opacity(0.88))
                                                .multilineTextAlignment(.center)
                                        }
                                        .buttonStyle(.plain)
                                    } else {
                                        Text(displaySubtitle)
                                            .font(.system(size: 17, weight: .regular))
                                            .foregroundStyle((isDark ? Color.white : palette.onBackground).opacity(0.88))
                                            .multilineTextAlignment(.center)
                                    }
                                }

                                if !songs.isEmpty {
                                    Text("\(songs.count) canciones")
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle((isDark ? Color.white : palette.onBackground).opacity(0.72))
                                }
                            }
                            .padding(.horizontal, 24)

                            AudenGlassContainer(spacing: 16) {
                                HStack(spacing: 16) {
                                    Button {
                                        AudenHaptics.medium()
                                        if !AudioPlayerEngine.shared.shuffleEnabled {
                                            AudioPlayerEngine.shared.toggleShuffle()
                                        }
                                        if let pick = songs.randomElement() {
                                            selectAndProbe(pick)
                                        }
                                    } label: {
                                        Image(systemName: "shuffle")
                                            .font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(isDark ? .white : palette.onBackground)
                                            .frame(width: 48, height: 48)
                                            .audenGlass(
                                                in: Circle(),
                                                interactive: true,
                                                solidFill: isDark ? Color.white.opacity(0.18) : palette.elevated
                                            )
                                    }
                                    .buttonStyle(AudenCardPressStyle())
                                    .disabled(songs.isEmpty)
                                    .accessibilityLabel("Aleatorio")

                                    Button {
                                        AudenHaptics.medium()
                                        if let first = songs.first {
                                            selectAndProbe(first)
                                        }
                                    } label: {
                                        Label("Reproducir", systemImage: "play.fill")
                                            .font(.system(size: 16, weight: .bold))
                                            .foregroundStyle(isDark ? .black : .white)
                                            .frame(minWidth: 196, maxWidth: 230)
                                            .frame(height: 50)
                                            .background(
                                                Capsule()
                                                    .fill(isDark ? Color.white : accent)
                                            )
                                            .shadow(color: .black.opacity(0.24), radius: 10, y: 4)
                                    }
                                    .buttonStyle(AudenCardPressStyle())
                                    .disabled(songs.isEmpty)
                                    .accessibilityLabel("Reproducir")

                                    Button {
                                        AudenHaptics.light()
                                        DownloadManager.shared.enqueueAll(
                                            songs,
                                            collectionTitle: displayTitle,
                                            albumArtist: displaySubtitle.isEmpty ? nil : displaySubtitle
                                        )
                                    } label: {
                                        Image(systemName: allDownloaded ? "checkmark" : "arrow.down")
                                            .font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(isDark ? .white : palette.onBackground)
                                            .audenSymbolReplace()
                                            .animation(.audenInteractiveSpring, value: allDownloaded)
                                            .frame(width: 48, height: 48)
                                            .audenGlass(
                                                in: Circle(),
                                                interactive: true,
                                                solidFill: isDark ? Color.white.opacity(0.18) : palette.elevated
                                            )
                                    }
                                    .buttonStyle(AudenCardPressStyle())
                                    .disabled(songs.isEmpty)
                                    .accessibilityLabel("Descargar todo")
                                }
                            }
                        }
                        .padding(.bottom, 10)
                    }
                    .frame(width: geo.size.width, height: baseHeight + stretch)
                    .offset(y: -stretch)
                    .preference(key: HeroNavCollapsePreferenceKey.self, value: minY < -250)
                }
                .frame(height: fixedHeroHeight)

                if let desc = page?.description, !desc.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(desc)
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(palette.onBackground.opacity(0.84))
                            .lineLimit(isDescriptionExpanded ? nil : 2)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        HStack {
                            Spacer()
                            Button(isDescriptionExpanded ? "MENOS" : "MÁS") {
                                AudenHaptics.selection()
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                    isDescriptionExpanded.toggle()
                                }
                            }
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(palette.onBackground)
                        }
                    }
                    .padding(.horizontal, 18)

                    Divider()
                        .overlay(palette.onBackground.opacity(0.14))
                        .padding(.horizontal, 18)
                } else if !songs.isEmpty {
                    Divider()
                        .overlay(palette.onBackground.opacity(0.14))
                        .padding(.horizontal, 18)
                }

                LyricsBatchProgressBanner()
                    .padding(.horizontal, 18)

                if let streamProbeText {
                    Text(streamProbeText)
                        .audenFont(.labelMedium)
                        .foregroundStyle(palette.accent)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 18)
                }

                if isLoading {
                    VStack(spacing: 14) {
                        ForEach(0..<6, id: \.self) { idx in
                            HStack(spacing: 12) {
                                AudenShimmerBox(cornerRadius: 6)
                                    .frame(width: 24, height: 18)
                                AudenShimmerBox(cornerRadius: 8)
                                    .frame(width: idx.isMultiple(of: 2) ? 210 : 165, height: 18)
                                Spacer()
                                AudenShimmerBox(cornerRadius: 10)
                                    .frame(width: 26, height: 16)
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 6)
                        }
                    }
                    .padding(.top, 8)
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
                    LazyVStack(spacing: 0) {
                        ForEach(Array(songs.enumerated()), id: \.offset) { idx, song in
                            let isPlayingSong = router.activeSong?.videoId == song.videoId
                            let isLiked = favorites.contains(song.videoId)
                            let isLocalSong = song.videoId.hasPrefix("local:") || song.videoId.hasPrefix("file:")

                            VStack(spacing: 0) {
                                HStack(spacing: 10) {
                                    Button {
                                        AudenHaptics.light()
                                        selectAndProbe(song)
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: "star.fill")
                                                .font(.system(size: 9.5, weight: .bold))
                                                .foregroundStyle(palette.onBackground.opacity(0.80))
                                                .opacity(isLiked ? 1 : 0)
                                                .scaleEffect(isLiked ? 1.0 : 0.6)
                                                .animation(.audenBouncySpring, value: isLiked)
                                                .frame(width: 12)

                                            if isPlayingSong {
                                                PlayingWaveformBarsView(tint: palette.accent)
                                                    .frame(width: 24, height: 18, alignment: .center)
                                                    .transition(.scale(scale: 0.7).combined(with: .opacity))
                                            } else {
                                                Text("\(song.trackNumber ?? (idx + 1))")
                                                    .font(.system(size: 15, weight: .medium).monospacedDigit())
                                                    .foregroundStyle(palette.onBackgroundVariant)
                                                    .frame(width: 24, alignment: .center)
                                                    .transition(.opacity)
                                            }

                                            HStack(spacing: 6) {
                                                Text(song.title)
                                                    .font(.system(size: 16, weight: .medium))
                                                    .foregroundStyle(isPlayingSong ? palette.accent : palette.onBackground)
                                                    .lineLimit(1)
                                                if song.isExplicit == true {
                                                    Text("E")
                                                        .font(.system(size: 9.5, weight: .bold))
                                                        .foregroundStyle(palette.onBackground.opacity(0.82))
                                                        .frame(width: 15, height: 15)
                                                        .background(
                                                            palette.onBackground.opacity(0.20),
                                                            in: RoundedRectangle(cornerRadius: 3, style: .continuous)
                                                        )
                                                }
                                            }

                                            Spacer(minLength: 8)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(AudenRowPressStyle())
                                    .animation(.audenSnappySpring, value: isPlayingSong)

                                    if downloadManager.isDownloaded(song.videoId) {
                                        Image(systemName: "arrow.down.circle.fill")
                                            .font(.system(size: 13))
                                            .foregroundStyle(palette.onBackgroundVariant)
                                            .transition(.scale.combined(with: .opacity))
                                    }

                                    Menu {
                                        Button {
                                            AudioPlayerEngine.shared.enqueue(song, playNext: true)
                                        } label: {
                                            Label("Reproducir a continuación", systemImage: "text.insert")
                                        }
                                        Button {
                                            AudioPlayerEngine.shared.enqueue(song, playNext: false)
                                        } label: {
                                            Label("Agregar a la cola", systemImage: "text.append")
                                        }
                                        Button {
                                            _ = favorites.toggle(song)
                                        } label: {
                                            Label(
                                                isLiked ? "Quitar de favoritos" : "Favorito",
                                                systemImage: isLiked ? "star.slash" : "star"
                                            )
                                        }
                                        if !isLocalSong {
                                            Button {
                                                downloadManager.enqueue(
                                                    song,
                                                    fromCollection: displayTitle,
                                                    albumArtist: displaySubtitle.isEmpty ? nil : displaySubtitle,
                                                    trackNumber: song.trackNumber ?? (idx + 1)
                                                )
                                            } label: {
                                                Label("Descargar", systemImage: "arrow.down.circle")
                                            }
                                        }
                                        if let artistId = song.artistId {
                                            Button {
                                                router.push(.artistDetail(
                                                    browseId: artistId,
                                                    name: song.artist,
                                                    thumbnailUrl: nil
                                                ))
                                            } label: {
                                                Label("Ir al artista", systemImage: "person.wave.2")
                                            }
                                        }
                                    } label: {
                                        Image(systemName: "ellipsis")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(palette.onBackground.opacity(0.75))
                                            .frame(width: 32, height: 32)
                                    }
                                    .accessibilityLabel("Más opciones de \(song.title)")
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)

                                if idx < songs.count - 1 {
                                    Divider()
                                        .overlay(palette.divider.opacity(0.65))
                                        .padding(.leading, 56)
                                }
                            }
                            .audenStaggeredAppear(index: idx, offsetY: 8)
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
                            .padding(.vertical, 14)
                        }
                    }
                }
            }
            .padding(.bottom, AudenLayout.bottomScrollPadding)
        }
        .onPreferenceChange(HeroNavCollapsePreferenceKey.self) { collapsed in
            guard showCollapsedNavTitle != collapsed else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                showCollapsedNavTitle = collapsed
            }
        }
        .background(palette.background.ignoresSafeArea())
        .ignoresSafeArea(edges: .top)
        .navigationTitle(showCollapsedNavTitle ? displayTitle : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(showCollapsedNavTitle ? .visible : .hidden, for: .navigationBar)
        .toolbarColorScheme(showCollapsedNavTitle ? nil : .dark, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: shareURL) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Compartir")

                if libraryState != nil || !songs.isEmpty {
                    Menu {
                        if let lib = libraryState {
                            Button {
                                AudenHaptics.selection()
                                toggleSave(lib)
                            } label: {
                                Label(
                                    lib.saved ? "Quitar de biblioteca" : "Guardar en biblioteca",
                                    systemImage: lib.saved ? "checkmark.circle.fill" : "plus.circle"
                                )
                            }
                        }
                        if !songs.isEmpty {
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
                        }
                    } label: {
                        Image(systemName: "ellipsis")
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
            detailArtwork.load(source: .remote(url))
        } else {
            detailArtwork.load(source: .none)
        }
        do {
            let loaded = try await YtMusicRepository.shared.browseSongs(browseId: browseId)
            self.page = loaded
            self.songs = loaded.songs
            self.continuation = loaded.continuation
            self.libraryState = loaded.library
            if let thumb = loaded.header?.thumbnailUrl,
               let url = URL(string: ArtworkURLHelper.artworkAt(thumb, px: Song.cardArtPx) ?? thumb) {
                detailArtwork.load(source: .remote(url))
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
        let enriched = songs.map { s -> Song in
            guard s.thumbnailUrl == nil, let thumb = displayThumb else { return s }
            return Song(
                videoId: s.videoId,
                title: s.title,
                artist: s.artist,
                thumbnailUrl: thumb,
                durationText: s.durationText,
                artistId: s.artistId,
                artists: s.artists,
                albumId: s.albumId ?? (browseId.hasPrefix("MPRE") ? browseId : nil),
                albumName: s.albumName ?? (browseId.hasPrefix("MPRE") ? displayTitle : nil),
                isVideo: s.isVideo,
                isVideoOrigin: s.isVideoOrigin,
                setVideoId: s.setVideoId,
                queueTier: s.queueTier,
                queueEntryId: s.queueEntryId,
                radioName: s.radioName,
                localUri: s.localUri,
                downloadFormat: s.downloadFormat,
                localPath: s.localPath,
                localLyricsUri: s.localLyricsUri,
                localLyricsSource: s.localLyricsSource,
                localLyricsFormat: s.localLyricsFormat,
                localDateAddedSeconds: s.localDateAddedSeconds,
                localDateModifiedSeconds: s.localDateModifiedSeconds,
                localGenre: s.localGenre,
                spotifyId: s.spotifyId,
                trackNumber: s.trackNumber,
                sourceQuality: s.sourceQuality,
                sourceHiRes: s.sourceHiRes,
                isExplicit: s.isExplicit,
                playbackSource: s.playbackSource,
                playbackSourceType: s.playbackSourceType,
                playbackSourceId: s.playbackSourceId,
                feedbackToken: s.feedbackToken
            )
        }
        let idx = enriched.firstIndex(where: { $0.videoId == song.videoId }) ?? 0
        router.playContext(
            songs: enriched,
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
    @StateObject private var artistArtwork = ArtworkController()
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var favorites = FavoriteSongsStore.shared
    @ObservedObject private var favoriteArtists = FavoriteArtistsStore.shared
    @ObservedObject private var downloadManager = DownloadManager.shared

    @State private var artistPage: ArtistPageData?
    @State private var subscription: SubscriptionState?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var showBioSheet = false
    @State private var showCollapsedNavTitle = false

    public init(browseId: String, initialName: String, initialThumbnail: String?) {
        self.browseId = browseId
        self.initialName = initialName
        self.initialThumbnail = initialThumbnail
    }

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }
    private var palette: ArtworkPalette {
        theme.dynamicArtworkTheme
            ? artistArtwork.palette(isDark: isDark, fallbackAccent: accent)
            : ArtworkPalette.fallback(isDark: isDark, accent: accent)
    }

    private var displayName: String { artistPage?.name ?? initialName }
    private var heroImageURL: String? { artistPage?.thumbnailUrl ?? initialThumbnail }
    private var shareURL: URL {
        URL(string: "https://music.youtube.com/channel/\(browseId)")
            ?? URL(string: "https://music.youtube.com")!
    }

    private var featuredRelease: (item: ShelfItem, badge: String)? {
        guard let sections = artistPage?.sections else { return nil }
        for shelf in sections {
            let lower = shelf.title.lowercased()
            if lower.contains("lanzamiento") || lower.contains("release") || lower.contains("álbum") || lower.contains("album") || lower.contains("sencillo") || lower.contains("single") {
                if let first = shelf.items.first {
                    return (first, shelf.title)
                }
            }
        }
        if let firstShelf = sections.first(where: { !$0.items.isEmpty && !($0.items.first?.isArtist ?? false) }),
           let first = firstShelf.items.first {
            return (first, firstShelf.title)
        }
        return nil
    }

    private var baseSurface: Color {
        isDark ? Color(rgb: 0x0A0A0C) : palette.background
    }

    public var body: some View {
        let fixedHeroHeight = AudenDeviceLayout.detailHeroHeight(width: UIScreen.main.bounds.width, isArtist: true)
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                GeometryReader { geo in
                    let minY = geo.frame(in: .global).minY
                    let stretch = max(0, minY)
                    let baseHeight = AudenDeviceLayout.detailHeroHeight(width: geo.size.width, isArtist: true)
                    ZStack(alignment: .bottom) {
                        RemoteArtworkView(
                            urlString: heroImageURL,
                            px: Song.headerArtPx,
                            cornerRadius: 0
                        )
                        .frame(width: geo.size.width, height: baseHeight + stretch)
                        .clipped()

                        LinearGradient(
                            colors: [.black.opacity(0.36), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 110)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .allowsHitTesting(false)

                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.25),
                                .init(color: baseSurface.opacity(0.65), location: 0.68),
                                .init(color: baseSurface, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )

                        VStack(spacing: 14) {
                            VStack(spacing: 4) {
                                Text(displayName)
                                    .font(.system(size: 32, weight: .bold))
                                    .foregroundStyle(.white)
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)

                                if let stats = artistPage?.monthlyListenerCount ?? artistPage?.subscriberCountText,
                                   !stats.isEmpty {
                                    Text(stats)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.68))
                                }
                            }
                            .padding(.horizontal, 20)

                            AudenGlassContainer(spacing: 22) {
                                HStack(spacing: 22) {
                                    Button {
                                        AudenHaptics.light()
                                        showBioSheet = true
                                    } label: {
                                        Image(systemName: "info")
                                            .font(.system(size: 18, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .frame(width: 46, height: 46)
                                            .audenGlass(in: Circle(), interactive: true, solidFill: Color.white.opacity(0.16))
                                    }
                                    .buttonStyle(AudenCardPressStyle())
                                    .disabled((artistPage?.description ?? "").isEmpty && (artistPage?.monthlyListenerCount ?? artistPage?.subscriberCountText ?? "").isEmpty)
                                    .opacity((artistPage?.description ?? "").isEmpty && (artistPage?.monthlyListenerCount ?? artistPage?.subscriberCountText ?? "").isEmpty ? 0.45 : 1.0)
                                    .accessibilityLabel("Información del artista")

                                    Button {
                                        AudenHaptics.medium()
                                        if let topSongs = artistPage?.songs, !topSongs.isEmpty {
                                            router.playContext(
                                                songs: topSongs,
                                                startIndex: 0,
                                                artworkController: artworkController,
                                                source: QueueSource(title: displayName, type: .browse, id: browseId)
                                            )
                                        }
                                    } label: {
                                        Image(systemName: "play.fill")
                                            .font(.system(size: 25, weight: .bold))
                                            .foregroundStyle(.black)
                                            .frame(width: 66, height: 66)
                                            .background(Circle().fill(Color.white))
                                            .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
                                    }
                                    .buttonStyle(AudenCardPressStyle())
                                    .disabled((artistPage?.songs ?? []).isEmpty)
                                    .opacity((artistPage?.songs ?? []).isEmpty ? 0.55 : 1.0)
                                    .accessibilityLabel("Reproducir artista")

                                    let isFavArtist = favoriteArtists.contains(browseId)
                                    AppleMusicStarButton(
                                        isLiked: isFavArtist,
                                        size: 19,
                                        hitSize: 46,
                                        inactiveColor: .white,
                                        activeColor: Color(rgb: 0xFFD60A),
                                        accessibilityLabel: isFavArtist ? "Quitar artista de favoritos" : "Añadir artista a favoritos"
                                    ) {
                                        let nowFav = favoriteArtists.toggle(
                                            browseId: browseId,
                                            name: displayName,
                                            thumbnailUrl: heroImageURL
                                        )
                                        if let sub = subscription {
                                            subscription = SubscriptionState(channelId: sub.channelId, subscribed: nowFav)
                                            Task {
                                                _ = try? await YtMusicRepository.shared.setSubscribed(
                                                    channelId: sub.channelId,
                                                    subscribed: nowFav
                                                )
                                            }
                                        }
                                    }
                                    .audenGlass(in: Circle(), interactive: true, solidFill: Color.white.opacity(0.16))
                                }
                            }
                        }
                        .padding(.bottom, 10)
                    }
                    .frame(width: geo.size.width, height: baseHeight + stretch)
                    .offset(y: -stretch)
                    .preference(key: HeroNavCollapsePreferenceKey.self, value: minY < -250)
                }
                .frame(height: fixedHeroHeight)

                if let featured = featuredRelease {
                    Button {
                        AudenHaptics.light()
                        router.openShelfItem(featured.item, artworkController: artworkController)
                    } label: {
                        HStack(spacing: 14) {
                            RemoteArtworkView(
                                urlString: featured.item.thumbnailUrl,
                                px: Song.cardArtPx,
                                cornerRadius: 12
                            )
                            .frame(width: 84, height: 84)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(featured.badge.uppercased())
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.60))
                                    .lineLimit(1)
                                Text(featured.item.title)
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                if !featured.item.subtitle.isEmpty {
                                    Text(featured.item.subtitle)
                                        .font(.system(size: 13, weight: .regular))
                                        .foregroundStyle(.white.opacity(0.68))
                                        .lineLimit(1)
                                }
                            }

                            Spacer(minLength: 6)

                            Image(systemName: "plus")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white.opacity(0.92))
                                .frame(width: 34, height: 34)
                                .background(Color.white.opacity(0.15), in: Circle())
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
                                )
                        )
                    }
                    .buttonStyle(AudenCardPressStyle())
                    .padding(.horizontal, 18)
                }

                if isLoading {
                    VStack(alignment: .leading, spacing: 14) {
                        AudenShimmerBox(cornerRadius: 20)
                            .frame(height: 108)
                            .padding(.horizontal, 18)
                        ForEach(0..<5, id: \.self) { idx in
                            HStack(spacing: 12) {
                                AudenShimmerBox(cornerRadius: 7)
                                    .frame(width: 50, height: 50)
                                VStack(alignment: .leading, spacing: 6) {
                                    AudenShimmerBox(cornerRadius: 6)
                                        .frame(width: idx.isMultiple(of: 2) ? 180 : 145, height: 15)
                                    AudenShimmerBox(cornerRadius: 5)
                                        .frame(width: 110, height: 12)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 18)
                        }
                    }
                    .padding(.top, 4)
                } else if let errorMessage {
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.70))
                        .padding(.horizontal, 18)
                } else if let artistPage {
                    if !artistPage.songs.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Button {
                                AudenHaptics.light()
                                if let moreId = artistPage.moreSongsBrowseId {
                                    router.push(.browseDetail(
                                        browseId: moreId,
                                        title: "Top canciones — \(displayName)",
                                        subtitle: displayName,
                                        thumbnailUrl: artistPage.songs.first?.thumbnailUrl
                                    ))
                                } else {
                                    let shelf = HomeShelf(
                                        title: "Top canciones",
                                        items: artistPage.songs.map { s in
                                            ShelfItem(
                                                title: s.title,
                                                subtitle: s.artist,
                                                thumbnailUrl: s.thumbnailUrl,
                                                videoId: s.videoId,
                                                browseId: nil
                                            )
                                        }
                                    )
                                    router.push(.shelfShowAll(shelf))
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text("Top canciones")
                                        .font(.system(size: 21, weight: .bold))
                                        .foregroundStyle(.white)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.55))
                                }
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 18)

                            VStack(spacing: 0) {
                                ForEach(Array(artistPage.songs.prefix(6).enumerated()), id: \.offset) { idx, song in
                                    let isPlayingSong = router.activeSong?.videoId == song.videoId
                                    let isLiked = favorites.contains(song.videoId)
                                    HStack(spacing: 12) {
                                        Button {
                                            AudenHaptics.light()
                                            router.playContext(
                                                songs: artistPage.songs,
                                                startIndex: idx,
                                                artworkController: artworkController,
                                                source: QueueSource(title: displayName, type: .browse, id: browseId)
                                            )
                                        } label: {
                                            HStack(spacing: 12) {
                                                ZStack {
                                                    RemoteArtworkView(
                                                        urlString: song.thumbnailUrl,
                                                        px: Song.rowArtPx,
                                                        cornerRadius: 7
                                                    )
                                                    .frame(width: 50, height: 50)
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                            .strokeBorder(isPlayingSong ? palette.accent : .clear, lineWidth: 2)
                                                    )
                                                    if isPlayingSong {
                                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                            .fill(Color.black.opacity(0.45))
                                                        PlayingWaveformBarsView(tint: .white)
                                                    }
                                                }
                                                .frame(width: 50, height: 50)
                                                .animation(.audenSnappySpring, value: isPlayingSong)

                                                VStack(alignment: .leading, spacing: 2) {
                                                    HStack(spacing: 5) {
                                                        Text(song.title)
                                                            .font(.system(size: 16, weight: .medium))
                                                            .foregroundStyle(isPlayingSong ? palette.accent : .white)
                                                            .lineLimit(1)
                                                        if song.isExplicit == true {
                                                            Text("E")
                                                                .font(.system(size: 9.5, weight: .bold))
                                                                .foregroundStyle(.white.opacity(0.82))
                                                                .frame(width: 15, height: 15)
                                                                .background(Color.white.opacity(0.24), in: RoundedRectangle(cornerRadius: 3))
                                                        }
                                                    }
                                                    Text(song.albumName ?? song.artist)
                                                        .font(.system(size: 13.5, weight: .regular))
                                                        .foregroundStyle(.white.opacity(0.62))
                                                        .lineLimit(1)
                                                }
                                                Spacer(minLength: 8)
                                            }
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(AudenRowPressStyle())
                                        .animation(.audenSnappySpring, value: isPlayingSong)

                                        if isLiked {
                                            Image(systemName: "star.fill")
                                                .font(.system(size: 10))
                                                .foregroundStyle(.white.opacity(0.75))
                                                .transition(.scale.combined(with: .opacity))
                                        }

                                        if downloadManager.isDownloaded(song.videoId) {
                                            Image(systemName: "arrow.down.circle.fill")
                                                .font(.system(size: 13))
                                                .foregroundStyle(.white.opacity(0.65))
                                                .transition(.scale.combined(with: .opacity))
                                        }

                                        Menu {
                                            Button {
                                                AudioPlayerEngine.shared.enqueue(song, playNext: true)
                                            } label: {
                                                Label("Reproducir a continuación", systemImage: "text.insert")
                                            }
                                            Button {
                                                AudioPlayerEngine.shared.enqueue(song, playNext: false)
                                            } label: {
                                                Label("Agregar a la cola", systemImage: "text.append")
                                            }
                                            Button {
                                                _ = favorites.toggle(song)
                                            } label: {
                                                Label(isLiked ? "Quitar de favoritos" : "Favorito", systemImage: isLiked ? "star.slash" : "star")
                                            }
                                            if !song.videoId.hasPrefix("local:") && !song.videoId.hasPrefix("file:") {
                                                Button {
                                                    downloadManager.enqueue(song, fromCollection: song.albumName ?? displayName, albumArtist: displayName)
                                                } label: {
                                                    Label("Descargar", systemImage: "arrow.down.circle")
                                                }
                                            }
                                        } label: {
                                            Image(systemName: "ellipsis")
                                                .font(.system(size: 15, weight: .semibold))
                                                .foregroundStyle(.white.opacity(0.72))
                                                .frame(width: 30, height: 30)
                                        }
                                    }
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 6)
                                    .animation(.audenBouncySpring, value: isLiked)
                                    .audenStaggeredAppear(index: idx, offsetY: 8)

                                    if idx < min(5, artistPage.songs.count - 1) {
                                        Divider()
                                            .overlay(Color.white.opacity(0.10))
                                            .padding(.leading, 80)
                                    }
                                }
                            }
                        }
                    }

                    let sectionColors = AppThemeColors(
                        primary: .white,
                        onPrimary: baseSurface,
                        background: baseSurface,
                        onBackground: .white,
                        surface: Color.white.opacity(0.09),
                        onSurface: .white,
                        surfaceVariant: Color.white.opacity(0.12),
                        onSurfaceVariant: .white.opacity(0.68),
                        outline: Color.white.opacity(0.14),
                        accentRed: AppThemeColors.dark.accentRed
                    )

                    ForEach(Array(artistPage.sections.enumerated()), id: \.element.id) { sIdx, shelf in
                        HomeShelfSectionView(
                            shelf: shelf,
                            colors: sectionColors,
                            accent: palette.accent,
                            horizontalInset: 18,
                            onSelectItem: { router.openShelfItem($0, artworkController: artworkController) },
                            onShowAll: { router.push(.shelfShowAll(shelf)) }
                        )
                        .audenStaggeredAppear(index: sIdx + 1, offsetY: 14)
                    }
                }
            }
            .padding(.bottom, AudenLayout.bottomScrollPadding)
        }
        .onPreferenceChange(HeroNavCollapsePreferenceKey.self) { collapsed in
            guard showCollapsedNavTitle != collapsed else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                showCollapsedNavTitle = collapsed
            }
        }
        .background(baseSurface.ignoresSafeArea())
        .ignoresSafeArea(edges: .top)
        .navigationTitle(showCollapsedNavTitle ? displayName : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(showCollapsedNavTitle ? .visible : .hidden, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: shareURL) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Compartir artista")

                Menu {
                    if let radio = artistPage?.radio {
                        Button {
                            let pseudo = ShelfItem(
                                title: "Radio de \(displayName)",
                                subtitle: displayName,
                                thumbnailUrl: heroImageURL,
                                videoId: radio.videoId,
                                browseId: radio.playlistId
                            )
                            router.openShelfItem(pseudo, artworkController: artworkController)
                        } label: {
                            Label("Iniciar radio", systemImage: "dot.radiowaves.left.and.right")
                        }
                    }
                    if let songs = artistPage?.songs, !songs.isEmpty {
                        Button {
                            downloadManager.enqueueAll(songs, collectionTitle: displayName, albumArtist: displayName)
                        } label: {
                            Label("Descargar canciones populares", systemImage: "arrow.down.circle")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("Más opciones de artista")
            }
        }
        .sheet(isPresented: $showBioSheet) {
            NavigationStack {
                ScrollView {
                    VStack(spacing: 16) {
                        RemoteArtworkView(urlString: heroImageURL, px: Song.cardArtPx, cornerRadius: 90, isCircle: true)
                            .frame(width: 140, height: 140)
                        Text(displayName)
                            .audenFont(.headlineMedium)
                            .foregroundStyle(colors.onBackground)
                        if let stats = artistPage?.monthlyListenerCount ?? artistPage?.subscriberCountText {
                            Text(stats)
                                .audenFont(.bodyMedium)
                                .foregroundStyle(colors.onSurfaceVariant)
                        }
                        if let desc = artistPage?.description, !desc.isEmpty {
                            Text(desc)
                                .audenFont(.bodyLarge)
                                .foregroundStyle(colors.onBackground)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Text("No hay biografía disponible para este artista.")
                                .audenFont(.bodyMedium)
                                .foregroundStyle(colors.onSurfaceVariant)
                        }
                    }
                    .padding(20)
                }
                .background(colors.background.ignoresSafeArea())
                .tint(accent)
                .audenSoftScrollEdge()
                .navigationTitle("Información")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Cerrar") { showBioSheet = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .audenSheetStyle()
        }
        .task(id: browseId) {
            isLoading = true
            errorMessage = nil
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
                    artistArtwork.load(source: .remote(url))
                } else {
                    artistArtwork.load(source: .none)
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
                    VStack(alignment: .leading, spacing: 18) {
                        AudenShimmerBox(cornerRadius: 8)
                            .frame(width: 180, height: 22)
                            .padding(.horizontal, 18)
                        HStack(spacing: 14) {
                            AudenShimmerBox(cornerRadius: 12)
                                .frame(width: 158, height: 158)
                            AudenShimmerBox(cornerRadius: 12)
                                .frame(width: 158, height: 158)
                        }
                        .padding(.horizontal, 18)
                    }
                    .padding(.top, 12)
                } else {
                    ForEach(Array(shelves.enumerated()), id: \.element.id) { idx, shelf in
                        HomeShelfSectionView(
                            shelf: shelf,
                            colors: colors,
                            accent: accent,
                            horizontalInset: 18,
                            onSelectItem: { router.openShelfItem($0, artworkController: artworkController) },
                            onShowAll: { router.push(.shelfShowAll(shelf)) }
                        )
                        .audenStaggeredAppear(index: idx, offsetY: 14)
                    }
                    .transition(.opacity)
                }
            }
            .animation(.audenAppleSpring, value: isLoading)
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
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 16) {
                ForEach(Array(shelf.items.enumerated()), id: \.element.id) { idx, item in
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
                    .buttonStyle(AudenCardPressStyle())
                    .audenStaggeredAppear(index: idx, offsetY: 12)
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
