// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

/// High-level async repository over `InnertubeClient` and `InnertubeParser`.
/// Ported from `shared/src/jvmSharedMain/.../data/YtMusicRepository.kt`.
public actor YtMusicRepository {
    public static let shared = YtMusicRepository()

    public static let likedMusicBrowseId = "VLLM"
    public static let librarySongsBrowseId = "FEmusic_liked_videos"
    public static let libraryPlaylistsBrowseId = "FEmusic_liked_playlists"
    public static let libraryAlbumsBrowseId = "FEmusic_liked_albums"
    public static let libraryArtistsBrowseId = "FEmusic_library_corpus_track_artists"
    public static let librarySubscriptionsBrowseId = "FEmusic_library_corpus_artists"
    public static let libraryPodcastsBrowseId = "FEmusic_library_non_music_audio_list"
    public static let historyBrowseId = "FEmusic_history"
    public static let homeSupplementBrowseIds = ["FEmusic_new_releases", "FEmusic_explore"]
    public static let maxPages = 10

    internal struct TtlCache<Value: Sendable>: Sendable {
        private struct Entry: Sendable {
            let value: Value
            let expiresAt: Date
        }

        private let ttl: TimeInterval
        private let maxEntries: Int
        private var storage: [String: Entry] = [:]

        init(ttl: TimeInterval, maxEntries: Int = 40) {
            self.ttl = ttl
            self.maxEntries = max(1, maxEntries)
        }

        func get(_ key: String, now: Date = Date()) -> Value? {
            guard let entry = storage[key], entry.expiresAt > now else {
                return nil
            }
            return entry.value
        }

        mutating func set(_ value: Value, for key: String, now: Date = Date()) {
            storage = storage.filter { $0.value.expiresAt > now }
            if storage[key] == nil, storage.count >= maxEntries,
               let oldest = storage.min(by: { $0.value.expiresAt < $1.value.expiresAt })?.key {
                storage.removeValue(forKey: oldest)
            }
            storage[key] = Entry(value: value, expiresAt: now.addingTimeInterval(ttl))
        }

        mutating func removeAll() {
            storage.removeAll()
        }
    }

    private let client: InnertubeClient
    private var moodShelfCache: [String: [HomeShelf]] = [:]
    private var showByContinuationToken: [String: String] = [:]
    private var homeCache = TtlCache<HomeFeed>(ttl: 180, maxEntries: 4)
    private var supplementCache = TtlCache<[HomeShelf]>(ttl: 300, maxEntries: 16)
    private var moodsCache = TtlCache<[MoodGenreSection]>(ttl: 900, maxEntries: 4)
    private var browseSongsCache = TtlCache<SongPage>(ttl: 180, maxEntries: 40)
    private var inFlightBrowseSongs: [String: Task<SongPage, Error>] = [:]
    private var artistPageCache = TtlCache<ArtistPageData>(ttl: 300, maxEntries: 30)
    private var inFlightArtistPages: [String: Task<ArtistPageData, Error>] = [:]
    private var searchPageCache = TtlCache<SearchPageResult>(ttl: 120, maxEntries: 30)
    private struct SuggestionsBundle: Sendable {
        let suggestions: [String]
        let entities: [SearchResult]
    }

    private var suggestionsRawCache = TtlCache<SuggestionsBundle>(ttl: 90, maxEntries: 40)

    public init(client: InnertubeClient = .shared) {
        self.client = client
    }

    public func invalidateCaches() {
        moodShelfCache.removeAll()
        homeCache.removeAll()
        supplementCache.removeAll()
        moodsCache.removeAll()
        browseSongsCache.removeAll()
        artistPageCache.removeAll()
        searchPageCache.removeAll()
        suggestionsRawCache.removeAll()
    }

    // MARK: - Home & Explore

    public func home(forceRefresh: Bool = false) async throws -> HomeFeed {
        if !forceRefresh, let cached = homeCache.get("home") {
            return cached
        }
        let json = try await client.browse(browseId: "FEmusic_home", anonymous: true)
        let feed = HomeFeed(
            shelves: InnertubeParser.parseHome(json),
            continuation: InnertubeParser.continuationToken(in: json)
        )
        homeCache.set(feed, for: "home")
        return feed
    }

    public func moreHome(token: String) async throws -> HomeFeed {
        let json = try await client.browseContinuation(token: token, anonymous: true)
        return HomeFeed(
            shelves: InnertubeParser.parseHomeContinuation(json),
            continuation: InnertubeParser.continuationToken(in: json)
        )
    }

    public func homeRecentlyPlayed() async -> HomeShelf? {
        guard await client.isSignedIn() else { return nil }
        guard let songs = try? await history(), !songs.isEmpty else { return nil }
        let items = songs.prefix(20).map { song in
            ShelfItem(
                title: song.title,
                subtitle: song.artist,
                thumbnailUrl: song.thumbnailUrl,
                videoId: song.videoId,
                browseId: nil,
                isVideo: song.isVideo
            )
        }
        return HomeShelf(title: "Recientes", items: items)
    }

    public func homeSupplement(browseId: String, forceRefresh: Bool = false) async throws -> [HomeShelf] {
        if !forceRefresh, let cached = supplementCache.get(browseId) {
            return cached
        }
        let json = try await client.browse(browseId: browseId, anonymous: true)
        let shelves = InnertubeParser.parseHome(json)
        supplementCache.set(shelves, for: browseId)
        return shelves
    }

    public func charts() async throws -> [Song] {
        let shelves = try await homeSupplement(browseId: "FEmusic_charts")
        var seen = Set<String>()
        var songs: [Song] = []
        for shelf in shelves {
            for item in shelf.items {
                if let vid = item.videoId, seen.insert(vid).inserted {
                    songs.append(Song(
                        videoId: vid,
                        title: item.title,
                        artist: InnertubeParser.artistFromSubtitle(item.subtitle),
                        thumbnailUrl: item.thumbnailUrl,
                        isVideo: item.isVideo
                    ))
                }
            }
        }
        return songs
    }

    public func moodAndGenres(forceRefresh: Bool = false) async throws -> [MoodGenreSection] {
        if !forceRefresh, let cached = moodsCache.get("moods") {
            return cached
        }
        let json = try await client.browse(browseId: "FEmusic_moods_and_genres", anonymous: true)
        let sections = InnertubeParser.parseMoodAndGenres(json)
        moodsCache.set(sections, for: "moods")
        return sections
    }

    public func moodGenreShelves(browseId: String, params: String?) async throws -> [HomeShelf] {
        let key = "\(browseId):\(params ?? "")"
        if let cached = moodShelfCache[key] { return cached }
        let json = try await client.browse(browseId: browseId, params: params, anonymous: true)
        let shelves = InnertubeParser.parseHome(json)
        moodShelfCache[key] = shelves
        return shelves
    }

    // MARK: - Search

    public func searchPage(query: String, filter: SearchFilter) async throws -> SearchPageResult {
        let cacheKey = "\(query.lowercased())::\(filter.rawValue)"
        if let cached = searchPageCache.get(cacheKey) {
            return cached
        }
        let anonymous = !filter.requiresAuth
        let json = try await client.search(query: query, params: filter.params, anonymous: anonymous)
        let parsed = deduplicated(InnertubeParser.parseSearchPage(json, includeVideos: filter == .videos))
        searchPageCache.set(parsed, for: cacheKey)
        return parsed
    }

    public func searchContinuation(token: String, filter: SearchFilter) async throws -> SearchPageResult {
        let json = try await client.searchContinuation(token: token, anonymous: !filter.requiresAuth)
        let parsed = InnertubeParser.parseSearchPage(json, includeVideos: filter == .videos)
        return deduplicated(parsed)
    }

    private func fetchSuggestionsBundle(input: String) async throws -> SuggestionsBundle {
        let key = input.lowercased()
        if let cached = suggestionsRawCache.get(key) {
            return cached
        }
        let json = try await client.searchSuggestions(input: input)
        let bundle = SuggestionsBundle(
            suggestions: InnertubeParser.parseSearchSuggestions(json),
            entities: InnertubeParser.parseSearchSuggestionEntities(json)
        )
        suggestionsRawCache.set(bundle, for: key)
        return bundle
    }

    public func searchSuggestions(input: String) async throws -> [String] {
        try await fetchSuggestionsBundle(input: input).suggestions
    }

    public func searchTypeahead(input: String) async throws -> SearchPageResult {
        let bundle = try await fetchSuggestionsBundle(input: input)
        if !bundle.entities.isEmpty {
            return deduplicated(SearchPageResult(rows: bundle.entities, continuation: nil))
        }
        let fallbackJson = try await client.searchTypeahead(query: input)
        return deduplicated(InnertubeParser.parseSearchPage(fallbackJson, includeVideos: false))
    }

    /// Fetches both text suggestions and entity cards in a single `/music/get_search_suggestions` request.
    public func searchSuggestionsAndTypeahead(input: String) async throws -> (suggestions: [String], typeahead: SearchPageResult) {
        let bundle = try await fetchSuggestionsBundle(input: input)
        if !bundle.entities.isEmpty {
            return (
                suggestions: bundle.suggestions,
                typeahead: deduplicated(SearchPageResult(rows: bundle.entities, continuation: nil))
            )
        }
        let fallbackJson = try await client.searchTypeahead(query: input)
        return (
            suggestions: bundle.suggestions,
            typeahead: deduplicated(InnertubeParser.parseSearchPage(fallbackJson, includeVideos: false))
        )
    }

    private func deduplicated(_ page: SearchPageResult) -> SearchPageResult {
        var seen = Set<String>()
        let rows = page.rows.filter { seen.insert($0.dedupKey).inserted }
        return SearchPageResult(rows: rows, continuation: page.continuation)
    }

    // MARK: - Browse (Albums, Playlists, Artists)

    public func browseSongs(browseId: String, forceRefresh: Bool = false) async throws -> SongPage {
        if !forceRefresh, let cached = browseSongsCache.get(browseId) {
            return cached
        }
        if !forceRefresh, let existing = inFlightBrowseSongs[browseId] {
            return try await existing.value
        }

        let task = Task<SongPage, Error> {
            let response = try await self.client.browse(browseId: browseId)
            let rawPage: SongPage
            if browseId.hasPrefix("MPREb") {
                rawPage = await self.albumPageOf(response, browseId: browseId)
            } else {
                rawPage = self.pageOf(response)
            }
            let filledSongs = self.backfillAlbumTrackMetadata(rawPage.songs, header: rawPage.header, browseId: browseId)
            return SongPage(
                songs: filledSongs,
                continuation: rawPage.continuation,
                suggestedSongs: rawPage.suggestedSongs,
                library: rawPage.library,
                owned: browseId.hasPrefix("VL") ? InnertubeParser.parsePlaylistOwned(response) : rawPage.owned,
                header: rawPage.header,
                description: rawPage.description
            )
        }
        inFlightBrowseSongs[browseId] = task
        do {
            let page = try await task.value
            inFlightBrowseSongs.removeValue(forKey: browseId)
            browseSongsCache.set(page, for: browseId)
            return page
        } catch {
            inFlightBrowseSongs.removeValue(forKey: browseId)
            throw error
        }
    }

    public func moreSongs(token: String) async throws -> SongPage {
        let response = try await client.browseContinuation(token: token)
        return pageOf(response, show: showByContinuationToken[token])
    }

    public func artistPage(browseId: String, forceRefresh: Bool = false) async throws -> ArtistPageData {
        if !forceRefresh, let cached = artistPageCache.get(browseId) {
            return cached
        }
        if !forceRefresh, let existing = inFlightArtistPages[browseId] {
            return try await existing.value
        }

        let task = Task<ArtistPageData, Error> {
            let json = try await self.client.browse(browseId: browseId)
            return InnertubeParser.parseArtistPage(json)
        }
        inFlightArtistPages[browseId] = task
        do {
            let page = try await task.value
            inFlightArtistPages.removeValue(forKey: browseId)
            artistPageCache.set(page, for: browseId)
            return page
        } catch {
            inFlightArtistPages.removeValue(forKey: browseId)
            throw error
        }
    }

    private func backfillAlbumTrackMetadata(_ songs: [Song], header: BrowseHeader?, browseId: String? = nil) -> [Song] {
        let isAlbumBrowse = browseId?.hasPrefix("MPRE") == true
        let fallbackThumb = header?.thumbnailUrl
        let fallbackAlbumId = isAlbumBrowse ? browseId : nil
        let fallbackAlbumName = isAlbumBrowse ? header?.title : nil
        return songs.map { s in
            guard (s.thumbnailUrl == nil && fallbackThumb != nil)
                || (s.albumId == nil && fallbackAlbumId != nil)
                || (s.albumName == nil && fallbackAlbumName != nil) else {
                return s
            }
            return Song(
                videoId: s.videoId,
                title: s.title,
                artist: s.artist,
                thumbnailUrl: s.thumbnailUrl ?? fallbackThumb,
                durationText: s.durationText,
                artistId: s.artistId,
                artists: s.artists,
                albumId: s.albumId ?? fallbackAlbumId,
                albumName: s.albumName ?? fallbackAlbumName,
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
    }

    private func albumPageOf(_ albumResponse: [String: Any], browseId: String? = nil) async -> SongPage {
        let metadata = pageOf(albumResponse)
        guard let playlistResponse = await albumPlaylistOf(albumResponse, albumRowCount: metadata.songs.count) else {
            return SongPage(
                songs: backfillAlbumTrackMetadata(metadata.songs, header: metadata.header, browseId: browseId),
                continuation: metadata.continuation,
                suggestedSongs: metadata.suggestedSongs,
                library: metadata.library,
                owned: metadata.owned,
                header: metadata.header,
                description: metadata.description
            )
        }
        let playlistPage = pageOf(playlistResponse)
        return SongPage(
            songs: backfillAlbumTrackMetadata(playlistPage.songs, header: metadata.header, browseId: browseId),
            continuation: playlistPage.continuation,
            suggestedSongs: playlistPage.suggestedSongs,
            library: metadata.library,
            owned: playlistPage.owned,
            header: metadata.header,
            description: metadata.description
        )
    }

    private func albumPlaylistOf(_ albumResponse: [String: Any], albumRowCount: Int) async -> [String: Any]? {
        guard let playlistId = InnertubeParser.parseAlbumPlaylistId(albumResponse) else { return nil }
        let normalized = playlistId.hasPrefix("VL") ? playlistId : "VL\(playlistId)"
        guard let response = try? await client.browse(browseId: normalized) else { return nil }
        let shelf = InnertubeParser.parsePlaylistShelf(response)
        let rows = (shelf?.songs ?? InnertubeParser.collectSongsDeep(in: response)).count
        let hasMore = (shelf?.continuation ?? InnertubeParser.continuationToken(in: response)) != nil
        if rows < albumRowCount && !hasMore {
            return nil
        }
        return response
    }

    private func pageOf(_ response: [String: Any], show: String? = nil) -> SongPage {
        let library = InnertubeParser.parseLibraryState(response)
        let header = InnertubeParser.parseBrowseHeader(response)
        if let shelf = InnertubeParser.parsePlaylistShelf(response) {
            return SongPage(
                songs: shelf.songs,
                continuation: shelf.continuation,
                suggestedSongs: shelf.suggested,
                library: library,
                header: header
            )
        }
        let podcast = InnertubeParser.podcastShow(in: response) ?? show
        let continuation = InnertubeParser.continuationToken(in: response)
        if let podcast, let continuation {
            showByContinuationToken[continuation] = podcast
        }
        let songs = InnertubeParser.collectSongsDeep(in: response, show: podcast)
        return SongPage(
            songs: songs,
            continuation: continuation,
            library: library,
            header: header,
            description: InnertubeParser.parseDescription(response)
        )
    }

    // MARK: - Account, Library & Writes

    public func history() async throws -> [Song] {
        let json = try await client.browse(browseId: Self.historyBrowseId)
        return InnertubeParser.collectSongsDeep(in: json)
    }

    public func account() async throws -> Account? {
        let json = try await client.accountMenu()
        return InnertubeParser.parseAccount(json)
    }

    public func accountChannels() async throws -> [AccountChannel] {
        var channels: [AccountChannel] = []
        if let switcher = try? await client.accountSwitcher() {
            channels = InnertubeParser.parseAccountChannels(switcher)
        }
        if channels.isEmpty, let list = try? await client.accountsList() {
            channels = InnertubeParser.parseAccountChannels(list)
        }
        return channels
    }

    public func libraryPage() async throws -> LibraryPageData {
        async let likedResp = try? client.browse(browseId: Self.likedMusicBrowseId)
        async let librarySongsResp = try? client.browse(browseId: Self.librarySongsBrowseId)
        async let playlistsItems = try? itemsPaged(browseId: Self.libraryPlaylistsBrowseId)
        async let albumsItems = try? itemsPaged(browseId: Self.libraryAlbumsBrowseId)
        async let artistsItems = try? itemsPaged(browseId: Self.libraryArtistsBrowseId)
        async let subsItems = try? itemsPaged(browseId: Self.librarySubscriptionsBrowseId)
        async let podcastsItems = try? itemsPaged(browseId: Self.libraryPodcastsBrowseId)

        let likedJson = await likedResp
        let likedSongs = likedJson.map { InnertubeParser.collectSongsDeep(in: $0) } ?? []
        let likedCont = likedJson.flatMap { InnertubeParser.continuationToken(in: $0) }
        let librarySongs = await librarySongsResp.map { InnertubeParser.collectSongsDeep(in: $0) } ?? []

        var shelves: [HomeShelf] = []
        if let items = await playlistsItems, !items.isEmpty {
            shelves.append(HomeShelf(title: "Playlists", items: items))
        }
        if let items = await albumsItems, !items.isEmpty {
            shelves.append(HomeShelf(title: "Álbumes", items: items))
        }
        if let items = await artistsItems, !items.isEmpty {
            shelves.append(HomeShelf(title: "Artistas", items: items))
        }
        if let items = await subsItems, !items.isEmpty {
            shelves.append(HomeShelf(title: "Suscripciones", items: items))
        }
        if let items = await podcastsItems, !items.isEmpty {
            shelves.append(HomeShelf(title: "Podcasts", items: items))
        }

        return LibraryPageData(
            likedSongs: likedSongs,
            librarySongs: librarySongs,
            shelves: shelves,
            likedContinuation: likedCont
        )
    }

    private func itemsPaged(browseId: String) async throws -> [ShelfItem] {
        var keys: [String] = []
        var byKey: [String: ShelfItem] = [:]
        var response = try await client.browse(browseId: browseId)
        var page = 1

        while true {
            let parsed = InnertubeParser.parseLibraryItemPage(response)
            for item in parsed.items {
                let key = item.browseId ?? item.videoId ?? "\(item.title)\n\(item.subtitle)"
                if byKey[key] == nil {
                    keys.append(key)
                    byKey[key] = item
                }
            }
            guard let token = parsed.continuation, page < Self.maxPages else { break }
            page += 1
            guard let next = try? await client.browseContinuation(token: token) else { break }
            response = next
        }
        return keys.compactMap { byKey[$0] }
    }

    public func rate(videoId: String, status: LikeStatus) async throws {
        try await client.rate(videoId: videoId, status: status)
    }

    public func setSaved(playlistId: String, saved: Bool) async throws {
        try await client.ratePlaylist(playlistId: playlistId, saved: saved)
    }

    public func setSubscribed(channelId: String, subscribed: Bool) async throws {
        try await client.setSubscribed(channelId: channelId, subscribed: subscribed)
    }

    public func watchNext(videoId: String) async throws -> [Song] {
        let json = try await client.next(videoId: videoId)
        return InnertubeParser.parseWatchQueue(json, preferAudio: true)
    }
}
