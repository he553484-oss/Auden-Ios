// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Combine
import Foundation
import GRDB

@MainActor
public final class DjSessionManager: ObservableObject {
    public static let shared = DjSessionManager()

    @Published public private(set) var isRunning = false
    @Published public private(set) var isBusy = false
    @Published public private(set) var home: DjHome = .empty
    @Published public private(set) var activeThemeTitle: String?
    @Published public private(set) var currentScriptText: String?
    @Published public private(set) var currentClip: DjClip?
    @Published public private(set) var activeBlockSongs: [Song] = []
    @Published public private(set) var savedSets: [DjSavedEntry] = []
    @Published public private(set) var problem: DjProblem?
    @Published public private(set) var speechError: DjSpeechError?
    @Published public var preferredLanguage: String {
        didSet { UserDefaults.standard.set(preferredLanguage, forKey: Self.langKey) }
    }

    private let db: AudenDb
    private let player: AudioPlayerEngine
    private let playlistStore: LocalPlaylistsStore
    private let fish: FishVoiceService
    private let ytm: YtMusicRepository
    private let queueClipsDir: URL

    private var planner: DjPlanner?
    private var writer: DjWriter?
    private var pool: [DjTrack] = []
    private var djSongIds: Set<String> = []
    private var activeClipIds: [String: DjClip] = [:]
    private var variants: [String: Int] = [:]
    private var currentRequest: DjRequest = DjRequest()
    private var previousOpenerTrack: DjTrack?
    private var activeBlockTracks: [DjTrack] = []
    private var cancellables: Set<AnyCancellable> = []

    private static let savedSetsKey = "auden.dj.savedSets.v1"
    private static let langKey = "auden.dj.language.v1"

    public init(
        db: AudenDb? = nil,
        player: AudioPlayerEngine? = nil,
        playlistStore: LocalPlaylistsStore? = nil,
        fish: FishVoiceService = .shared,
        ytm: YtMusicRepository? = nil
    ) {
        self.db = db ?? .shared
        self.player = player ?? .shared
        self.playlistStore = playlistStore ?? .shared
        self.fish = fish
        self.ytm = ytm ?? .shared

        let savedLang = UserDefaults.standard.string(forKey: Self.langKey)
        self.preferredLanguage = savedLang ?? (Locale.preferredLanguages.first?.hasPrefix("en") == true ? "en" : "es")

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.queueClipsDir = caches.appendingPathComponent("auden_dj_clips", isDirectory: true)
        loadSavedSets()
        observePlayer()
    }

    public func refreshHome(forceReloadPool: Bool = true) async {
        if forceReloadPool || pool.isEmpty {
            await loadPool()
        }
        home = DjShelves.buildHome(tracks: pool, variants: variants)
    }

    public func regenerateSection(_ key: String) {
        variants[key] = (variants[key] ?? 0) + 1
        home = DjShelves.buildHome(tracks: pool, variants: variants)
    }

