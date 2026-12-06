// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public enum DjRequestParser {

    public static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
    }

    public static func parse(
        _ raw: String,
        pool: [DjTrack],
        aliases: [String: String] = [:],
        playlistNames: [String] = []
    ) -> DjRequest {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return DjRequest() }
        var q = fold(trimmed)
        var req = DjRequest(text: trimmed)

        // Exclusions ("sin reggaeton", "nada de Bad Bunny", "without X")
        let exclusions = extractExclusions(from: q)
        for ex in exclusions.tokens {
            if let g = genreIn(ex) {
                if !req.excludeGenres.contains(g) { req.excludeGenres.append(g) }
            } else if let a = artistIn(ex, pool: pool, aliases: aliases) {
                if !req.excludeArtists.contains(where: { $0.caseInsensitiveCompare(a) == .orderedSame }) {
                    req.excludeArtists.append(a)
                }
            } else {
                req.excludeArtists.append(ex)
            }
        }
        q = exclusions.remaining

        // Playlist match
        for name in playlistNames.sorted(by: { $0.count > $1.count }) where name.count >= 3 {
            if containsWord(q, fold(name)) {
                req.playlist = name
                break
            }
        }

        // Album match
        let albums = Array(Set(pool.compactMap(\.album).filter { $0.count >= 4 }))
            .sorted { $0.count > $1.count }
        for album in albums {
            if containsWord(q, fold(album)) {
                req.album = album
                break
            }
        }

        // Artist(s) match
        if let matchedArtist = artistIn(q, pool: pool, aliases: aliases) {
            req.artist = matchedArtist
            req.artists = [matchedArtist]
        }

        // Songs matched inside pool ("pon Creep", etc.)
        let matchedSongs = pool
            .filter { $0.title.count >= 4 && containsWord(q, fold($0.title)) }
            .prefix(5)
            .map(\.id)
        req.songIds = Array(matchedSongs)

        // Mood
        req.mood = moodIn(q)

        // Genre
        req.genre = genreIn(q)

        // Decades
        let decs = decadesIn(q)
        req.decades = decs
        req.decade = decs.first

        // Intent keywords
        req.favorites = matchesAnyWord(q, ["favoritas", "favoritos", "favorite", "favorites", "preferidas", "preferidos", "top", "most played", "mas escuchadas"])
        req.fresh = matchesAnyWord(q, ["nuevas", "nueva", "recien", "recent", "fresh", "latest", "ultimas"])
        req.rediscover = matchesAnyWord(q, ["olvidadas", "olvidado", "rediscover", "redescubrir", "throwback", "forgotten", "hace tiempo"])
        req.localOnly = matchesAnyWord(q, ["local", "locales", "descargadas", "descargas", "offline", "downloaded", "saved files", "archivos"])
        req.discover = matchesAnyWord(q, ["descubrir", "discover", "algo nuevo", "something new", "sorpresa", "recomendaciones", "new music"])

        // Strictness hints ("solo rock", "only 80s")
        if matchesAnyWord(q, ["solo", "solamente", "only", "strictly", "puro", "pura"]) {
            if req.genre != nil { req.strict.insert("genre") }
            if !req.allDecades.isEmpty { req.strict.insert("decade") }
            if req.mood != nil { req.strict.insert("mood") }
            if req.artist != nil { req.strict.insert("artists") }
        }

        // Catalogue queries if user asked for an unknown artist/query
        if !req.understood {
            let names = artistNamesIn(trimmed)
            if !names.isEmpty {
                req.searchNames = names
                req.queries = names
                req.catalogueOnly = true
                req.title = names.joined(separator: " & ")
            } else {
                req.queries = [trimmed]
                req.title = trimmed
            }
        }
        return req
    }

    public static func decadesIn(_ folded: String) -> [Int] {
        var s = folded
        var found: [Int] = []
        let addUnique: (Int) -> Void = { d in if !found.contains(d) { found.append(d) } }

        // Full 4-digit ranges e.g. 1980-2000
        if let rangeRegex = try? NSRegularExpression(pattern: #"\b((?:19|20)\d\d)\s*(?:a|al|hasta|to|through|-|y|and)\s*((?:19|20)\d\d)\b"#) {
            let ns = s as NSString
            for m in rangeRegex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                if let y1 = Int(ns.substring(with: m.range(at: 1))),
                   let y2 = Int(ns.substring(with: m.range(at: 2))) {
                    let from = (y1 / 10) * 10
                    let to = (y2 / 10) * 10
                    if from <= to {
                        for d in stride(from: from, through: to, by: 10) { addUnique(d) }
                    }
                }
            }
        }
        // Single 4-digit year or decade ("1994", "1990s", "2000s")
        if let decade4Regex = try? NSRegularExpression(pattern: #"\b((?:19|20)\d)0'?s?\b"#) {
            let ns = s as NSString
            for m in decade4Regex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                if let prefix = Int(ns.substring(with: m.range(at: 1))) { addUnique(prefix * 10) }
            }
        }

        // Spoken words
        let spokenMap: [(String, Int)] = [
            ("cincuentas", 1950), ("fifties", 1950),
            ("sesentas", 1960), ("sixties", 1960),
            ("setentas", 1970), ("seventies", 1970),
            ("ochentas", 1980), ("ochenta", 1980), ("eighties", 1980),
            ("noventas", 1990), ("noventa", 1990), ("nineties", 1990),
            ("dosmiles", 2000), ("dos mil", 2000), ("two thousands", 2000),
            ("dos mil diez", 2010), ("twenty tens", 2010)
        ]
        for (word, dec) in spokenMap where containsWord(s, word) { addUnique(dec) }

        // Short decades like "80s", "90", "'70s" with surrounding cue
        if let shortRegex = try? NSRegularExpression(pattern: #"(?<![0-9.])([0-9])0('?s)?(?![0-9])"#) {
            let ns = s as NSString
            let hasCue = s.contains("los ") || s.contains("las ") || s.contains("anos ") || s.contains("decada") || s.contains("decade") || s.contains("from ") || s.contains("the ")
            for m in shortRegex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                let hasS = m.range(at: 2).location != NSNotFound && m.range(at: 2).length > 0
                if hasS || hasCue, let d = Int(ns.substring(with: m.range(at: 1))) {
                    if (5...9).contains(d) { addUnique(1900 + d * 10) }
                    else if (0...2).contains(d) { addUnique(2000 + d * 10) }
                }
            }
        }
        _ = s
        return found
    }

    public static func genreIn(_ folded: String) -> String? {
        let cues: [(String, String)] = [
            ("reggaeton", "reggaeton"), ("perreo", "reggaeton"),
            ("hip hop", "hip-hop"), ("hip-hop", "hip-hop"), ("rap", "hip-hop"), ("trap", "hip-hop"),
            ("rock clasico", "rock"), ("indie rock", "rock"), ("alt rock", "rock"), ("rock", "rock"),
            ("synthpop", "pop"), ("k-pop", "pop"), ("kpop", "pop"), ("pop", "pop"),
            ("indie", "indie"), ("alternativo", "indie"), ("alternative", "indie"),
            ("electronica", "electronic"), ("electronic", "electronic"), ("house", "electronic"), ("techno", "electronic"), ("edm", "electronic"),
            ("regional mexicano", "regional mexicano"), ("corridos", "regional mexicano"),
            ("salsa", "salsa"), ("cumbia", "cumbia"), ("bachata", "bachata"), ("bolero", "bolero"), ("balada", "balada"),
            ("jazz", "jazz"), ("blues", "blues"), ("metal", "metal"), ("punk", "punk"), ("r&b", "r&b"), ("rnb", "r&b"), ("soul", "r&b"),
            ("folk", "folk"), ("acustica", "acoustic"), ("acoustic", "acoustic"), ("clasica", "classical"), ("classical", "classical"),
            ("lo-fi", "lo-fi"), ("lofi", "lo-fi"), ("ambient", "ambient"), ("soundtrack", "soundtrack"),
            ("country", "country"), ("disco", "disco"), ("funk", "funk"), ("latino", "latin"), ("latin", "latin")
        ]
        for (needle, genre) in cues where containsWord(folded, needle) {
            return genre
        }
        return nil
    }

    public static func moodIn(_ folded: String) -> DjMood? {
        let cues: [(DjMood, [String])] = [
            (.focus, ["concentra", "focus", "estudiar", "study", "trabajar", "work"]),
            (.chill, ["tranquil", "relaj", "chill", "calma", "suave", "mellow", "calm"]),
            (.energy, ["energi", "animad", "arriba", "energetic", "upbeat", "pump"]),
            (.acoustic, ["acustic", "acoustic", "unplugged"]),
            (.party, ["fiesta", "party", "bailar", "dance", "antro", "club"]),
            (.workout, ["entrenar", "gym", "workout", "correr", "running", "ejercicio"]),
            (.romantic, ["romantic", "amor", "love"]),
            (.melancholy, ["triste", "melancol", "sad", "heartbreak", "llorar"]),
            (.happy, ["feliz", "alegre", "happy", "buen humor", "feel good"]),
            (.sleep, ["dormir", "sleep", "descansar"]),
            (.roadTrip, ["viaje", "carretera", "road trip", "manejar", "driving"]),
            (.nostalgic, ["nostalgi", "recuerdo", "retro", "throwback"]),
            (.night, ["noche", "nocturn", "night", "madrugada", "midnight"]),
            (.coffee, ["cafe", "coffee", "mañana", "morning"]),
            (.rainy, ["lluvia", "rain", "nublado"])
        ]
        for (mood, words) in cues where words.contains(where: { containsWord(folded, $0) }) {
            return mood
        }
        return nil
    }

    public static func artistNamesIn(_ text: String) -> [String] {
        let filler: Set<String> = [
            "pon", "ponme", "pone", "poner", "dame", "reproduce", "toca", "tocame", "quiero", "escuchar", "oir",
            "play", "put", "on", "give", "me", "i", "want", "to", "hear", "listen", "can", "you", "algo",
            "something", "some", "musica", "music", "canciones", "cancion", "songs", "song", "temas",
            "de", "del", "by", "from", "of", "a", "la", "el", "lo", "mejor", "best", "mas", "more", "por", "favor", "please"
        ]
        let intent: Set<String> = ["sin", "para", "with", "without", "for", "and", "y", "que", "con", "cuando", "like", "como"]
        var tokens = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        while let first = tokens.first, filler.contains(fold(first)) {
            tokens.removeFirst()
        }
        let rest = tokens.joined(separator: " ")
        guard !rest.isEmpty else { return [] }
        let pattern = #"\s*(?:,|&|\+|\s(?:y|and|e|con|with|feat\.?|ft\.?)\s)\s*"#
        let parts: [String]
        if let rx = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
            let ns = rest as NSString
            let placeholder = rx.stringByReplacingMatches(in: rest, range: NSRange(location: 0, length: ns.length), withTemplate: "|||")
            parts = placeholder.components(separatedBy: "|||").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        } else {
            parts = [rest]
        }
        guard !parts.isEmpty && parts.count <= 4 else { return [] }
        for part in parts {
            let words = part.split(whereSeparator: \.isWhitespace).map(String.init)
            if words.count > 4 || words.contains(where: { intent.contains(fold($0)) }) { return [] }
        }
        return parts
    }

    public static func artistIn(_ foldedQuery: String, pool: [DjTrack], aliases: [String: String] = [:]) -> String? {
        let artists = Array(Set(pool.map(\.leadArtist))).filter { $0.count >= 2 }
        if let exact = artists
            .filter({ let f = fold($0); return foldedQuery.contains(f) && containsWord(foldedQuery, f) })
            .max(by: { $0.count < $1.count }) {
            return exact
        }
        let tokens = foldedQuery.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return nil }
        let fillerWords: Set<String> = ["de", "la", "el", "los", "las", "the", "a", "of", "by", "y", "and"]
        var windows: [String] = []
        for start in tokens.indices {
            var joined = ""
            for len in 1...4 {
                if start + len > tokens.count { break }
                joined += tokens[start + len - 1]
                if tokens[start..<(start + len)].allSatisfy({ fillerWords.contains($0) }) { continue }
                if joined.count >= 4 { windows.append(joined) }
            }
        }
        guard !windows.isEmpty else { return nil }
        let byKey = Dictionary(grouping: artists, by: { alnumKey($0) })
        for (alias, canonical) in aliases.sorted(by: { $0.key.count > $1.key.count }) where alias.count >= 4 {
            if windows.contains(where: { $0 == alias || (alias.count >= 6 && levenshtein($0, alias, limit: 1) <= 1) }) {
                if let found = byKey[alnumKey(canonical)]?.first { return found }
            }
        }
        var best: String?
        var bestDist = Int.max
        for artist in artists {
            let k = alnumKey(artist)
            guard k.count >= 5 else { continue }
            let allowed = k.count >= 9 ? 2 : 1
            for w in windows where abs(w.count - k.count) <= allowed {
                let d = levenshtein(w, k, limit: allowed)
                if d <= allowed && (d < bestDist || (d == bestDist && artist.count > (best?.count ?? 0))) {
                    best = artist
                    bestDist = d
                }
            }
        }
        return best
    }

    public static func containsWord(_ haystack: String, _ needle: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: needle)
        guard let rx = try? NSRegularExpression(pattern: #"(?<![a-z0-9])\#(escaped)(?![a-z0-9])"#, options: .caseInsensitive) else {
            return haystack.contains(needle)
        }
        let range = NSRange(haystack.startIndex..<haystack.endIndex, in: haystack)
        return rx.firstMatch(in: haystack, range: range) != nil
    }

    private static func matchesAnyWord(_ text: String, _ words: [String]) -> Bool {
        words.contains { containsWord(text, $0) }
    }

    private static func extractExclusions(from folded: String) -> (tokens: [String], remaining: String) {
        guard let rx = try? NSRegularExpression(pattern: #"(?:\bsin\b|\bnada de\b|\bexcepto\b|\bwithout\b|\bno\s+more\b)\s+([^,.;]+)"#, options: .caseInsensitive) else {
            return ([], folded)
        }
        let ns = folded as NSString
        let matches = rx.matches(in: folded, range: NSRange(location: 0, length: ns.length))
        var tokens: [String] = []
        var remaining = folded
        for m in matches.reversed() {
            let item = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !item.isEmpty { tokens.append(item) }
            if let r = Range(m.range, in: remaining) {
                remaining.replaceSubrange(r, with: " ")
            }
        }
        return (tokens, remaining)
    }

    private static func alnumKey(_ text: String) -> String {
        String(fold(text).unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private static func levenshtein(_ a: String, _ b: String, limit: Int) -> Int {
        let aChars = Array(a)
        let bChars = Array(b)
        if abs(aChars.count - bChars.count) > limit { return limit + 1 }
        var prev = Array(0...bChars.count)
        var curr = Array(repeating: 0, count: bChars.count + 1)
        for i in 1...max(1, aChars.count) {
            if aChars.isEmpty { break }
            curr[0] = i
            var rowMin = i
            for j in 1...max(1, bChars.count) {
                if bChars.isEmpty { break }
                let cost = aChars[i - 1] == bChars[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
                rowMin = min(rowMin, curr[j])
            }
            if rowMin > limit { return limit + 1 }
            swap(&prev, &curr)
        }
        return prev[bChars.count]
    }
}
