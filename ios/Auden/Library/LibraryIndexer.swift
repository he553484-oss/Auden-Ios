// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import AVFoundation
import Foundation
import GRDB
import MediaPlayer
import SwiftUI
import UIKit
import UniformTypeIdentifiers

public enum IndexerState: Equatable, Sendable {
    case idle
    case scanning
    case done(added: Int, changed: Int, removed: Int)
    case failed(String)
}

public enum LocalLibrarySort: String, CaseIterable, Identifiable, Sendable {
    case recentlyAdded
    case title
    case artist
    case album

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .recentlyAdded: return "Reciente"
        case .title: return "Título"
        case .artist: return "Artista"
        case .album: return "Álbum"
        }
    }
}

public struct GenreGroup: Identifiable, Hashable, Sendable {
    public var id: String { name }
    public let name: String
    public let tracks: [TrackRecord]
}

public struct FolderGroup: Identifiable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public let displayName: String
    public let tracks: [TrackRecord]
}

/// Incremental on-device library indexer replacing Android MediaStore with:
/// - `MPMediaLibrary` (non-DRM device music with `assetURL`)
/// - `Documents/Auden/` + user-picked folders/files via `UIDocumentPickerViewController`
@MainActor
public final class LibraryIndexer: ObservableObject {
    public static let shared = LibraryIndexer()

    @Published public private(set) var state: IndexerState = .idle
    @Published public private(set) var tracks: [TrackRecord] = []
    @Published public private(set) var importedFolderNames: [String] = []
    @Published public private(set) var mediaPermissionStatus: MPMediaLibraryAuthorizationStatus = MPMediaLibrary.authorizationStatus()

    private static let audioExtensions: Set<String> = [
        "mp3", "m4a", "mp4", "flac", "aac", "wav", "aiff", "aif", "caf", "alac", "ogg", "opus"
    ]
    private static let minDurationMs: Int64 = 15_000
    private static let bookmarksKey = "auden.library.folderBookmarks"

    private let db: AudenDb
    private let coverCacheDir: URL
    private let documentsRoot: URL
    private var isSyncing = false

    public init(db: AudenDb = .shared) {
        self.db = db
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.coverCacheDir = caches.appendingPathComponent("LocalTrackCovers", isDirectory: true)
        try? FileManager.default.createDirectory(at: coverCacheDir, withIntermediateDirectories: true)

        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.documentsRoot = docs.appendingPathComponent("Auden", isDirectory: true)
        try? FileManager.default.createDirectory(at: documentsRoot, withIntermediateDirectories: true)

        reloadFromDb()
        refreshBookmarkNames()
    }

