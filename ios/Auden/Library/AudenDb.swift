// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation
import GRDB

public enum TrackOrigin {
    public static let ytm = "YTM"
    public static let local = "LOCAL"
    public static let download = "DOWNLOAD"
    public static let spotify = "SPOTIFY"
}

public enum IdentStatus {
    public static let matched = "MATCHED"
    public static let review = "REVIEW"
    public static let notFound = "NOT_FOUND"
    public static let rejected = "REJECTED"
}

public enum IdentSource {
    public static let fileName = "FILE_NAME"
    public static let search = "SEARCH"
    public static let manual = "MANUAL"
}

public struct TrackRecord: Codable, FetchableRecord, MutablePersistableRecord, Identifiable, Hashable, Sendable {
    public static let databaseTableName = "track"

    public var id: Int64?
    public var videoId: String?
    public var spotifyId: String?
    public var isrc: String?
    public var localUri: String?
    public var path: String?
    public var title: String
    public var artist: String
    public var artistId: String?
    public var album: String?
    public var albumId: String?
    public var thumbnailUrl: String?
    public var durationMs: Int64?
    public var durationText: String?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var albumArtist: String?
    public var genre: String?
    public var year: Int?
    public var folder: String?
    public var sizeBytes: Int64?
    public var modifiedAt: Int64?
    public var isVideo: Bool
    public var origin: String
    public var addedAt: Int64
    public var identStatus: String?
    public var identSource: String?
    public var suggestedVideoId: String?
    public var suggestedTitle: String?
    public var suggestedArtist: String?
    public var identifiedAt: Int64?

    public init(
        id: Int64? = nil,
        videoId: String? = nil,
        spotifyId: String? = nil,
        isrc: String? = nil,
        localUri: String? = nil,
        path: String? = nil,
        title: String,
        artist: String,
        artistId: String? = nil,
        album: String? = nil,
        albumId: String? = nil,
        thumbnailUrl: String? = nil,
        durationMs: Int64? = nil,
        durationText: String? = nil,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        albumArtist: String? = nil,
        genre: String? = nil,
        year: Int? = nil,
        folder: String? = nil,
        sizeBytes: Int64? = nil,
        modifiedAt: Int64? = nil,
        isVideo: Bool = false,
        origin: String = TrackOrigin.local,
        addedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        identStatus: String? = nil,
        identSource: String? = nil,
        suggestedVideoId: String? = nil,
        suggestedTitle: String? = nil,
        suggestedArtist: String? = nil,
        identifiedAt: Int64? = nil
    ) {
        self.id = id
        self.videoId = videoId
        self.spotifyId = spotifyId
        self.isrc = isrc
        self.localUri = localUri
        self.path = path
        self.title = title
        self.artist = artist
        self.artistId = artistId
        self.album = album
        self.albumId = albumId
        self.thumbnailUrl = thumbnailUrl
        self.durationMs = durationMs
        self.durationText = durationText
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.albumArtist = albumArtist
        self.genre = genre
        self.year = year
        self.folder = folder
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
        self.isVideo = isVideo
        self.origin = origin
        self.addedAt = addedAt
        self.identStatus = identStatus
        self.identSource = identSource
        self.suggestedVideoId = suggestedVideoId
        self.suggestedTitle = suggestedTitle
        self.suggestedArtist = suggestedArtist
        self.identifiedAt = identifiedAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public func toSong() -> Song {
        let resolvedId = videoId ?? localUri ?? "local:\(id ?? 0)"
        return Song(
            videoId: resolvedId,
            title: title,
            artist: artist,
            thumbnailUrl: thumbnailUrl,
            durationText: durationText ?? Self.formatDuration(ms: durationMs),
            artistId: artistId,
            albumId: albumId,
            albumName: album,
            isVideo: isVideo,
            localUri: localUri,
            localPath: path,
            localDateAddedSeconds: addedAt / 1000,
            localDateModifiedSeconds: modifiedAt.map { $0 / 1000 },
            localGenre: genre,
            spotifyId: spotifyId,
            trackNumber: trackNumber
        )
    }

    private static func formatDuration(ms: Int64?) -> String? {
        guard let ms, ms > 0 else { return nil }
        let total = ms / 1000
        let hrs = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        return hrs > 0
            ? String(format: "%d:%02d:%02d", hrs, mins, secs)
            : String(format: "%d:%02d", mins, secs)
    }
}

public struct PlaylistRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Equatable, Sendable {
    public static let databaseTableName = "playlist"

