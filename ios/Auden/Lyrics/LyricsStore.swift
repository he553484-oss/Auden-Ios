// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Combine
import Foundation
import GRDB
import SwiftUI

// MARK: - User Preferences

@MainActor
public final class LyricsPreferences: ObservableObject {
    public static let shared = LyricsPreferences()

    private enum Keys {
        static let enabledSources = "auden.lyrics.enabledSources"
        static let sourceOrder = "auden.lyrics.sourceOrder"
        static let globalOffsetMs = "auden.lyrics.globalOffsetMs"
        static let prioritizeSyllableSync = "auden.lyrics.prioritizeSyllableSync"
    }

    @Published public var enabledSources: Set<LyricsSource> {
        didSet {
            let raw = enabledSources.map(\.rawValue)
            UserDefaults.standard.set(raw, forKey: Keys.enabledSources)
        }
    }

    @Published public var sourceOrder: [LyricsSource] {
        didSet {
            UserDefaults.standard.set(sourceOrder.map(\.rawValue), forKey: Keys.sourceOrder)
        }
    }

    @Published public var globalOffsetMs: Int {
        didSet {
            UserDefaults.standard.set(globalOffsetMs, forKey: Keys.globalOffsetMs)
        }
    }

    @Published public var prioritizeSyllableSync: Bool {
        didSet {
            UserDefaults.standard.set(prioritizeSyllableSync, forKey: Keys.prioritizeSyllableSync)
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        if let saved = defaults.stringArray(forKey: Keys.enabledSources) {
            self.enabledSources = Set(saved.compactMap { LyricsSource(rawValue: $0) })
        } else {
            self.enabledSources = Set(LyricsSource.offered.filter(\.defaultEnabled))
        }

        if let savedOrder = defaults.stringArray(forKey: Keys.sourceOrder) {
            let parsed = savedOrder.compactMap { LyricsSource(rawValue: $0) }
            self.sourceOrder = LyricsSource.ordered(parsed)
        } else {
            self.sourceOrder = LyricsSource.offered
        }

        self.globalOffsetMs = defaults.integer(forKey: Keys.globalOffsetMs)
        if defaults.object(forKey: Keys.prioritizeSyllableSync) != nil {
            self.prioritizeSyllableSync = defaults.bool(forKey: Keys.prioritizeSyllableSync)
        } else {
            self.prioritizeSyllableSync = true
        }
    }

    public func toggleSource(_ source: LyricsSource) {
        if enabledSources.contains(source) {
            enabledSources.remove(source)
        } else {
            enabledSources.insert(source)
        }
    }

    public func moveSources(from sourceIndices: IndexSet, to destination: Int) {
        var updated = sourceOrder
        updated.move(fromOffsets: sourceIndices, toOffset: destination)
        sourceOrder = updated
    }
}

// MARK: - GRDB Store (`lyrics_variant` + `song_lyrics_pref`)

public final class LyricsStore: @unchecked Sendable {
    public static let shared = LyricsStore(db: .shared)

    public struct StoredVariant: Equatable, Identifiable, Sendable {
        public var id: LyricsSource { provider }
        public let provider: LyricsSource
        public let format: LyricsArtifactFormat
        public let fetchedAt: Int64
        public let result: LyricsResult

        public var wordSynced: Bool { result.isWordSynced }
        public var synced: Bool { result.isSynced }
    }

    private let db: AudenDb

    public init(db: AudenDb) {
        self.db = db
    }

    public static func key(for song: Song) -> String {
        song.videoId
    }

    public func variants(songKey: String) throws -> [StoredVariant] {
        let records = try db.dbQueue.read { db in
            try LyricsVariantRecord
                .filter(Column("songKey") == songKey)
                .order(Column("fetchedAt").desc)
                .fetchAll(db)
        }
        return records.compactMap { decode($0) }
    }

    public func variant(songKey: String, provider: LyricsSource) throws -> StoredVariant? {
        let record = try db.dbQueue.read { db in
            try LyricsVariantRecord
                .filter(Column("songKey") == songKey && Column("provider") == provider.rawValue)
                .fetchOne(db)
        }
        return record.flatMap { decode($0) }
    }

