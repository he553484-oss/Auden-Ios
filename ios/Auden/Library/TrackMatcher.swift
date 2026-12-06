// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

/// Extracts YouTube video IDs from filenames like `Artist - Song [dQw4w9WgXcQ].m4a`
/// while rejecting counters or ordinary words (`Bonus_Track`, `REC00010004`).
public enum YoutubeIdInName {
    private static let idCharsRegex = try! NSRegularExpression(pattern: #"^[A-Za-z0-9_-]{11}$"#)
    private static let bracketedRegex = try! NSRegularExpression(pattern: #"\[([A-Za-z0-9_-]{11})\]\.[A-Za-z0-9]{2,5}$"#)
    private static let urlFormRegex = try! NSRegularExpression(pattern: #"(?:v=|youtu\.be/)([A-Za-z0-9_-]{11})(?![A-Za-z0-9_-])"#)
    private static let wordLikeRegex = try! NSRegularExpression(pattern: #"^(?:[A-Za-z][a-z]*|[A-Z]+|[0-9]+)$"#)
    private static let counterRegex = try! NSRegularExpression(pattern: #"^(?:[A-Za-z]+[0-9]+|[0-9]+[A-Za-z]+)$"#)
    private static let validLastChars = Set("AEIMQUYcgkosw048")

    public static func extract(from fileName: String) -> String? {
        if let urlId = firstGroup(urlFormRegex, in: fileName), isPlausible(urlId) {
            return urlId
        }
        guard let id = firstGroup(bracketedRegex, in: fileName) else { return nil }
        return (isPlausible(id) && !looksLikeText(id)) ? id : nil
    }

    private static func isPlausible(_ id: String) -> Bool {
        guard matches(idCharsRegex, id), let last = id.last else { return false }
        return validLastChars.contains(last)
    }

    private static func looksLikeText(_ id: String) -> Bool {
        if matches(counterRegex, id) { return true }
        let parts = id.split { $0 == "_" || $0 == "-" }.map(String.init).filter { !$0.isEmpty }
        return !parts.isEmpty && parts.allSatisfy { matches(wordLikeRegex, $0) }
    }

    private static func firstGroup(_ regex: NSRegularExpression, in text: String) -> String? {
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        let ns = text as NSString
        return regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) != nil
    }
}

/// Cross-catalogue recording matcher ported from `TrackMatcher.kt`.
public enum TrackMatcher {
    public struct Target: Sendable {
        public let title: String
        public let artist: String
        public let durationSec: Int?
        public let album: String?
        public let isExplicit: Bool?
        public let isVideo: Bool

        public init(
            title: String,
            artist: String = "",
            durationSec: Int? = nil,
            album: String? = nil,
            isExplicit: Bool? = nil,
            isVideo: Bool = false
        ) {
            self.title = title
            self.artist = artist
            self.durationSec = durationSec
            self.album = album
            self.isExplicit = isExplicit
            self.isVideo = isVideo
        }
    }

    public struct TitleParts: Sendable {
        public let words: [String]
        public let core: String
        public let versions: Set<String>
        public let context: Set<String>
    }

    private static let durationLimitSec = 30
    private static let bracketedRegex = try! NSRegularExpression(pattern: #"\(([^()]*)\)|\[([^\[\]]*)\]"#)
    private static let featuringRegex = try! NSRegularExpression(pattern: #"(?i)\b(?:feat|ft|featuring)\b\.?\s+.*$"#)
    private static let ptBrFeaturingRegex = try! NSRegularExpression(pattern: #"(?i)\(\s*part\.\s+[^()]*\)"#)
    private static let dashRegex = try! NSRegularExpression(pattern: #"\s+[—–-]\s+|\s*\|\s*"#)

    private static let versionWords: Set<String> = [
        "remix", "live", "acoustic", "unplugged", "instrumental", "karaoke",
        "acapella", "slowed", "reverb", "sped", "nightcore", "lofi", "lo-fi",
        "demo", "vip", "rework", "bootleg", "mashup", "cover", "tribute",
        "clean", "radio", "extended", "club", "dub", "orchestral", "piano",
        "stripped", "session", "sessions", "version", "edit", "mix"
    ]
    private static let trailingNoise: Set<String> = [
        "audio", "video", "official", "lyric", "lyrics", "hd", "4k", "hq",
        "explicit", "remaster", "remastered", "full", "song", "track", "music"
    ]
    private static let joiningWords: Set<String> = ["the", "a", "an", "and", "or", "of"]

    public static func target(of song: Song) -> Target {
        let sec = song.durationMillis > 0 ? Int(song.durationMillis / 1000) : nil
        return Target(
            title: song.title,
            artist: song.artist,
            durationSec: sec,
            album: song.albumName,
            isExplicit: song.isExplicit,
            isVideo: song.isVideo
        )
    }

    public static func queries(for target: Target) -> [String] {
        let parts = parseTitle(target.title, artist: target.artist)
        let title = (parts.words + parts.versions.sorted()).joined(separator: " ")
        guard !title.isEmpty else { return [] }
        let artist = primaryArtist(target.artist)
        var out: [String] = []
        if !artist.isEmpty {
            out.append("\(title) \(artist)")
        }
        if !out.contains(title) {
            out.append(title)
        }
        return out
    }

    public static func best(candidates: [Song], target: Target) -> Song? {
        ranked(candidates: candidates, target: target).first
    }

    public static func ranked(candidates: [Song], target: Target) -> [Song] {
        candidates
            .compactMap { song -> (song: Song, score: Int)? in
                guard let s = score(candidate: song, target: target) else { return nil }
                return (song, s)
            }
            .sorted { $0.score > $1.score }
            .map(\.song)
    }

    public static func score(candidate: Song, target: Target) -> Int? {
        let wanted = parseTitle(target.title, artist: target.artist)
        let got = parseTitle(candidate.title, artist: candidate.artist)
        guard !wanted.core.isEmpty, wanted.core == got.core else { return nil }
        guard wanted.versions == got.versions else { return nil }

        // Duration check
        let candSec = candidate.durationMillis > 0 ? Int(candidate.durationMillis / 1000) : nil
        let durationBonus: Int
        if let wSec = target.durationSec, let cSec = candSec {
            let diff = abs(wSec - cSec)
            let limit = target.isVideo ? 90 : durationLimitSec
            if diff > limit { return nil }
            durationBonus = max(0, 40 - diff * 2)
        } else {
            durationBonus = 10
        }

        // Artist check
        let hasArtistOverlap = sharesArtist(wanted: target.artist, got: candidate.artist)
        let exactTimingOverride = !target.isVideo
            && target.durationSec != nil
            && candSec != nil
            && abs(target.durationSec! - candSec!) <= 2

        if !target.artist.isEmpty && !candidate.artist.isEmpty && !hasArtistOverlap && !exactTimingOverride {
            return nil
        }

        var total = 100 + durationBonus
        if hasArtistOverlap { total += 60 }
        if let wAlbum = target.album?.lowercased(), let cAlbum = candidate.albumName?.lowercased(), wAlbum == cAlbum {
            total += 25
        }
        if !wanted.context.isEmpty && wanted.context == got.context {
            total += 10
        }
        return total
    }

    public static func sharesArtist(wanted: String, got: String) -> Bool {
        let w = artistNames(wanted)
        let g = artistNames(got)
        guard !w.isEmpty && !g.isEmpty else { return false }
        return w.contains { a in g.contains { b in a == b || a.contains(b) || b.contains(a) } }
    }

    public static func primaryArtist(_ artist: String) -> String {
        artistNames(artist).first ?? ""
    }

    public static func artistNames(_ raw: String) -> [String] {
        let normalized = normalize(raw)
        let seps = [",", "&", " feat. ", " ft. ", " feat ", " ft ", " x ", " • ", "/"]
        var tokens = [normalized]
        for sep in seps {
            tokens = tokens.flatMap { $0.components(separatedBy: sep) }
        }
        return tokens
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "unknown artist" && $0 != "artista desconocido" }
    }

    public static func parseTitle(_ raw: String, artist: String = "") -> TitleParts {
        var versions = Set<String>()
        var context = Set<String>()
        var text = normalize(raw)

        text = replaceMatches(ptBrFeaturingRegex, in: text, with: " ")

        for _ in 0..<4 {
            let ns = text as NSString
            let matches = bracketedRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { break }
            for match in matches.reversed() {
                let inner: String
                if match.range(at: 1).location != NSNotFound {
                    inner = ns.substring(with: match.range(at: 1))
                } else if match.range(at: 2).location != NSNotFound {
                    inner = ns.substring(with: match.range(at: 2))
                } else {
                    inner = ""
                }
                classifyAside(inner, versions: &versions, context: &context)
                text = (text as NSString).replacingCharacters(in: match.range, with: " ")
            }
        }

        for _ in 0..<2 {
            let ns = text as NSString
            guard let match = dashRegex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { break }
            let head = ns.substring(to: match.range.location)
            let tail = ns.substring(from: match.range.location + match.range.length)
            if !artist.isEmpty && sharesArtist(wanted: head, got: artist) {
                classifyAside(head, versions: &versions, context: &context)
                text = tail
            } else {
                classifyAside(tail, versions: &versions, context: &context)
                text = head
            }
        }

        text = replaceMatches(featuringRegex, in: text, with: " ")

        var words = text
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !joiningWords.contains($0) }

        while words.count > 1, let last = words.last {
            if trailingNoise.contains(last) {
                words.removeLast()
            } else if versionWords.contains(last) {
                versions.insert(last)
                words.removeLast()
            } else {
                break
            }
        }

        let core = words.joined()
        return TitleParts(words: words, core: core, versions: versions, context: context)
    }

    private static func classifyAside(_ raw: String, versions: inout Set<String>, context: inout Set<String>) {
        let tokens = raw.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        for token in tokens {
            if versionWords.contains(token) {
                versions.insert(token)
            } else if !trailingNoise.contains(token) {
                context.insert(token)
            }
        }
    }

    private static func normalize(_ input: String) -> String {
        input
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replaceMatches(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        let ns = text as NSString
        return regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: template)
    }
}
