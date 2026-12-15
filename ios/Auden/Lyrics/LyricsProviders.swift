// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

// MARK: - HTTP Plumbing

public enum LyricsHttp {
    public static let userAgent = "Auden (https://github.com/Yahel0506/BitChord)"

    public static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 6
        return URLSession(configuration: config)
    }()

    public static let geniusSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 8
        return URLSession(configuration: config)
    }()

    public static func get(_ urlString: String, userAgent: String = LyricsHttp.userAgent, accept: String = "application/json", session: URLSession = LyricsHttp.session) async -> String? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(accept, forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }
}

// MARK: - lrc.red

public enum LrcRedProvider {
    private static let base = "https://lrc.red/"
    private static let durationToleranceSeconds = 3.0
    private static let isrcRegex = try! NSRegularExpression(pattern: #"^[A-Z]{2}[A-Z0-9]{3}\d{7}$"#)
    private static let bracketedRegex = try! NSRegularExpression(pattern: #"[(\[][^)\]]*[)\]]"#)
    private static let artistSplitRegex = try! NSRegularExpression(pattern: #"\s*(?:,|&|;|/|\s+and\s+|\s+x\s+|\s+with\s+|\s+feat\.?\s+|\s+ft\.?\s+)\s*"#, options: .caseInsensitive)
    private static let versionWords: Set<String> = [
        "live", "remix", "remixed", "mix", "acoustic", "unplugged", "instrumental",
        "karaoke", "cappella", "acapella", "demo", "edit", "version", "cover",
        "sped", "slowed", "reverb", "nightcore", "lofi", "orchestral", "extended"
    ]

    public struct Hit: Codable, Equatable, Sendable {
        public let isrc: String?
        public let title: String?
        public let artist: String?
        public let album: String?
        public let year: Int?
        public let duration: Double?

        public init(isrc: String? = nil, title: String? = nil, artist: String? = nil, album: String? = nil, year: Int? = nil, duration: Double? = nil) {
            self.isrc = isrc
            self.title = title
            self.artist = artist
            self.album = album
            self.year = year
            self.duration = duration
        }
    }

    private struct SearchResponse: Codable {
        let hits: [Hit]?
    }

    public static func documentUrl(isrc: String) -> String? {
        let upper = isrc.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let range = NSRange(upper.startIndex..., in: upper)
        guard isrcRegex.firstMatch(in: upper, range: range) != nil else { return nil }
        return "\(base)s/\(upper).ttml"
    }

    public static func fetch(
        title: String,
        artist: String,
        durationMs: Int64,
        isrc: String? = nil,
        get: @escaping @Sendable (String) async -> String? = { await LyricsHttp.get($0, accept: "application/ttml+xml,application/xml,text/plain,application/json") }
    ) async -> LyricsArtifact? {
        let knownUrl = isrc.flatMap { documentUrl(isrc: $0) }
        if let knownUrl, let artifact = await fetchDocument(url: knownUrl, get: get) {
            return artifact
        }
        guard let hit = await search(title: title, artist: artist, durationMs: durationMs),
              let hitUrl = hit.isrc.flatMap({ documentUrl(isrc: $0) }),
              hitUrl != knownUrl else {
            return nil
        }
        return await fetchDocument(url: hitUrl, get: get)
    }

    private static func fetchDocument(url: String, get: (String) async -> String?) async -> LyricsArtifact? {
        guard let ttml = await get(url) else { return nil }
        let lines = TtmlParser.parse(ttml)
        guard !lines.isEmpty else { return nil }
        return LyricsArtifact(source: .lrcRed, format: .ttml, content: ttml, lines: lines)
    }

    private static func search(title: String, artist: String, durationMs: Int64) async -> Hit? {
        guard var comps = URLComponents(string: "\(base)search.json") else { return nil }
        comps.queryItems = [URLQueryItem(name: "q", value: "\(title) \(artist)".trimmingCharacters(in: .whitespaces))]
        guard let url = comps.string,
              let body = await LyricsHttp.get(url),
              let data = body.data(using: .utf8),
              let response = try? JSONDecoder().decode(SearchResponse.self, from: data),
              let hits = response.hits else {
            return nil
        }
        return best(hits: hits, title: title, artist: artist, durationMs: durationMs)
    }

    public static func best(hits: [Hit], title: String, artist: String, durationMs: Int64) -> Hit? {
        let wantedTitle = coreOf(title)
        let wantedVersion = versionOf(title)
        let wantedArtists = artistsOf(artist)
        let seconds = Double(durationMs) / 1000.0

        func distance(_ hit: Hit) -> Double {
            if durationMs > 0, let dur = hit.duration {
                return abs(dur - seconds)
            }
            return 0.0
        }

        return hits.filter { hit in
            guard let name = hit.title,
                  let isrc = hit.isrc,
                  documentUrl(isrc: isrc) != nil else { return false }
            guard coreOf(name) == wantedTitle,
                  versionOf(name) == wantedVersion else { return false }
            if !wantedArtists.isEmpty {
                let hitArtists = artistsOf(hit.artist ?? "")
                guard hitArtists.contains(where: { wantedArtists.contains($0) }) else { return false }
            }
            return distance(hit) <= durationToleranceSeconds
        }.min { distance($0) < distance($1) }
    }

    private static func coreOf(_ title: String) -> String {
        let noBrackets = bracketedRegex.stringByReplacingMatches(in: title, range: NSRange(title.startIndex..., in: title), withTemplate: " ")
        let beforeDash = noBrackets.components(separatedBy: " - ").first ?? noBrackets
        let core = normalized(beforeDash)
        return core.isEmpty ? normalized(title) : core
    }

    private static func versionOf(_ title: String) -> Set<String> {
        let nsTitle = title as NSString
        let matches = bracketedRegex.matches(in: title, range: NSRange(location: 0, length: nsTitle.length))
        let brackets = matches.map { nsTitle.substring(with: $0.range) }.joined(separator: " ")
        let suffix: String
        if let dashRange = title.range(of: " - ") {
            suffix = String(title[dashRange.upperBound...])
        } else {
            suffix = ""
        }
        let tokens = normalized("\(brackets) \(suffix)").split(separator: " ").map(String.init)
        return Set(tokens.filter { versionWords.contains($0) })
    }

    private static func artistsOf(_ artist: String) -> Set<String> {
        let ns = artist as NSString
        let matches = artistSplitRegex.matches(in: artist, range: NSRange(location: 0, length: ns.length))
        var parts: [String] = []
        var cursor = 0
        for m in matches {
            parts.append(ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)))
            cursor = m.range.location + m.range.length
        }
        parts.append(ns.substring(from: cursor))
        return Set(parts.map(normalized).filter { !$0.isEmpty })
    }

    private static func normalized(_ value: String) -> String {
        let folded = value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let cleaned = String(folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " })
        return cleaned.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - BiniLyrics

public enum BiniLyricsProvider {
    private static let base = "https://lyrics-api.binimum.org/"

    public struct Hit: Codable, Sendable {
        public let trackName: String?
        public let artistName: String?
        public let albumName: String?
        public let duration: Int?
        public let isrc: String?
        public let timingType: String?
        public let lyricsUrl: String?

        enum CodingKeys: String, CodingKey {
            case trackName = "track_name"
            case artistName = "artist_name"
            case albumName = "album_name"
            case duration
            case isrc
            case timingType = "timing_type"
            case lyricsUrl
        }
    }

    private struct Response: Codable {
        let total: Int?
        let source: String?
        let results: [Hit]?
    }

    public static func identify(
        title: String,
        artist: String,
        durationMs: Int64,
        album: String? = nil,
        isrc: String? = nil
    ) async -> Hit? {
        guard var comps = URLComponents(string: base) else { return nil }
        var items: [URLQueryItem] = []
        if let isrc, !isrc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "isrc", value: isrc))
        } else {
            items.append(URLQueryItem(name: "track", value: title))
            items.append(URLQueryItem(name: "artist", value: artist))
            if let album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                items.append(URLQueryItem(name: "album", value: album))
            }
            let seconds = durationMs / 1000
            if seconds > 0 {
                items.append(URLQueryItem(name: "duration", value: "\(seconds)"))
            }
        }
        comps.queryItems = items
        guard let url = comps.string,
              let body = await LyricsHttp.get(url),
              let data = body.data(using: .utf8),
              let response = try? JSONDecoder().decode(Response.self, from: data) else {
            return nil
        }
        let results = response.results ?? []
        if let isrc, !isrc.isEmpty {
            return results.first
        }
        let mapped = results.map {
            LrcRedProvider.Hit(isrc: $0.isrc, title: $0.trackName, artist: $0.artistName, duration: $0.duration.map(Double.init))
        }
        guard let matched = LrcRedProvider.best(hits: mapped, title: title, artist: artist, durationMs: durationMs) else {
            return nil
        }
        return results.first { $0.isrc == matched.isrc }
    }

