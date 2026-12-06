// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import CryptoKit
import Foundation
import GRDB
import UIKit

public struct LocalPlaylist: Identifiable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var songs: [Song]
    public var sourceId: String?
    public var coverUrl: String?
    public var kind: String
    public var pinned: Bool
    public var createdAt: Int64
    public var updatedAt: Int64

    public var isAlbum: Bool { kind == "ALBUM" }

    public init(
        id: String,
        title: String,
        songs: [Song] = [],
        sourceId: String? = nil,
        coverUrl: String? = nil,
        kind: String = "PLAYLIST",
        pinned: Bool = false,
        createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        updatedAt: Int64? = nil
    ) {
        self.id = id
        self.title = title
        self.songs = songs
        self.sourceId = sourceId
        self.coverUrl = coverUrl
        self.kind = kind
        self.pinned = pinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }
}

/// Manages local playlists stored in `AudenDb` (no account required),
/// including creation, renaming, reordering, pinning, and 2x2 mosaic covers.
@MainActor
public final class LocalPlaylistsStore: ObservableObject {
    public static let shared = LocalPlaylistsStore()
    public static let idPrefix = "sp_local_"

    @Published public private(set) var playlists: [LocalPlaylist] = []
    @Published public private(set) var mosaicRevision: Int = 0

    private let db: AudenDb
    private let mosaicDir: URL
    private var inFlightMosaics = Set<String>()

    public init(db: AudenDb = .shared) {
        self.db = db
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.mosaicDir = caches.appendingPathComponent("PlaylistMosaics", isDirectory: true)
        try? FileManager.default.createDirectory(at: mosaicDir, withIntermediateDirectories: true)
        reload()
    }

    public func reload() {
        playlists = (try? loadAllFromDb()) ?? []
    }

    public func playlist(id: String) -> LocalPlaylist? {
        let clean = id.replacingOccurrences(of: "local:playlist:", with: "")
        return playlists.first { $0.id == clean }
    }

    @discardableResult
    public func create(
        title: String,
        songs: [Song] = [],
        sourceId: String? = nil,
        coverUrl: String? = nil,
        kind: String = "PLAYLIST"
    ) throws -> LocalPlaylist {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let id = Self.idPrefix + "\(now)_\(Int.random(in: 100...999))"
        let record = PlaylistRecord(
            id: id,
            title: title,
            createdAt: now,
            updatedAt: now,
            pinned: false,
            sourceId: sourceId,
            coverUrl: coverUrl,
            kind: kind
        )

        try db.dbQueue.write { conn in
            try record.insert(conn)
            for (idx, song) in songs.enumerated() {
                let track = try Self.ensureTrackRow(for: song, in: conn)
                if let trackId = track.id {
                    var entry = PlaylistEntryRecord(playlistId: id, trackId: trackId, position: idx)
                    try entry.insert(conn)
                }
            }
        }
        reload()
        return playlist(id: id) ?? LocalPlaylist(id: id, title: title, songs: songs, sourceId: sourceId, coverUrl: coverUrl, kind: kind, createdAt: now, updatedAt: now)
    }

    public func rename(playlistId: String, title: String) throws {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        try db.dbQueue.write { conn in
            try conn.execute(
                sql: "UPDATE playlist SET title = ?, updatedAt = ? WHERE id = ?",
                arguments: [clean, now, playlistId]
            )
        }
        reload()
    }

    public func togglePin(playlistId: String) throws {
        try db.dbQueue.write { conn in
            try conn.execute(
                sql: "UPDATE playlist SET pinned = NOT pinned WHERE id = ?",
                arguments: [playlistId]
            )
        }
        reload()
    }

    public func delete(playlistId: String) throws {
        try db.dbQueue.write { conn in
            try conn.execute(sql: "DELETE FROM playlist WHERE id = ?", arguments: [playlistId])
        }
        reload()
    }

