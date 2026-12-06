// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation
import GRDB

public struct IdentificationProgress: Equatable, Sendable {
    public let running: Bool
    public let done: Int
    public let total: Int

    public init(running: Bool = false, done: Int = 0, total: Int = 0) {
        self.running = running
        self.done = done
        self.total = total
    }
}

/// Identifies on-device audio files against YouTube Music (filename ID first,
/// then TrackMatcher search) and manages manual link/review verdicts.
@MainActor
public final class TrackIdentifier: ObservableObject {
    public static let shared = TrackIdentifier()

    @Published public private(set) var progress = IdentificationProgress()
    @Published public private(set) var pendingReview: [TrackRecord] = []

    private let db: AudenDb
    private var activeTask: Task<Void, Never>?

    public init(db: AudenDb = .shared) {
        self.db = db
        refreshReviewQueue()
    }

    public func refreshReviewQueue() {
        pendingReview = (try? db.reviewQueueTracks()) ?? []
    }

    public func start(retryMisses: Bool = false) {
        guard !progress.running else { return }
        activeTask = Task {
            if retryMisses {
                try? db.resetIdentificationVerdicts()
            }
            let pending = (try? db.unidentifiedLocalTracks()) ?? []
            guard !pending.isEmpty else {
                progress = IdentificationProgress()
                return
            }
            progress = IdentificationProgress(running: true, done: 0, total: pending.count)

            for (index, track) in pending.enumerated() {
                guard !Task.isCancelled else { break }
                _ = await identifyOne(track: track)
                progress = IdentificationProgress(running: true, done: index + 1, total: pending.count)
            }

            progress = IdentificationProgress()
            refreshReviewQueue()
            LibraryIndexer.shared.reloadFromDb()
        }
    }

    public func acceptSuggestion(trackId: Int64) {
        guard var track = try? db.track(byId: trackId),
              let suggestedId = track.suggestedVideoId else { return }
        if let uri = track.localUri, (try? db.isUnlinked(videoId: suggestedId, localUri: uri)) == true {
            return
        }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        track.videoId = suggestedId
        track.identStatus = IdentStatus.matched
        track.identSource = IdentSource.manual
        track.suggestedVideoId = nil
        track.suggestedTitle = nil
        track.suggestedArtist = nil
        track.identifiedAt = now
        try? db.dbQueue.write { conn in try track.update(conn) }
        refreshReviewQueue()
        LibraryIndexer.shared.reloadFromDb()
    }

    public func rejectSuggestion(trackId: Int64) {
        guard var track = try? db.track(byId: trackId) else { return }
        track.identStatus = IdentStatus.rejected
        track.suggestedVideoId = nil
        track.suggestedTitle = nil
        track.suggestedArtist = nil
        track.identifiedAt = Int64(Date().timeIntervalSince1970 * 1000)
        try? db.dbQueue.write { conn in try track.update(conn) }
        refreshReviewQueue()
    }

    public func linkManually(trackId: Int64, to song: Song) {
        guard var track = try? db.track(byId: trackId) else { return }
        track.videoId = song.videoId
        track.thumbnailUrl = song.artworkAt(Song.cardArtPx) ?? song.thumbnailUrl ?? track.thumbnailUrl
        track.albumId = song.albumId ?? track.albumId
        track.artistId = song.artistId ?? track.artistId
        track.identStatus = IdentStatus.matched
        track.identSource = IdentSource.manual
        track.suggestedVideoId = nil
        track.suggestedTitle = nil
        track.suggestedArtist = nil
        track.identifiedAt = Int64(Date().timeIntervalSince1970 * 1000)
        try? db.dbQueue.write { conn in try track.update(conn) }
        refreshReviewQueue()
        LibraryIndexer.shared.reloadFromDb()
    }

    public func unlink(trackId: Int64) {
        guard var track = try? db.track(byId: trackId), let videoId = track.videoId else { return }
        if let uri = track.localUri {
            try? db.recordUnlink(videoId: videoId, localUri: uri)
        }
        track.videoId = nil
        track.identStatus = IdentStatus.rejected
        track.identifiedAt = Int64(Date().timeIntervalSince1970 * 1000)
        try? db.dbQueue.write { conn in try track.update(conn) }
        LibraryIndexer.shared.reloadFromDb()
    }

    private func identifyOne(track: TrackRecord) async -> String {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        guard let trackId = track.id else { return IdentStatus.notFound }

        // 1. Check filename for embedded YouTube ID
        if let path = track.path,
           let extractedId = YoutubeIdInName.extract(from: (path as NSString).lastPathComponent) {
            if let uri = track.localUri, (try? db.isUnlinked(videoId: extractedId, localUri: uri)) == true {
                // Skip user-unlinked ID
            } else {
                try? await db.dbQueue.write { conn in
                    try conn.execute(
                        sql: "UPDATE track SET videoId = ?, identStatus = ?, identSource = ?, identifiedAt = ? WHERE id = ?",
                        arguments: [extractedId, IdentStatus.matched, IdentSource.fileName, now, trackId]
                    )
                }
                return IdentStatus.matched
            }
        }

        // 2. Search YouTube Music Songs via TrackMatcher
        let song = track.toSong()
        let target = TrackMatcher.target(of: song)
        let queries = TrackMatcher.queries(for: target)

        for query in queries {
            guard let page = try? await YtMusicRepository.shared.searchPage(query: query, filter: .songs) else {
                continue
            }
            let candidates: [Song] = page.rows.compactMap {
                if case .track(let s) = $0 { return s }
                if case .topTrack(let s) = $0 { return s }
                return nil
            }
            if let matched = TrackMatcher.best(candidates: candidates, target: target) {
                if let uri = track.localUri, (try? db.isUnlinked(videoId: matched.videoId, localUri: uri)) == true {
                    continue
                }
                try? await db.dbQueue.write { conn in
                    try conn.execute(
                        sql: "UPDATE track SET videoId = ?, thumbnailUrl = COALESCE(thumbnailUrl, ?), identStatus = ?, identSource = ?, identifiedAt = ? WHERE id = ?",
                        arguments: [matched.videoId, matched.thumbnailUrl, IdentStatus.matched, IdentSource.search, now, trackId]
                    )
                }
                return IdentStatus.matched
            }

            // Plausible first hit whose artist wasn't present locally -> offer for review
            if let first = candidates.first,
               TrackMatcher.parseTitle(first.title).core == TrackMatcher.parseTitle(track.title).core {
                if let uri = track.localUri, (try? db.isUnlinked(videoId: first.videoId, localUri: uri)) == true {
                    continue
                }
                try? await db.dbQueue.write { conn in
                    try conn.execute(
                        sql: "UPDATE track SET identStatus = ?, suggestedVideoId = ?, suggestedTitle = ?, suggestedArtist = ?, identifiedAt = ? WHERE id = ?",
                        arguments: [IdentStatus.review, first.videoId, first.title, first.artist, now, trackId]
                    )
                }
                return IdentStatus.review
            }
        }

        try? await db.dbQueue.write { conn in
            try conn.execute(
                sql: "UPDATE track SET identStatus = ?, identifiedAt = ? WHERE id = ?",
                arguments: [IdentStatus.notFound, now, trackId]
            )
        }
        return IdentStatus.notFound
    }
}