    public func save(songKey: String, artifact: LyricsArtifact, makeActive: Bool = false) throws {
        try db.dbQueue.write { db in
            let record = LyricsVariantRecord(
                songKey: songKey,
                provider: artifact.source.rawValue,
                format: artifact.format.rawValue,
                content: artifact.content
            )
            try record.save(db)
            if makeActive {
                var pref = try SongLyricsPrefRecord.fetchOne(db, key: songKey) ?? SongLyricsPrefRecord(songKey: songKey)
                pref.activeProvider = artifact.source.rawValue
                try pref.save(db)
            }
        }
    }

    public func delete(songKey: String, provider: LyricsSource) throws {
        try db.dbQueue.write { db in
            try LyricsVariantRecord
                .filter(Column("songKey") == songKey && Column("provider") == provider.rawValue)
                .deleteAll(db)
            if var pref = try SongLyricsPrefRecord.fetchOne(db, key: songKey),
               pref.activeProvider == provider.rawValue {
                pref.activeProvider = nil
                try pref.save(db)
            }
        }
    }

    public func activeProvider(songKey: String) throws -> LyricsSource? {
        let raw = try db.dbQueue.read { db in
            try SongLyricsPrefRecord.fetchOne(db, key: songKey)?.activeProvider
        }
        return raw.flatMap { LyricsSource(rawValue: $0) }
    }

    public func active(songKey: String) throws -> StoredVariant? {
        guard let provider = try activeProvider(songKey: songKey) else { return nil }
        return try variant(songKey: songKey, provider: provider)
    }

    public func setActive(songKey: String, provider: LyricsSource?) throws {
        try db.dbQueue.write { db in
            var pref = try SongLyricsPrefRecord.fetchOne(db, key: songKey) ?? SongLyricsPrefRecord(songKey: songKey)
            pref.activeProvider = provider?.rawValue
            try pref.save(db)
        }
    }

    public func offset(songKey: String) throws -> Int? {
        try db.dbQueue.read { db in
            try SongLyricsPrefRecord.fetchOne(db, key: songKey)?.offsetMs
        }
    }

    public func setOffset(songKey: String, offsetMs: Int?) throws {
        try db.dbQueue.write { db in
            var pref = try SongLyricsPrefRecord.fetchOne(db, key: songKey) ?? SongLyricsPrefRecord(songKey: songKey)
            pref.offsetMs = offsetMs
            try pref.save(db)
        }
    }

    public static func offlineResult(content: String, format: LyricsArtifactFormat, source: LyricsSource) -> LyricsResult? {
        let parsed: [LyricLine]
        switch format {
        case .ttml:
            parsed = TtmlParser.parse(content)
        case .enhancedLrc:
            let enh = EnhancedLrcParser.parse(content)
            parsed = enh.isEmpty ? LrcParser.parse(content) : enh
        case .lrc:
            if let lines = EmbeddedLyricsReader.lines(from: content) {
                parsed = lines
            } else {
                parsed = []
            }
        }
        guard !parsed.isEmpty else { return nil }
        let artifact = LyricsArtifact(source: source, format: format, content: content, lines: parsed)
        return LyricsRepository.finalize(source: source, artifact: artifact)
    }

    private func decode(_ record: LyricsVariantRecord) -> StoredVariant? {
        guard let provider = LyricsSource(rawValue: record.provider),
              let format = LyricsArtifactFormat(rawValue: record.format),
              let result = Self.offlineResult(content: record.content, format: format, source: provider) else {
            return nil
        }
        return StoredVariant(provider: provider, format: format, fetchedAt: record.fetchedAt, result: result)
    }
}

// MARK: - Active Lyrics Controller

@MainActor
public final class ActiveLyricsController: ObservableObject {
    public static let shared = ActiveLyricsController()

