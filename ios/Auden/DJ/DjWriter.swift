// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public final class DjWriter {
    public let language: String
    private let hour: Int
    private var lastUsed: [String: [Int]] = [:]
    private let lexicon: DjPronunciationLexicon

    public init(language: String = "es", hour: Int = Calendar.current.component(.hour, from: Date()), lexicon: DjPronunciationLexicon = .shared) {
        self.language = language.lowercased().hasPrefix("en") ? "en" : "es"
        self.hour = hour
        self.lexicon = lexicon
    }

    public func writeIntro(for block: DjBlock, previous: DjTrack? = nil, relaxed: Bool = false) -> String {
        guard let first = block.tracks.first else { return "" }
        let opener = openerText(for: first, theme: block.theme)
        let prev = previous?.title

        var line: String?
        switch block.theme {
        case .byArtist(let artist):
            let month = block.tracks.map(\.plays30).reduce(0, +)
            let ever = block.tracks.map(\.plays).reduce(0, +)
            let key = month >= 5 ? "intro_artist_recent" : (ever >= 20 ? "intro_artist_always" : "intro_artist_saved")
            line = pick(key, slots: ["artist": artist, "opener": opener, "prev": prev])
        case .byMood(let mood):
            let moment = pick(momentKey(), slots: [:])
            let key = ["focus", "chill", "energy", "acoustic"].contains(mood.rawValue) ? "intro_mood_\(mood.rawValue)" : "intro_theme"
            line = pick(key, slots: [
                "moment": moment,
                "moment_cap": moment?.capitalizingFirst(),
                "what": mood.displayTitle.lowercased(),
                "opener": opener,
                "prev": prev
            ])
        case .favorites:
            line = pick("intro_favorites", slots: ["opener": opener, "prev": prev])
        case .rediscover:
            if let ago = agoText(lastPlayedAtMs: first.lastPlayedAtMs) {
                line = pick("intro_rediscover", slots: ["ago": ago, "opener": opener, "prev": prev])
            }
            if line == nil {
                line = pick("intro_rediscover_plain", slots: ["opener": opener, "prev": prev])
            }
        case .fresh:
            line = pick("intro_fresh", slots: ["opener": opener, "prev": prev])
        case .mix:
            line = pick("intro_mix", slots: ["opener": opener, "prev": prev])
        case .discover:
            let seed = block.tracks.compactMap(\.because).first
            line = pick("intro_discover", slots: ["seed": seed, "opener": opener, "prev": prev])
                ?? pick("intro_discover_plain", slots: ["opener": opener, "prev": prev])
        case .byPlaylist(let name):
            line = pick("intro_playlist", slots: ["playlist": name, "opener": opener, "prev": prev])
        case .byRequest(let label, let taste):
            line = pick("intro_search", slots: [
                "what": label,
                "what_cap": label.capitalizingFirst(),
                "taste": taste,
                "opener": opener,
                "prev": prev
            ])
        case .byDecade, .byGenre, .byAlbum:
            line = pick("intro_theme", slots: ["what": what(block.theme), "opener": opener, "prev": prev])
        }

        var parts: [String] = []
        if previous == nil {
            if let greeting = pick(greetingKey(), slots: [:]) { parts.append(greeting) }
        }
        if relaxed {
            parts.append(language == "es"
                ? "Amplié un poco la mezcla para mantener un buen set."
                : "I widened the mix a bit to keep a strong set going.")
        }
        if let main = line { parts.append(main) }
        if let note = note(for: first, theme: block.theme) {
            parts.append(note)
        }
        return parts.joined(separator: " ")
    }

    public func prepareForVoice(_ displayLine: String, artistNames: [String]) -> String {
        lexicon.prepare(line: displayLine, language: language, names: artistNames)
    }

    private func note(for track: DjTrack, theme: DjTheme) -> String? {
        if track.plays30 >= 4 {
            return pick("note_repeat", slots: ["title": track.title, "n": "\(track.plays30)"])
        }
        if case .byPlaylist = theme { return nil }
        if let playlist = track.playlists.first {
            return pick("note_playlist", slots: ["title": track.title, "playlist": playlist])
        }
        if let album = track.album, let year = track.year {
            return pick("note_album_year", slots: ["title": track.title, "album": album, "year": "\(year)"])
        }
        return nil
    }

    private func openerText(for track: DjTrack, theme: DjTheme) -> String {
        if case .byArtist = theme { return track.title }
        return pick("by_artist", slots: ["title": track.title, "artist": track.artist]) ?? track.title
    }

    private func what(_ theme: DjTheme) -> String? {
        switch theme {
        case .byArtist(let a): return pick("what_artist", slots: ["artist": a])
        case .byDecade(let d):
            let s = d >= 2000 ? "\(d)" : "\(d % 100)"
            let label = language == "es" ? s : "the \(s)s"
            return pick("what_decade", slots: ["decade": label])
        case .byGenre(let g): return pick("what_genre", slots: ["genre": g])
        case .byAlbum(let al, let ar): return pick("what_album", slots: ["album": al, "artist": ar])
        case .favorites: return pick("what_favorites", slots: [:])
        case .fresh: return pick("what_fresh", slots: [:])
        case .rediscover: return pick("what_rediscover", slots: [:])
        default: return nil
        }
    }

    private func agoText(lastPlayedAtMs: Int64) -> String? {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        guard lastPlayedAtMs > 0 else { return nil }
        let months = Int((nowMs - lastPlayedAtMs) / (30 * 24 * 60 * 60 * 1000))
        if months >= 12 { return pick("ago_year", slots: [:]) }
        if months >= 2 { return pick("ago_months", slots: ["n": "\(months)"]) }
        return nil
    }

    private func greetingKey() -> String {
        switch hour {
        case 5...11: return "greeting_morning"
        case 12...18: return "greeting_afternoon"
        case 19...22: return "greeting_evening"
        default: return "greeting_night"
        }
    }

    private func momentKey() -> String {
        switch hour {
        case 5...11: return "moment_morning"
        case 12...18: return "moment_afternoon"
        case 19...22: return "moment_evening"
        default: return "moment_night"
        }
    }

    private func pick(_ key: String, slots: [String: String?]) -> String? {
        let bank = language == "en" ? Self.enPhrases : Self.esPhrases
        guard let list = bank[key], !list.isEmpty else { return nil }
        let usable = list.indices.filter { fill(list[$0], slots: slots) != nil }
        guard !usable.isEmpty else { return nil }
        let recent = lastUsed[key] ?? []
        let fresh = usable.filter { !recent.contains($0) }
        let pool = fresh.isEmpty ? usable : fresh
        let picked = pool[Int.random(in: 0..<pool.count)]
        var updated = recent + [picked]
        if updated.count > max(0, min(4, list.count - 1)) { updated.removeFirst() }
        lastUsed[key] = updated
        return fill(list[picked], slots: slots)
    }

    private func fill(_ template: String, slots: [String: String?]) -> String? {
        guard let rx = try? NSRegularExpression(pattern: #"\{(\w+)\}"#) else { return template }
        let ns = template as NSString
        let matches = rx.matches(in: template, range: NSRange(location: 0, length: ns.length))
        var out = template
        for m in matches.reversed() {
            let key = ns.substring(with: m.range(at: 1))
            guard let val = slots[key] ?? nil, !val.isEmpty, let range = Range(m.range, in: out) else {
                return nil
            }
            out.replaceSubrange(range, with: val)
        }
        return out
    }

    private static let esPhrases: [String: [String]] = [
        "greeting_morning": ["Buenos días.", "Arrancamos el día.", "Qué tal esta mañana."],
        "greeting_afternoon": ["Buenas tardes.", "Vamos con música para esta tarde.", "Aquí seguimos contigo."],
        "greeting_evening": ["Buenas noches.", "Cerrando el día con música.", "Aquí está tu DJ."],
        "greeting_night": ["Noche tranquila.", "Seguimos despiertos con buena música.", "Aquí tienes algo para esta noche."],
        "intro_artist_recent": ["Últimamente has estado escuchando mucho a {artist}. Vamos con {opener}.", "Más de {artist}, ya que anda sonando fuerte por aquí. Empezamos con {opener}.", "Eso fue {prev}. Seguimos en modo {artist} con {opener}."],
        "intro_artist_always": ["{artist} es de tus artistas de siempre, así que merece su propio set. Empezamos con {opener}.", "Un clásico tuyo: {artist}. Va {opener}.", "Eso fue {prev}. Ahora uno de tus habituales, {artist}, con {opener}."],
        "intro_artist_saved": ["Tienes bastante música guardada de {artist}. Vamos a darle su momento con {opener}.", "Un set de {artist} directo de tu biblioteca. Empezamos con {opener}.", "Eso fue {prev}. Ahora toca turno a {artist} con {opener}."],
        "intro_favorites": ["Estas son las canciones que más repites, empezando con {opener}.", "Tus favoritas, las que nunca fallan. Vamos con {opener}.", "Eso fue {prev}. Seguimos con tus favoritas: {opener}."],
        "intro_rediscover": ["Hace {ago} que no escuchabas estas, y antes sonaban mucho. Empezamos con {opener}.", "Recuerdas estas? Llevaban {ago} guardadas. Va {opener}."],
        "intro_rediscover_plain": ["Vamos a recuperar algunas canciones que tenías olvidadas. Empezamos con {opener}.", "Eso fue {prev}. Ahora algo que tenías un poco olvidado: {opener}."],
        "intro_fresh": ["Acabas de agregar estas canciones a tu biblioteca. Empezamos con {opener}.", "Lo más nuevo en tu colección. Primero, {opener}."],
        "intro_discover": ["Como escuchas bastante a {seed}, busqué algo nuevo por esa línea. Empezamos con {opener}.", "Si te gusta {seed}, quizá te atrape esto. Vamos con {opener}.", "Eso fue {prev}. Ahora algo nuevo siguiendo la línea de {seed}: {opener}."],
        "intro_discover_plain": ["Algo que todavía no has escuchado pero encaja contigo. Empezamos con {opener}.", "Un poco de aire fresco cerca de tus gustos. Va {opener}."],
        "intro_mix": ["Empezamos con un poco de todo de tu música. Va {opener}.", "Eso fue {prev}. Ahora otro bloque variado: {opener}."],
        "intro_playlist": ["Vamos a sacar canciones de tu playlist {playlist}. Empezamos con {opener}.", "Eso fue {prev}. Ahora cambiamos a tu playlist {playlist} con {opener}."],
        "intro_mood_focus": ["{moment_cap} pide algo para concentrarse. Empezamos con {opener}.", "Música estable para avanzar sin distracciones. Va {opener}."],
        "intro_mood_chill": ["{moment_cap} se presta para bajar el ritmo. Empezamos con {opener}.", "Eso fue {prev}. Vamos a bajar revoluciones con {opener}."],
        "intro_mood_energy": ["{moment_cap} pide más energía. Empezamos con {opener}.", "Eso fue {prev}. Subimos la energía con {opener}."],
        "intro_mood_acoustic": ["{moment_cap} va genial con algo acústico. Empezamos con {opener}.", "Guitarra, voz y una buena canción. Va {opener}."],
        "intro_search": ["Me puse a buscar {what} pensando en lo que escuchas. Empezamos con {opener}.", "Pediste {what}, así que armé esto tomando en cuenta {taste}. Abrimos con {opener}."],
        "intro_theme": ["Vamos con {what}. Empezamos con {opener}.", "Hoy toca {what}. Arrancamos con {opener}.", "Eso fue {prev}. Ahora cambiamos de aire con {what}: {opener}."],
        "what_artist": ["música de {artist}", "lo de {artist}"],
        "what_decade": ["música de los {decade}"],
        "what_genre": ["algo de {genre}"],
        "what_album": ["{album}, de {artist}"],
        "what_favorites": ["tus canciones favoritas"],
        "what_fresh": ["algo de música nueva"],
        "what_rediscover": ["algunas canciones que tenías olvidadas"],
        "ago_months": ["{n} meses"],
        "ago_year": ["más de un año"],
        "by_artist": ["{title}, de {artist}"],
        "note_repeat": ["Has escuchado {title} {n} veces este mes. Parece que te encanta."],
        "note_playlist": ["Esta viene directo de tu playlist {playlist}."],
        "note_album_year": ["Del álbum {album}, publicado en {year}."],
        "moment_morning": ["esta mañana"],
        "moment_afternoon": ["esta tarde"],
        "moment_evening": ["esta noche"],
        "moment_night": ["esta noche"]
    ]

    private static let enPhrases: [String: [String]] = [
        "greeting_morning": ["Good morning.", "Starting the day with music."],
        "greeting_afternoon": ["Good afternoon.", "Here is a fresh set for your afternoon."],
        "greeting_evening": ["Good evening.", "Winding down with your music."],
        "greeting_night": ["Late night session.", "Here is something for tonight."],
        "intro_artist_recent": ["You have had {artist} on repeat lately. Starting with {opener}.", "That was {prev}. Staying with {artist}: {opener}."],
        "intro_artist_always": ["{artist} is one of your all-time favorites. Up first: {opener}.", "That was {prev}. Now one of your regulars, {artist}, with {opener}."],
        "intro_artist_saved": ["You saved plenty of {artist}. Starting with {opener}.", "That was {prev}. Time for {artist} with {opener}."],
        "intro_favorites": ["Here are your most replayed tracks, starting with {opener}.", "That was {prev}. Back to your favorites: {opener}."],
        "intro_rediscover": ["It has been {ago} since these played. Starting with {opener}."],
        "intro_rediscover_plain": ["Let us dust off some tracks you left behind. Up first: {opener}."],
        "intro_fresh": ["Fresh additions from your library, starting with {opener}."],
        "intro_discover": ["Since you play {seed} a lot, here is something new nearby. Starting with {opener}.", "That was {prev}. Exploring near {seed} with {opener}."],
        "intro_discover_plain": ["Something you have not heard yet, close to your taste. Up first: {opener}."],
        "intro_mix": ["A little bit of everything from your library. Starting with {opener}."],
        "intro_playlist": ["Pulling a set from your {playlist} playlist, starting with {opener}."],
        "intro_mood_focus": ["{moment_cap} calls for steady focus. Starting with {opener}."],
        "intro_mood_chill": ["{moment_cap} calls for something mellow. Starting with {opener}."],
        "intro_mood_energy": ["{moment_cap} asks for more energy. Let us pick it up with {opener}."],
        "intro_mood_acoustic": ["Something stripped back and acoustic for {moment}. Up first: {opener}."],
        "intro_search": ["I put together {what} around your taste. Starting with {opener}."],
        "intro_theme": ["Let us go with {what}, starting with {opener}.", "That was {prev}. Changing the air with {what}: {opener}."],
        "what_artist": ["music by {artist}"],
        "what_decade": ["music from {decade}"],
        "what_genre": ["some {genre}"],
        "what_album": ["{album}, by {artist}"],
        "what_favorites": ["your favorites"],
        "what_fresh": ["something new"],
        "what_rediscover": ["something you had forgotten"],
        "ago_months": ["{n} months"],
        "ago_year": ["over a year"],
        "by_artist": ["{title}, by {artist}"],
        "note_repeat": ["You played {title} {n} times this month."],
        "note_playlist": ["Straight from your {playlist} playlist."],
        "note_album_year": ["Off the {year} record {album}."],
        "moment_morning": ["this morning"],
        "moment_afternoon": ["this afternoon"],
        "moment_evening": ["tonight"],
        "moment_night": ["tonight"]
    ]
}