    public var id: String
    public var title: String
    public var createdAt: Int64
    public var updatedAt: Int64
    public var pinned: Bool
    public var sourceId: String?
    public var coverUrl: String?
    public var kind: String

    public init(
        id: String,
        title: String,
        createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        updatedAt: Int64? = nil,
        pinned: Bool = false,
        sourceId: String? = nil,
        coverUrl: String? = nil,
        kind: String = "PLAYLIST"
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.pinned = pinned
        self.sourceId = sourceId
        self.coverUrl = coverUrl
        self.kind = kind
    }
}

public struct PlaylistOriginRecord: Codable, FetchableRecord, PersistableRecord, Equatable, Sendable {
    public static let databaseTableName = "playlist_origin"

    public var playlistId: String
    public var snapshot: String?
    public var syncedAt: Int64?
    public var originTitle: String?

    public init(playlistId: String, snapshot: String? = nil, syncedAt: Int64? = nil, originTitle: String? = nil) {
        self.playlistId = playlistId
        self.snapshot = snapshot
        self.syncedAt = syncedAt
        self.originTitle = originTitle
    }
}

public struct PlaylistEntryRecord: Codable, FetchableRecord, MutablePersistableRecord, Equatable, Sendable {
    public static let databaseTableName = "playlist_entry"

    public var entryId: Int64?
    public var playlistId: String
    public var trackId: Int64
    public var position: Int

    public init(entryId: Int64? = nil, playlistId: String, trackId: Int64, position: Int) {
        self.entryId = entryId
        self.playlistId = playlistId
        self.trackId = trackId
        self.position = position
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        entryId = inserted.rowID
    }
}

public struct FollowedArtistRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Equatable, Sendable {
    public static let databaseTableName = "followed_artist"

    public var id: String
    public var name: String
    public var thumb: String?
    public var originService: String?
    public var originId: String?
    public var addedAt: Int64

    public init(id: String, name: String, thumb: String? = nil, originService: String? = nil, originId: String? = nil, addedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        self.id = id
        self.name = name
        self.thumb = thumb
        self.originService = originService
        self.originId = originId
        self.addedAt = addedAt
    }
}

public struct LyricsVariantRecord: Codable, FetchableRecord, PersistableRecord, Equatable, Sendable {
    public static let databaseTableName = "lyrics_variant"

    public var songKey: String
    public var provider: String
    public var format: String
    public var content: String
    public var fetchedAt: Int64

    public init(songKey: String, provider: String, format: String, content: String, fetchedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        self.songKey = songKey
        self.provider = provider
        self.format = format
        self.content = content
        self.fetchedAt = fetchedAt
    }
}

public struct SongLyricsPrefRecord: Codable, FetchableRecord, PersistableRecord, Equatable, Sendable {
    public static let databaseTableName = "song_lyrics_pref"

    public var songKey: String
    public var activeProvider: String?
    public var offsetMs: Int?

    public init(songKey: String, activeProvider: String? = nil, offsetMs: Int? = nil) {
        self.songKey = songKey
        self.activeProvider = activeProvider
        self.offsetMs = offsetMs
    }
}

public struct PlayEventRecord: Codable, FetchableRecord, MutablePersistableRecord, Equatable, Sendable {
    public static let databaseTableName = "play_event"

    public var id: Int64?
    public var trackId: Int64
    public var startedAt: Int64
    public var listenedMs: Int64
    public var completed: Bool