    @Published public private(set) var currentKey: String?
    @Published public private(set) var lines: [LyricLine] = []
    @Published public private(set) var currentSource: LyricsSource?
    @Published public private(set) var isLoading = false
    @Published public private(set) var providerStates: [LyricsSource: LyricsProviderState] = [:]
    @Published public private(set) var storedProviders: Set<LyricsSource> = []
    @Published public private(set) var downloadingProviders: Set<LyricsSource> = []
    @Published public private(set) var songOwnOffsetMs: Int?
    @Published public var perSongOffsetChosen = false
    @Published public private(set) var statusError: String?
    @Published public private(set) var isNativeWordSynced = false
    @Published public private(set) var isAutoEstimated = false
    @Published public private(set) var isAudioAligned = false
    @Published public private(set) var isAudioAligning = false

    private var rawActiveResult: LyricsResult?
    private weak var boundPlayer: AudioPlayerEngine?
    private var cachedResults: [LyricsSource: LyricsResult] = [:]
    private var activeTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var prefetchingKey: String?
    private var recentlyPrefetchedKeys: Set<String> = []
    private var audioAlignTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    private let preferences: LyricsPreferences
    private let store: LyricsStore

    public var effectiveOffsetMs: Int {
        songOwnOffsetMs ?? preferences.globalOffsetMs
    }

    public var isPerSongMode: Bool {
        songOwnOffsetMs != nil || perSongOffsetChosen
    }

    public init(
        player: AudioPlayerEngine? = nil,
        preferences: LyricsPreferences? = nil,
        store: LyricsStore = .shared
    ) {
        let resolvedPlayer = player ?? AudioPlayerEngine.shared
        self.boundPlayer = resolvedPlayer
        self.preferences = preferences ?? LyricsPreferences.shared
        self.store = store

        Publishers.CombineLatest(resolvedPlayer.$timeline, resolvedPlayer.$currentIndex)
            .map { timeline, index -> Song? in
                timeline.indices.contains(index) ? timeline[index] : nil
            }
            .removeDuplicates { $0?.videoId == $1?.videoId }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] song in
                self?.onSongChanged(song)
            }
            .store(in: &cancellables)

