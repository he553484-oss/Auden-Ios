// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import AVFoundation
import Combine
import Foundation
import GRDB
import Network
import SwiftUI

// MARK: - Settings & States

@MainActor
public final class DownloadSettings: ObservableObject {
    public static let shared = DownloadSettings()

    private enum Keys {
        static let folderTemplate = "auden.download.folderTemplate"
        static let maxConcurrency = "auden.download.maxConcurrency"
        static let wifiOnly = "auden.download.wifiOnly"
        static let saveCoverJpg = "auden.download.saveCoverJpg"
        static let saveLyricsSidecar = "auden.download.saveLyricsSidecar"
        static let remuxWithAVFoundation = "auden.download.remuxWithAVFoundation"
        static let maxKbps = "auden.download.maxKbps"
    }

    @Published public var folderTemplate: String {
        didSet { UserDefaults.standard.set(folderTemplate, forKey: Keys.folderTemplate) }
    }

    @Published public var maxConcurrency: Int {
        didSet {
            let clamped = min(6, max(1, maxConcurrency))
            if clamped != maxConcurrency { maxConcurrency = clamped }
            UserDefaults.standard.set(clamped, forKey: Keys.maxConcurrency)
        }
    }

    @Published public var wifiOnly: Bool {
        didSet { UserDefaults.standard.set(wifiOnly, forKey: Keys.wifiOnly) }
    }

    @Published public var saveCoverJpg: Bool {
        didSet { UserDefaults.standard.set(saveCoverJpg, forKey: Keys.saveCoverJpg) }
    }

    @Published public var saveLyricsSidecar: Bool {
        didSet { UserDefaults.standard.set(saveLyricsSidecar, forKey: Keys.saveLyricsSidecar) }
    }

    @Published public var remuxWithAVFoundation: Bool {
        didSet { UserDefaults.standard.set(remuxWithAVFoundation, forKey: Keys.remuxWithAVFoundation) }
    }

    /// 0 means highest available M4A/AAC quality; otherwise cap in kbps (e.g. 256, 128).
    @Published public var maxKbps: Int {
        didSet { UserDefaults.standard.set(maxKbps, forKey: Keys.maxKbps) }
    }

    private init() {
        let d = UserDefaults.standard
        let savedTpl = d.string(forKey: Keys.folderTemplate)
        self.folderTemplate = (savedTpl.flatMap { DownloadLayout.isValid(template: $0) ? $0 : nil }) ?? DownloadLayout.defaultTemplate
        let savedConc = d.integer(forKey: Keys.maxConcurrency)
        self.maxConcurrency = savedConc > 0 ? min(6, max(1, savedConc)) : 3
        self.wifiOnly = d.bool(forKey: Keys.wifiOnly)
        self.saveCoverJpg = d.object(forKey: Keys.saveCoverJpg) as? Bool ?? true
        self.saveLyricsSidecar = d.object(forKey: Keys.saveLyricsSidecar) as? Bool ?? true
        self.remuxWithAVFoundation = d.object(forKey: Keys.remuxWithAVFoundation) as? Bool ?? true
        self.maxKbps = d.integer(forKey: Keys.maxKbps)
    }
}

public enum DownloadProgressState: Equatable, Sendable {
    case queued
    case running(fraction: Float)
    case retrying(attempt: Int, waitSeconds: Int)
    case done
    case failed(reason: String)

    public var isSettled: Bool {
        switch self {
        case .done, .failed: return true
        default: return false
        }
    }
}

public struct DownloadSessionItem: Identifiable, Equatable, Sendable {
    public var id: String { videoId }
    public let videoId: String
    public let song: Song
    public var state: DownloadProgressState
    public let fromCollection: String?
    public let attempt: Int
    public let sequence: Int64
}

// MARK: - Download Manager

@MainActor
public final class DownloadManager: ObservableObject {
    public static let shared = DownloadManager()

    private static let maxRetries = 3
    private static let baseRetrySeconds = 5
    private static let chunkBytes: Int64 = 2 * 1024 * 1024

    @Published public private(set) var queueItems: [DownloadSessionItem] = []
    @Published public private(set) var downloadedTracks: [DownloadedTrackRecord] = []
    @Published public private(set) var isPaused: Bool = false
    @Published public private(set) var isWifiConnected: Bool = true
    @Published public private(set) var hasUnseenCompletion: Bool = false

    public let stateChangeSubject = PassthroughSubject<String, Never>()

    private let db: AudenDb
    private let settings: DownloadSettings
    private let fileManager = FileManager.default
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private var downloadedIds: Set<String> = []
    private var lastProgressEmit: [String: TimeInterval] = [:]
    private var runningTasks: [String: Task<Void, Never>] = [:]
    private var retryTasks: [String: Task<Void, Never>] = [:]
    private var sequenceCounter: Int64 = 0
    private var pathMonitor: NWPathMonitor?