    public init(id: Int64? = nil, trackId: Int64, startedAt: Int64, listenedMs: Int64, completed: Bool) {
        self.id = id
        self.trackId = trackId
        self.startedAt = startedAt
        self.listenedMs = listenedMs
        self.completed = completed
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

public struct SpotifyMatchRecord: Codable, FetchableRecord, PersistableRecord, Equatable, Sendable {
    public static let databaseTableName = "spotify_match"

    public var spotifyId: String
    public var status: String
    public var songJson: String?
    public var matchedAt: Int64

    public init(spotifyId: String, status: String, songJson: String? = nil, matchedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        self.spotifyId = spotifyId
        self.status = status
        self.songJson = songJson
        self.matchedAt = matchedAt
    }
}

public struct UnlinkedPairRecord: Codable, FetchableRecord, PersistableRecord, Equatable, Sendable {
    public static let databaseTableName = "unlinked_pair"

    public var videoId: String
    public var localUri: String
    public var createdAt: Int64

    public init(videoId: String, localUri: String, createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        self.videoId = videoId
        self.localUri = localUri
        self.createdAt = createdAt
    }
}

public struct DownloadQueueRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Equatable, Sendable {
    public static let databaseTableName = "download_queue"

    public var id: String { videoId }
    public var videoId: String
    public var songJson: String
    public var fromCollection: String?
    public var albumArtist: String?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var year: Int?
    public var attempt: Int
    public var status: String // queued, running, failed
    public var errorMessage: String?
    public var createdAt: Int64
    public var updatedAt: Int64

    public init(
        videoId: String,
        songJson: String,
        fromCollection: String? = nil,
        albumArtist: String? = nil,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        year: Int? = nil,
        attempt: Int = 0,
        status: String = "queued",
        errorMessage: String? = nil,
        createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        updatedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.videoId = videoId
        self.songJson = songJson
        self.fromCollection = fromCollection
        self.albumArtist = albumArtist
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.year = year
        self.attempt = attempt
        self.status = status
        self.errorMessage = errorMessage
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct DownloadedTrackRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Equatable, Sendable {
    public static let databaseTableName = "downloaded_track"

    public var id: String { videoId }
    public var videoId: String
    public var relativePath: String
    public var lyricsRelativePath: String?
    public var coverRelativePath: String?
    public var albumArtist: String?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var year: Int?
    public var sourceUrl: String?
    public var format: String
    public var bytes: Int64
    public var downloadedAt: Int64
    public var songJson: String

    public init(
        videoId: String,
        relativePath: String,
        lyricsRelativePath: String? = nil,
        coverRelativePath: String? = nil,
        albumArtist: String? = nil,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        year: Int? = nil,
        sourceUrl: String? = nil,
        format: String = "m4a",
        bytes: Int64 = 0,
        downloadedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        songJson: String
    ) {
        self.videoId = videoId
        self.relativePath = relativePath
        self.lyricsRelativePath = lyricsRelativePath
        self.coverRelativePath = coverRelativePath
        self.albumArtist = albumArtist
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.year = year
        self.sourceUrl = sourceUrl
        self.format = format
        self.bytes = bytes
        self.downloadedAt = downloadedAt
        self.songJson = songJson
    }
}

/// GRDB SQLite database mirroring Android's `AudenDb`.
public final class AudenDb: @unchecked Sendable {
    public static let shared: AudenDb = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("Auden", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dbURL = dir.appendingPathComponent("auden.sqlite")
        return try! AudenDb(path: dbURL.path)
    }()

    public let dbQueue: DatabaseQueue

    public init(path: String) throws {
        var config = Configuration()
        config.foreignKeysEnabled = true
        let isFileBacked = path != ":memory:"
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA temp_store = MEMORY")
            if isFileBacked {
                _ = try? String.fetchOne(db, sql: "PRAGMA journal_mode = WAL")
                try? db.execute(sql: "PRAGMA synchronous = NORMAL")
                try? db.execute(sql: "PRAGMA cache_size = -16000")
                try? db.execute(sql: "PRAGMA mmap_size = 67108864")
            }
        }
        self.dbQueue = try DatabaseQueue(path: path, configuration: config)
        try Self.migrator.migrate(dbQueue)
    }

    public static func inMemory() throws -> AudenDb {
        try AudenDb(path: ":memory:")
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1_initial") { db in
            try db.create(table: "track") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("videoId", .text).indexed()
                t.column("spotifyId", .text).indexed()
                t.column("isrc", .text).indexed()
                t.column("localUri", .text).unique()
                t.column("path", .text).indexed()
                t.column("title", .text).notNull()
                t.column("artist", .text).notNull()
                t.column("artistId", .text)
                t.column("album", .text)
                t.column("albumId", .text)
                t.column("thumbnailUrl", .text)
                t.column("durationMs", .integer)
                t.column("durationText", .text)
                t.column("trackNumber", .integer)
                t.column("discNumber", .integer)
                t.column("albumArtist", .text)
                t.column("genre", .text)
                t.column("year", .integer)
                t.column("folder", .text)
                t.column("sizeBytes", .integer)
                t.column("modifiedAt", .integer)
                t.column("isVideo", .boolean).notNull().defaults(to: false)
                t.column("origin", .text).notNull()
                t.column("addedAt", .integer).notNull()
                t.column("identStatus", .text)
                t.column("identSource", .text)
                t.column("suggestedVideoId", .text)
                t.column("suggestedTitle", .text)
                t.column("suggestedArtist", .text)
                t.column("identifiedAt", .integer)
            }

            try db.create(table: "playlist") { t in
                t.primaryKey("id", .text).notNull()
                t.column("title", .text).notNull()
                t.column("createdAt", .integer).notNull()
                t.column("updatedAt", .integer).notNull()
                t.column("pinned", .boolean).notNull().defaults(to: false)
                t.column("sourceId", .text)
                t.column("coverUrl", .text)
                t.column("kind", .text).notNull().defaults(to: "PLAYLIST")
            }

            try db.create(table: "playlist_origin") { t in
                t.primaryKey("playlistId", .text).notNull()
                    .references("playlist", column: "id", onDelete: .cascade)
                t.column("snapshot", .text)
                t.column("syncedAt", .integer)
                t.column("originTitle", .text)
            }

            try db.create(table: "playlist_entry") { t in
                t.autoIncrementedPrimaryKey("entryId")
                t.column("playlistId", .text).notNull()
                    .references("playlist", column: "id", onDelete: .cascade)
                t.column("trackId", .integer).notNull()
                    .references("track", column: "id", onDelete: .cascade)
                t.column("position", .integer).notNull()
            }
            try db.create(index: "idx_playlist_entry_pos", on: "playlist_entry", columns: ["playlistId", "position"])
            try db.create(index: "idx_playlist_entry_track", on: "playlist_entry", columns: ["trackId"])

            try db.create(table: "followed_artist") { t in
                t.primaryKey("id", .text).notNull()
                t.column("name", .text).notNull()
                t.column("thumb", .text)
                t.column("originService", .text)
                t.column("originId", .text)
                t.column("addedAt", .integer).notNull()
            }

            try db.create(table: "lyrics_variant") { t in
                t.column("songKey", .text).notNull()
                t.column("provider", .text).notNull()
                t.column("format", .text).notNull()
                t.column("content", .text).notNull()
                t.column("fetchedAt", .integer).notNull()
                t.primaryKey(["songKey", "provider"])
            }

            try db.create(table: "song_lyrics_pref") { t in
                t.primaryKey("songKey", .text).notNull()
                t.column("activeProvider", .text)
                t.column("offsetMs", .integer)
            }

            try db.create(table: "play_event") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("trackId", .integer).notNull()
                    .references("track", column: "id", onDelete: .cascade)
                t.column("startedAt", .integer).notNull().indexed()
                t.column("listenedMs", .integer).notNull()
                t.column("completed", .boolean).notNull()
            }

            try db.create(table: "spotify_match") { t in
                t.primaryKey("spotifyId", .text).notNull()
                t.column("status", .text).notNull()
                t.column("songJson", .text)
                t.column("matchedAt", .integer).notNull()
            }

            try db.create(table: "unlinked_pair") { t in
                t.column("videoId", .text).notNull()
                t.column("localUri", .text).notNull()
                t.column("createdAt", .integer).notNull()
                t.primaryKey(["videoId", "localUri"])
            }
        }

        migrator.registerMigration("v2_downloads") { db in
            try db.create(table: "download_queue") { t in
                t.primaryKey("videoId", .text).notNull()
                t.column("songJson", .text).notNull()
                t.column("fromCollection", .text)
                t.column("albumArtist", .text)
                t.column("trackNumber", .integer)
                t.column("discNumber", .integer)
                t.column("year", .integer)
                t.column("attempt", .integer).notNull().defaults(to: 0)
                t.column("status", .text).notNull().defaults(to: "queued")
                t.column("errorMessage", .text)
                t.column("createdAt", .integer).notNull()
                t.column("updatedAt", .integer).notNull()
            }

            try db.create(table: "downloaded_track") { t in
                t.primaryKey("videoId", .text).notNull()
                t.column("relativePath", .text).notNull()
                t.column("lyricsRelativePath", .text)
                t.column("coverRelativePath", .text)
                t.column("albumArtist", .text)
                t.column("trackNumber", .integer)
                t.column("discNumber", .integer)
                t.column("year", .integer)
                t.column("sourceUrl", .text)
                t.column("format", .text).notNull().defaults(to: "m4a")
                t.column("bytes", .integer).notNull().defaults(to: 0)
                t.column("downloadedAt", .integer).notNull()
                t.column("songJson", .text).notNull()
            }
        }

        migrator.registerMigration("v3_perf_indices") { db in
            try db.create(index: "idx_track_added_at", on: "track", columns: ["addedAt"], ifNotExists: true)
            try db.create(index: "idx_track_origin_added", on: "track", columns: ["origin", "addedAt"], ifNotExists: true)
            try db.create(index: "idx_track_genre", on: "track", columns: ["genre"], ifNotExists: true)
            try db.create(index: "idx_track_folder", on: "track", columns: ["folder"], ifNotExists: true)
            try db.create(index: "idx_play_event_track", on: "play_event", columns: ["trackId", "startedAt"], ifNotExists: true)
            try db.create(index: "idx_download_queue_status", on: "download_queue", columns: ["status", "createdAt"], ifNotExists: true)
            try db.create(index: "idx_downloaded_track_at", on: "downloaded_track", columns: ["downloadedAt"], ifNotExists: true)
        }

        return migrator
    }

