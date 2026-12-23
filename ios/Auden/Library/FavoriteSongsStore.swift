// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation
import SwiftUI

/// Persistent local & synced YouTube Music favorites store.
/// Saves full `Song` metadata in Application Support (`Auden/favorites.json`) so favorites
/// work offline or as guest and stay merged with YouTube Music liked songs when signed in.
@MainActor
public final class FavoriteSongsStore: ObservableObject {
    public static let shared = FavoriteSongsStore()
    private static let legacyDefaultsKey = "auden.favorites.videoIds"

    @Published public private(set) var songs: [Song] = []
    @Published public private(set) var ids: Set<String> = []

    private var legacyIds: Set<String> = []
    private let fileURL: URL
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    private let decoder = JSONDecoder()

    public init(fileURL: URL? = nil, defaults: UserDefaults = .standard) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = base.appendingPathComponent("Auden", isDirectory: true)
                .appendingPathComponent("favorites.json")
        }
        loadFromDisk()
        if fileURL == nil {
            migrateLegacyDefaults(defaults)
        }
        rebuildIds()
    }

    public func contains(_ videoId: String) -> Bool {
        ids.contains(videoId)
    }

    @discardableResult
    public func toggle(_ song: Song) -> Bool {
        let vid = song.videoId
        guard !vid.isEmpty else { return false }

        if let idx = songs.firstIndex(where: { $0.videoId == vid }) {
            songs.remove(at: idx)
            legacyIds.remove(vid)
            rebuildIds()
            persistToDisk()
            return false
        } else if legacyIds.contains(vid) {
            legacyIds.remove(vid)
            rebuildIds()
            persistToDisk()
            return false
        } else {
            songs.insert(song, at: 0)
            legacyIds.remove(vid)
            rebuildIds()
            persistToDisk()
            return true
        }
    }

    public func mergeSyncedLikes(_ remote: [Song]) {
        guard !remote.isEmpty else { return }
        var seen = Set<String>()
        var existingById: [String: Int] = [:]
        for (idx, s) in songs.enumerated() {
            if seen.insert(s.videoId).inserted {
                existingById[s.videoId] = idx
            }
        }

        var changed = false
        for item in remote where !item.videoId.isEmpty {
            legacyIds.remove(item.videoId)
            if let existingIdx = existingById[item.videoId] {
                let current = songs[existingIdx]
                if current.thumbnailUrl == nil && item.thumbnailUrl != nil {
                    songs[existingIdx] = item
                    changed = true
                }
            } else if seen.insert(item.videoId).inserted {
                songs.append(item)
                existingById[item.videoId] = songs.count - 1
                changed = true
            }
        }
        if changed {
            rebuildIds()
            persistToDisk()
        } else {
            rebuildIds()
        }
    }

    private func migrateLegacyDefaults(_ defaults: UserDefaults) {
        let legacy = defaults.stringArray(forKey: Self.legacyDefaultsKey) ?? []
        guard !legacy.isEmpty else { return }
        let known = Set(songs.map(\.videoId))
        for vid in legacy where !vid.isEmpty && !known.contains(vid) {
            legacyIds.insert(vid)
        }
    }

    private func rebuildIds() {
        var next = Set(songs.map(\.videoId))
        next.formUnion(legacyIds)
        ids = next
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? decoder.decode([Song].self, from: data) else {
            return
        }
        var seen = Set<String>()
        self.songs = decoded.filter { !$0.videoId.isEmpty && seen.insert($0.videoId).inserted }
    }

    private func persistToDisk() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try encoder.encode(songs)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            // Non-fatal persistence failure
        }
    }
}

public struct FavoriteArtist: Codable, Equatable, Identifiable, Hashable, Sendable {
    public let browseId: String
    public let name: String
    public let thumbnailUrl: String?
    public let addedAt: Date

    public var id: String { browseId }

    public init(browseId: String, name: String, thumbnailUrl: String?, addedAt: Date = Date()) {
        self.browseId = browseId
        self.name = name
        self.thumbnailUrl = thumbnailUrl
        self.addedAt = addedAt
    }
}

/// Persistent local favorite artists store (`Application Support/Auden/favorite_artists.json`).
/// Works seamlessly for guest, offline, and signed-in accounts.
@MainActor
public final class FavoriteArtistsStore: ObservableObject {
    public static let shared = FavoriteArtistsStore()

    @Published public private(set) var artists: [FavoriteArtist] = []
    @Published public private(set) var ids: Set<String> = []

    private let fileURL: URL
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    private let decoder = JSONDecoder()

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = base.appendingPathComponent("Auden", isDirectory: true)
                .appendingPathComponent("favorite_artists.json")
        }
        loadFromDisk()
        ids = Set(artists.map(\.browseId))
    }

    public func contains(_ browseId: String) -> Bool {
        ids.contains(browseId)
    }

    @discardableResult
    public func toggle(browseId: String, name: String, thumbnailUrl: String?) -> Bool {
        guard !browseId.isEmpty else { return false }
        if let idx = artists.firstIndex(where: { $0.browseId == browseId }) {
            artists.remove(at: idx)
            ids.remove(browseId)
            persistToDisk()
            return false
        }
        let item = FavoriteArtist(browseId: browseId, name: name, thumbnailUrl: thumbnailUrl)
        artists.insert(item, at: 0)
        ids.insert(browseId)
        persistToDisk()
        return true
    }

    public func remove(_ browseId: String) {
        guard let idx = artists.firstIndex(where: { $0.browseId == browseId }) else { return }
        artists.remove(at: idx)
        ids.remove(browseId)
        persistToDisk()
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? decoder.decode([FavoriteArtist].self, from: data) else {
            return
        }
        var seen = Set<String>()
        self.artists = decoded.filter { !$0.browseId.isEmpty && seen.insert($0.browseId).inserted }
    }

    private func persistToDisk() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try encoder.encode(artists)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            // Non-fatal persistence failure
        }
    }
}