    public func start(card: DjSetCard? = nil, rawRequest: String = "") async {
        isBusy = true
        problem = nil
        speechError = nil

        if pool.isEmpty { await loadPool() }
        let selectedCard: DjSetCard?
        if let card, card.kind == .surprise {
            selectedCard = DjShelves.surprise(home: home, recentCardIds: Set(savedSets.prefix(4).compactMap(\.cardId))) ?? card
        } else {
            selectedCard = card
        }

        let aliases = DjPronunciationLexicon.shared.spokenToName()
        let playlistTitles = playlistStore.playlists.map(\.title)
        let parsed: DjRequest
        if let req = selectedCard?.request, rawRequest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parsed = req
        } else if !rawRequest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parsed = DjRequestParser.parse(rawRequest, pool: pool, aliases: aliases, playlistNames: playlistTitles)
        } else {
            parsed = DjRequest()
        }

        currentRequest = parsed
        var workingPool = pool
        if parsed.needsCatalogue {
            let fetched = await fetchCatalogueTracks(for: parsed)
            for t in fetched where !workingPool.contains(where: { $0.id == t.id }) {
                workingPool.append(t)
            }
        }
        if parsed.discover {
            let discovered = await fetchDiscoveryTracks(seedArtist: parsed.discoverSeed, far: parsed.discoverFar)
            for t in discovered where !workingPool.contains(where: { $0.id == t.id }) {
                workingPool.append(t)
            }
        }

        guard !workingPool.isEmpty else {
            isBusy = false
            problem = .tooFewSongs
            return
        }

        let newPlanner = DjPlanner(pool: workingPool)
        let newWriter = DjWriter(language: preferredLanguage)
        self.planner = newPlanner
        self.writer = newWriter
        self.pool = workingPool
        self.previousOpenerTrack = nil

        guard let block = newPlanner.nextBlock(request: parsed, allowEmpty: false) else {
            isBusy = false
            problem = parsed.understood ? .nothingMatched : .tooFewSongs
            return
        }

        await activate(block: block, title: selectedCard?.title ?? titleFor(block.theme), cardId: selectedCard?.id, covers: selectedCard?.covers)
        isBusy = false
    }

    public func steer(rawRequest: String) async {
        let trimmed = rawRequest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let planner, !trimmed.isEmpty else {
            await start(rawRequest: trimmed)
            return
        }
        isBusy = true
        let parsed = DjRequestParser.parse(
            trimmed,
            pool: pool,
            aliases: DjPronunciationLexicon.shared.spokenToName(),
            playlistNames: playlistStore.playlists.map(\.title)
        )
        currentRequest = parsed
        if parsed.needsCatalogue {
            let extra = await fetchCatalogueTracks(for: parsed)
            if !extra.isEmpty {
                var merged = pool
                for t in extra where !merged.contains(where: { $0.id == t.id }) { merged.append(t) }
                pool = merged
                planner.updatePool(merged)
            }
        }
        if let block = planner.nextBlock(request: parsed, allowEmpty: true) {
            await activate(block: block, title: titleFor(block.theme), cardId: nil, covers: nil)
        } else {
            problem = .nothingMatched
        }
        isBusy = false
    }

    public func moreLikeThis() async {
        guard let track = activeTrack(), let planner else { return }
        planner.noteFeedback(track: track, delta: 1.0)
        var req = currentRequest
        req.artist = track.leadArtist
        req.artists = [track.leadArtist]
        isBusy = true
        if let block = planner.nextBlock(request: req, allowEmpty: true) {
            await activate(block: block, title: "Más de \(track.leadArtist)", cardId: nil, covers: nil)
        }
        isBusy = false
    }

    public func lessLikeThis() async {
        guard let track = activeTrack(), let planner else { return }
        planner.noteFeedback(track: track, delta: -1.0)
        isBusy = true
        if let block = planner.nextBlock(request: currentRequest, allowEmpty: true) {
            await activate(block: block, title: titleFor(block.theme), cardId: nil, covers: nil)
        }
        isBusy = false
    }

    public func stop() {
        isRunning = false
        isBusy = false
        activeThemeTitle = nil
        currentScriptText = nil
        currentClip = nil
        activeBlockSongs = []
        activeBlockTracks = []
        planner = nil
        djSongIds.removeAll()
        clearTempClips()
    }

    public func toggleSaveEntry(_ entryId: String) {
        if let idx = savedSets.firstIndex(where: { $0.id == entryId }) {
            let old = savedSets[idx]
            savedSets[idx] = DjSavedEntry(
                id: old.id, cardId: old.cardId, title: old.title, subtitle: old.subtitle,
                request: old.request, covers: old.covers, songs: old.songs,
                saved: !old.saved, startedAt: old.startedAt
            )
            persistSavedSets()
        }
    }

    public func saveActiveSetAsLocalPlaylist() -> LocalPlaylist? {
        guard !activeBlockSongs.isEmpty else { return nil }
        let title = activeThemeTitle ?? "Mix de Auden DJ"
        return try? playlistStore.create(title: title, songs: activeBlockSongs, kind: "DJ")
    }

    public func clipFor(songId: String?) -> DjClip? {
        guard let songId else { return nil }
        return activeClipIds[songId]
    }

    // MARK: - Internal helpers

    private func activate(block: DjBlock, title: String, cardId: String?, covers: [String]?) async {
        let writer = self.writer ?? DjWriter(language: preferredLanguage)
        self.writer = writer
        let relaxed = planner?.lastRelaxed ?? false
        let displayLine = writer.writeIntro(for: block, previous: previousOpenerTrack, relaxed: relaxed)
        let spokenLine = writer.prepareForVoice(displayLine, artistNames: Array(Set(block.tracks.map(\.leadArtist))))
        previousOpenerTrack = block.tracks.first

        currentScriptText = displayLine
        activeThemeTitle = title
        activeBlockTracks = block.tracks
        activeBlockSongs = block.tracks.map { $0.toSong() }
        djSongIds = Set(activeBlockTracks.map(\.id))

        let voiceResult = await fish.speak(text: spokenLine, language: preferredLanguage, saveDirectory: queueClipsDir)
        let clipId = Song.djClipPrefix + UUID().uuidString
        let clip: DjClip
        switch voiceResult {
        case .wav(_, let url):
            speechError = nil
            clip = DjClip(id: clipId, text: displayLine, localPath: url?.path, hasAudio: url != nil, createdAt: Date())
        case .textOnly(let err):
            speechError = err
            clip = DjClip(id: clipId, text: displayLine, localPath: nil, hasAudio: false, createdAt: Date())
        }
        currentClip = clip
        activeClipIds[clipId] = clip

        var songsToPlay: [Song] = []
        if let wavPath = clip.localPath {
            let introSong = Song(
                videoId: clipId,
                title: "Auden DJ · \(title)",
                artist: DjVoiceProfile.forLanguage(preferredLanguage).name,
                thumbnailUrl: activeBlockSongs.first?.thumbnailUrl,
                albumName: "Auden DJ",
                localPath: wavPath
            )
            songsToPlay.append(introSong)
        }
        songsToPlay.append(contentsOf: activeBlockSongs)

        if !songsToPlay.isEmpty {
            player.playContext(
                songs: songsToPlay,
                startIndex: 0,
                source: QueueSource(title: "Auden DJ · \(title)", type: .queue)
            )
            isRunning = true
        }

        let entry = DjSavedEntry(
            id: UUID().uuidString,
            cardId: cardId,
            title: title,
            subtitle: block.tracks.prefix(3).map(\.leadArtist).joined(separator: " · "),
            request: currentRequest,
            covers: covers ?? block.tracks.compactMap(\.art).prefix(3).map { $0 },
            songs: activeBlockSongs,
            saved: false,
            startedAt: Date()
        )
        savedSets.removeAll { $0.title == entry.title && !$0.saved }
        savedSets.insert(entry, at: 0)
        if savedSets.count > 24 {
            let pinned = savedSets.filter(\.saved)
            let recent = savedSets.filter { !$0.saved }.prefix(12)
            savedSets = Array((pinned + recent).prefix(24))
        }
        persistSavedSets()
    }

    private func loadPool() async {
        let playlistMap = Dictionary(grouping: playlistStore.playlists.flatMap { pl in
            pl.songs.map { ($0.videoId, pl.title) }
        }, by: \.0).mapValues { Array(Set($0.map(\.1))) }

        var byId: [String: DjTrack] = [:]
        if let rows = try? await db.dbQueue.read({ conn -> [(TrackRecord, Int, Int, Int64)] in
            let tracks = try TrackRecord.fetchAll(conn)
            let cutoff = Int64((Date().timeIntervalSince1970 - 30 * 86400) * 1000)
            let events = try PlayEventRecord.fetchAll(conn)
            let byTrack = Dictionary(grouping: events, by: \.trackId)
            return tracks.map { rec in
                let evs = rec.id.flatMap { byTrack[$0] } ?? []
                let total = evs.count
                let recent = evs.filter { $0.startedAt >= cutoff }.count
                let last = evs.map(\.startedAt).max() ?? 0
                return (rec, total, recent, last)
            }
        }) {
            for (rec, plays, plays30, lastMs) in rows {
                let id = rec.videoId ?? rec.localUri ?? "loc:\(rec.id ?? 0)"
                byId[id] = DjTrack(
                    id: id,
                    title: rec.title,
                    artist: rec.artist,
                    album: rec.album,
                    art: rec.thumbnailUrl,
                    localPath: rec.path,
                    durationSeconds: Int((rec.durationMs ?? 0) / 1000),
                    plays: max(plays, rec.origin == TrackOrigin.local ? 1 : 0),
                    plays30: plays30,
                    lastPlayedAtMs: lastMs,
                    addedAtMs: rec.addedAt,
                    genre: rec.genre,
                    year: rec.year,
                    trackNumber: rec.trackNumber,
                    playlists: playlistMap[id] ?? []
                )
            }
        }

        // Supplement with online YouTube Music home / history / downloads
        for dl in DownloadManager.shared.downloadedTracks {
            let dlSong = dl.songJson.data(using: .utf8).flatMap { try? JSONDecoder().decode(Song.self, from: $0) }
            let localPath = DownloadManager.downloadsRootURL.appendingPathComponent(dl.relativePath).path
            if byId[dl.videoId] == nil {
                byId[dl.videoId] = DjTrack(
                    id: dl.videoId,
                    title: dlSong?.title ?? DownloadLayout.fileName(of: dl.relativePath),
                    artist: dlSong?.artist ?? dl.albumArtist ?? "",
                    album: dlSong?.albumName,
                    art: dlSong?.thumbnailUrl,
                    localPath: localPath,
                    durationSeconds: Int((dlSong?.durationMillis ?? 0) / 1000),
                    plays: 2,
                    plays30: 1,
                    year: dl.year,
                    trackNumber: dl.trackNumber,
                    playlists: playlistMap[dl.videoId] ?? []
                )
            }
        }
        if let history = try? await ytm.history() {
            for song in history where byId[song.videoId] == nil {
                byId[song.videoId] = DjTrack(
                    id: song.videoId, title: song.title, artist: song.artist, album: song.albumName,
                    art: song.thumbnailUrl, durationSeconds: Int(song.durationMillis / 1000),
                    plays: 2, plays30: 1, playlists: playlistMap[song.videoId] ?? []
                )
            }
        }
        if let feed = try? await ytm.home() {
            for shelf in feed.shelves {
                for item in shelf.items {
                    if let vid = item.videoId, byId[vid] == nil {
                        byId[vid] = DjTrack(
                            id: vid,
                            title: item.title,
                            artist: InnertubeParser.artistFromSubtitle(item.subtitle),
                            art: item.thumbnailUrl,
                            plays: 1,
                            plays30: 0,
                            playlists: playlistMap[vid] ?? []
                        )
                    }
                }
            }
        }
        self.pool = Array(byId.values.sorted { ($0.plays * 2 + $0.plays30 * 3) > ($1.plays * 2 + $1.plays30 * 3) }.prefix(800))
    }

    private func fetchCatalogueTracks(for req: DjRequest) async -> [DjTrack] {
        var found: [DjTrack] = []
        let queries = Array((req.queries + req.songQueries + req.searchNames).prefix(3))
        for q in queries {
            guard let page = try? await ytm.searchPage(query: q, filter: .songs) else { continue }
            for row in page.rows {
                let song: Song?
                switch row {
                case .topTrack(let s), .track(let s): song = s
                case .browse: song = nil
                }
                if let s = song {
                    found.append(DjTrack(
                        id: s.videoId, title: s.title, artist: s.artist, album: s.albumName,
                        art: s.thumbnailUrl, durationSeconds: Int(s.durationMillis / 1000),
                        plays: 1, genre: req.genre, discovery: true
                    ))
                }
            }
        }
        return Array(found.prefix(20))
    }

    private func fetchDiscoveryTracks(seedArtist: String?, far: Bool) async -> [DjTrack] {
        let seedTracks = pool.filter {
            if let seedArtist { return $0.leadArtist.caseInsensitiveCompare(seedArtist) == .orderedSame }
            return far ? (1...6).contains($0.plays) : $0.plays >= 2
        }
        guard let seed = seedTracks.first else { return [] }
        guard let next = try? await ytm.watchNext(videoId: seed.id) else { return [] }
        let existing = Set(pool.map(\.id))
        return next.filter { !existing.contains($0.videoId) }.prefix(15).map { s in
            DjTrack(
                id: s.videoId, title: s.title, artist: s.artist, album: s.albumName,
                art: s.thumbnailUrl, durationSeconds: Int(s.durationMillis / 1000),
                discovery: true, because: seed.leadArtist
            )
        }
    }

    private func activeTrack() -> DjTrack? {
        if let song = player.currentSong,
           let matched = activeBlockTracks.first(where: { $0.id == song.videoId }) {
            return matched
        }
        return activeBlockTracks.first
    }

    private func titleFor(_ theme: DjTheme) -> String {
        switch theme {
        case .byArtist(let a): return a
        case .byDecade(let d): return "Los \(d >= 2000 ? "\(d)" : "\(d % 100)")"
        case .byGenre(let g): return g.capitalized
        case .byMood(let m): return m.displayTitle
        case .byAlbum(let al, _): return al
        case .favorites: return "Tus favoritas"
        case .rediscover: return "Volver a escuchar"
        case .fresh: return "Recién llegadas"
        case .discover: return "Para descubrir"
        case .byPlaylist(let p): return p
        case .mix: return "Mix rápido"
        case .byRequest(let label, _): return label
        }
    }

    private func observePlayer() {
        player.$currentIndex
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.isRunning else { return }
                if let song = self.player.currentSong, let clip = self.activeClipIds[song.videoId] {
                    self.currentClip = clip
                    self.currentScriptText = clip.text
                }
            }
            .store(in: &cancellables)
    }

    private func loadSavedSets() {
        guard let data = UserDefaults.standard.data(forKey: Self.savedSetsKey),
              let decoded = try? JSONDecoder().decode([DjSavedEntry].self, from: data) else { return }
        savedSets = decoded
    }

    private func persistSavedSets() {
        if let data = try? JSONEncoder().encode(savedSets) {
            UserDefaults.standard.set(data, forKey: Self.savedSetsKey)
        }
    }

    private func clearTempClips() {
        try? FileManager.default.removeItem(at: queueClipsDir)
        activeClipIds.removeAll()
    }
}