    // MARK: - Track Queries & Mutations

    public func allLocalTracks() throws -> [TrackRecord] {
        try dbQueue.read { db in
            try TrackRecord
                .filter(Column("localUri") != nil)
                .order(Column("addedAt").desc)
                .fetchAll(db)
        }
    }

    public func track(byId id: Int64) throws -> TrackRecord? {
        try dbQueue.read { db in
            try TrackRecord.fetchOne(db, key: id)
        }
    }

    public func track(byLocalUri uri: String) throws -> TrackRecord? {
        try dbQueue.read { db in
            try TrackRecord.filter(Column("localUri") == uri).fetchOne(db)
        }
    }

    public func track(byVideoId videoId: String) throws -> TrackRecord? {
        try dbQueue.read { db in
            try TrackRecord.filter(Column("videoId") == videoId).fetchOne(db)
        }
    }

    public func unidentifiedLocalTracks() throws -> [TrackRecord] {
        try dbQueue.read { db in
            try TrackRecord
                .filter(Column("localUri") != nil)
                .filter(Column("videoId") == nil)
                .filter(Column("identStatus") == nil)
                .fetchAll(db)
        }
    }

    public func reviewQueueTracks() throws -> [TrackRecord] {
        try dbQueue.read { db in
            try TrackRecord
                .filter(Column("identStatus") == IdentStatus.review)
                .order(Column("identifiedAt").desc)
                .fetchAll(db)
        }
    }