        resolvedPlayer.$duration
            .map { Int64(($0 * 1000.0).rounded()) }
            .removeDuplicates { abs($0 - $1) < 1000 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] durationMs in
                self?.onTrackDurationUpdated(durationMs)
            }
            .store(in: &cancellables)

        resolvedPlayer.$audioSourceReadyToken
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.resyncWithAudio()
            }
            .store(in: &cancellables)
    }

    /// Pre-fetches and caches lyrics for the upcoming track in the background without altering active UI state.
    public func prefetch(song: Song) {
        let key = LyricsStore.key(for: song)
        guard key != currentKey,
              key != prefetchingKey,
              !recentlyPrefetchedKeys.contains(key) else {
            return
        }
        if (try? store.active(songKey: key)) != nil {
            if recentlyPrefetchedKeys.count >= 64 { recentlyPrefetchedKeys.removeAll() }
            recentlyPrefetchedKeys.insert(key)
            return
        }

        let sources = preferences.enabledSources
        let order = preferences.sourceOrder
        let prioritize = preferences.prioritizeSyllableSync
        let storeRef = store

        prefetchingKey = key
        prefetchTask?.cancel()
        prefetchTask = Task.detached(priority: .utility) { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.prefetchingKey == key { self.prefetchingKey = nil }
                    if self.recentlyPrefetchedKeys.count >= 64 { self.recentlyPrefetchedKeys.removeAll() }
                    self.recentlyPrefetchedKeys.insert(key)
                }
            }
            guard !Task.isCancelled else { return }
            guard let found = await LyricsRepository.shared.lookup(
                videoId: song.videoId,
                title: song.title,
                artist: song.artist,
                durationMs: song.durationMillis,
                album: song.albumName,
                sources: sources,
                order: order,
                prioritizeSyllableSync: prioritize,
                onSourceState: { _, _ in }
            ), let artifact = found.artifact, !Task.isCancelled else { return }
            let hasActive = (try? storeRef.activeProvider(songKey: key)) != nil
            try? storeRef.save(songKey: key, artifact: artifact, makeActive: !hasActive)
        }
    }

    public func onSongChanged(_ song: Song?) {
        activeTask?.cancel()
        audioAlignTask?.cancel()
        cachedResults.removeAll()
        providerStates.removeAll()
        downloadingProviders.removeAll()
        statusError = nil
        rawActiveResult = nil
        isNativeWordSynced = false
        isAutoEstimated = false
        isAudioAligned = false
        isAudioAligning = false

        guard let song else {
            currentKey = nil
            lines = []
            currentSource = nil
            storedProviders = []
            songOwnOffsetMs = nil
            perSongOffsetChosen = false
            isLoading = false
            return
        }

        let key = LyricsStore.key(for: song)
        currentKey = key
        lines = []
        currentSource = nil
        perSongOffsetChosen = false
        loadSongLyrics(song: song, key: key)
    }

    private func currentTrackDurationMs(for song: Song? = nil) -> Int64 {
        let player = boundPlayer ?? AudioPlayerEngine.shared
        let activeSong = song ?? player.currentSong
        let songMs = activeSong?.durationMillis ?? 0
        let playerMs = Int64((player.duration * 1000.0).rounded())
        return max(songMs, playerMs)
    }

    private func applyDisplayResult(_ raw: LyricsResult, durationOverrideMs: Int64? = nil) {
        audioAlignTask?.cancel()
        isAudioAligning = false
        rawActiveResult = raw
        let trackDurationMs = max(durationOverrideMs ?? 0, currentTrackDurationMs())
        let display = LyricsRepository.enrichForDisplay(raw, trackDurationMs: trackDurationMs)
        lines = display.lines
        currentSource = display.source
        isNativeWordSynced = display.isNativeWordSynced
        isAutoEstimated = display.isAutoEstimated
        isAudioAligned = display.isAudioAligned

        if !display.isNativeWordSynced && !display.isAudioAligned {
            resyncWithAudio()
        }
    }

    /// Runs audio-driven vDSP vocal-energy, center-isolation & spectral-flux DP alignment when local or direct-stream audio is ready.
    public func resyncWithAudio(force: Bool = false) {
        audioAlignTask?.cancel()
        isAudioAligning = false
        let player = boundPlayer ?? AudioPlayerEngine.shared
        guard let raw = rawActiveResult,
              !raw.isNativeWordSynced,
              (force || !isAudioAligned),
              let song = player.currentSong else {
            return
        }
        let key = currentKey ?? LyricsStore.key(for: song)
        let source = player.currentPlayableAudioSource(for: song.videoId)
        let localURL = source.localURL
            ?? (song.localPath ?? song.localUri).flatMap { resolveLocalFileURL($0) }
            ?? DownloadManager.shared.localFileURL(forVideoId: song.videoId)
        let initialStream = (localURL == nil) ? source.stream : nil
        let isRemoteVideoOrHLS = localURL == nil && !song.videoId.hasPrefix("local:") && !song.videoId.hasPrefix("file:") && (initialStream == nil || initialStream?.isHLS == true || initialStream?.isVideoStream == true)
        guard localURL != nil || (initialStream != nil && !(initialStream?.isHLS ?? true) && !(initialStream?.isVideoStream ?? false)) || isRemoteVideoOrHLS else { return }

        let expectedMs = currentTrackDurationMs(for: song)
        isAudioAligning = true
        audioAlignTask = Task { [weak self] in
            if force {
                await AudioLyricsAligner.shared.invalidateCache(for: song.videoId)
            }
            var alignStream: ResolvedStream? = (initialStream?.isHLS == false && initialStream?.isVideoStream == false) ? initialStream : nil
            if localURL == nil && alignStream == nil && isRemoteVideoOrHLS {
                alignStream = try? await StreamResolver.shared.resolve(videoId: song.videoId, requireM4a: true)
            }
            guard !Task.isCancelled else { return }
            guard localURL != nil || (alignStream != nil && !(alignStream?.isHLS ?? true)) else {
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == key else { return }
                    self.isAudioAligning = false
                }
                return
            }
            let aligned = await AudioLyricsAligner.shared.align(
                result: raw,
                videoId: song.videoId,
                audioURL: localURL,
                stream: alignStream,
                expectedDurationMs: expectedMs
            )
            await MainActor.run { [weak self] in
                guard let self, self.currentKey == key else { return }
                self.isAudioAligning = false
                guard !Task.isCancelled, let aligned else { return }
                self.lines = aligned.lines
                self.isAutoEstimated = aligned.isAutoEstimated
                self.isAudioAligned = true
            }
        }
    }

    private func onTrackDurationUpdated(_ durationMs: Int64) {
        guard durationMs >= 15_000,
              let raw = rawActiveResult,
              !raw.isSynced,
              !isAudioAligned,
              !isAudioAligning else { return }
        applyDisplayResult(raw, durationOverrideMs: durationMs)
    }

    public func refresh(forceNetwork: Bool = false) {
        let player = boundPlayer ?? AudioPlayerEngine.shared
        guard let song = player.currentSong else { return }
        let key = LyricsStore.key(for: song)
        if forceNetwork {
            cachedResults.removeAll()
            providerStates.removeAll()
        }
        loadSongLyrics(song: song, key: key, skipStored: forceNetwork)
    }

    private func loadSongLyrics(song: Song, key: String, skipStored: Bool = false) {
        activeTask?.cancel()
        isLoading = true

        activeTask = Task { [weak self] in
            guard let self else { return }
            self.reloadStoredMetadata(songKey: key)

            if !skipStored, let chosen = try? self.store.active(songKey: key) {
                guard !Task.isCancelled, self.currentKey == key else { return }
                self.cachedResults[chosen.provider] = chosen.result
                self.providerStates[chosen.provider] = .found
                self.applyDisplayResult(chosen.result)
                self.isLoading = false
                return
            }

            if !skipStored,
               let fileUrl = ((song.localPath ?? song.localUri).flatMap { self.resolveLocalFileURL($0) }
                    ?? DownloadManager.shared.localFileURL(forVideoId: song.videoId)),
               let embedded = EmbeddedLyricsReader.read(fileURL: fileUrl),
               let result = LyricsRepository.finalize(source: embedded.source, artifact: embedded) {
                guard !Task.isCancelled, self.currentKey == key else { return }
                self.cachedResults[result.source] = result
                self.providerStates[result.source] = .found
                self.applyDisplayResult(result)
                if EmbeddedLyricsReader.isSynced(result.lines) {
                    self.isLoading = false
                    return
                }
            }

            let sources = self.preferences.enabledSources
            let order = self.preferences.sourceOrder
            let prioritize = self.preferences.prioritizeSyllableSync
            let durationMs = self.currentTrackDurationMs(for: song)

            let networkResult = await LyricsRepository.shared.lookup(
                videoId: song.videoId,
                title: song.title,
                artist: song.artist,
                durationMs: durationMs,
                album: song.albumName,
                sources: sources,
                order: order,
                prioritizeSyllableSync: prioritize,
                onSourceState: { [weak self] source, state in
                    await MainActor.run {
                        guard let self, self.currentKey == key else { return }
                        self.providerStates[source] = state
                    }
                }
            )

            guard !Task.isCancelled, self.currentKey == key else { return }
            self.isLoading = false

            if let networkResult {
                self.cachedResults[networkResult.source] = networkResult
                self.providerStates[networkResult.source] = .found
                self.applyDisplayResult(networkResult)
                if let artifact = networkResult.artifact {
                    try? self.store.save(songKey: key, artifact: artifact, makeActive: false)
                    self.reloadStoredMetadata(songKey: key)
                }
            } else if self.lines.isEmpty {
                self.statusError = "No se encontraron letras para esta canción"
            }
        }
    }

    public func selectProvider(_ provider: LyricsSource) {
        let player = boundPlayer ?? AudioPlayerEngine.shared
        guard let song = player.currentSong else { return }
        let key = LyricsStore.key(for: song)

        if let cached = cachedResults[provider] {
            applyDisplayResult(cached)
            statusError = nil
            try? store.setActive(songKey: key, provider: provider)
            return
        }

        if let stored = try? store.variant(songKey: key, provider: provider) {
            cachedResults[provider] = stored.result
            applyDisplayResult(stored.result)
            providerStates[provider] = .found
            statusError = nil
            try? store.setActive(songKey: key, provider: provider)
            return
        }

        providerStates[provider] = .fetching
        isLoading = true

        Task {
            let durationMs = self.currentTrackDurationMs(for: song)
            let artifact = await LyricsRepository.shared.fetchSingle(
                source: provider,
                videoId: song.videoId,
                title: song.title,
                artist: song.artist,
                durationMs: durationMs,
                album: song.albumName
            )
            guard self.currentKey == key else { return }
            self.isLoading = false
            if let artifact, let result = LyricsRepository.finalize(source: provider, artifact: artifact) {
                self.cachedResults[provider] = result
                self.providerStates[provider] = .found
                self.applyDisplayResult(result)
                self.statusError = nil
                try? self.store.save(songKey: key, artifact: artifact, makeActive: true)
                self.reloadStoredMetadata(songKey: key)
            } else {
                self.providerStates[provider] = .notFound
            }
        }
    }

    public func downloadProvider(_ provider: LyricsSource) {
        let player = boundPlayer ?? AudioPlayerEngine.shared
        guard let song = player.currentSong else { return }
        let key = LyricsStore.key(for: song)
        if let existing = cachedResults[provider]?.artifact {
            try? store.save(songKey: key, artifact: existing, makeActive: true)
            reloadStoredMetadata(songKey: key)
            return
        }

        downloadingProviders.insert(provider)
        Task {
            defer { self.downloadingProviders.remove(provider) }
            let durationMs = self.currentTrackDurationMs(for: song)
            guard let artifact = await LyricsRepository.shared.fetchSingle(
                source: provider,
                videoId: song.videoId,
                title: song.title,
                artist: song.artist,
                durationMs: durationMs,
                album: song.albumName
            ),
                  artifact.content.count <= LyricsSerializer.maxLyricsChars else {
                self.providerStates[provider] = .notFound
                return
            }
            try? self.store.save(songKey: key, artifact: artifact, makeActive: false)
            if self.currentKey == key {
                self.providerStates[provider] = .found
                if let res = LyricsRepository.finalize(source: provider, artifact: artifact) {
                    self.cachedResults[provider] = res
                }
                self.reloadStoredMetadata(songKey: key)
            }
        }
    }

    public func removeStoredProvider(_ provider: LyricsSource) {
        guard let key = currentKey else { return }
        try? store.delete(songKey: key, provider: provider)
        reloadStoredMetadata(songKey: key)
    }

    public func importLyricsFile(url: URL) {
        let player = boundPlayer ?? AudioPlayerEngine.shared
        guard let song = player.currentSong else { return }
        let key = LyricsStore.key(for: song)
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        guard let content = try? String(contentsOf: url, encoding: .utf8),
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        let ext = url.pathExtension.lowercased()
        let artifact: LyricsArtifact?
        if ext == "ttml" {
            let parsed = TtmlParser.parse(content)
            artifact = parsed.isEmpty ? nil : LyricsArtifact(source: .betterLyrics, format: .ttml, content: content, lines: parsed)
        } else if let parsed = EmbeddedLyricsReader.lines(from: content) {
            let isWord = parsed.contains { $0.isWordSynced }
            artifact = LyricsArtifact(
                source: .lrclib,
                format: isWord ? .enhancedLrc : .lrc,
                content: content,
                lines: parsed
            )
        } else {
            artifact = nil
        }

        guard let artifact, let result = LyricsRepository.finalize(source: artifact.source, artifact: artifact) else { return }
        cachedResults[result.source] = result
        applyDisplayResult(result)
        providerStates[result.source] = .found
        statusError = nil
        try? store.save(songKey: key, artifact: result.artifact ?? artifact, makeActive: true)
        reloadStoredMetadata(songKey: key)
    }

    public func setOffset(_ offsetMs: Int) {
        if isPerSongMode, let key = currentKey {
            songOwnOffsetMs = offsetMs
            try? store.setOffset(songKey: key, offsetMs: offsetMs)
        } else {
            preferences.globalOffsetMs = offsetMs
        }
    }

    public func setPerSongOffsetMode(_ enabled: Bool) {
        perSongOffsetChosen = enabled
        guard let key = currentKey else { return }
        if enabled {
            let start = effectiveOffsetMs
            songOwnOffsetMs = start
            try? store.setOffset(songKey: key, offsetMs: start)
        } else {
            songOwnOffsetMs = nil
            try? store.setOffset(songKey: key, offsetMs: nil)
        }
    }

    private func reloadStoredMetadata(songKey: String) {
        let variants = (try? store.variants(songKey: songKey)) ?? []
        storedProviders = Set(variants.map(\.provider))
        for v in variants {
            cachedResults[v.provider] = v.result
            providerStates[v.provider] = .found
        }
        songOwnOffsetMs = try? store.offset(songKey: songKey)
    }

    private func resolveLocalFileURL(_ raw: String) -> URL? {
        if raw.hasPrefix("file://"), let url = URL(string: raw) {
            return url
        }
        if FileManager.default.fileExists(atPath: raw) {
            return URL(fileURLWithPath: raw)
        }
        return nil
    }
}