    public var genres: [GenreGroup] {
        let grouped = Dictionary(grouping: tracks) { track in
            let g = track.genre?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return g.isEmpty ? "Sin género" : g
        }
        return grouped
            .map { GenreGroup(name: $0.key, tracks: $0.value.sorted { $0.title < $1.title }) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public var folders: [FolderGroup] {
        let grouped = Dictionary(grouping: tracks) { track in
            let f = track.folder?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return f.isEmpty ? "Biblioteca del iPhone" : f
        }
        return grouped
            .map { key, list in
                let display = (key as NSString).lastPathComponent.isEmpty ? key : (key as NSString).lastPathComponent
                return FolderGroup(
                    path: key,
                    displayName: display,
                    tracks: list.sorted { ($0.trackNumber ?? 999, $0.title) < ($1.trackNumber ?? 999, $1.title) }
                )
            }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    public func sortedTracks(_ sort: LocalLibrarySort) -> [TrackRecord] {
        switch sort {
        case .recentlyAdded:
            return tracks.sorted { $0.addedAt > $1.addedAt }
        case .title:
            return tracks.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .artist:
            return tracks.sorted { $0.artist.localizedCaseInsensitiveCompare($1.artist) == .orderedAscending }
        case .album:
            return tracks.sorted { ($0.album ?? "").localizedCaseInsensitiveCompare($1.album ?? "") == .orderedAscending }
        }
    }

    public func reloadFromDb() {
        tracks = (try? db.allLocalTracks()) ?? []
    }

    public func requestMediaPermissionAndSync() async {
        let current = MPMediaLibrary.authorizationStatus()
        if current == .notDetermined {
            let status = await MPMediaLibrary.requestAuthorization()
            mediaPermissionStatus = status
        } else {
            mediaPermissionStatus = current
        }
        await sync()
    }

    public func addDocumentURLs(_ urls: [URL]) async {
        var bookmarks = Self.loadBookmarks()
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }

            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)

            if isDir.boolValue {
                if let bookmark = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) {
                    bookmarks[url.path] = bookmark
                }
            } else {
                // Copy picked individual audio file into Documents/Auden/Imported so it remains directly playable & visible in Files.
                let importedDir = documentsRoot.appendingPathComponent("Importados", isDirectory: true)
                try? FileManager.default.createDirectory(at: importedDir, withIntermediateDirectories: true)
                let dest = importedDir.appendingPathComponent(url.lastPathComponent)
                if !FileManager.default.fileExists(atPath: dest.path) {
                    try? FileManager.default.copyItem(at: url, to: dest)
                }
            }
        }
        Self.saveBookmarks(bookmarks)
        refreshBookmarkNames()
        await sync()
    }

    public func removeImportedFolder(atPath path: String) async {
        var bookmarks = Self.loadBookmarks()
        bookmarks.removeValue(forKey: path)
        Self.saveBookmarks(bookmarks)
        refreshBookmarkNames()
        await sync()
    }

    /// Resolves and starts security-scoped access to the picked folder bookmark containing `fileURL`, if any.
    /// Caller must call `stopAccessingSecurityScopedResource()` on the returned URL when finished.
    public static func beginAccessingSecurityScopedFolder(containing fileURL: URL) -> URL? {
        let targetPath = fileURL.standardizedFileURL.path
        var bookmarks = loadBookmarks()
        for (storedPath, data) in bookmarks {
            var isStale = false
            guard let folderURL = try? URL(
                resolvingBookmarkData: data,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) else {
                continue
            }
            let folderPath = folderURL.standardizedFileURL.path
            if targetPath == folderPath || targetPath.hasPrefix(folderPath + "/") {
                let ok = folderURL.startAccessingSecurityScopedResource()
                if isStale, ok,
                   let refreshed = try? folderURL.bookmarkData(
                       options: .minimalBookmark,
                       includingResourceValuesForKeys: nil,
                       relativeTo: nil
                   ) {
                    bookmarks[storedPath] = refreshed
                    saveBookmarks(bookmarks)
                }
                return ok ? folderURL : nil
            }
        }
        return nil
    }

    public func sync() async {
        guard !isSyncing else { return }
        isSyncing = true
        state = .scanning
        defer { isSyncing = false }

        do {
            let scanned = await scanAllSources()
            let diff = try reconcile(scanned: scanned, in: db)
            reloadFromDb()
            state = .done(added: diff.added, changed: diff.changed, removed: diff.removed)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    // MARK: - Scanning

    private func scanAllSources() async -> [ScannedLocalFile] {
        var collected: [ScannedLocalFile] = []

        // 1. Documents/Auden (and any subdirectories like Downloads / Importados)
        collected.append(contentsOf: await scanDirectory(documentsRoot, rootLabel: "Auden"))

        // 2. User-picked external folders via security-scoped bookmarks
        for (_, data) in Self.loadBookmarks() {
            var stale = false
            if let folderURL = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale) {
                let accessed = folderURL.startAccessingSecurityScopedResource()
                defer { if accessed { folderURL.stopAccessingSecurityScopedResource() } }
                let label = folderURL.lastPathComponent
                collected.append(contentsOf: await scanDirectory(folderURL, rootLabel: label))
            }
        }

        // 3. MPMediaLibrary (Apple Music / synced device local library)
        if MPMediaLibrary.authorizationStatus() == .authorized {
            collected.append(contentsOf: scanMediaLibrary())
        }

        return collected
    }

    private func scanDirectory(_ directory: URL, rootLabel: String) async -> [ScannedLocalFile] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var urls: [URL] = []
        while let fileURL = enumerator.nextObject() as? URL {
            let ext = fileURL.pathExtension.lowercased()
            guard Self.audioExtensions.contains(ext) else { continue }
            urls.append(fileURL)
        }

        var results: [ScannedLocalFile] = []
        for fileURL in urls {
            if let scanned = await extractFileMetadata(url: fileURL, baseDir: directory, rootLabel: rootLabel) {
                results.append(scanned)
            }
        }
        return results
    }

    private func extractFileMetadata(url: URL, baseDir: URL, rootLabel: String) async -> ScannedLocalFile? {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let sizeBytes = Int64(values?.fileSize ?? 0)
        let modifiedMs = Int64((values?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)

        let asset = AVURLAsset(url: url)
        let durationSec = (try? await asset.load(.duration).seconds) ?? 0
        let durationMs = durationSec.isFinite ? Int64(durationSec * 1000) : 0
        if durationMs > 0 && durationMs < Self.minDurationMs {
            return nil
        }

        let metadata = (try? await asset.load(.commonMetadata)) ?? []
        let allMetadata = (try? await asset.load(.metadata)) ?? []

        var title: String?
        var artist: String?
        var album: String?
        var albumArtist: String?
        var genre: String?
        var trackNumber: Int?
        var discNumber: Int?
        var year: Int?
        var artworkData: Data?

        for item in metadata {
            guard let key = item.commonKey else { continue }
            switch key {
            case .commonKeyTitle:
                title = try? await item.load(.stringValue)
            case .commonKeyArtist:
                artist = try? await item.load(.stringValue)
            case .commonKeyAlbumName:
                album = try? await item.load(.stringValue)
            case .commonKeyArtwork:
                artworkData = try? await item.load(.dataValue)
            case .commonKeyType:
                if genre == nil { genre = try? await item.load(.stringValue) }
            default:
                break
            }
        }

        for item in allMetadata {
            let identifier = item.identifier?.rawValue.lowercased() ?? ""
            if identifier.contains("genre") || identifier.contains("tcon") || identifier.contains("©gen") {
                if genre == nil { genre = try? await item.load(.stringValue) }
            } else if identifier.contains("albumartist") || identifier.contains("tpe2") || identifier.contains("aart") {
                if albumArtist == nil { albumArtist = try? await item.load(.stringValue) }
            } else if identifier.contains("trkn") || identifier.contains("trck") {
                if trackNumber == nil, let numStr = try? await item.load(.stringValue) {
                    trackNumber = Int(numStr.split(separator: "/").first ?? "")
                }
            } else if identifier.contains("disk") || identifier.contains("tpos") {
                if discNumber == nil, let numStr = try? await item.load(.stringValue) {
                    discNumber = Int(numStr.split(separator: "/").first ?? "")
                }
            } else if identifier.contains("year") || identifier.contains("©day") || identifier.contains("tdrc") {
                if year == nil, let yrStr = try? await item.load(.stringValue) {
                    year = Int(yrStr.prefix(4))
                }
            }
        }

        let fileName = url.deletingPathExtension().lastPathComponent
        let resolvedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? fileName
        let resolvedArtist = artist?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Artista desconocido"

        // Relative folder display
        let parentPath = url.deletingLastPathComponent().path
        let relFolder: String
        if parentPath == baseDir.path {
            relFolder = rootLabel
        } else if parentPath.hasPrefix(baseDir.path) {
            let suffix = String(parentPath.dropFirst(baseDir.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            relFolder = suffix.isEmpty ? rootLabel : "\(rootLabel)/\(suffix)"
        } else {
            relFolder = rootLabel
        }

        var coverURLString: String?
        if let artworkData, let coverFile = saveCoverToCache(data: artworkData, key: url.path) {
            coverURLString = coverFile.absoluteString
        } else {
            let sidecarCover = url.deletingLastPathComponent().appendingPathComponent("cover.jpg")
            if FileManager.default.fileExists(atPath: sidecarCover.path) {
                coverURLString = sidecarCover.absoluteString
            }
        }

        let inferredVideoId = YoutubeIdInName.extract(from: url.lastPathComponent)

        return ScannedLocalFile(
            localUri: url.absoluteString,
            path: url.path,
            title: resolvedTitle,
            artist: resolvedArtist,
            album: album?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            albumArtist: albumArtist?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            genre: genre?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            thumbnailUrl: coverURLString,
            durationMs: durationMs > 0 ? durationMs : nil,
            trackNumber: trackNumber,
            discNumber: discNumber,
            year: year,
            folder: relFolder,
            sizeBytes: sizeBytes,
            modifiedAt: modifiedMs,
            inferredVideoId: inferredVideoId
        )
    }

    private func scanMediaLibrary() -> [ScannedLocalFile] {
        let query = MPMediaQuery.songs()
        guard let items = query.items else { return [] }
        var out: [ScannedLocalFile] = []

        for item in items {
            guard !item.isCloudItem, !item.hasProtectedAsset, let assetURL = item.assetURL else {
                continue
            }
            let durationMs = Int64(item.playbackDuration * 1000)
            if durationMs > 0 && durationMs < Self.minDurationMs { continue }

            let uri = assetURL.absoluteString
            var coverURLString: String?
            if let artwork = item.artwork,
               let image = artwork.image(at: CGSize(width: 480, height: 480)),
               let jpgData = image.jpegData(compressionQuality: 0.85),
               let coverFile = saveCoverToCache(data: jpgData, key: "mp_\(item.persistentID)") {
                coverURLString = coverFile.absoluteString
            }

            let title = item.title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Sin título"
            let artist = item.artist?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Artista desconocido"
            let year = item.releaseDate.map { Calendar.current.component(.year, from: $0) }

            out.append(ScannedLocalFile(
                localUri: uri,
                path: nil,
                title: title,
                artist: artist,
                album: item.albumTitle?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                albumArtist: item.albumArtist?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                genre: item.genre?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                thumbnailUrl: coverURLString,
                durationMs: durationMs > 0 ? durationMs : nil,
                trackNumber: item.albumTrackNumber > 0 ? item.albumTrackNumber : nil,
                discNumber: item.discNumber > 0 ? item.discNumber : nil,
                year: year,
                folder: "Biblioteca del iPhone",
                sizeBytes: nil,
                modifiedAt: nil,
                inferredVideoId: nil
            ))
        }
        return out
    }

    // MARK: - Incremental Reconciliation (Testable Pure DB Step)

    public struct ScannedLocalFile: Sendable {
        public let localUri: String
        public let path: String?
        public let title: String
        public let artist: String
        public let album: String?
        public let albumArtist: String?
        public let genre: String?
        public let thumbnailUrl: String?
        public let durationMs: Int64?
        public let trackNumber: Int?
        public let discNumber: Int?
        public let year: Int?
        public let folder: String?
        public let sizeBytes: Int64?
        public let modifiedAt: Int64?
        public let inferredVideoId: String?

        public init(
            localUri: String,
            path: String? = nil,
            title: String,
            artist: String,
            album: String? = nil,
            albumArtist: String? = nil,
            genre: String? = nil,
            thumbnailUrl: String? = nil,
            durationMs: Int64? = nil,
            trackNumber: Int? = nil,
            discNumber: Int? = nil,
            year: Int? = nil,
            folder: String? = nil,
            sizeBytes: Int64? = nil,
            modifiedAt: Int64? = nil,
            inferredVideoId: String? = nil
        ) {
            self.localUri = localUri
            self.path = path
            self.title = title
            self.artist = artist
            self.album = album
            self.albumArtist = albumArtist
            self.genre = genre
            self.thumbnailUrl = thumbnailUrl
            self.durationMs = durationMs
            self.trackNumber = trackNumber
            self.discNumber = discNumber
            self.year = year
            self.folder = folder
            self.sizeBytes = sizeBytes
            self.modifiedAt = modifiedAt
            self.inferredVideoId = inferredVideoId
        }
    }

    nonisolated public static func reconcile(scanned: [ScannedLocalFile], in database: AudenDb) throws -> (added: Int, changed: Int, removed: Int) {
        var added = 0
        var changed = 0
        var removed = 0

        try database.dbQueue.write { db in
            let knownRows = try TrackRecord.filter(Column("localUri") != nil).fetchAll(db)
            let knownByUri = Dictionary(uniqueKeysWithValues: knownRows.compactMap { row in
                row.localUri.map { ($0, row) }
            })
            let listedUris = Set(scanned.map(\.localUri))

            for item in scanned {
                if var existing = knownByUri[item.localUri] {
                    let dirty = existing.modifiedAt != item.modifiedAt
                        || existing.sizeBytes != item.sizeBytes
                        || existing.path != item.path
                        || existing.title != item.title
                        || existing.genre != item.genre
                    if dirty {
                        existing.path = item.path
                        existing.title = item.title
                        existing.artist = item.artist
                        existing.album = item.album
                        existing.albumArtist = item.albumArtist
                        existing.genre = item.genre
                        existing.thumbnailUrl = existing.thumbnailUrl ?? item.thumbnailUrl
                        existing.durationMs = item.durationMs
                        existing.trackNumber = item.trackNumber
                        existing.discNumber = item.discNumber
                        existing.year = item.year
                        existing.folder = item.folder
                        existing.sizeBytes = item.sizeBytes
                        existing.modifiedAt = item.modifiedAt
                        try existing.update(db)
                        changed += 1
                    }
                } else {
                    // Link with existing streaming track if filename holds videoId and wasn't unlinked
                    if let vid = item.inferredVideoId,
                       try UnlinkedPairRecord.filter(Column("videoId") == vid && Column("localUri") == item.localUri).fetchCount(db) == 0,
                       var streamRow = try TrackRecord.filter(Column("videoId") == vid && Column("localUri") == nil).fetchOne(db) {
                        streamRow.localUri = item.localUri
                        streamRow.path = item.path
                        streamRow.folder = item.folder
                        streamRow.sizeBytes = item.sizeBytes
                        streamRow.modifiedAt = item.modifiedAt
                        streamRow.genre = streamRow.genre ?? item.genre
                        streamRow.identStatus = IdentStatus.matched
                        streamRow.identSource = IdentSource.fileName
                        streamRow.identifiedAt = Int64(Date().timeIntervalSince1970 * 1000)
                        try streamRow.update(db)
                    } else {
                        var fresh = TrackRecord(
                            videoId: nil,
                            localUri: item.localUri,
                            path: item.path,
                            title: item.title,
                            artist: item.artist,
                            album: item.album,
                            thumbnailUrl: item.thumbnailUrl,
                            durationMs: item.durationMs,
                            trackNumber: item.trackNumber,
                            discNumber: item.discNumber,
                            albumArtist: item.albumArtist,
                            genre: item.genre,
                            year: item.year,
                            folder: item.folder,
                            sizeBytes: item.sizeBytes,
                            modifiedAt: item.modifiedAt,
                            origin: TrackOrigin.local
                        )
                        try fresh.insert(db)
                    }
                    added += 1
                }
            }

            let gone = knownRows.filter { row in
                guard let uri = row.localUri else { return false }
                return !listedUris.contains(uri)
            }
            for var row in gone {
                if let vid = row.videoId, !vid.isEmpty {
                    // Detach local file while keeping streaming/playlist references intact
                    row.localUri = nil
                    row.path = nil
                    row.folder = nil
                    try row.update(db)
                } else {
                    try row.delete(db)
                }
                removed += 1
            }
        }

        return (added, changed, removed)
    }

    private func reconcile(scanned: [ScannedLocalFile], in database: AudenDb) throws -> (added: Int, changed: Int, removed: Int) {
        try Self.reconcile(scanned: scanned, in: database)
    }

    // MARK: - Helpers & Bookmarks

    private func saveCoverToCache(data: Data, key: String) -> URL? {
        let hash = String(key.hashValue, radix: 16, uppercase: false)
        let target = coverCacheDir.appendingPathComponent("\(hash).jpg")
        if FileManager.default.fileExists(atPath: target.path) { return target }
        guard (try? data.write(to: target, options: .atomic)) != nil else { return nil }
        return target
    }

    private func refreshBookmarkNames() {
        let bookmarks = Self.loadBookmarks()
        importedFolderNames = bookmarks.keys.map { ($0 as NSString).lastPathComponent }.sorted()
    }

    private static func loadBookmarks() -> [String: Data] {
        UserDefaults.standard.dictionary(forKey: bookmarksKey) as? [String: Data] ?? [:]
    }

    private static func saveBookmarks(_ map: [String: Data]) {
        UserDefaults.standard.set(map, forKey: bookmarksKey)
    }
}

public struct DocumentPickerSheet: UIViewControllerRepresentable {
    public let allowFolders: Bool
    public let onPicked: ([URL]) -> Void

    public init(allowFolders: Bool, onPicked: @escaping ([URL]) -> Void) {
        self.allowFolders = allowFolders
        self.onPicked = onPicked
    }

    public func makeCoordinator() -> Coordinator { Coordinator(onPicked: onPicked) }

    public func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let types: [UTType] = allowFolders ? [.folder] : [.audio, .mp3, .mpeg4Audio, .wav, .aiff]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
        picker.allowsMultipleSelection = !allowFolders
        picker.delegate = context.coordinator
        return picker
    }

    public func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    public final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPicked: ([URL]) -> Void
        init(onPicked: @escaping ([URL]) -> Void) { self.onPicked = onPicked }
        public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPicked(urls)
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
