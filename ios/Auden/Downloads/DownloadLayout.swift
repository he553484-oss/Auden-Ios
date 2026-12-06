// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

/// Resolves relative file paths inside `Documents/Auden/Downloads` from folder templates.
/// Ported from `app/src/main/java/com/music/bitchord/download/DownloadLayout.kt`.
public enum DownloadLayout {
    public static let defaultTemplate = "{albumArtist}/{album}/{track} - {title}"
    public static let flatTemplate = "{artist} - {title}"
    public static let presets = [
        defaultTemplate,
        "{album}/{track} - {title}",
        flatTemplate
    ]

    public static let singlesFolder = "Singles"
    public static let unknownArtist = "Unknown Artist"
    private static let maxSegment = 100
    private static let maxName = 200
    private static let allowedTokens: Set<String> = [
        "title", "artist", "albumArtist", "album", "year", "track", "disc", "videoId"
    ]
    private static let tokenRegex = try! NSRegularExpression(pattern: #"\{(\w+)\}"#)
    private static let illegalRegex = try! NSRegularExpression(pattern: #"[\\:*?"<>|\x00-\x1F]"#)

    public struct Info: Equatable, Sendable {
        public let title: String
        public let artist: String
        public let album: String?
        public let albumArtist: String?
        public let year: Int?
        public let track: Int?
        public let disc: Int?
        public let videoId: String

        public init(
            title: String,
            artist: String,
            album: String? = nil,
            albumArtist: String? = nil,
            year: Int? = nil,
            track: Int? = nil,
            disc: Int? = nil,
            videoId: String = ""
        ) {
            self.title = title
            self.artist = artist
            self.album = album
            self.albumArtist = albumArtist
            self.year = year
            self.track = track
            self.disc = disc
            self.videoId = videoId
        }
    }

    public static func isValid(template: String) -> Bool {
        let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.hasSuffix("/"),
              !trimmed.contains("..") else { return false }
        guard trimmed.contains("{title}") || trimmed.contains("{videoId}") else { return false }
        let ns = trimmed as NSString
        let matches = tokenRegex.matches(in: trimmed, range: NSRange(location: 0, length: ns.length))
        return matches.allSatisfy { m in
            allowedTokens.contains(ns.substring(with: m.range(at: 1)))
        }
    }

    public static func relativeName(template: String, info: Info, extension ext: String) -> String {
        let useTemplate = isValid(template: template) ? template : defaultTemplate
        let cleanArtist = info.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedArtist = cleanArtist.isEmpty ? unknownArtist : cleanArtist
        let resolvedAlbumArtist = (info.albumArtist?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? resolvedArtist
        let resolvedAlbum = (info.album?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? singlesFolder
        let resolvedTitle = info.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? info.videoId : info.title

        let values: [String: String] = [
            "title": resolvedTitle,
            "artist": resolvedArtist,
            "albumArtist": resolvedAlbumArtist,
            "album": resolvedAlbum,
            "year": info.year.map { "\($0)" } ?? "",
            "track": padTwo($0Int: info.track),
            "disc": padTwo($0Int: info.disc),
            "videoId": info.videoId
        ].mapValues { $0.replacingOccurrences(of: "/", with: " ") }

        func fillSegment(_ segment: String) -> String {
            let ns = segment as NSString
            let matches = tokenRegex.matches(in: segment, range: NSRange(location: 0, length: ns.length))
            var out = ""
            var cursor = 0
            for m in matches {
                out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
                let key = ns.substring(with: m.range(at: 1))
                out += values[key] ?? ""
                cursor = m.range.location + m.range.length
            }
            out += ns.substring(from: cursor)
            let safeStr = sanitize(out)
            let tidied = tidy(safeStr)
            return String(tidied.prefix(maxSegment)).trimmingCharacters(in: .whitespaces)
        }

        let parts = useTemplate.split(separator: "/").map(String.init)
        let folders = parts.dropLast().map(fillSegment).filter { !$0.isEmpty }
        let rawStem = parts.last.map(fillSegment) ?? ""
        let stem = rawStem.isEmpty ? (info.videoId.isEmpty ? "track" : sanitize(info.videoId)) : rawStem
        let cleanExt = ext.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let full = (folders + ["\(stem).\(cleanExt)"]).joined(separator: "/")
        if full.count <= maxName { return full }
        return (folders.prefix(2) + ["\(String(stem.prefix(maxSegment))).\(cleanExt)"]).joined(separator: "/")
    }

    public static func folder(of relativeName: String) -> String {
        guard let slash = relativeName.lastIndex(of: "/") else { return "" }
        return String(relativeName[..<slash])
    }

    public static func fileName(of relativeName: String) -> String {
        guard let slash = relativeName.lastIndex(of: "/") else { return relativeName }
        return String(relativeName[relativeName.index(after: slash)...])
    }

    public static func preview(template: String) -> String {
        relativeName(
            template: template,
            info: Info(
                title: "Song Title",
                artist: "Artist",
                album: "Album Name",
                albumArtist: "Artist",
                year: 2021,
                track: 3,
                disc: 1,
                videoId: "dQw4w9WgXcQ"
            ),
            extension: "m4a"
        )
    }

    public static func nextAvailableRelativePath(_ relativeName: String, exists: (String) -> Bool) -> String {
        if !exists(relativeName) { return relativeName }
        let folderPart = folder(of: relativeName)
        let file = fileName(of: relativeName)
        let stem: String
        let ext: String
        if let dot = file.lastIndex(of: ".") {
            stem = String(file[..<dot])
            ext = String(file[dot...])
        } else {
            stem = file
            ext = ""
        }
        var n = 1
        while true {
            let candidateFile = "\(stem) (\(n))\(ext)"
            let candidate = folderPart.isEmpty ? candidateFile : "\(folderPart)/\(candidateFile)"
            if !exists(candidate) { return candidate }
            n += 1
        }
    }

    private static func padTwo($0Int n: Int?) -> String {
        guard let n, n > 0 else { return "" }
        return String(format: "%02d", n)
    }

    private static func sanitize(_ raw: String) -> String {
        let stripped = illegalRegex.stringByReplacingMatches(in: raw, range: NSRange(raw.startIndex..., in: raw), withTemplate: " ")
        return stripped.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private static func tidy(_ text: String) -> String {
        let trimSet = CharacterSet(charactersIn: " -_.,")
        return text.trimmingCharacters(in: trimSet).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