    public func resetIdentificationVerdicts() throws {
        try dbQueue.write { db in
            try db.execute(
                sql: "UPDATE track SET identStatus = NULL, suggestedVideoId = NULL, suggestedTitle = NULL, suggestedArtist = NULL WHERE videoId IS NULL AND identStatus IN (?, ?)",
                arguments: [IdentStatus.notFound, IdentStatus.rejected]
            )
        }
    }

    public func upsertTrack(for song: Song, origin: String = TrackOrigin.ytm) throws -> TrackRecord {
        try dbQueue.write { db in
            if let uri = song.localUri,
               var existing = try TrackRecord.filter(Column("localUri") == uri).fetchOne(db) {
                existing.title = song.title
                existing.artist = song.artist
                existing.thumbnailUrl = song.thumbnailUrl ?? existing.thumbnailUrl
                if !song.videoId.hasPrefix("local:") && !song.videoId.hasPrefix("file:") && existing.videoId == nil {
                    existing.videoId = song.videoId
                }
                try existing.update(db)
                return existing
            }
            if !song.videoId.hasPrefix("local:") && !song.videoId.hasPrefix("file:"),
               let existing = try TrackRecord.filter(Column("videoId") == song.videoId).fetchOne(db) {
                return existing
            }
            var record = TrackRecord(
                videoId: (song.videoId.hasPrefix("local:") || song.videoId.hasPrefix("file:")) ? nil : song.videoId,
                spotifyId: song.spotifyId,
                localUri: song.localUri,
                path: song.localPath,
                title: song.title,
                artist: song.artist,
                artistId: song.artistId,
                album: song.albumName,
                albumId: song.albumId,
                thumbnailUrl: song.thumbnailUrl,
                durationMs: song.durationMillis > 0 ? song.durationMillis : nil,
                durationText: song.durationText,
                trackNumber: song.trackNumber,
                genre: song.localGenre,
                isVideo: song.isVideo,
                origin: origin
            )
            try record.insert(db)
            return record
        }
    }

    public func isUnlinked(videoId: String, localUri: String) throws -> Bool {
        try dbQueue.read { db in
            try UnlinkedPairRecord
                .filter(Column("videoId") == videoId && Column("localUri") == localUri)
                .fetchCount(db) > 0
        }
    }

    public func recordUnlink(videoId: String, localUri: String) throws {
        try dbQueue.write { db in
            let pair = UnlinkedPairRecord(videoId: videoId, localUri: localUri)
            try pair.insert(db, onConflict: .ignore)
        }
    }
}