    public static func lyricsFor(
        hit: Hit,
        get: @escaping @Sendable (String) async -> String? = { await LyricsHttp.get($0, accept: "application/ttml+xml,application/xml,text/plain,application/json") }
    ) async -> (isrc: String?, artifact: LyricsArtifact)? {
        guard let url = hit.lyricsUrl, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let ttml = await get(url) else { return nil }
        let lines = TtmlParser.parse(ttml)
        guard !lines.isEmpty else { return nil }
        let artifact = LyricsArtifact(source: .biniLyrics, format: .ttml, content: ttml, lines: lines)
        let isrc = hit.isrc?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (isrc?.isEmpty == true ? nil : isrc, artifact)
    }
}

// MARK: - BetterLyrics & Portato

public enum BetterLyricsProvider {
    private static let base = "https://lyrics-api.boidu.dev/getLyrics"
    private static let portatoBase = "https://lyrics-api.boidu.dev/qq/getLyrics"

    public static func fetch(title: String, artist: String, durationMs: Int64, album: String? = nil) async -> LyricsArtifact? {
        guard var comps = URLComponents(string: base) else { return nil }
        var items = [
            URLQueryItem(name: "s", value: title),
            URLQueryItem(name: "a", value: artist)
        ]
        let seconds = durationMs / 1000
        if seconds > 0 { items.append(URLQueryItem(name: "d", value: "\(seconds)")) }
        if let album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "al", value: album))
        }
        comps.queryItems = items
        guard let url = comps.string,
              let body = await LyricsHttp.get(url),
              let data = body.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ttml = json["ttml"] as? String else {
            return nil
        }
        let lines = TtmlParser.parse(ttml)
        guard !lines.isEmpty else { return nil }
        return LyricsArtifact(source: .betterLyrics, format: .ttml, content: ttml, lines: lines)
    }

    public static func fetchPortato(title: String, artist: String, durationMs: Int64, album: String? = nil) async -> LyricsArtifact? {
        guard var comps = URLComponents(string: portatoBase) else { return nil }
        var items = [
            URLQueryItem(name: "s", value: title),
            URLQueryItem(name: "a", value: artist)
        ]
        let seconds = durationMs / 1000
        if seconds > 0 { items.append(URLQueryItem(name: "d", value: "\(seconds)")) }
        if let album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "al", value: album))
        }
        comps.queryItems = items
        guard let url = comps.string,
              let body = await LyricsHttp.get(url),
              let lines = ProviderLyricsParser.parse(body) else {
            return nil
        }
        return LyricsSerializer.fromLines(source: .betterLyricsPortato, lines: lines)
    }
}

// MARK: - LyricsPlus (Mirror Race)

public actor LyricsPlusMirrorCache {
    public static let shared = LyricsPlusMirrorCache()
    private var lastGood: String?

    func orderedMirrors() -> [String] {
        let base = LyricsPlusProvider.mirrors
        if let lastGood {
            return [lastGood] + base.filter { $0 != lastGood }
        }
        return base
    }

    func markGood(_ host: String) {
        lastGood = host
    }
}

public enum LyricsPlusProvider {
    static let mirrors = [
        "https://lyricsplus.prjktla.my.id",
        "https://lyricsplus.atomix.one",
        "https://lyricsplus.binimum.org",
        "https://lyricsplus.prjktla.workers.dev",
        "https://lyricsplus-seven.vercel.app",
        "https://lyrics-plus-backend.vercel.app"
    ]

