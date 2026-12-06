// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public enum PlaylistFileFormat: String, CaseIterable, Identifiable, Sendable {
    case m3u8 = "m3u8"
    case xspf = "xspf"
    case audenJson = "json"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .m3u8: return "M3U8 (.m3u8)"
        case .xspf: return "XSPF (.xspf)"
        case .audenJson: return "JSON de Auden (.json)"
        }
    }
}

public struct ImportedPlaylistDocument: Sendable {
    public let title: String
    public let songs: [Song]
}

private struct AudenPlaylistEnvelope: Codable {
    let format: String
    let version: Int
    let title: String
    let tracks: [AudenPlaylistTrack]

    struct AudenPlaylistTrack: Codable {
        let id: String?
        let title: String
        let artist: String
        let album: String?
        let durationSeconds: Int?
        let thumbnailUrl: String?
        let year: Int?
        let localPath: String?
    }
}

public enum PlaylistTransferIO {

    // MARK: - Export

    public static func exportM3U8(title: String, songs: [Song]) -> String {
        var lines = ["#EXTM3U", "#PLAYLIST:\(title.replacingOccurrences(of: "\n", with: " "))"]
        for s in songs {
            let secs = Int(s.durationMillis / 1000)
            let dur = secs > 0 ? secs : -1
            let artistTitle = s.artist.isEmpty ? s.title : "\(s.artist) - \(s.title)"
            lines.append("#EXTINF:\(dur),\(artistTitle.replacingOccurrences(of: "\n", with: " "))")
            if let album = s.albumName, !album.isEmpty {
                lines.append("#EXTALB:\(album.replacingOccurrences(of: "\n", with: " "))")
            }
            if let path = s.localPath, !path.isEmpty {
                lines.append(path)
            } else {
                lines.append("https://music.youtube.com/watch?v=\(s.videoId)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func exportXSPF(title: String, songs: [Song]) -> String {
        var xml = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<playlist version=\"1\" xmlns=\"http://xspf.org/ns/0/\">",
            "  <title>\(escapeXml(title))</title>",
            "  <trackList>"
        ]
        for s in songs {
            xml.append("    <track>")
            let loc = s.localPath.map { URL(fileURLWithPath: $0).absoluteString } ?? "https://music.youtube.com/watch?v=\(s.videoId)"
            xml.append("      <location>\(escapeXml(loc))</location>")
            xml.append("      <title>\(escapeXml(s.title))</title>")
            if !s.artist.isEmpty {
                xml.append("      <creator>\(escapeXml(s.artist))</creator>")
            }
            if let album = s.albumName, !album.isEmpty {
                xml.append("      <album>\(escapeXml(album))</album>")
            }
            if s.durationMillis > 0 {
                xml.append("      <duration>\(s.durationMillis)</duration>")
            }
            if let thumb = s.thumbnailUrl, !thumb.isEmpty {
                xml.append("      <image>\(escapeXml(thumb))</image>")
            }
            xml.append("    </track>")
        }
        xml.append("  </trackList>")
        xml.append("</playlist>")
        return xml.joined(separator: "\n") + "\n"
    }

    public static func exportAudenJSON(title: String, songs: [Song]) throws -> Data {
        let env = AudenPlaylistEnvelope(
            format: "bitchord-playlist",
            version: 1,
            title: title,
            tracks: songs.map {
                let isLocal = $0.localPath != nil || $0.localUri != nil
                let secs = Int($0.durationMillis / 1000)
                return AudenPlaylistEnvelope.AudenPlaylistTrack(
                    id: isLocal ? nil : $0.videoId,
                    title: $0.title,
                    artist: $0.artist,
                    album: $0.albumName,
                    durationSeconds: secs > 0 ? secs : nil,
                    thumbnailUrl: $0.thumbnailUrl,
                    year: nil,
                    localPath: $0.localPath
                )
            }
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(env)
    }

    public static func exportToFilesDirectory(playlist: LocalPlaylist, format: PlaylistFileFormat) throws -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = docs.appendingPathComponent("Auden/Playlists", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeTitle = playlist.title.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let fileUrl = dir.appendingPathComponent("\(safeTitle.isEmpty ? "Playlist" : safeTitle).\(format.rawValue)")

        switch format {
        case .m3u8:
            try exportM3U8(title: playlist.title, songs: playlist.songs).write(to: fileUrl, atomically: true, encoding: .utf8)
        case .xspf:
            try exportXSPF(title: playlist.title, songs: playlist.songs).write(to: fileUrl, atomically: true, encoding: .utf8)
        case .audenJson:
            try exportAudenJSON(title: playlist.title, songs: playlist.songs).write(to: fileUrl, options: .atomic)
        }
        return fileUrl
    }

    // MARK: - Import

    public static func parse(data: Data, suggestedName: String = "Playlist importada") throws -> ImportedPlaylistDocument {
        if let jsonDoc = parseAudenJSON(data: data) {
            return jsonDoc
        }
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<") && trimmed.localizedCaseInsensitiveContains("<playlist") {
            return try parseXSPF(data: data, fallbackTitle: suggestedName)
        }
        return parseM3U8(text, fallbackTitle: suggestedName)
    }

    public static func parseAudenJSON(data: Data) -> ImportedPlaylistDocument? {
        guard let env = try? JSONDecoder().decode(AudenPlaylistEnvelope.self, from: data),
              env.format == "bitchord-playlist" || !env.tracks.isEmpty else {
            return nil
        }
        let songs = env.tracks.enumerated().map { idx, t -> Song in
            let secs = t.durationSeconds ?? 0
            let durText = secs > 0 ? String(format: "%d:%02d", secs / 60, secs % 60) : nil
            return Song(
                videoId: t.id ?? "imp:\(abs(t.title.hashValue))_\(idx)",
                title: t.title,
                artist: t.artist,
                thumbnailUrl: t.thumbnailUrl,
                durationText: durText,
                albumName: t.album,
                localPath: t.localPath
            )
        }
        return ImportedPlaylistDocument(title: env.title, songs: songs)
    }

    public static func parseM3U8(_ text: String, fallbackTitle: String = "Playlist M3U8") -> ImportedPlaylistDocument {
        var title = fallbackTitle
        var pendingTitle: String?
        var pendingArtist: String = ""
        var pendingAlbum: String?
        var pendingDuration = 0
        var songs: [Song] = []

        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line == "#EXTM3U" { continue }
            if line.hasPrefix("#PLAYLIST:") {
                let name = String(line.dropFirst("#PLAYLIST:".count)).trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { title = name }
                continue
            }
            if line.hasPrefix("#EXTALB:") {
                pendingAlbum = String(line.dropFirst("#EXTALB:".count)).trimmingCharacters(in: .whitespaces)
                continue
            }
            if line.hasPrefix("#EXTINF:") {
                let body = String(line.dropFirst("#EXTINF:".count))
                let parts = body.split(separator: ",", maxSplits: 1)
                if let first = parts.first, let sec = Int(first.trimmingCharacters(in: .whitespaces)), sec > 0 {
                    pendingDuration = sec
                }
                if parts.count > 1 {
                    let meta = String(parts[1]).trimmingCharacters(in: .whitespaces)
                    if let dashRange = meta.range(of: " - ") {
                        pendingArtist = String(meta[..<dashRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                        pendingTitle = String(meta[dashRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                    } else {
                        pendingTitle = meta
                    }
                }
                continue
            }
            if line.hasPrefix("#") { continue }

            let ytId = YoutubeIdInName.extract(from: line)
            let isUrl = line.hasPrefix("http://") || line.hasPrefix("https://")
            let fallbackName = URL(fileURLWithPath: line).deletingPathExtension().lastPathComponent
            let songTitle = (pendingTitle?.isEmpty == false ? pendingTitle! : fallbackName)
            let id = ytId ?? "m3u8:\(abs(line.hashValue))_\(songs.count)"
            let durText = pendingDuration > 0 ? String(format: "%d:%02d", pendingDuration / 60, pendingDuration % 60) : nil
            songs.append(Song(
                videoId: id,
                title: songTitle,
                artist: pendingArtist.isEmpty ? "Desconocido" : pendingArtist,
                durationText: durText,
                albumName: pendingAlbum,
                localPath: (!isUrl && ytId == nil) ? line : nil
            ))
            pendingTitle = nil
            pendingArtist = ""
            pendingAlbum = nil
            pendingDuration = 0
        }
        return ImportedPlaylistDocument(title: title, songs: songs)
    }

    public static func parseXSPF(data: Data, fallbackTitle: String = "Playlist XSPF") throws -> ImportedPlaylistDocument {
        let delegate = XspfParserDelegate(fallbackTitle: fallbackTitle)
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else {
            throw NSError(domain: "Auden.PlaylistTransferIO", code: 1, userInfo: [NSLocalizedDescriptionKey: "Archivo XSPF inválido"])
        }
        return ImportedPlaylistDocument(title: delegate.playlistTitle, songs: delegate.songs)
    }

    private static func escapeXml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}

private final class XspfParserDelegate: NSObject, XMLParserDelegate {
    var playlistTitle: String
    var songs: [Song] = []

    private var insideTrack = false
    private var currentElement = ""
    private var textBuffer = ""
    private var location = ""
    private var title = ""
    private var creator = ""
    private var album = ""
    private var durationMs = 0
    private var image = ""

    init(fallbackTitle: String) {
        self.playlistTitle = fallbackTitle
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        currentElement = elementName.lowercased()
        textBuffer = ""
        if currentElement == "track" {
            insideTrack = true
            location = ""; title = ""; creator = ""; album = ""; durationMs = 0; image = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let el = elementName.lowercased()
        let val = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !insideTrack {
            if el == "title" && !val.isEmpty { playlistTitle = val }
            return
        }
        switch el {
        case "location": location = val
        case "title": title = val
        case "creator": creator = val
        case "album": album = val
        case "duration": durationMs = Int(val) ?? 0
        case "image": image = val
        case "track":
            insideTrack = false
            let ytId = YoutubeIdInName.extract(from: location)
            let songTitle = title.isEmpty ? URL(string: location)?.deletingPathExtension().lastPathComponent ?? "Sin título" : title
            let id = ytId ?? "xspf:\(abs((songTitle + location).hashValue))_\(songs.count)"
            let localPath = location.hasPrefix("file://") ? URL(string: location)?.path : nil
            let secs = durationMs / 1000
            let durText = secs > 0 ? String(format: "%d:%02d", secs / 60, secs % 60) : nil
            songs.append(Song(
                videoId: id,
                title: songTitle,
                artist: creator.isEmpty ? "Desconocido" : creator,
                thumbnailUrl: image.isEmpty ? nil : image,
                durationText: durText,
                albumName: album.isEmpty ? nil : album,
                localPath: localPath
            ))
        default: break
        }
    }
}
