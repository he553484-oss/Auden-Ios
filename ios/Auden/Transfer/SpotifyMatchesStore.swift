// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation
import GRDB

public enum SpotifyMatchStatus: String, Sendable {
    case matched = "MATCHED"
    case unmatched = "UNMATCHED"
    case manual = "MANUAL"
}

@MainActor
public final class SpotifyMatchesStore: ObservableObject {
    public static let shared = SpotifyMatchesStore()

    @Published public private(set) var isImporting = false
    @Published public private(set) var progressDone = 0
    @Published public private(set) var progressTotal = 0
    @Published public private(set) var lastSummary: String?
    @Published public private(set) var unmatchedItems: [SpotifyTrackItem] = []

    private let db: AudenDb
    private let ytm: YtMusicRepository
    private let playlists: LocalPlaylistsStore
    private let client: SpotifyClient

    public init(
        db: AudenDb? = nil,
        ytm: YtMusicRepository? = nil,
        playlists: LocalPlaylistsStore? = nil,
        client: SpotifyClient = .shared
    ) {
        self.db = db ?? .shared
        self.ytm = ytm ?? .shared
        self.playlists = playlists ?? .shared
        self.client = client
    }

    // MARK: - Remembered matches

    public func rememberedMatch(spotifyId: String) -> Song? {
        try? db.dbQueue.read { conn in
            guard let rec = try SpotifyMatchRecord.fetchOne(conn, key: spotifyId),
                  rec.status == SpotifyMatchStatus.matched.rawValue || rec.status == SpotifyMatchStatus.manual.rawValue,
                  let json = rec.songJson,
                  let data = json.data(using: .utf8) else {
                return nil
            }
            return try? JSONDecoder().decode(Song.self, from: data)
        }
    }

    public func saveMatch(spotifyId: String, song: Song?, manual: Bool = false) {
        let status = song == nil ? SpotifyMatchStatus.unmatched : (manual ? .manual : .matched)
        let songJson: String? = song.flatMap { s in
            (try? JSONEncoder().encode(s)).flatMap { String(data: $0, encoding: .utf8) }
        }
        let rec = SpotifyMatchRecord(spotifyId: spotifyId, status: status.rawValue, songJson: songJson)
        try? db.dbQueue.write { conn in
            try rec.save(conn)
        }
    }

    public func overrideMatch(spotifyTrack: SpotifyTrackItem, with song: Song, playlistId: String? = nil) {
        saveMatch(spotifyId: spotifyTrack.id, song: song, manual: true)
        unmatchedItems.removeAll { $0.id == spotifyTrack.id }
        if let playlistId {
            try? playlists.addSongs([song], to: playlistId)
        }
    }

    // MARK: - Import & additive sync

    @discardableResult
    public func importPlaylist(_ playlist: SpotifyPlaylistItem, tracks: [SpotifyTrackItem]) async throws -> LocalPlaylist {
        isImporting = true
        progressDone = 0
        progressTotal = tracks.count
        unmatchedItems = []
        defer { isImporting = false }

        var resolvedSongs: [Song] = []
        var missing: [SpotifyTrackItem] = []

        for track in tracks {
            if let song = await resolveTrack(track) {
                resolvedSongs.append(song)
            } else {
                missing.append(track)
            }
            progressDone += 1
        }
        unmatchedItems = missing

        let sourceOriginId = "spotify:playlist:\(playlist.id)"
        if let existing = playlists.playlists.first(where: { $0.sourceId == sourceOriginId }) {
            let added = try applyAdditiveRefresh(playlist: existing, remoteTracks: tracks, resolvedSongs: resolvedSongs, originTitle: playlist.name)
            lastSummary = "\(playlist.name): +\(added) nuevas canciones (\(missing.count) sin coincidencia)"
            return playlists.playlist(id: existing.id) ?? existing
        }

        let created = try playlists.create(
            title: playlist.name,
            songs: resolvedSongs,
            sourceId: sourceOriginId,
            coverUrl: playlist.imageUrl,
            kind: "SPOTIFY"
        )
        saveOriginSnapshot(playlistId: created.id, trackIds: tracks.map(\.id), originTitle: playlist.name)
        lastSummary = "Importada \"\(playlist.name)\": \(resolvedSongs.count)/\(tracks.count) canciones"
        return created
    }