    public static func fetch(title: String, artist: String, durationMs: Int64, album: String? = nil, isrc: String? = nil) async -> LyricsArtifact? {
        let hosts = await LyricsPlusMirrorCache.shared.orderedMirrors()
        return await withTaskGroup(of: (String, LyricsArtifact?).self) { group in
            for host in hosts {
                group.addTask {
                    let result = await fetchMirror(host: host, title: title, artist: artist, durationMs: durationMs, album: album, isrc: isrc)
                    return (host, result)
                }
            }
            while let (host, artifact) = await group.next() {
                if let artifact {
                    await LyricsPlusMirrorCache.shared.markGood(host)
                    group.cancelAll()
                    return artifact
                }
            }
            return nil
        }
    }

    private static func fetchMirror(host: String, title: String, artist: String, durationMs: Int64, album: String?, isrc: String?) async -> LyricsArtifact? {
        guard var comps = URLComponents(string: "\(host)/v2/lyrics/get") else { return nil }
        var items = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "artist", value: artist)
        ]
        let seconds = durationMs / 1000
        if seconds > 0 { items.append(URLQueryItem(name: "duration", value: "\(seconds)")) }
        if let album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "album", value: album))
        }
        if let isrc, !isrc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "isrc", value: isrc))
        }
        comps.queryItems = items
        guard let url = comps.string,
              let body = await LyricsHttp.get(url),
              let data = body.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let lines = parse(root)
        guard !lines.isEmpty else { return nil }
        return LyricsSerializer.fromLines(source: .lyricsPlus, lines: lines)
    }

    public static func parse(_ root: [String: Any]) -> [LyricLine] {
        var agentTypes: [String: String] = [:]
        if let meta = root["metadata"] as? [String: Any],
           let agents = meta["agents"] as? [String: [String: Any]] {
            for (id, agent) in agents {
                if let type = agent["type"] as? String {
                    let alias = agent["alias"] as? String ?? id
                    agentTypes[alias] = type
                }
            }
        }

        let rawLines = root["lyrics"] as? [[String: Any]] ?? []
        var sung: [(line: LyricLine, singer: String?, oppositeTag: Bool)] = []

        for entry in rawLines {
            guard let start = (entry["time"] as? NSNumber)?.int64Value else { continue }
            let duration = (entry["duration"] as? NSNumber)?.int64Value
            let text = entry["text"] as? String

            let syllablesRaw = entry["syllabus"] as? [[String: Any]] ?? []
            let runs = syllablesRaw.compactMap { syl -> TimedRun? in
                guard let txt = syl["text"] as? String,
                      let t = (syl["time"] as? NSNumber)?.int64Value else { return nil }
                let dur = (syl["duration"] as? NSNumber)?.int64Value ?? 0
                return TimedRun(startMs: t, endMs: t + dur, raw: txt)
            }
            let words = wordsFromRuns(runs, spacingIsExplicit: true)

            let built: LyricLine?
            if !words.isEmpty {
                built = LyricLine(
                    timeMs: min(start, words[0].startMs),
                    text: words.map(\.text).joined(separator: " "),
                    words: words
                )
            } else if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                built = LyricLine(
                    timeMs: start,
                    text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                    sungUntilMs: (duration ?? 0) > 0 ? start + (duration ?? 0) : nil
                )
            } else {
                built = nil
            }
            guard let built else { continue }

            var singer: String?
            var opposite = false
            if let el = entry["element"] as? [String: Any] {
                singer = el["singer"] as? String
            } else if let elArr = entry["element"] as? [String] {
                opposite = elArr.contains("opposite") || elArr.contains("right")
            }
            sung.append((built, singer, opposite))
        }

        sung.sort { $0.line.timeMs < $1.line.timeMs }
        let sides = computeLineAlignments(singers: sung.map(\.singer), types: agentTypes)
        let mapped = sung.enumerated().map { idx, item in
            let side: LyricAlignment = (sides[idx] == .end || item.oppositeTag) ? .end : .start
            return item.line.withAlignment(side)
        }
        return mapped.withInstrumentalGaps().indexedIds()
    }
}

// MARK: - SimpMusic

public enum SimpMusicLyricsProvider {
    private static let base = "https://api-lyrics.simpmusic.org/v1/"
    private static let toleranceSeconds = 10

    private struct Response: Codable {
        let success: Bool
        let data: [Track]?
    }

    private struct Track: Codable {
        let duration: Int?
        let richSyncLyrics: String?
        let syncedLyrics: String?
        let plainLyrics: String?
    }

    public static func fetch(videoId: String, durationMs: Int64) async -> LyricsArtifact? {
        guard !videoId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let body = await LyricsHttp.get(base + videoId),
              let data = body.data(using: .utf8),
              let response = try? JSONDecoder().decode(Response.self, from: data),
              response.success else {
            return nil
        }

        let seconds = Int(durationMs / 1000)
        let withLyrics = (response.data ?? []).filter {
            !($0.richSyncLyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) ||
                !($0.syncedLyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }

        let chosen: Track?
        if seconds > 0 {
            chosen = withLyrics
                .filter { abs(($0.duration ?? 0) - seconds) <= toleranceSeconds }
                .min { abs(($0.duration ?? 0) - seconds) < abs(($1.duration ?? 0) - seconds) }
                ?? withLyrics.first
        } else {
            chosen = withLyrics.first
        }
        guard let track = chosen else { return nil }

        if let rich = track.richSyncLyrics, !rich.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let lines = EnhancedLrcParser.parse(rich)
            if !lines.isEmpty {
                return LyricsArtifact(source: .simpMusic, format: .enhancedLrc, content: rich, lines: lines)
            }
        }
        if let synced = track.syncedLyrics, !synced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let lines = LrcParser.parse(synced)
            if !lines.isEmpty {
                return LyricsArtifact(source: .simpMusic, format: .lrc, content: synced, lines: lines)
            }
        }
        return nil
    }
}

// MARK: - Unison

public enum UnisonProvider {
    private static let base = "https://unison.boidu.dev/lyrics"

    private struct Response: Codable {
        let success: Bool?
        let data: Entry?
    }

    private struct Entry: Codable {
        let lyrics: String?
        let format: String?
        let syncType: String?
    }

