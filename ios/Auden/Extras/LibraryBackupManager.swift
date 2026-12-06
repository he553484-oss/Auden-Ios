// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation
import GRDB

public struct AudenBackupLibraryData: Codable, Sendable {
    public let tracks: [TrackRecord]
    public let playlists: [PlaylistRecord]
    public let playlistOrigins: [PlaylistOriginRecord]
    public let playlistEntries: [PlaylistEntryRecord]
    public let lyricsVariants: [LyricsVariantRecord]
    public let lyricsPrefs: [SongLyricsPrefRecord]
    public let spotifyMatches: [SpotifyMatchRecord]
    public let followedArtists: [FollowedArtistRecord]
    public let playEvents: [PlayEventRecord]
}

public struct AudenBackupDownloadSettings: Codable, Sendable {
    public let folderTemplate: String
    public let maxConcurrency: Int
    public let wifiOnly: Bool
    public let saveCoverJpg: Bool
    public let saveLyricsSidecar: Bool
    public let remuxWithAVFoundation: Bool
    public let maxKbps: Int
}

public struct AudenBackupSettings: Codable, Sendable {
    public let themeMode: String
    public let accentId: String
    public let pureBlack: Bool
    public let listenTogetherNickname: String
    public let listenTogetherCustomServer: String
    public let downloadSettings: AudenBackupDownloadSettings
    public let scrobbleSettings: ScrobbleSettings
}

public struct AudenBackupFile: Codable, Sendable {
    public let app: String
    public let version: Int
    public let exportedAt: String
    public let library: AudenBackupLibraryData
    public let settings: AudenBackupSettings
}

public struct AudenBackupSummary: Sendable {
    public let tracks: Int
    public let playlists: Int
    public let playEvents: Int
}

public enum LibraryBackupManager {
    public static let appTag = "Auden"
    public static let legacyAppTag = "BitChord"
    public static let schemaVersion = 1