// MARK: - Batch Fetcher

@MainActor
public final class LyricsBatchManager: ObservableObject {
    public static let shared = LyricsBatchManager()

    @Published public private(set) var isRunning = false
    @Published public private(set) var batchTitle = ""
    @Published public private(set) var completedCount = 0
    @Published public private(set) var totalCount = 0
    @Published public private(set) var foundCount = 0

    private var batchTask: Task<Void, Never>?

    private init() {}

    public func start(songs: [Song], title: String) {
        guard !isRunning else { return }
        var seenKeys = Set<String>()
        let todo = songs.filter { song in
            let k = LyricsStore.key(for: song)
            return seenKeys.insert(k).inserted
        }
        guard !todo.isEmpty else { return }

        isRunning = true
        batchTitle = title
        completedCount = 0
        totalCount = todo.count
        foundCount = 0

        let enabledSources = LyricsPreferences.shared.enabledSources
        let order = LyricsPreferences.shared.sourceOrder
        let prioritize = LyricsPreferences.shared.prioritizeSyllableSync

        batchTask = Task {
            let maxConcurrency = 3
            var index = 0

            await withTaskGroup(of: Bool.self) { group in
                while index < min(maxConcurrency, todo.count) {
                    let song = todo[index]
                    index += 1
                    group.addTask {
                        await Self.processSong(song, sources: enabledSources, order: order, prioritize: prioritize)
                    }
                }

                while let success = await group.next() {
                    if Task.isCancelled { break }
                    self.completedCount += 1
                    if success { self.foundCount += 1 }
                    if index < todo.count {
                        let song = todo[index]
                        index += 1
                        group.addTask {
                            await Self.processSong(song, sources: enabledSources, order: order, prioritize: prioritize)
                        }
                    }
                }
            }

            self.isRunning = false
        }
    }

    public func cancel() {
        batchTask?.cancel()
        batchTask = nil
        isRunning = false
    }

    private static func processSong(
        _ song: Song,
        sources: Set<LyricsSource>,
        order: [LyricsSource],
        prioritize: Bool
    ) async -> Bool {
        let key = LyricsStore.key(for: song)
        let durationMs = song.durationMillis > 0 ? song.durationMillis : 0
        let result = await LyricsRepository.shared.lookup(
            videoId: song.videoId,
            title: song.title,
            artist: song.artist,
            durationMs: durationMs,
            album: song.albumName,
            sources: sources,
            order: order,
            prioritizeSyllableSync: prioritize
        )
        guard let artifact = result?.artifact else { return false }
        try? LyricsStore.shared.save(songKey: key, artifact: artifact, makeActive: true)
        return true
    }
}