public final class DjPronunciationLexicon: Sendable {
    public struct Entry: Sendable {
        public let name: String
        public let es: String?
        public let en: String?
    }

    public static let shared = DjPronunciationLexicon.loadBundled()
    private let entries: [String: Entry]

    public init(entries: [String: Entry]) {
        self.entries = entries
    }

    public static func loadBundled() -> DjPronunciationLexicon {
        guard let url = Bundle.main.url(forResource: "dj_pronunciations", withExtension: "tsv"),
              let content = try? String(contentsOf: url, encoding: .utf8) else {
            return DjPronunciationLexicon(entries: [:])
        }
        return parse(content)
    }

    public static func parse(_ text: String) -> DjPronunciationLexicon {
        var map: [String: Entry] = [:]
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let cols = line.components(separatedBy: "\t")
            let name = cols.first?.trimmingCharacters(in: .whitespaces) ?? ""
            guard !name.isEmpty else { continue }
            let es = cols.count > 1 ? cols[1].trimmingCharacters(in: .whitespaces) : ""
            let en = cols.count > 2 ? cols[2].trimmingCharacters(in: .whitespaces) : ""
            if es.isEmpty && en.isEmpty { continue }
            map[foldKey(name)] = Entry(name: name, es: es.isEmpty ? nil : es, en: en.isEmpty ? nil : en)
        }
        return DjPronunciationLexicon(entries: map)
    }

    public func spokenToName() -> [String: String] {
        var out: [String: String] = [:]
        for entry in entries.values {
            for spoken in [entry.es, entry.en].compactMap({ $0 }) {
                let k = Self.foldKey(spoken)
                if k.count >= 4 { out[k] = entry.name }
            }
        }
        return out
    }

    public func prepare(line: String, language: String, names: [String]) -> String {
        guard !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return line }
        let matchedDict = entries.values.map(\.name).filter { mentions(line, name: $0) }
        var seen: Set<String> = []
        var candidates: [String] = []
        for raw in names + matchedDict {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let k = Self.foldKey(trimmed)
            if trimmed.count >= 2 && seen.insert(k).inserted {
                candidates.append(trimmed)
            }
        }
        candidates.sort { $0.count > $1.count }

        var result = line
        for name in candidates {
            let entry = entries[Self.foldKey(name)]
            let spoken = (language == "es" ? entry?.es : entry?.en) ?? respell(name, language: language)
            guard let spoken, spoken != name else { continue }
            result = replaceWholeWord(in: result, name: name, with: spoken)
        }
        return result
    }

    public func respell(_ name: String, language: String) -> String? {
        var symbols = name.replacingOccurrences(of: "$", with: "s")
        if let bangRx = try? NSRegularExpression(pattern: #"(?<=\p{L})!(?=\p{L})"#) {
            let ns = symbols as NSString
            symbols = bangRx.stringByReplacingMatches(in: symbols, range: NSRange(location: 0, length: ns.length), withTemplate: "i")
        }
        if symbols != name && symbols.contains(where: \.isLetter) { return symbols }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...6).contains(trimmed.count),
              trimmed.allSatisfy(\.isLetter),
              !trimmed.contains(where: Self.isVowel) else {
            return nil
        }
        let table = language == "es" ? Self.lettersEs : Self.lettersEn
        return trimmed.lowercased().map { table[$0] ?? String($0) }.joined(separator: " ")
    }

    private func mentions(_ line: String, name: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: name)
        guard let rx = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}])\#(escaped)(?![\p{L}\p{N}])"#, options: .caseInsensitive) else {
            return line.localizedCaseInsensitiveContains(name)
        }
        let ns = line as NSString
        return rx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil
    }

    private func replaceWholeWord(in line: String, name: String, with replacement: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: name)
        guard let rx = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}])\#(escaped)(?![\p{L}\p{N}])"#, options: .caseInsensitive) else {
            return line
        }
        let ns = line as NSString
        return rx.stringByReplacingMatches(in: line, range: NSRange(location: 0, length: ns.length), withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
    }

    private static func isVowel(_ c: Character) -> Bool {
        let folded = String(c).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        return folded.first.map { "aeiouy".contains($0) } ?? false
    }

    private static func foldKey(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
        return String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private static let lettersEs: [Character: String] = [
        "a": "a", "b": "be", "c": "ce", "d": "de", "e": "e", "f": "efe", "g": "ge", "h": "hache",
        "i": "i", "j": "jota", "k": "ka", "l": "ele", "m": "eme", "n": "ene", "ñ": "eñe", "o": "o",
        "p": "pe", "q": "cu", "r": "erre", "s": "ese", "t": "te", "u": "u", "v": "uve",
        "w": "doble ve", "x": "equis", "y": "i griega", "z": "zeta"
    ]

    private static let lettersEn: [Character: String] = [
        "a": "ay", "b": "bee", "c": "see", "d": "dee", "e": "ee", "f": "eff", "g": "jee", "h": "aitch",
        "i": "eye", "j": "jay", "k": "kay", "l": "ell", "m": "em", "n": "en", "o": "oh", "p": "pee",
        "q": "cue", "r": "are", "s": "ess", "t": "tee", "u": "you", "v": "vee", "w": "double you",
        "x": "ex", "y": "why", "z": "zee"
    ]
}

private extension String {
    func capitalizingFirst() -> String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}