    @MainActor
    public static func exportBackup(db: AudenDb? = nil) throws -> Data {
        let database = db ?? AudenDb.shared
        let lib = try database.dbQueue.read { conn in
            AudenBackupLibraryData(
                tracks: try TrackRecord.fetchAll(conn),
                playlists: try PlaylistRecord.fetchAll(conn),
                playlistOrigins: try PlaylistOriginRecord.fetchAll(conn),
                playlistEntries: try PlaylistEntryRecord.fetchAll(conn),
                lyricsVariants: try LyricsVariantRecord.fetchAll(conn),
                lyricsPrefs: try SongLyricsPrefRecord.fetchAll(conn),
                spotifyMatches: try SpotifyMatchRecord.fetchAll(conn),
                followedArtists: try FollowedArtistRecord.fetchAll(conn),
                playEvents: try PlayEventRecord.fetchAll(conn)
            )
        }
        let defaults = UserDefaults.standard
        let dl = DownloadSettings.shared
        let settings = AudenBackupSettings(
            themeMode: defaults.string(forKey: "auden.theme.mode") ?? "system",
            accentId: defaults.string(forKey: "auden.theme.accent") ?? "crimson",
            pureBlack: defaults.bool(forKey: "auden.theme.pureBlack"),
            listenTogetherNickname: defaults.string(forKey: ListenTogetherClient.nicknameKey) ?? "",
            listenTogetherCustomServer: defaults.string(forKey: ListenTogetherClient.customServerKey) ?? "",
            downloadSettings: AudenBackupDownloadSettings(
                folderTemplate: dl.folderTemplate,
                maxConcurrency: dl.maxConcurrency,
                wifiOnly: dl.wifiOnly,
                saveCoverJpg: dl.saveCoverJpg,
                saveLyricsSidecar: dl.saveLyricsSidecar,
                remuxWithAVFoundation: dl.remuxWithAVFoundation,
                maxKbps: dl.maxKbps
            ),
            scrobbleSettings: ScrobblingService.shared.settings
        )
        let formatter = ISO8601DateFormatter()
        let file = AudenBackupFile(
            app: appTag,
            version: schemaVersion,
            exportedAt: formatter.string(from: Date()),
            library: lib,
            settings: settings
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(file)
    }

    @MainActor
    public static func exportToFilesDirectory(db: AudenDb? = nil) throws -> URL {
        let data = try exportBackup(db: db)
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = docs.appendingPathComponent("Auden/Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = dir.appendingPathComponent("Auden-Backup-\(stamp).json")
        try data.write(to: url, options: .atomic)
        return url
    }

    @MainActor
    public static func restoreBackup(data: Data, db: AudenDb? = nil) throws -> AudenBackupSummary {
        let decoded: AudenBackupFile
        do {
            decoded = try JSONDecoder().decode(AudenBackupFile.self, from: data)
        } catch {
            throw NSError(domain: "Auden.Backup", code: 1, userInfo: [NSLocalizedDescriptionKey: "El archivo no es una copia válida de Auden."])
        }
        guard decoded.app == appTag || decoded.app == legacyAppTag else {
            throw NSError(domain: "Auden.Backup", code: 2, userInfo: [NSLocalizedDescriptionKey: "Esta copia pertenece a otra aplicación."])
        }
        guard decoded.version <= schemaVersion else {
            throw NSError(domain: "Auden.Backup", code: 3, userInfo: [NSLocalizedDescriptionKey: "Esta copia requiere una versión más reciente de Auden."])
        }

        let database = db ?? AudenDb.shared
        let lib = decoded.library
        try database.dbQueue.write { conn in
            try PlayEventRecord.deleteAll(conn)
            try PlaylistEntryRecord.deleteAll(conn)
            try PlaylistOriginRecord.deleteAll(conn)
            try PlaylistRecord.deleteAll(conn)
            try LyricsVariantRecord.deleteAll(conn)
            try SongLyricsPrefRecord.deleteAll(conn)
            try SpotifyMatchRecord.deleteAll(conn)
            try FollowedArtistRecord.deleteAll(conn)
            try TrackRecord.deleteAll(conn)

            for var item in lib.tracks { try item.insert(conn) }
            for var item in lib.playlists { try item.insert(conn) }
            for item in lib.playlistOrigins { try item.insert(conn) }
            for var item in lib.playlistEntries { try item.insert(conn) }
            for item in lib.lyricsVariants { try item.insert(conn) }
            for item in lib.lyricsPrefs { try item.insert(conn) }
            for item in lib.spotifyMatches { try item.insert(conn) }
            for item in lib.followedArtists { try item.insert(conn) }
            for var item in lib.playEvents { try item.insert(conn) }
        }

        let defaults = UserDefaults.standard
        defaults.set(decoded.settings.themeMode, forKey: "auden.theme.mode")
        defaults.set(decoded.settings.accentId, forKey: "auden.theme.accent")
        defaults.set(decoded.settings.pureBlack, forKey: "auden.theme.pureBlack")
        defaults.set(decoded.settings.listenTogetherNickname, forKey: ListenTogetherClient.nicknameKey)
        defaults.set(decoded.settings.listenTogetherCustomServer, forKey: ListenTogetherClient.customServerKey)

        let dl = DownloadSettings.shared
        let savedDl = decoded.settings.downloadSettings
        dl.folderTemplate = savedDl.folderTemplate
        dl.maxConcurrency = savedDl.maxConcurrency
        dl.wifiOnly = savedDl.wifiOnly
        dl.saveCoverJpg = savedDl.saveCoverJpg
        dl.saveLyricsSidecar = savedDl.saveLyricsSidecar
        dl.remuxWithAVFoundation = savedDl.remuxWithAVFoundation
        dl.maxKbps = savedDl.maxKbps

        ScrobblingService.shared.updateSettings(decoded.settings.scrobbleSettings)
        LocalPlaylistsStore.shared.reload()

        return AudenBackupSummary(
            tracks: lib.tracks.count,
            playlists: lib.playlists.count,
            playEvents: lib.playEvents.count
        )
    }
}