    public static var downloadsRootURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return docs.appendingPathComponent("Auden/Downloads", isDirectory: true)
    }

    private static var tempStagingURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("AudenDownloadTemp", isDirectory: true)
    }

    private static let pausedDefaultsKey = "auden.download.paused"

    @MainActor
    public init(db: AudenDb = .shared, settings: DownloadSettings? = nil) {
        self.db = db
        self.settings = settings ?? DownloadSettings.shared
        self.isPaused = UserDefaults.standard.bool(forKey: Self.pausedDefaultsKey)

        try? fileManager.createDirectory(at: Self.downloadsRootURL, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: Self.tempStagingURL, withIntermediateDirectories: true)

        startNetworkMonitor()
        restoreFromDatabase()
    }

    // MARK: - Public Queries

    public func isDownloaded(_ videoId: String) -> Bool {
        downloadedIds.contains(videoId)
    }

    public func localFileURL(forVideoId videoId: String) -> URL? {
        guard let rec = downloadedTracks.first(where: { $0.videoId == videoId }) else { return nil }
        let url = Self.downloadsRootURL.appendingPathComponent(rec.relativePath)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    public func activeState(for videoId: String) -> DownloadProgressState? {
        queueItems.first(where: { $0.videoId == videoId })?.state
    }

    public var busyCount: Int {
        queueItems.filter { !$0.state.isSettled }.count
    }

    public var overallFraction: Float {
        guard !queueItems.isEmpty else { return 0 }
        let total = queueItems.reduce(Float(0)) { acc, item in
            switch item.state {
            case .running(let f): return acc + min(max(f, 0), 1)
            case .queued, .retrying: return acc
            case .done, .failed: return acc + 1
            }
        }
        return total / Float(queueItems.count)
    }

    public var totalDownloadedBytes: Int64 {
        downloadedTracks.reduce(0) { $0 + $1.bytes }
    }

    public func markQueueSeen() {
        hasUnseenCompletion = false
    }

    // MARK: - Enqueue & Controls

    public func enqueue(
        _ song: Song,
        fromCollection: String? = nil,
        albumArtist: String? = nil,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        year: Int? = nil
    ) {
        let vid = song.videoId
        guard !vid.isEmpty else { return }
        if isDownloaded(vid) { return }
        if let idx = queueItems.firstIndex(where: { $0.videoId == vid }) {
            if case .failed = queueItems[idx].state {
                retry(videoId: vid)
            }
            return
        }

        let resolvedTrack = trackNumber ?? song.trackNumber
        guard let songData = try? encoder.encode(song),
              let songJson = String(data: songData, encoding: .utf8) else { return }

        let rec = DownloadQueueRecord(
            videoId: vid,
            songJson: songJson,
            fromCollection: fromCollection,
            albumArtist: albumArtist,
            trackNumber: resolvedTrack,
            discNumber: discNumber,
            year: year,
            attempt: 0,
            status: "queued"
        )
        try? db.dbQueue.write { db in
            try rec.save(db)
        }

        sequenceCounter += 1
        queueItems.append(
            DownloadSessionItem(
                videoId: vid,
                song: song,
                state: .queued,
                fromCollection: fromCollection,
                attempt: 0,
                sequence: sequenceCounter
            )
        )
        pumpQueue()
    }

    public func enqueueAll(
        _ songs: [Song],
        collectionTitle: String? = nil,
        albumArtist: String? = nil,
        year: Int? = nil
    ) {
        for (idx, song) in songs.enumerated() {
            enqueue(
                song,
                fromCollection: collectionTitle,
                albumArtist: albumArtist,
                trackNumber: song.trackNumber ?? (idx + 1),
                discNumber: nil,
                year: year
            )
        }
    }

    public func pause() {
        isPaused = true
        UserDefaults.standard.set(true, forKey: Self.pausedDefaultsKey)
    }

    public func resume() {
        isPaused = false
        UserDefaults.standard.set(false, forKey: Self.pausedDefaultsKey)
        pumpQueue()
    }

    public func togglePause() {
        if isPaused { resume() } else { pause() }
    }

    public func retry(videoId: String) {
        retryTasks[videoId]?.cancel()
        retryTasks.removeValue(forKey: videoId)

        guard let idx = queueItems.firstIndex(where: { $0.videoId == videoId }) else { return }
        queueItems[idx].state = .queued

        try? db.dbQueue.write { db in
            if var rec = try DownloadQueueRecord.fetchOne(db, key: videoId) {
                rec.attempt = 0
                rec.status = "queued"
                rec.errorMessage = nil
                rec.updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
                try rec.save(db)
            }
        }
        pumpQueue()
    }

    public func cancel(videoId: String) {
        runningTasks[videoId]?.cancel()
        runningTasks.removeValue(forKey: videoId)
        retryTasks[videoId]?.cancel()
        retryTasks.removeValue(forKey: videoId)
        queueItems.removeAll { $0.videoId == videoId }
        try? db.dbQueue.write { db in
            _ = try DownloadQueueRecord.deleteOne(db, key: videoId)
        }
        pumpQueue()
    }

    public func clearSettledFromSession() {
        let settledFailedIds = queueItems.compactMap { item -> String? in
            if case .failed = item.state { return item.videoId }
            return nil
        }
        queueItems.removeAll { $0.state.isSettled }
        hasUnseenCompletion = false
        stateChangeSubject.send("*")
        if !settledFailedIds.isEmpty {
            try? db.dbQueue.write { db in
                _ = try DownloadQueueRecord.filter(settledFailedIds.contains(Column("videoId"))).deleteAll(db)
            }
        }
    }

    public func deleteDownload(videoId: String) {
        guard let idx = downloadedTracks.firstIndex(where: { $0.videoId == videoId }) else { return }
        let rec = downloadedTracks[idx]
        let fileURL = Self.downloadsRootURL.appendingPathComponent(rec.relativePath)
        try? fileManager.removeItem(at: fileURL)

        if let lyricsRel = rec.lyricsRelativePath {
            try? fileManager.removeItem(at: Self.downloadsRootURL.appendingPathComponent(lyricsRel))
        }

        // Remove folder's cover.jpg only if no other downloaded track shares the folder
        let folderRel = DownloadLayout.folder(of: rec.relativePath)
        let stillUsed = downloadedTracks.contains {
            $0.videoId != videoId && DownloadLayout.folder(of: $0.relativePath) == folderRel
        }
        if !stillUsed, let coverRel = rec.coverRelativePath {
            try? fileManager.removeItem(at: Self.downloadsRootURL.appendingPathComponent(coverRel))
        }

        downloadedTracks.remove(at: idx)
        downloadedIds.remove(videoId)
        try? db.dbQueue.write { db in
            _ = try DownloadedTrackRecord.deleteOne(db, key: videoId)
        }
        stateChangeSubject.send(videoId)
        LibraryIndexer.shared.reloadFromDb()
    }

    public func relocateExistingToTemplate() {
        let template = settings.folderTemplate
        var updated: [DownloadedTrackRecord] = []
        for var rec in downloadedTracks {
            guard let songData = rec.songJson.data(using: .utf8),
                  let song = try? decoder.decode(Song.self, from: songData) else {
                updated.append(rec)
                continue
            }
            let info = DownloadLayout.Info(
                title: song.title,
                artist: song.artist,
                album: song.albumName,
                albumArtist: rec.albumArtist,
                year: rec.year,
                track: rec.trackNumber,
                disc: rec.discNumber,
                videoId: song.videoId
            )
            let desiredRaw = DownloadLayout.relativeName(template: template, info: info, extension: rec.format)
            if desiredRaw == rec.relativePath {
                updated.append(rec)
                continue
            }

            let desiredRel = DownloadLayout.nextAvailableRelativePath(desiredRaw) { cand in
                cand != rec.relativePath &&
                    fileManager.fileExists(atPath: Self.downloadsRootURL.appendingPathComponent(cand).path)
            }
            let oldURL = Self.downloadsRootURL.appendingPathComponent(rec.relativePath)
            let newURL = Self.downloadsRootURL.appendingPathComponent(desiredRel)
            let newFolder = newURL.deletingLastPathComponent()
            try? fileManager.createDirectory(at: newFolder, withIntermediateDirectories: true)

            if (try? fileManager.moveItem(at: oldURL, to: newURL)) != nil {
                rec.relativePath = desiredRel
                if let oldLyrics = rec.lyricsRelativePath {
                    let oldLrcURL = Self.downloadsRootURL.appendingPathComponent(oldLyrics)
                    let ext = oldLrcURL.pathExtension
                    let newLrcRel = (desiredRel as NSString).deletingPathExtension + ".\(ext)"
                    let newLrcURL = Self.downloadsRootURL.appendingPathComponent(newLrcRel)
                    if (try? fileManager.moveItem(at: oldLrcURL, to: newLrcURL)) != nil {
                        rec.lyricsRelativePath = newLrcRel
                    }
                }
                if let oldCover = rec.coverRelativePath {
                    let oldCovURL = Self.downloadsRootURL.appendingPathComponent(oldCover)
                    let newFolderRel = DownloadLayout.folder(of: desiredRel)
                    let newCovRel = newFolderRel.isEmpty ? "cover.jpg" : "\(newFolderRel)/cover.jpg"
                    let newCovURL = Self.downloadsRootURL.appendingPathComponent(newCovRel)
                    if fileManager.fileExists(atPath: oldCovURL.path) && !fileManager.fileExists(atPath: newCovURL.path) {
                        try? fileManager.copyItem(at: oldCovURL, to: newCovURL)
                        rec.coverRelativePath = newCovRel
                    }
                }
            }
            updated.append(rec)
        }
        downloadedTracks = updated
        try? db.dbQueue.write { db in
            for rec in updated {
                try rec.save(db)
            }
        }
    }

    // MARK: - Queue Scheduler & Execution

    public func pumpQueue() {
        guard !isPaused else { return }
        if settings.wifiOnly && !isWifiConnected { return }

        let limit = settings.maxConcurrency
        while runningTasks.count < limit {
            guard let next = queueItems.first(where: {
                if case .queued = $0.state {
                    return runningTasks[$0.videoId] == nil
                }
                return false
            }) else { break }

            let vid = next.videoId
            updateState(videoId: vid, state: .running(fraction: 0))

            let task = Task<Void, Never> { [weak self] in
                guard let self else { return }
                await self.executeDownload(videoId: vid)
            }
            runningTasks[vid] = task
        }
    }

    private func executeDownload(videoId: String) async {
        defer {
            runningTasks.removeValue(forKey: videoId)
            pumpQueue()
        }

        guard let queueRecord = try? await db.dbQueue.read({ db in
            try DownloadQueueRecord.fetchOne(db, key: videoId)
        }),
              let songData = queueRecord.songJson.data(using: .utf8),
              let song = try? decoder.decode(Song.self, from: songData) else {
            return
        }

        if settings.wifiOnly && !isWifiConnected {
            updateState(videoId: videoId, state: .queued)
            return
        }

        do {
            // Concurrent artwork & lyrics fetch alongside audio resolution/transfer
            let enabledSources = LyricsPreferences.shared.enabledSources
            let sourceOrder = LyricsPreferences.shared.sourceOrder
            let prioritizeWord = LyricsPreferences.shared.prioritizeSyllableSync
            let saveLyrics = settings.saveLyricsSidecar
            let saveCover = settings.saveCoverJpg
            let remuxM4a = settings.remuxWithAVFoundation
            let maxKbps = settings.maxKbps > 0 ? settings.maxKbps : Int.max
            let folderTemplate = settings.folderTemplate

            async let artworkTask: (data: Data, isPng: Bool)? = Self.fetchArtworkData(for: song)
            async let lyricsTask: LyricsResult? = LyricsRepository.shared.lookup(
                videoId: song.videoId,
                title: song.title,
                artist: song.artist,
                durationMs: song.durationMillis,
                album: song.albumName,
                sources: enabledSources,
                order: sourceOrder,
                prioritizeSyllableSync: prioritizeWord
            )

            // Resolve & download audio (YouTube M4A + Zemer/PoToken -> HLS audio segments -> MultiSource)
            var resolved = try await resolveDownloadStream(for: song, maxKbps: maxKbps)
            let tempFile = Self.tempStagingURL.appendingPathComponent("\(song.videoId)-\(UUID().uuidString).part")
            defer { try? fileManager.removeItem(at: tempFile) }

            var sourceExt = Self.extensionFromMime(resolved.mimeType)
            var workingURL = tempFile
            let isHls = resolved.isHLS
                || resolved.mimeType.localizedCaseInsensitiveContains("mpegurl")
                || resolved.url.pathExtension.lowercased() == "m3u8"
                || resolved.url.absoluteString.localizedCaseInsensitiveContains(".m3u8")
            var hlsM4aURL: URL?
            if isHls {
                let hlsM4a = Self.tempStagingURL.appendingPathComponent("\(song.videoId)-\(UUID().uuidString)-hls.m4a")
                hlsM4aURL = hlsM4a
                try await downloadHlsAudioStream(stream: resolved, toM4aURL: hlsM4a) { [weak self] fraction in
                    Task { @MainActor [weak self] in
                        self?.updateState(videoId: song.videoId, state: .running(fraction: fraction))
                    }
                }
                workingURL = hlsM4a
                sourceExt = "m4a"
                updateState(videoId: song.videoId, state: .running(fraction: 0.95))
            } else {
                try await downloadChunkedStream(
                    song: song,
                    initialStream: &resolved,
                    maxKbps: maxKbps,
                    to: tempFile
                ) { [weak self] fraction in
                    Task { @MainActor [weak self] in
                        self?.updateState(videoId: song.videoId, state: .running(fraction: fraction))
                    }
                }
            }
            defer {
                if let hlsM4aURL { try? fileManager.removeItem(at: hlsM4aURL) }
            }

            try Task.checkCancellation()

            var finalExt = sourceExt
            if (finalExt == "m4a" || finalExt == "mp4") && Mp4BoxInspector.isFragmented(fileURL: workingURL) {
                if (try? Mp4FragmentRemuxer.remuxFileInPlace(at: workingURL)) == true {
                    finalExt = "m4a"
                } else if remuxM4a {
                    let remuxTarget = Self.tempStagingURL.appendingPathComponent("\(song.videoId)-\(UUID().uuidString).m4a")
                    if (try? await Mp4MediaTagger.exportToM4a(sourceURL: workingURL, destinationURL: remuxTarget)) != nil {
                        workingURL = remuxTarget
                        finalExt = "m4a"
                    }
                }
            } else if remuxM4a && finalExt != "m4a" && finalExt != "mp4" {
                let remuxTarget = Self.tempStagingURL.appendingPathComponent("\(song.videoId)-\(UUID().uuidString).m4a")
                if (try? await Mp4MediaTagger.exportToM4a(sourceURL: tempFile, destinationURL: remuxTarget)) != nil {
                    workingURL = remuxTarget
                    finalExt = "m4a"
                }
            }
            defer {
                if workingURL != tempFile {
                    try? fileManager.removeItem(at: workingURL)
                }
            }

            let coverResult = await artworkTask
            let lyricsResult = await lyricsTask

            // Prepare tags
            let plainLyrics = lyricsResult.map { LyricsSerializer.toLrc($0.lines, wordSynced: false) }
            let wordLyrics = lyricsResult.flatMap { res -> String? in
                let enhanced = LyricsSerializer.toEnhancedLrc(res.lines)
                return enhanced.isEmpty ? nil : enhanced
            }

            let albumName = (song.albumName?.isEmpty == false ? song.albumName : nil) ?? queueRecord.fromCollection
            let extras = TagExtras(
                albumArtist: queueRecord.albumArtist ?? song.artist,
                track: queueRecord.trackNumber ?? song.trackNumber,
                trackTotal: nil,
                disc: queueRecord.discNumber,
                year: queueRecord.year,
                comment: "https://music.youtube.com/watch?v=\(song.videoId)"
            )

            if finalExt == "m4a" || finalExt == "mp4" {
                _ = Mp4MediaTagger.tagFile(
                    at: workingURL,
                    title: song.title,
                    artist: song.artist,
                    album: albumName,
                    plainLyrics: plainLyrics,
                    wordLyrics: wordLyrics,
                    coverData: coverResult?.data,
                    coverIsPng: coverResult?.isPng ?? false,
                    extras: extras
                )
            }

            let layoutInfo = DownloadLayout.Info(
                title: song.title,
                artist: song.artist,
                album: albumName,
                albumArtist: queueRecord.albumArtist ?? song.artist,
                year: queueRecord.year,
                track: queueRecord.trackNumber ?? song.trackNumber,
                disc: queueRecord.discNumber,
                videoId: song.videoId
            )
            let desiredRel = DownloadLayout.relativeName(template: folderTemplate, info: layoutInfo, extension: finalExt)
            let relPath = DownloadLayout.nextAvailableRelativePath(desiredRel) { cand in
                fileManager.fileExists(atPath: Self.downloadsRootURL.appendingPathComponent(cand).path)
            }

            let destURL = Self.downloadsRootURL.appendingPathComponent(relPath)
            let destFolder = destURL.deletingLastPathComponent()
            try fileManager.createDirectory(at: destFolder, withIntermediateDirectories: true)

            if fileManager.fileExists(atPath: destURL.path) {
                try fileManager.removeItem(at: destURL)
            }
            try fileManager.moveItem(at: workingURL, to: destURL)

            // Write cover.jpg beside song(s) in destination folder
            var coverRel: String?
            if saveCover, let cover = coverResult {
                let folderRel = DownloadLayout.folder(of: relPath)
                let candRel = folderRel.isEmpty ? "cover.jpg" : "\(folderRel)/cover.jpg"
                let coverURL = Self.downloadsRootURL.appendingPathComponent(candRel)
                if !fileManager.fileExists(atPath: coverURL.path) {
                    try? cover.data.write(to: coverURL, options: .atomic)
                }
                if fileManager.fileExists(atPath: coverURL.path) {
                    coverRel = candRel
                }
            }

            // Write lyrics sidecar (.lrc / .ttml) beside downloaded file & store in LyricsStore
            var lyricsRel: String?
            if saveLyrics, let artifact = lyricsResult?.artifact {
                let sidecarExt = artifact.format.fileExtension
                let sidecarRel = (relPath as NSString).deletingPathExtension + ".\(sidecarExt)"
                let sidecarURL = Self.downloadsRootURL.appendingPathComponent(sidecarRel)
                try? artifact.content.write(to: sidecarURL, atomically: true, encoding: .utf8)
                if fileManager.fileExists(atPath: sidecarURL.path) {
                    lyricsRel = sidecarRel
                }
                try? LyricsStore.shared.save(songKey: song.videoId, artifact: artifact, makeActive: true)
            }

            let attrs = try? fileManager.attributesOfItem(atPath: destURL.path)
            let fileBytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

            let downloadedRec = DownloadedTrackRecord(
                videoId: song.videoId,
                relativePath: relPath,
                lyricsRelativePath: lyricsRel,
                coverRelativePath: coverRel,
                albumArtist: extras.albumArtist,
                trackNumber: extras.track,
                discNumber: extras.disc,
                year: extras.year,
                sourceUrl: "https://music.youtube.com/watch?v=\(song.videoId)",
                format: finalExt,
                bytes: fileBytes,
                songJson: queueRecord.songJson
            )

            try await db.dbQueue.write { db in
                try downloadedRec.save(db)
                _ = try DownloadQueueRecord.deleteOne(db, key: song.videoId)

                var trackRec = TrackRecord(
                    videoId: song.videoId,
                    localUri: destURL.absoluteString,
                    path: destURL.path,
                    title: song.title,
                    artist: song.artist,
                    artistId: song.artistId,
                    album: albumName,
                    albumId: song.albumId,
                    thumbnailUrl: song.thumbnailUrl,
                    durationMs: song.durationMillis > 0 ? song.durationMillis : nil,
                    durationText: song.durationText,
                    trackNumber: extras.track,
                    discNumber: extras.disc,
                    albumArtist: extras.albumArtist,
                    year: extras.year,
                    folder: destFolder.lastPathComponent,
                    sizeBytes: fileBytes,
                    origin: TrackOrigin.download
                )
                try trackRec.save(db)
            }

            downloadedTracks.removeAll { $0.videoId == song.videoId }
            downloadedTracks.insert(downloadedRec, at: 0)
            downloadedIds.insert(song.videoId)
            updateState(videoId: song.videoId, state: .done)
            hasUnseenCompletion = true
            stateChangeSubject.send(song.videoId)
            LibraryIndexer.shared.reloadFromDb()
        } catch is CancellationException {
            // Ignored
        } catch {
            if queueRecord.attempt < Self.maxRetries && Self.isWorthRetrying(error) {
                scheduleRetry(record: queueRecord, error: error)
            } else {
                markFailed(videoId: song.videoId, reason: error.localizedDescription)
            }
        }
    }

    private func resolveDownloadStream(for song: Song, maxKbps: Int) async throws -> ResolvedStream {
        do {
            let preferred = try await MultiSourceStreamResolver.resolve(for: song)
            if preferred.kbps <= maxKbps || maxKbps == Int.max {
                return preferred
            }
        } catch {
            // Fall through to explicit YouTube ladder attempts
        }
        if let m4a = try? await StreamResolver.shared.resolve(videoId: song.videoId, maxKbps: maxKbps, requireM4a: true) {
            return m4a
        }
        return try await StreamResolver.shared.resolve(videoId: song.videoId, maxKbps: maxKbps, requireM4a: false)
    }

    private func downloadHlsAudioStream(
        stream: ResolvedStream,
        toM4aURL outputURL: URL,
        onProgress: @escaping @Sendable (Float) -> Void
    ) async throws {
        var playlistURL = stream.url
        var playlistText = try await fetchPlaylistText(url: playlistURL, headers: stream.headers)

        // If this is a master playlist, unwrap audio playlist first
        if playlistText.contains("#EXT-X-STREAM-INF:") || playlistText.contains("#EXT-X-MEDIA:") {
            if let extracted = StreamResolver.extractAudioPlaylistURL(from: playlistText, baseURL: playlistURL) {
                playlistURL = extracted
                playlistText = try await fetchPlaylistText(url: playlistURL, headers: stream.headers)
            }
        }

        let (initURL, segmentURLs, usesTs) = Self.parseHlsMediaPlaylist(playlistText, baseURL: playlistURL)
        if segmentURLs.isEmpty {
            try await exportHlsToM4a(url: playlistURL, headers: stream.headers, to: outputURL)
            onProgress(0.95)
            return
        }

        let ext = usesTs ? "ts" : "mp4"
        let combinedTemp = Self.tempStagingURL.appendingPathComponent("\(stream.videoId)-\(UUID().uuidString)-hlsraw.\(ext)")
        defer { try? fileManager.removeItem(at: combinedTemp) }

        fileManager.createFile(atPath: combinedTemp.path, contents: nil)
        let handle = try FileHandle(forWritingTo: combinedTemp)

        var totalUnits = segmentURLs.count + (initURL != nil ? 1 : 0)
        var doneUnits = 0

        do {
            if let initURL {
                let initData = try await fetchSegmentBytes(url: initURL, headers: stream.headers)
                try handle.write(contentsOf: initData)
                doneUnits += 1
                onProgress(0.90 * Float(doneUnits) / Float(max(1, totalUnits)))
            }

            for segURL in segmentURLs {
                try Task.checkCancellation()
                let segData = try await fetchSegmentBytes(url: segURL, headers: stream.headers)
                try handle.write(contentsOf: segData)
                doneUnits += 1
                onProgress(0.90 * Float(doneUnits) / Float(max(1, totalUnits)))
            }
            try handle.close()
        } catch {
            try? handle.close()
            // Direct AVAssetExportSession fallback in case playlist uses AES/encrypted segments
            try await exportHlsToM4a(url: playlistURL, headers: stream.headers, to: outputURL)
            onProgress(0.95)
            return
        }

        if (try? await Mp4MediaTagger.exportToM4a(sourceURL: combinedTemp, destinationURL: outputURL)) == nil {
            try await exportHlsToM4a(url: playlistURL, headers: stream.headers, to: outputURL)
        }
        onProgress(0.95)
    }

    private func fetchPlaylistText(url: URL, headers: [String: String]) async throws -> String {
        var req = URLRequest(url: url)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code), let text = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "AudenDownload", code: code, userInfo: [NSLocalizedDescriptionKey: "Error HTTP \(code) en playlist HLS"])
        }
        return text
    }

    private func fetchSegmentBytes(url: URL, headers: [String: String]) async throws -> Data {
        var req = URLRequest(url: url)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code), !data.isEmpty else {
            throw NSError(domain: "AudenDownload", code: code, userInfo: [NSLocalizedDescriptionKey: "Error HTTP \(code) en segmento HLS"])
        }
        return data
    }

    private nonisolated static func parseHlsMediaPlaylist(
        _ playlist: String,
        baseURL: URL
    ) -> (initURL: URL?, segmentURLs: [URL], usesTs: Bool) {
        var initURL: URL?
        var segments: [URL] = []
        var usesTs = false

        let lines = playlist.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        for line in lines where !line.isEmpty {
            if line.hasPrefix("#EXT-X-MAP:"),
               let r = line.range(of: "URI=\""),
               let end = line[r.upperBound...].firstIndex(of: "\"") {
                let raw = String(line[r.upperBound..<end])
                initURL = URL(string: raw, relativeTo: baseURL)?.absoluteURL
            } else if !line.hasPrefix("#") {
                if let url = URL(string: line, relativeTo: baseURL)?.absoluteURL {
                    if url.pathExtension.lowercased() == "ts" { usesTs = true }
                    segments.append(url)
                }
            }
        }
        return (initURL, segments, usesTs)
    }

    private func exportHlsToM4a(url: URL, headers: [String: String], to outputURL: URL) async throws {
        try? fileManager.removeItem(at: outputURL)
        let options: [String: Any] = headers.isEmpty ? [:] : ["AVURLAssetHTTPHeaderFieldsKey": headers]
        let asset = AVURLAsset(url: url, options: options)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw NSError(domain: "AudenDownload", code: -10, userInfo: [NSLocalizedDescriptionKey: "No se pudo iniciar exportador HLS"])
        }
        exporter.outputURL = outputURL
        exporter.outputFileType = .m4a
        await exporter.export()
        if exporter.status != .completed {
            throw exporter.error ?? NSError(domain: "AudenDownload", code: -11, userInfo: [NSLocalizedDescriptionKey: "Error al exportar audio HLS"])
        }
    }

    private func downloadChunkedStream(
        song: Song,
        initialStream stream: inout ResolvedStream,
        maxKbps: Int,
        to destinationFile: URL,
        onProgress: @escaping @Sendable (Float) -> Void
    ) async throws {
        var totalOpt = try? await fetchContentLength(stream: stream)
        guard var total = totalOpt, total > 0 else {
            // Direct single-shot download fallback when server doesn't expose Content-Length / Range
            var req = URLRequest(url: stream.url)
            for (k, v) in stream.headers { req.setValue(v, forHTTPHeaderField: k) }
            let (tmpURL, resp) = try await URLSession.shared.download(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 200
            guard (200...299).contains(code) else {
                try? fileManager.removeItem(at: tmpURL)
                throw NSError(domain: "AudenDownload", code: code, userInfo: [NSLocalizedDescriptionKey: "Error HTTP \(code) al descargar"])
            }
            try? fileManager.removeItem(at: destinationFile)
            try fileManager.moveItem(at: tmpURL, to: destinationFile)
            onProgress(1.0)
            return
        }

        fileManager.createFile(atPath: destinationFile.path, contents: nil)
        var handle = try FileHandle(forWritingTo: destinationFile)
        defer { try? handle.close() }

        var position: Int64 = 0
        var reresolvedCount = 0

        while position < total {
            try Task.checkCancellation()
            let chunkBytes = StreamResolver.recommendedChunkBytes(for: stream.url)
            let endByte = min(total - 1, position + chunkBytes - 1)
            var req = URLRequest(url: stream.url)
            for (k, v) in stream.headers { req.setValue(v, forHTTPHeaderField: k) }
            req.setValue("bytes=\(position)-\(endByte)", forHTTPHeaderField: "Range")

            let (data, response) = try await URLSession.shared.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0

            if (code == 403 || code == 410), reresolvedCount < 2 {
                reresolvedCount += 1
                await StreamResolver.shared.markRefused(videoId: song.videoId, clientName: stream.clientName)
                stream = try await resolveDownloadStream(for: song, maxKbps: maxKbps)
                let newTotal = (try? await fetchContentLength(stream: stream)) ?? total
                if newTotal != total {
                    // Truncate partial file and restart when client switches format/bitrate
                    try? handle.truncate(atOffset: 0)
                    try? handle.seek(toOffset: 0)
                    position = 0
                    total = newTotal
                }
                continue
            }

            guard (200...299).contains(code), !data.isEmpty else {
                throw NSError(domain: "AudenDownload", code: code, userInfo: [NSLocalizedDescriptionKey: "Error HTTP \(code) al descargar"])
            }

            try handle.write(contentsOf: data)
            position += Int64(data.count)
            onProgress(Float(position) / Float(max(1, total)))
        }
    }

    private func fetchContentLength(stream: ResolvedStream) async throws -> Int64 {
        if let known = stream.contentLength ?? StreamResolver.extractClen(from: stream.url), known > 0 {
            return known
        }

        let isGooglevideo = stream.url.host?.lowercased().hasSuffix("googlevideo.com") == true
        if !isGooglevideo {
            var req = URLRequest(url: stream.url)
            req.httpMethod = "HEAD"
            for (k, v) in stream.headers { req.setValue(v, forHTTPHeaderField: k) }
            if let (_, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               http.expectedContentLength > 0 {
                return http.expectedContentLength
            }
        }

        // Bounded 32 KB Range probe (googlevideo blocks HEAD and large fake probes)
        var probe = URLRequest(url: stream.url)
        for (k, v) in stream.headers { probe.setValue(v, forHTTPHeaderField: k) }
        probe.setValue("bytes=0-32767", forHTTPHeaderField: "Range")
        let (_, resp) = try await URLSession.shared.data(for: probe)
        guard let http = resp as? HTTPURLResponse else {
            throw NSError(domain: "AudenDownload", code: -1, userInfo: [NSLocalizedDescriptionKey: "Sin respuesta del servidor"])
        }
        guard (200...299).contains(http.statusCode) else {
            throw NSError(domain: "AudenDownload", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "Error HTTP \(http.statusCode) en sonda de descarga"])
        }
        if let contentRange = http.value(forHTTPHeaderField: "Content-Range"),
           let parsed = StreamResolver.parseTotalFromContentRange(contentRange) {
            return parsed
        }
        if http.expectedContentLength > 0 {
            return http.expectedContentLength
        }
        throw NSError(domain: "AudenDownload", code: -2, userInfo: [NSLocalizedDescriptionKey: "Longitud del archivo desconocida"])
    }

    private func scheduleRetry(record: DownloadQueueRecord, error: Error) {
        let nextAttempt = record.attempt + 1
        var waitSeconds = Self.baseRetrySeconds
        for _ in 0..<record.attempt { waitSeconds *= 3 } // 5s, 15s, 45s

        var updated = record
        updated.attempt = nextAttempt
        updated.status = "queued"
        updated.errorMessage = error.localizedDescription
        updated.updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
        try? db.dbQueue.write { db in try updated.save(db) }

        updateState(videoId: record.videoId, state: .retrying(attempt: nextAttempt, waitSeconds: waitSeconds))

        retryTasks[record.videoId]?.cancel()
        retryTasks[record.videoId] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(waitSeconds) * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.retryTasks.removeValue(forKey: record.videoId)
                self.updateState(videoId: record.videoId, state: .queued)
                self.pumpQueue()
            }
        }
    }

    private func markFailed(videoId: String, reason: String) {
        updateState(videoId: videoId, state: .failed(reason: reason))
        hasUnseenCompletion = true
        try? db.dbQueue.write { db in
            if var rec = try DownloadQueueRecord.fetchOne(db, key: videoId) {
                rec.status = "failed"
                rec.errorMessage = reason
                rec.updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
                try rec.save(db)
            }
        }
    }

    private func updateState(videoId: String, state: DownloadProgressState) {
        guard let idx = queueItems.firstIndex(where: { $0.videoId == videoId }) else { return }
        if case .running(let fraction) = state {
            let now = ProcessInfo.processInfo.systemUptime
            if fraction < 0.99,
               let prev = lastProgressEmit[videoId],
               (now - prev) < 0.04,
               case .running(let prevFraction) = queueItems[idx].state,
               abs(fraction - prevFraction) < 0.04 {
                return
            }
            lastProgressEmit[videoId] = now
        } else {
            lastProgressEmit.removeValue(forKey: videoId)
        }
        queueItems[idx].state = state
        stateChangeSubject.send(videoId)
    }

    private func restoreFromDatabase() {
        let pendingRows = (try? db.dbQueue.read { db in
            try DownloadQueueRecord.order(Column("createdAt").asc).fetchAll(db)
        }) ?? []

        for row in pendingRows {
            guard let data = row.songJson.data(using: .utf8),
                  let song = try? decoder.decode(Song.self, from: data) else { continue }
            sequenceCounter += 1
            let state: DownloadProgressState = row.status == "failed"
                ? .failed(reason: row.errorMessage ?? "Error anterior")
                : .queued
            queueItems.append(
                DownloadSessionItem(
                    videoId: row.videoId,
                    song: song,
                    state: state,
                    fromCollection: row.fromCollection,
                    attempt: row.attempt,
                    sequence: sequenceCounter
                )
            )
        }

        let completedRows = (try? db.dbQueue.read { db in
            try DownloadedTrackRecord.order(Column("downloadedAt").desc).fetchAll(db)
        }) ?? []
        downloadedTracks = completedRows.filter { rec in
            fileManager.fileExists(atPath: Self.downloadsRootURL.appendingPathComponent(rec.relativePath).path)
        }
        downloadedIds = Set(downloadedTracks.map(\.videoId))
        stateChangeSubject.send("*")
        pumpQueue()
    }

    private func startNetworkMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let wifiOk = path.status == .satisfied && !path.isExpensive
            Task { @MainActor [weak self] in
                guard let self else { return }
                let changed = self.isWifiConnected != wifiOk
                self.isWifiConnected = wifiOk
                if changed && wifiOk {
                    self.pumpQueue()
                }
            }
        }
        monitor.start(queue: DispatchQueue.global(qos: .utility))
        self.pathMonitor = monitor
    }

    private static func fetchArtworkData(for song: Song) async -> (data: Data, isPng: Bool)? {
        guard let urlStr = song.artworkAt(1000) ?? song.thumbnailUrl,
              let url = URL(string: urlStr) else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  !data.isEmpty else { return nil }
            let isPng = data.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47])
            return (data, isPng)
        } catch {
            return nil
        }
    }

    private static func extensionFromMime(_ mime: String) -> String {
        let lower = mime.lowercased()
        if lower.contains("mp4") || lower.contains("m4a") || lower.contains("aac") { return "m4a" }
        if lower.contains("mpeg") || lower.contains("mp3") { return "mp3" }
        if lower.contains("wav") { return "wav" }
        if lower.contains("flac") { return "flac" }
        if lower.contains("webm") || lower.contains("opus") { return "webm" }
        return "m4a"
    }

    private static func isWorthRetrying(_ error: Error) -> Bool {
        if error is StreamResolveError { return false }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain { return true }
        if ns.domain == "AudenDownload" && (ns.code >= 500 || ns.code == 429 || ns.code == 408) { return true }
        return true
    }

    private enum CancellationException: Error {}
}