    public func addSongs(_ songs: [Song], to playlistId: String) throws {
        guard !songs.isEmpty else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        try db.dbQueue.write { conn in
            let maxPos = try Int.fetchOne(
                conn,
                sql: "SELECT COALESCE(MAX(position), -1) FROM playlist_entry WHERE playlistId = ?",
                arguments: [playlistId]
            ) ?? -1
            var pos = maxPos + 1
            for song in songs {
                let track = try Self.ensureTrackRow(for: song, in: conn)
                guard let trackId = track.id else { continue }
                var entry = PlaylistEntryRecord(playlistId: playlistId, trackId: trackId, position: pos)
                try entry.insert(conn)
                pos += 1
            }
            try conn.execute(sql: "UPDATE playlist SET updatedAt = ? WHERE id = ?", arguments: [now, playlistId])
        }
        reload()
    }

    public func removeSong(at index: Int, from playlistId: String) throws {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        try db.dbQueue.write { conn in
            var entries = try PlaylistEntryRecord
                .filter(Column("playlistId") == playlistId)
                .order(Column("position").asc)
                .fetchAll(conn)
            guard entries.indices.contains(index) else { return }
            entries.remove(at: index)
            try conn.execute(sql: "DELETE FROM playlist_entry WHERE playlistId = ?", arguments: [playlistId])
            for (pos, var item) in entries.enumerated() {
                item.entryId = nil
                item.position = pos
                try item.insert(conn)
            }
            try conn.execute(sql: "UPDATE playlist SET updatedAt = ? WHERE id = ?", arguments: [now, playlistId])
        }
        reload()
    }

    public func moveSongs(in playlistId: String, from source: IndexSet, to destination: Int) throws {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        try db.dbQueue.write { conn in
            var entries = try PlaylistEntryRecord
                .filter(Column("playlistId") == playlistId)
                .order(Column("position").asc)
                .fetchAll(conn)
            entries.move(fromOffsets: source, toOffset: destination)
            try conn.execute(sql: "DELETE FROM playlist_entry WHERE playlistId = ?", arguments: [playlistId])
            for (pos, var item) in entries.enumerated() {
                item.entryId = nil
                item.position = pos
                try item.insert(conn)
            }
            try conn.execute(sql: "UPDATE playlist SET updatedAt = ? WHERE id = ?", arguments: [now, playlistId])
        }
        reload()
    }

    // MARK: - Mosaic Covers (2x2)

    public static func mosaicSources(for playlist: LocalPlaylist) -> [String] {
        var seen = Set<String>()
        var urls: [String] = []
        for song in playlist.songs {
            guard let thumb = song.thumbnailUrl, !thumb.isEmpty, seen.insert(thumb).inserted else { continue }
            urls.append(thumb)
            if urls.count == 4 { break }
        }
        return urls.count >= 2 ? urls : []
    }

    public func coverURL(for playlist: LocalPlaylist) -> String? {
        if let custom = playlist.coverUrl, !custom.isEmpty {
            return custom
        }
        let sources = Self.mosaicSources(for: playlist)
        if sources.isEmpty {
            return playlist.songs.first?.thumbnailUrl
        }
        let file = mosaicFileURL(for: sources)
        if FileManager.default.fileExists(atPath: file.path) {
            return file.absoluteString
        }
        let fileName = file.lastPathComponent
        if !inFlightMosaics.contains(fileName) {
            inFlightMosaics.insert(fileName)
            Task.detached(priority: .utility) { [weak self] in
                await self?.buildMosaic(sources: sources, target: file)
                await MainActor.run {
                    self?.inFlightMosaics.remove(fileName)
                    self?.mosaicRevision += 1
                }
            }
        }
        return playlist.songs.first?.thumbnailUrl
    }