    /// Refreshes a linked Spotify playlist strictly additively (keeps user's edits/removals, appends unseen remote matches).
    public func refreshPlaylistAdditively(playlistId: String) async throws -> Int {
        guard let local = playlists.playlist(id: playlistId),
              let sourceId = local.sourceId,
              sourceId.hasPrefix("spotify:playlist:") else {
            return 0
        }
        let spId = String(sourceId.dropFirst("spotify:playlist:".count))
        let remoteTracks = try await client.playlistTracks(playlistId: spId)
        let origin = try? await db.dbQueue.read { try PlaylistOriginRecord.fetchOne($0, key: playlistId) }
        let previousSnapshot = Set((origin?.snapshot ?? "").split(separator: ",").map(String.init))
        let existingSongIds = Set(local.songs.map(\.videoId))

        isImporting = true
        progressDone = 0
        progressTotal = remoteTracks.count
        defer { isImporting = false }

        var toAdd: [Song] = []
        var missing: [SpotifyTrackItem] = []
        var matchedIds: [String] = []

        for track in remoteTracks {
            progressDone += 1
            if previousSnapshot.contains(track.id) {
                matchedIds.append(track.id)
                continue
            }
            if let song = await resolveTrack(track) {
                matchedIds.append(track.id)
                if !existingSongIds.contains(song.videoId) && !toAdd.contains(where: { $0.videoId == song.videoId }) {
                    toAdd.append(song)
                }
            } else {
                missing.append(track)
            }
        }
        unmatchedItems = missing
        if !toAdd.isEmpty {
            try playlists.addSongs(toAdd, to: playlistId)
        }
        let unionSnapshot = Array(previousSnapshot.union(matchedIds))
        saveOriginSnapshot(playlistId: playlistId, trackIds: unionSnapshot, originTitle: local.title)
        lastSummary = "Actualizada additivamente: +\(toAdd.count) nuevas (\(missing.count) sin coincidencia)"
        return toAdd.count
    }

    private func applyAdditiveRefresh(
        playlist: LocalPlaylist,
        remoteTracks: [SpotifyTrackItem],
        resolvedSongs: [Song],
        originTitle: String
    ) throws -> Int {
        let origin = try? db.dbQueue.read { try PlaylistOriginRecord.fetchOne($0, key: playlist.id) }
        let knownIds = Set((origin?.snapshot ?? "").split(separator: ",").map(String.init))
        let existingSongIds = Set(playlist.songs.map(\.videoId))
        var toAdd: [Song] = []
        for song in resolvedSongs where !existingSongIds.contains(song.videoId) && !toAdd.contains(where: { $0.videoId == song.videoId }) {
            toAdd.append(song)
        }
        if !toAdd.isEmpty {
            try playlists.addSongs(toAdd, to: playlist.id)
        }
        let mergedSnapshot = Array(knownIds.union(remoteTracks.map(\.id)))
        saveOriginSnapshot(playlistId: playlist.id, trackIds: mergedSnapshot, originTitle: originTitle)
        return toAdd.count
    }

    public func resolveTrack(_ track: SpotifyTrackItem) async -> Song? {
        if let cached = rememberedMatch(spotifyId: track.id) {
            return cached
        }
        let query = "\(track.title) \(track.artist)".trimmingCharacters(in: .whitespacesAndNewlines)
        guard let page = try? await ytm.searchPage(query: query, filter: .songs) else {
            saveMatch(spotifyId: track.id, song: nil)
            return nil
        }
        let candidates = page.rows.compactMap { row -> Song? in
            switch row {
            case .topTrack(let s), .track(let s): return s
            case .browse: return nil
            }
        }
        let target = TrackMatcher.Target(
            title: track.title,
            artist: track.artist,
            durationSec: track.durationMs > 0 ? track.durationMs / 1000 : nil,
            album: track.album
        )
        let picked = TrackMatcher.best(candidates: candidates, target: target) ?? candidates.first
        saveMatch(spotifyId: track.id, song: picked)
        return picked
    }

    public func searchManualCandidates(for track: SpotifyTrackItem) async -> [Song] {
        let query = "\(track.title) \(track.artist)".trimmingCharacters(in: .whitespacesAndNewlines)
        guard let page = try? await ytm.searchPage(query: query, filter: .songs) else { return [] }
        return page.rows.compactMap { row in
            switch row {
            case .topTrack(let s), .track(let s): return s
            case .browse: return nil
            }
        }
    }

    private func saveOriginSnapshot(playlistId: String, trackIds: [String], originTitle: String) {
        let rec = PlaylistOriginRecord(
            playlistId: playlistId,
            snapshot: trackIds.joined(separator: ","),
            syncedAt: Int64(Date().timeIntervalSince1970 * 1000),
            originTitle: originTitle
        )
        try? db.dbQueue.write { conn in
            try rec.save(conn)
        }
    }
}