    public static func fetch(title: String, artist: String, durationMs: Int64, album: String? = nil) async -> LyricsArtifact? {
        guard var comps = URLComponents(string: base) else { return nil }
        var items = [
            URLQueryItem(name: "song", value: title),
            URLQueryItem(name: "artist", value: artist)
        ]
        if let album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "album", value: album))
        }
        let seconds = durationMs / 1000
        if seconds > 0 { items.append(URLQueryItem(name: "duration", value: "\(seconds)")) }
        comps.queryItems = items

        guard let url = comps.string,
              let body = await LyricsHttp.get(url),
              let data = body.data(using: .utf8),
              let response = try? JSONDecoder().decode(Response.self, from: data),
              response.success == true,
              let entry = response.data,
              let text = entry.lyrics,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        if entry.format?.lowercased() == "ttml" {
            let lines = TtmlParser.parse(text)
            guard !lines.isEmpty else { return nil }
            return LyricsArtifact(source: .unison, format: .ttml, content: text, lines: lines)
        }
        if entry.syncType?.lowercased() == "plain" {
            var plain: [LyricLine] = []
            text.enumerateLines { l, _ in
                let t = l.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { plain.append(LyricLine(timeMs: 0, text: t)) }
            }
            guard !plain.isEmpty else { return nil }
            return LyricsSerializer.fromLines(source: .unison, lines: plain.indexedIds())
        }
        let enh = EnhancedLrcParser.parse(text)
        let lines = !enh.isEmpty ? enh : LrcParser.parse(text)
        guard !lines.isEmpty else { return nil }
        return LyricsArtifact(
            source: .unison,
            format: enh.isEmpty ? .lrc : .enhancedLrc,
            content: text,
            lines: lines
        )
    }
}

// MARK: - KuGou