    private func mosaicFileURL(for sources: [String]) -> URL {
        let joined = sources.joined(separator: "\n")
        let digest = Insecure.SHA1.hash(data: Data(joined.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined().prefix(20)
        return mosaicDir.appendingPathComponent("\(hex).jpg")
    }

    private func buildMosaic(sources: [String], target: URL) async {
        var images: [UIImage] = []
        for src in sources {
            guard let url = URL(string: src) else { continue }
            if url.isFileURL {
                if let img = UIImage(contentsOfFile: url.path) { images.append(img) }
            } else if let (data, _) = try? await URLSession.shared.data(from: url),
                      let img = UIImage(data: data) {
                images.append(img)
            }
        }
        guard images.count >= 2 else { return }
        let tile: CGFloat = 240
        let size = CGSize(width: tile * 2, height: tile * 2)
        let renderer = UIGraphicsImageRenderer(size: size)
        let rendered = renderer.image { _ in
            for slot in 0..<4 {
                let img = images[slot % images.count]
                let x = CGFloat(slot % 2) * tile
                let y = CGFloat(slot / 2) * tile
                img.draw(in: CGRect(x: x, y: y, width: tile, height: tile))
            }
        }
        guard let jpg = rendered.jpegData(compressionQuality: 0.88) else { return }
        try? jpg.write(to: target, options: .atomic)
    }

    // MARK: - Home Composer Shelves

    public func buildLocalShelves(localTracks: [TrackRecord]) -> [LocalShelf] {
        var shelves: [LocalShelf] = []

        let recentTracks = localTracks.sorted { $0.addedAt > $1.addedAt }.prefix(12)
        if !recentTracks.isEmpty {
            shelves.append(LocalShelf(
                kind: .recentlyAdded,
                title: "Añadido recientemente (Local)",
                items: recentTracks.map { row in
                    ShelfItem(
                        title: row.title,
                        subtitle: row.artist,
                        thumbnailUrl: row.thumbnailUrl,
                        videoId: row.videoId,
                        browseId: nil,
                        localUri: row.localUri,
                        addedAt: row.addedAt
                    )
                }
            ))
        }

        if !playlists.isEmpty {
            shelves.append(LocalShelf(
                kind: .localPlaylists,
                title: "Playlists locales",
                items: playlists.map { pl in
                    ShelfItem(
                        title: pl.title,
                        subtitle: "\(pl.songs.count) canciones",
                        thumbnailUrl: coverURL(for: pl),
                        videoId: nil,
                        browseId: "local:playlist:\(pl.id)",
                        addedAt: pl.updatedAt
                    )
                }
            ))
        }

        return shelves
    }

    // MARK: - DB Helpers

    private func loadAllFromDb() throws -> [LocalPlaylist] {
        try db.dbQueue.read { conn in
            let rows = try PlaylistRecord
                .order(Column("pinned").desc, Column("updatedAt").desc)
                .fetchAll(conn)

            return try rows.map { row in
                let tracks = try TrackRecord.fetchAll(
                    conn,
                    sql: """
                        SELECT t.* FROM track t
                        INNER JOIN playlist_entry pe ON pe.trackId = t.id
                        WHERE pe.playlistId = ?
                        ORDER BY pe.position ASC
                    """,
                    arguments: [row.id]
                )
                return LocalPlaylist(
                    id: row.id,
                    title: row.title,
                    songs: tracks.map { $0.toSong() },
                    sourceId: row.sourceId,
                    coverUrl: row.coverUrl,
                    kind: row.kind,
                    pinned: row.pinned,
                    createdAt: row.createdAt,
                    updatedAt: row.updatedAt
                )
            }
        }
    }

    private nonisolated static func ensureTrackRow(for song: Song, in conn: Database) throws -> TrackRecord {
        if let uri = song.localUri,
           let existing = try TrackRecord.filter(Column("localUri") == uri).fetchOne(conn) {
            return existing
        }
        if !song.videoId.hasPrefix("local:") && !song.videoId.hasPrefix("file:"),
           let existing = try TrackRecord.filter(Column("videoId") == song.videoId).fetchOne(conn) {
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
            origin: song.localUri != nil ? TrackOrigin.local : TrackOrigin.ytm
        )
        try record.insert(conn)
        return record
    }
}
