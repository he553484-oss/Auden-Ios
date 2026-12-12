// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public actor LyricsRepository {
    public static let shared = LyricsRepository()

    private static let identifyTimeoutNs: UInt64 = 1_200_000_000
    private var isrcCache: [String: String] = [:]

    private actor SharedDocumentCache {
        private var tasks: [String: Task<String?, Never>] = [:]

        func get(_ url: String) async -> String? {
            if let existing = tasks[url] {
                return await existing.value
            }
            let task = Task<String?, Never> {
                await LyricsHttp.get(url, accept: "application/ttml+xml,application/xml,text/plain,application/json")
            }
            tasks[url] = task
            return await task.value
        }

        func cancelAll() {
            for (_, task) in tasks { task.cancel() }
            tasks.removeAll()
        }
    }

    public func lookup(
        videoId: String,
        title: String,
        artist: String,
        durationMs: Int64,
        album: String? = nil,
        sources: Set<LyricsSource> = Set(LyricsSource.offered),
        order: [LyricsSource] = LyricsSource.offered,
        prioritizeSyllableSync: Bool = false,
        isrc: String? = nil,
        onSourceState: (@Sendable (LyricsSource, LyricsProviderState) async -> Void)? = nil
    ) async -> LyricsResult? {
        let sequence = LyricsSource.ordered(order).filter { sources.contains($0) }
        guard !sequence.isEmpty else { return nil }

        let searchTitle = title.forLyricsSearch()
        let searchArtist = artist.artistForLyricsSearch()

        let knownIsrc = (isrc?.isEmpty == false ? isrc : nil) ?? isrcCache[videoId]
        var biniHit: BiniLyricsProvider.Hit?
        if knownIsrc == nil && sequence.contains(.biniLyrics) {
            biniHit = await withIdentifyTimeout {
                await BiniLyricsProvider.identify(
                    title: searchTitle,
                    artist: searchArtist,
                    durationMs: durationMs,
                    album: album
                )
            }
        }
        let recordingIsrc = knownIsrc ?? biniHit?.isrc?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let rec = recordingIsrc, !rec.isEmpty, !videoId.isEmpty {
            isrcCache[videoId] = rec
        }

        let docs = SharedDocumentCache()
        let docFetch: @Sendable (String) async -> String? = { url in
            await docs.get(url)
        }

        // Launch all non-Genius sources concurrently; keep Genius lazy fallback.
        let eagerSources = sequence.filter { $0 != .genius }
        var tasks: [LyricsSource: Task<LyricsResult?, Never>] = [:]
        for source in eagerSources {
            tasks[source] = Task {
                await onSourceState?(source, .fetching)
                let artifact = await self.fetchOne(
                    source: source,
                    videoId: videoId,
                    title: searchTitle,
                    artist: searchArtist,
                    durationMs: durationMs,
                    album: album,
                    isrc: recordingIsrc,
                    biniHit: biniHit,
                    docGet: docFetch
                )
                let result = artifact.flatMap { Self.finalize(source: source, artifact: $0) }
                if !Task.isCancelled {
                    await onSourceState?(source, result != nil ? .found : .notFound)
                }
                return result
            }
        }

        var lineFallback: LyricsResult?
        var plainFallback: LyricsResult?

        for source in sequence {
            if source == .genius {
                if let better = lineFallback ?? plainFallback {
                    await cancelRemaining(tasks, except: nil, onSourceState: onSourceState)
                    await docs.cancelAll()
                    return Self.enrichForDisplay(better, trackDurationMs: durationMs)
                }
                await onSourceState?(.genius, .fetching)
                let geniusArtifact = await GeniusProvider.fetch(title: searchTitle, artist: searchArtist)
                let geniusResult = geniusArtifact.flatMap { Self.finalize(source: .genius, artifact: $0) }
                await onSourceState?(.genius, geniusResult != nil ? .found : .notFound)
                if let geniusResult {
                    await docs.cancelAll()
                    return Self.enrichForDisplay(geniusResult, trackDurationMs: durationMs)
                }
                continue
            }

            guard let task = tasks[source] else { continue }
            guard let found = await task.value else { continue }

            if found.isWordSynced {
                await cancelRemaining(tasks, except: source, onSourceState: onSourceState)
                await docs.cancelAll()
                return Self.enrichForDisplay(found, trackDurationMs: durationMs)
            }
            if found.isSynced {
                if !prioritizeSyllableSync {
                    await cancelRemaining(tasks, except: source, onSourceState: onSourceState)
                    await docs.cancelAll()
                    return Self.enrichForDisplay(found, trackDurationMs: durationMs)
                }
                if lineFallback == nil { lineFallback = found }
            } else if plainFallback == nil {
                plainFallback = found
            }
        }

        await docs.cancelAll()
        return (lineFallback ?? plainFallback).map { Self.enrichForDisplay($0, trackDurationMs: durationMs) }
    }

    public func fetchSingle(
        source: LyricsSource,
        videoId: String,
        title: String,
        artist: String,
        durationMs: Int64,
        album: String? = nil,
        isrc: String? = nil
    ) async -> LyricsArtifact? {
        let searchTitle = title.forLyricsSearch()
        let searchArtist = artist.artistForLyricsSearch()
        let docs = SharedDocumentCache()
        defer { Task { await docs.cancelAll() } }

        var hit: BiniLyricsProvider.Hit?
        if source == .biniLyrics {
            hit = await BiniLyricsProvider.identify(
                title: searchTitle,
                artist: searchArtist,
                durationMs: durationMs,
                album: album,
                isrc: isrc ?? isrcCache[videoId]
            )
        }
        guard let artifact = await fetchOne(
            source: source,
            videoId: videoId,
            title: searchTitle,
            artist: searchArtist,
            durationMs: durationMs,
            album: album,
            isrc: isrc ?? isrcCache[videoId],
            biniHit: hit,
            docGet: { await docs.get($0) }
        ) else {
            return nil
        }
        return Self.finalize(source: source, artifact: artifact)?.artifact
    }

    private func fetchOne(
        source: LyricsSource,
        videoId: String,
        title: String,
        artist: String,
        durationMs: Int64,
        album: String?,
        isrc: String?,
        biniHit: BiniLyricsProvider.Hit?,
        docGet: @escaping @Sendable (String) async -> String?
    ) async -> LyricsArtifact? {
        switch source {
        case .lrcRed:
            return await LrcRedProvider.fetch(title: title, artist: artist, durationMs: durationMs, isrc: isrc, get: docGet)
        case .biniLyrics:
            if let hit = biniHit, let match = await BiniLyricsProvider.lyricsFor(hit: hit, get: docGet) {
                return match.artifact
            }
            if let hit = await BiniLyricsProvider.identify(title: title, artist: artist, durationMs: durationMs, album: album, isrc: isrc),
               let match = await BiniLyricsProvider.lyricsFor(hit: hit, get: docGet) {
                if let newIsrc = match.isrc, !videoId.isEmpty { isrcCache[videoId] = newIsrc }
                return match.artifact
            }
            return nil
        case .betterLyrics:
            return await BetterLyricsProvider.fetch(title: title, artist: artist, durationMs: durationMs, album: album)
        case .betterLyricsPortato:
            return await BetterLyricsProvider.fetchPortato(title: title, artist: artist, durationMs: durationMs, album: album)
        case .lyricsPlus:
            return await LyricsPlusProvider.fetch(title: title, artist: artist, durationMs: durationMs, album: album, isrc: isrc)
        case .simpMusic:
            return await SimpMusicLyricsProvider.fetch(videoId: videoId, durationMs: durationMs)
        case .unison:
            return await UnisonProvider.fetch(title: title, artist: artist, durationMs: durationMs, album: album)
        case .youtubeTranscript:
            return await YouTubeLyricsProvider.fetchTranscript(videoId: videoId)
        case .youtubeMusic:
            return await YouTubeLyricsProvider.fetchYouTubeMusic(videoId: videoId)
        case .megalobiz:
            return await MegalobizProvider.fetch(title: title, artist: artist)
        case .kugou:
            return await KuGouProvider.fetch(title: title, artist: artist, durationMs: durationMs, album: album)
        case .lrclib:
            return await LrcLibProvider.fetch(title: title, artist: artist, durationMs: durationMs)
        case .genius:
            return await GeniusProvider.fetch(title: title, artist: artist)
        }
    }

    private func cancelRemaining(
        _ tasks: [LyricsSource: Task<LyricsResult?, Never>],
        except winner: LyricsSource?,
        onSourceState: (@Sendable (LyricsSource, LyricsProviderState) async -> Void)?
    ) async {
        for (source, task) in tasks where source != winner {
            if !task.isCancelled {
                task.cancel()
            }
        }
        _ = onSourceState
    }

    private func withIdentifyTimeout<T: Sendable>(_ work: @escaping @Sendable () async -> T?) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await work() }
            group.addTask {
                try? await Task.sleep(nanoseconds: Self.identifyTimeoutNs)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    public static func finalize(source: LyricsSource, artifact: LyricsArtifact) -> LyricsResult? {
        guard !artifact.lines.isEmpty,
              !KuGouProvider.isInstrumentalNotice(artifact.lines) else {
            return nil
        }
        let processed = artifact.lines
            .withBackgroundVocals()
            .indexedIds()
        let finalArtifact = LyricsArtifact(
            source: source,
            format: artifact.format,
            content: artifact.content,
            lines: processed
        )
        let isNativeWord = processed.contains { $0.isWordSynced }
        return LyricsResult(
            source: source,
            lines: processed,
            artifact: finalArtifact,
            isNativeWordSynced: isNativeWord,
            isAutoEstimated: false
        )
    }

    public static func enrichForDisplay(_ result: LyricsResult, trackDurationMs: Int64) -> LyricsResult {
        if result.isWordSynced {
            return LyricsResult(
                source: result.source,
                lines: result.lines,
                artifact: result.artifact,
                isNativeWordSynced: result.isNativeWordSynced,
                isAutoEstimated: result.isAutoEstimated
            )
        }
        if result.isSynced {
            let synthesized = result.lines
                .withSynthesizedWordTimings()
                .indexedIds()
            return LyricsResult(
                source: result.source,
                lines: synthesized,
                artifact: result.artifact,
                isNativeWordSynced: false,
                isAutoEstimated: false
            )
        }
        if trackDurationMs >= 15_000 {
            let estimated = result.lines.withEstimatedLineAndWordTimings(trackDurationMs: trackDurationMs)
            let didEstimate = estimated.contains { $0.timeMs > 0 || $0.isWordSynced }
            return LyricsResult(
                source: result.source,
                lines: estimated,
                artifact: result.artifact,
                isNativeWordSynced: false,
                isAutoEstimated: didEstimate
            )
        }
        return LyricsResult(
            source: result.source,
            lines: result.lines,
            artifact: result.artifact,
            isNativeWordSynced: false,
            isAutoEstimated: false
        )
    }
}