public enum KuGouProvider {
    private static let durationToleranceSeconds = 8
    private static let parenRegex = try! NSRegularExpression(pattern: #"[(（].*?[)）]"#)
    private static let stampedRegex = try! NSRegularExpression(pattern: #"\[\d{2}:\d{2}\.\d{2,3}].*"#)
    private static let stampRegex = try! NSRegularExpression(pattern: #"\[\d{2}:\d{2}\.\d{2,3}]"#)
    private static let creditRegex = try! NSRegularExpression(pattern: #".+][^\[]+[:：].+"#)
    private static let instrumentalRegex = try! NSRegularExpression(pattern: #"纯音乐.*欣赏"#)

    private struct SearchSongResponse: Codable {
        let data: DataObj?
        struct DataObj: Codable { let info: [Info]? }
        struct Info: Codable {
            let hash: String
            let duration: Int?
        }
    }

    private struct SearchLyricsResponse: Codable {
        let candidates: [Candidate]?
        struct Candidate: Codable {
            let id: String
            let accesskey: String
        }
    }

    private struct DownloadResponse: Codable {
        let content: String?
    }

    public static func fetch(title: String, artist: String, durationMs: Int64, album: String? = nil) async -> LyricsArtifact? {
        let cleanTitle = parenRegex.stringByReplacingMatches(in: title, range: NSRange(title.startIndex..., in: title), withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = cleanTitle.isEmpty ? title : cleanTitle
        let cleanArtist = parenRegex.stringByReplacingMatches(in: artist, range: NSRange(artist.startIndex..., in: artist), withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let finalArtist = cleanArtist.isEmpty ? artist : cleanArtist

        var keyword = "\(finalTitle) - \(finalArtist)"
        if let album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            keyword += " \(album)"
        }
        let seconds = Int(durationMs / 1000)

        var chosenCandidate: SearchLyricsResponse.Candidate?
        let hashes = await searchSongs(keyword: keyword, seconds: seconds)
        for hash in hashes {
            if let cand = await searchLyrics(hash: hash, keyword: nil, seconds: -1).first {
                chosenCandidate = cand
                break
            }
        }
        if chosenCandidate == nil {
            chosenCandidate = await searchLyrics(hash: nil, keyword: keyword, seconds: seconds).first
        }
        guard let candidate = chosenCandidate,
              let lrc = await download(id: candidate.id, accessKey: candidate.accesskey) else {
            return nil
        }
        let lines = LrcParser.parse(lrc)
        guard !lines.isEmpty else { return nil }
        return LyricsArtifact(source: .kugou, format: .lrc, content: lrc, lines: lines)
    }

    public static func isInstrumentalNotice(_ lines: [LyricLine]) -> Bool {
        let sung = lines.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !sung.isEmpty else { return false }
        return sung.allSatisfy { line in
            instrumentalRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
        }
    }

    private static func searchSongs(keyword: String, seconds: Int) async -> [String] {
        guard var comps = URLComponents(string: "https://mobileservice.kugou.com/api/v3/search/song") else { return [] }
        comps.queryItems = [
            URLQueryItem(name: "version", value: "9108"),
            URLQueryItem(name: "plat", value: "0"),
            URLQueryItem(name: "pagesize", value: "8"),
            URLQueryItem(name: "showtype", value: "0"),
            URLQueryItem(name: "keyword", value: keyword)
        ]
        guard let url = comps.string,
              let body = await LyricsHttp.get(url),
              let data = body.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(SearchSongResponse.self, from: data) else {
            return []
        }
        let info = decoded.data?.info ?? []
        return info
            .filter { seconds <= 0 || abs(($0.duration ?? -1) - seconds) <= durationToleranceSeconds }
            .sorted { abs(($0.duration ?? -1) - seconds) < abs(($1.duration ?? -1) - seconds) }
            .map(\.hash)
    }

    private static func searchLyrics(hash: String?, keyword: String?, seconds: Int) async -> [SearchLyricsResponse.Candidate] {
        guard var comps = URLComponents(string: "https://lyrics.kugou.com/search") else { return [] }
        var items = [
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "man", value: "yes"),
            URLQueryItem(name: "client", value: "pc")
        ]
        if let hash {
            items.append(URLQueryItem(name: "hash", value: hash))
        } else if let keyword {
            items.append(URLQueryItem(name: "keyword", value: keyword))
            if seconds > 0 {
                items.append(URLQueryItem(name: "duration", value: "\(seconds * 1000)"))
            }
        } else {
            return []
        }
        comps.queryItems = items
        guard let url = comps.string,
              let body = await LyricsHttp.get(url),
              let data = body.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(SearchLyricsResponse.self, from: data) else {
            return []
        }
        return decoded.candidates ?? []
    }

    private static func download(id: String, accessKey: String) async -> String? {
        guard var comps = URLComponents(string: "https://lyrics.kugou.com/download") else { return nil }
        comps.queryItems = [
            URLQueryItem(name: "fmt", value: "lrc"),
            URLQueryItem(name: "charset", value: "utf8"),
            URLQueryItem(name: "client", value: "pc"),
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "accesskey", value: accessKey)
        ]
        guard let url = comps.string,
              let body = await LyricsHttp.get(url),
              let data = body.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(DownloadResponse.self, from: data),
              let contentB64 = decoded.content,
              let rawData = Data(base64Encoded: contentB64),
              let decodedLrc = String(data: rawData, encoding: .utf8) else {
            return nil
        }
        let stripped = stripCredits(decodedLrc)
        return isInstrumentalNoticeString(stripped) ? nil : stripped
    }

    private static func stripCredits(_ lrc: String) -> String {
        let lines = lrc.components(separatedBy: .newlines).filter { line in
            stampedRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
        }
        guard !lines.isEmpty else { return "" }
        let headLimit = min(30, lines.count - 1)
        var headCut = 0
        for i in stride(from: headLimit, through: 0, by: -1) {
            if creditRegex.firstMatch(in: lines[i], range: NSRange(lines[i].startIndex..., in: lines[i])) != nil {
                headCut = i + 1
                break
            }
        }
        let body = Array(lines.dropFirst(headCut))
        guard !body.isEmpty else { return "" }
        let tailLimit = min(30, body.count - 1)
        var tailCut = 0
        for offset in 0...tailLimit {
            let line = body[body.count - 1 - offset]
            if creditRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                tailCut = offset + 1
                break
            }
        }
        return body.dropLast(tailCut).joined(separator: "\n")
    }

    private static func isInstrumentalNoticeString(_ lrc: String) -> Bool {
        let lines = lrc.components(separatedBy: .newlines).map { line in
            stampRegex.stringByReplacingMatches(in: line, range: NSRange(line.startIndex..., in: line), withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return false }
        return lines.allSatisfy { line in
            instrumentalRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
        }
    }
}

// MARK: - LRCLIB

public enum LrcLibProvider {
    private static let base = "https://lrclib.net/api"
    private static let noiseRegex = try! NSRegularExpression(
        pattern: #"\((?:from|feat\.?|official|lyrical|video|audio|remix)[^)]*\)|\[[^]]*]|\b(?:official (?:video|audio|music video)|lyrical|full song|4k video)\b"#,
        options: .caseInsensitive
    )

    private struct Hit: Codable {
        let duration: Double?
        let syncedLyrics: String?
    }

    public static func fetch(title: String, artist: String, durationMs: Int64) async -> LyricsArtifact? {
        let cTitle = cleanNoise(title)
        let cArtist = cleanNoise(artist)
        let seconds = Int(durationMs / 1000)

        var synced = await exactMatch(title: cTitle, artist: cArtist, seconds: seconds)
        if synced == nil {
            synced = await bestSearchHit(title: cTitle, artist: cArtist, seconds: seconds)
        }
        guard let content = synced else { return nil }
        let lines = LrcParser.parse(content)
        guard !lines.isEmpty else { return nil }
        return LyricsArtifact(source: .lrclib, format: .lrc, content: content, lines: lines)
    }

    private static func exactMatch(title: String, artist: String, seconds: Int) async -> String? {
        guard var comps = URLComponents(string: "\(base)/get") else { return nil }
        comps.queryItems = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "duration", value: "\(seconds)")
        ]
        guard let url = comps.string,
              let body = await LyricsHttp.get(url),
              let data = body.data(using: .utf8),
              let obj = try? JSONDecoder().decode(Hit.self, from: data),
              let synced = obj.syncedLyrics,
              !synced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return synced
    }

    private static func bestSearchHit(title: String, artist: String, seconds: Int) async -> String? {
        guard var comps = URLComponents(string: "\(base)/search") else { return nil }
        comps.queryItems = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist)
        ]
        guard let url = comps.string,
              let body = await LyricsHttp.get(url),
              let data = body.data(using: .utf8),
              let hits = try? JSONDecoder().decode([Hit].self, from: data) else {
            return nil
        }
        return hits
            .filter { !($0.syncedLyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
            .min { abs(($0.duration ?? 0) - Double(seconds)) < abs(($1.duration ?? 0) - Double(seconds)) }?
            .syncedLyrics
    }

    private static func cleanNoise(_ s: String) -> String {
        let replaced = noiseRegex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: " ")
        let beforePipe = replaced.components(separatedBy: " | ").first ?? replaced
        let collapsed = beforePipe.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.isEmpty ? s : collapsed
    }
}

// MARK: - Megalobiz

public enum MegalobizProvider {
    private static let base = "https://www.megalobiz.com"
    private static let linkRegex = try! NSRegularExpression(pattern: #"href=[\"'](/lrc/maker/download/[^\"']+)[\"']"#, options: .caseInsensitive)
    private static let bodyRegex = try! NSRegularExpression(pattern: #"id=[\"']lrc_[^\"']*_details[\"'][^>]*>(.*?)</span>"#, options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let brRegex = try! NSRegularExpression(pattern: #"<br\s*/?>"#, options: .caseInsensitive)
    private static let tagRegex = try! NSRegularExpression(pattern: #"<[^>]+>"#)

    public static func fetch(title: String, artist: String) async -> LyricsArtifact? {
        guard var comps = URLComponents(string: "\(base)/searchall") else { return nil }
        comps.queryItems = [URLQueryItem(name: "qry", value: "\(artist) \(title)".trimmingCharacters(in: .whitespaces))]
        guard let searchUrl = comps.string,
              let searchHtml = await LyricsHttp.get(searchUrl, accept: "text/html,*/*") else { return nil }
        let nsSearch = searchHtml as NSString
        guard let linkMatch = linkRegex.firstMatch(in: searchHtml, range: NSRange(location: 0, length: nsSearch.length)) else { return nil }
        let path = nsSearch.substring(with: linkMatch.range(at: 1)).replacingOccurrences(of: "&amp;", with: "&")
        guard let pageHtml = await LyricsHttp.get(base + path, accept: "text/html,*/*") else { return nil }
        let nsPage = pageHtml as NSString
        guard let bodyMatch = bodyRegex.firstMatch(in: pageHtml, range: NSRange(location: 0, length: nsPage.length)) else { return nil }
        let raw = nsPage.substring(with: bodyMatch.range(at: 1))
        let withNewlines = brRegex.stringByReplacingMatches(in: raw, range: NSRange(raw.startIndex..., in: raw), withTemplate: "\n")
        let stripped = tagRegex.stringByReplacingMatches(in: withNewlines, range: NSRange(withNewlines.startIndex..., in: withNewlines), withTemplate: "")
        let lrc = EnhancedLrcParser.decodeEntities(stripped)
        let lines = LrcParser.parse(lrc)
        guard lines.contains(where: { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
        return LyricsArtifact(source: .megalobiz, format: .lrc, content: lrc, lines: lines)
    }
}

// MARK: - Genius

public enum GeniusProvider {
    private static let userAgent = "Auden"
    private static let separatorRegex = try! NSRegularExpression(pattern: #"\s*[-–—:]\s*"#)
    private static let bracketRegex = try! NSRegularExpression(pattern: #"\s*[\(\[].*?[\)\]]"#)
    private static let decorativeRegex = try! NSRegularExpression(pattern: #"[♪♫★☆【】《》「」~_]"#)
    private static let producerRegex = try! NSRegularExpression(pattern: #"\b(?:prod(?:uced)?\.?(?:\s+by)?)\s+.*$"#, options: .caseInsensitive)
    private static let youMightAlsoLikeRegex = try! NSRegularExpression(pattern: #"\d*You might also like"#, options: .caseInsensitive)
    private static let trailingEmbedRegex = try! NSRegularExpression(pattern: #"\d*Embed\s*$"#, options: .caseInsensitive)
    private static let brRegex = try! NSRegularExpression(pattern: #"<br\s*/?>"#, options: .caseInsensitive)
    private static let tagRegex = try! NSRegularExpression(pattern: #"<[^>]+>"#)

    public static func fetch(title: String, artist: String) async -> LyricsArtifact? {
        let cTitle = cleanQuery(title)
        let cArtist = cleanQuery(artist)

        let parts = splitFirst(cTitle, using: separatorRegex)
        let extractedTitle: String
        let extractedArtist: String
        if let parts, parts.0.caseInsensitiveCompare(cArtist) == .orderedSame {
            extractedTitle = parts.1
            extractedArtist = cArtist
        } else if let parts, parts.1.caseInsensitiveCompare(cArtist) == .orderedSame {
            extractedTitle = parts.0
            extractedArtist = cArtist
        } else if let parts, !parts.0.isEmpty && !parts.1.isEmpty {
            extractedTitle = parts.1
            extractedArtist = cArtist.isEmpty ? parts.0 : cArtist
        } else {
            extractedTitle = cTitle
            extractedArtist = cArtist
        }

        let noBrackets = bracketRegex.stringByReplacingMatches(
            in: extractedTitle,
            range: NSRange(extractedTitle.startIndex..., in: extractedTitle),
            withTemplate: " "
        ).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var attempts: [(query: String, title: String, artist: String)] = []
        if !extractedArtist.isEmpty && !extractedTitle.isEmpty {
            attempts.append(("\(extractedArtist) \(extractedTitle)", extractedTitle, extractedArtist))
        }
        if !extractedArtist.isEmpty && !noBrackets.isEmpty && noBrackets != extractedTitle {
            attempts.append(("\(extractedArtist) \(noBrackets)", noBrackets, extractedArtist))
        }
        if cTitle != extractedTitle {
            attempts.append(("\(cArtist) \(cTitle)".trimmingCharacters(in: .whitespaces), cTitle, cArtist))
            attempts.append((cTitle, extractedTitle, extractedArtist))
        }
        if !noBrackets.isEmpty {
            attempts.append((noBrackets, noBrackets, extractedArtist))
        } else if !extractedTitle.isEmpty {
            attempts.append((extractedTitle, extractedTitle, extractedArtist))
        }

        var seenQueries = Set<String>()
        for attempt in attempts where seenQueries.insert(attempt.query).inserted {
            if let songUrl = await searchSongUrl(query: attempt.query, targetTitle: attempt.title, targetArtist: attempt.artist),
               let html = await LyricsHttp.get(songUrl, userAgent: userAgent, accept: "text/html,application/xhtml+xml,*/*", session: LyricsHttp.geniusSession),
               let lines = parseHtml(html) {
                return LyricsSerializer.fromLines(source: .genius, lines: lines)
            }
        }
        return nil
    }

    private static func searchSongUrl(query: String, targetTitle: String, targetArtist: String) async -> String? {
        guard var comps = URLComponents(string: "https://genius.com/api/search/multi") else { return nil }
        comps.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = comps.string,
              let body = await LyricsHttp.get(url, userAgent: userAgent, session: LyricsHttp.geniusSession),
              let data = body.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let responseObj = root["response"] as? [String: Any],
              let sections = responseObj["sections"] as? [[String: Any]],
              let songSection = sections.first(where: { ($0["type"] as? String) == "song" }),
              let hits = songSection["hits"] as? [[String: Any]] else {
            return nil
        }
        let candidates = hits.compactMap { $0["result"] as? [String: Any] }
        return bestMatch(candidates: candidates, targetTitle: targetTitle, targetArtist: targetArtist)?["url"] as? String
    }

    private static func bestMatch(candidates: [[String: Any]], targetTitle: String, targetArtist: String) -> [String: Any]? {
        let normTitle = targetTitle.lowercased()
        let normArtist = targetArtist.lowercased()
        var best: ([String: Any], Int)?

        for item in candidates {
            let title = (item["title"] as? String ?? "").lowercased()
            let artist = (item["artist_names"] as? String ?? "").lowercased()
            let titleMatches = !normTitle.isEmpty && (title == normTitle || title.contains(normTitle) || normTitle.contains(title))
            let artistMatches = !normArtist.isEmpty && (artist == normArtist || artist.contains(normArtist) || normArtist.contains(artist))
            guard titleMatches || artistMatches else { continue }

            var score = 0
            if title == normTitle { score += 50 } else if titleMatches { score += 25 }
            if artistMatches { score += (artist == normArtist ? 40 : 20) }

            let path = (item["path"] as? String ?? "").lowercased()
            if path.contains("translation") && !normTitle.contains("translation") { score -= 30 }
            if path.contains("türkçe") || path.contains("polskie-tlumaczenie") { score -= 40 }
            if path.contains("tracklist") || path.contains("album-art") { score -= 50 }
            guard score > 0 else { continue }

            if best == nil || score > best!.1 {
                best = (item, score)
            }
        }
        return best?.0
    }

    public static func parseHtml(_ html: String) -> [LyricLine]? {
        let containers = extractDivContainers(html: html, marker: "data-lyrics-container=\"true\"")
        let rawContainers = containers.isEmpty ? extractDivContainers(html: html, marker: "class=\"lyrics\"") : containers
        guard !rawContainers.isEmpty else { return nil }

        var combined = ""
        for container in rawContainers {
            var block = stripBalancedDivs(in: container, marker: "data-exclude-from-selection=\"true\"")
            block = stripBalancedDivs(in: block, marker: "LyricsHeader__Container")
            for pattern in [
                #"<script[^>]*>.*?</script>"#,
                #"<style[^>]*>.*?</style>"#,
                #"<button[^>]*>.*?</button>"#
            ] {
                if let rx = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
                    block = rx.stringByReplacingMatches(in: block, range: NSRange(block.startIndex..., in: block), withTemplate: "")
                }
            }
            block = brRegex.stringByReplacingMatches(in: block, range: NSRange(block.startIndex..., in: block), withTemplate: "\n")
            block = block.replacingOccurrences(of: "<p>", with: "\n", options: .caseInsensitive)
            block = tagRegex.stringByReplacingMatches(in: block, range: NSRange(block.startIndex..., in: block), withTemplate: "")
            let decoded = EnhancedLrcParser.decodeEntities(block)
            if !decoded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                combined += decoded + "\n"
            }
        }

        let cleaned = stripArtifacts(combined)
        let lines = textToLyricLines(cleaned)
        return lines.isEmpty ? nil : lines.indexedIds()
    }

    private static func stripBalancedDivs(in html: String, marker: String) -> String {
        var result = html
        var searchStart = result.startIndex
        while searchStart < result.endIndex,
              let markerRange = result.range(of: marker, options: .caseInsensitive, range: searchStart..<result.endIndex) {
            guard let openStart = result.range(of: "<div", options: [.backwards, .caseInsensitive], range: result.startIndex..<markerRange.lowerBound),
                  !result[openStart.upperBound..<markerRange.lowerBound].contains(">"),
                  let openEnd = result.range(of: ">", range: markerRange.upperBound..<result.endIndex) else {
                searchStart = markerRange.upperBound
                continue
            }
            var depth = 1
            var cursor = openEnd.upperBound
            var closeEnd = result.endIndex
            while depth > 0 && cursor < result.endIndex {
                let nextOpen = result.range(of: "<div", options: .caseInsensitive, range: cursor..<result.endIndex)
                let nextClose = result.range(of: "</div>", options: .caseInsensitive, range: cursor..<result.endIndex)
                if let c = nextClose, (nextOpen == nil || c.lowerBound < nextOpen!.lowerBound) {
                    depth -= 1
                    cursor = c.upperBound
                    if depth == 0 {
                        closeEnd = c.upperBound
                        break
                    }
                } else if let o = nextOpen {
                    depth += 1
                    cursor = o.upperBound
                } else {
                    break
                }
            }
            let resumeOffset = result.distance(from: result.startIndex, to: openStart.lowerBound)
            result.removeSubrange(openStart.lowerBound..<closeEnd)
            searchStart = result.index(result.startIndex, offsetBy: min(resumeOffset, result.count))
        }
        return result
    }

    private static func extractDivContainers(html: String, marker: String) -> [String] {
        var results: [String] = []
        var searchStart = html.startIndex
        while let markerRange = html.range(of: marker, options: .caseInsensitive, range: searchStart..<html.endIndex),
              let openStart = html.range(of: "<div", options: [.backwards, .caseInsensitive], range: html.startIndex..<markerRange.lowerBound),
              let openEnd = html.range(of: ">", range: markerRange.upperBound..<html.endIndex) {
            var depth = 1
            var cursor = openEnd.upperBound
            var endIdx = html.endIndex
            while depth > 0 && cursor < html.endIndex {
                let nextOpen = html.range(of: "<div", options: .caseInsensitive, range: cursor..<html.endIndex)
                let nextClose = html.range(of: "</div>", options: .caseInsensitive, range: cursor..<html.endIndex)
                if let c = nextClose, (nextOpen == nil || c.lowerBound < nextOpen!.lowerBound) {
                    depth -= 1
                    cursor = c.upperBound
                    if depth == 0 {
                        endIdx = c.lowerBound
                        break
                    }
                } else if let o = nextOpen {
                    depth += 1
                    cursor = o.upperBound
                } else {
                    break
                }
            }
            if endIdx > openEnd.upperBound {
                results.append(String(html[openEnd.upperBound..<endIdx]))
                searchStart = cursor
            } else {
                searchStart = markerRange.upperBound
            }
            _ = openStart
        }
        return results
    }

    private static func stripArtifacts(_ raw: String) -> String {
        var s = raw
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
        s = youMightAlsoLikeRegex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        s = trailingEmbedRegex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return s
    }

    private static let geniusBoilerplateRegex = try! NSRegularExpression(
        pattern: #"^(?:\d+\s+Contributors?|Contributors?|Translations|Read More|Get tickets as low as.*|See .* Live|.* Lyrics)$"#,
        options: .caseInsensitive
    )

    private static func textToLyricLines(_ text: String) -> [LyricLine] {
        var result: [LyricLine] = []
        var lastWasGap = false
        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let clean = trailingEmbedRegex.stringByReplacingMatches(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed), withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                let nsClean = clean as NSString
                let isLeadingBoilerplate = result.isEmpty || result.allSatisfy { $0.isGap }
                if geniusBoilerplateRegex.firstMatch(in: clean, range: NSRange(location: 0, length: nsClean.length)) != nil {
                    let lower = clean.lowercased()
                    if !lower.hasSuffix("lyrics") || isLeadingBoilerplate {
                        continue
                    }
                }
            }
            if clean.isEmpty {
                if !lastWasGap && !result.isEmpty {
                    result.append(LyricLine(timeMs: 0, text: ""))
                    lastWasGap = true
                }
            } else {
                result.append(LyricLine(timeMs: 0, text: clean))
                lastWasGap = false
            }
        }
        while result.first?.isGap == true { result.removeFirst() }
        while result.last?.isGap == true { result.removeLast() }
        return result
    }

    private static func cleanQuery(_ text: String) -> String {
        var cleaned = text.forLyricsSearch()
        cleaned = decorativeRegex.stringByReplacingMatches(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned), withTemplate: " ")
        cleaned = producerRegex.stringByReplacingMatches(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned), withTemplate: "")
        cleaned = cleaned.components(separatedBy: " | ").first ?? cleaned
        cleaned = cleaned.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
    }

    private static func splitFirst(_ text: String, using regex: NSRegularExpression) -> (String, String)? {
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let left = ns.substring(to: m.range.location).trimmingCharacters(in: .whitespacesAndNewlines)
        let right = ns.substring(from: m.range.location + m.range.length).trimmingCharacters(in: .whitespacesAndNewlines)
        return (left, right)
    }
}

// MARK: - YouTube Music & Transcript

public enum YouTubeLyricsProvider {
    private static let youtubeIdRegex = try! NSRegularExpression(pattern: #"^[A-Za-z0-9_-]{11}$"#)

    private static func isValidVideoId(_ id: String) -> Bool {
        youtubeIdRegex.firstMatch(in: id, range: NSRange(id.startIndex..., in: id)) != nil
    }

    public static func fetchYouTubeMusic(videoId: String) async -> LyricsArtifact? {
        guard isValidVideoId(videoId) else { return nil }
        guard let next = try? await InnertubeClient.shared.next(videoId: videoId, anonymous: true) else { return nil }

        let tabs = objectsNamed("tabRenderer", in: next)
        let localizedLabels: Set<String> = [
            "lyrics", "letras", "letra", "paroles", "songtext", "testo", "歌詞", "가사"
        ]
        let lyricsTab = tabs.first { tab in
            let matchesTitle = youtubeStrings(in: tab).contains { str in
                localizedLabels.contains(str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            }
            let matchesBrowsePrefix = objectsNamed("browseEndpoint", in: tab).contains { ep in
                (ep["browseId"] as? String)?.hasPrefix("MPLYt") == true
            }
            return matchesTitle || matchesBrowsePrefix
        } ?? (tabs.count > 1 ? tabs[1] : nil)

        guard let tab = lyricsTab,
              let endpoint = objectsNamed("browseEndpoint", in: tab).first,
              let browseId = endpoint["browseId"] as? String else {
            return nil
        }
        let params = endpoint["params"] as? String

        if let mobile = try? await InnertubeClient.shared.browseMobile(browseId: browseId, params: params) {
            if let lines = parseTimedLyrics(mobile) ?? parsePlainLyrics(mobile) {
                return LyricsSerializer.fromLines(source: .youtubeMusic, lines: lines)
            }
        }
        if let web = try? await InnertubeClient.shared.browse(browseId: browseId, params: params, anonymous: true),
           let lines = parsePlainLyrics(web) {
            return LyricsSerializer.fromLines(source: .youtubeMusic, lines: lines)
        }
        return nil
    }

    public static func fetchTranscript(videoId: String) async -> LyricsArtifact? {
        guard isValidVideoId(videoId),
              let response = try? await InnertubeClient.shared.transcript(videoId: videoId) else {
            return nil
        }
        let cues = objectsNamed("transcriptCueRenderer", in: response)
        let lines: [LyricLine] = cues.compactMap { cue in
            guard let start = (cue["startOffsetMs"] as? NSNumber)?.int64Value ?? (cue["startOffsetMs"] as? String).flatMap(Int64.init) else {
                return nil
            }
            let text = youtubeStrings(in: cue["cue"] as Any).joined()
                .trimmingCharacters(in: CharacterSet(charactersIn: " \n♪"))
            guard !text.isEmpty else { return nil }
            return LyricLine(timeMs: start, text: text)
        }.sorted { $0.timeMs < $1.timeMs }

        guard !lines.isEmpty else { return nil }
        return LyricsSerializer.fromLines(source: .youtubeTranscript, lines: lines.indexedIds())
    }

    private static func parseTimedLyrics(_ page: [String: Any]) -> [LyricLine]? {
        guard let arr = findArray("timedLyricsData", in: page) as? [[String: Any]] else { return nil }
        let lines: [LyricLine] = arr.compactMap { line in
            let text = (line["lyricLine"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty,
                  let cue = line["cueRange"] as? [String: Any],
                  let startStr = cue["startTimeMilliseconds"] as? String,
                  let start = Int64(startStr) else {
                return nil
            }
            let end = (cue["endTimeMilliseconds"] as? String).flatMap(Int64.init)
            return LyricLine(timeMs: start, text: text, sungUntilMs: end)
        }.sorted { $0.timeMs < $1.timeMs }
        return lines.isEmpty ? nil : lines.indexedIds()
    }

    private static func parsePlainLyrics(_ page: [String: Any]) -> [LyricLine]? {
        guard let shelf = objectsNamed("musicDescriptionShelfRenderer", in: page).first else { return nil }
        let text = youtubeStrings(in: shelf["description"] as Any).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { LyricLine(timeMs: 0, text: $0) }
        return lines.isEmpty ? nil : lines.indexedIds()
    }

    private static func objectsNamed(_ name: String, in element: Any) -> [[String: Any]] {
        var out: [[String: Any]] = []
        if let dict = element as? [String: Any] {
            for (k, v) in dict {
                if k == name, let obj = v as? [String: Any] {
                    out.append(obj)
                }
                out.append(contentsOf: objectsNamed(name, in: v))
            }
        } else if let arr = element as? [Any] {
            for item in arr {
                out.append(contentsOf: objectsNamed(name, in: item))
            }
        }
        return out
    }

    private static func findArray(_ name: String, in element: Any) -> [Any]? {
        if let dict = element as? [String: Any] {
            if let arr = dict[name] as? [Any] { return arr }
            for v in dict.values {
                if let found = findArray(name, in: v) { return found }
            }
        } else if let arr = element as? [Any] {
            for v in arr {
                if let found = findArray(name, in: v) { return found }
            }
        }
        return nil
    }

    private static func youtubeStrings(in element: Any) -> [String] {
        var out: [String] = []
        if let dict = element as? [String: Any] {
            if let direct = dict["text"] as? String {
                return [direct]
            }
            if let simple = dict["simpleText"] as? String {
                return [simple]
            }
            if let runs = dict["runs"] as? [[String: Any]] {
                for r in runs {
                    if let t = r["text"] as? String { out.append(t) }
                }
                return out
            }
            for v in dict.values {
                out.append(contentsOf: youtubeStrings(in: v))
            }
        } else if let arr = element as? [Any] {
            for v in arr {
                out.append(contentsOf: youtubeStrings(in: v))
            }
        }
        return out
    }
}
