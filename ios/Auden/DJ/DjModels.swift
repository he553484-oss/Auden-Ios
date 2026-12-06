// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public enum DjMood: String, CaseIterable, Codable, Sendable {
    case energy
    case focus
    case chill
    case acoustic
    case party
    case workout
    case romantic
    case melancholy
    case happy
    case sleep
    case roadTrip
    case nostalgic
    case latin
    case night
    case coffee
    case rainy

    public var keywords: [String] {
        switch self {
        case .energy:
            return ["energetic", "upbeat", "dance", "edm", "electropop", "house", "techno", "drum and bass", "punk", "metal", "hip hop", "hip-hop", "rap", "trap", "rock", "funk", "disco", "energi", "animada", "ritmo"]
        case .focus:
            return ["instrumental", "classical", "ambient", "lo-fi", "lofi", "piano", "soundtrack", "score", "study", "focus", "minimal", "post-rock", "jazz", "concentra", "estudiar"]
        case .chill:
            return ["chill", "chillout", "lounge", "ambient", "downtempo", "lo-fi", "lofi", "soul", "r&b", "rnb", "dream pop", "shoegaze", "bossa", "indie folk", "tranquil", "relaj"]
        case .acoustic:
            return ["acoustic", "acustico", "folk", "singer-songwriter", "cantautor", "unplugged", "guitar", "piano"]
        case .party:
            return ["party", "fiesta", "dance", "club", "reggaeton", "perreo", "edm", "house", "hip hop", "pop", "latin pop", "disco"]
        case .workout:
            return ["workout", "gym", "entrenar", "cardio", "running", "hard rock", "metal", "hip-hop", "trap", "techno", "drum and bass"]
        case .romantic:
            return ["romantic", "romantico", "love", "amor", "balada", "ballad", "r&b", "soul", "bolero"]
        case .melancholy:
            return ["sad", "triste", "melancholy", "melancolia", "blues", "emo", "indie folk", "slow", "ballad", "heartbreak"]
        case .happy:
            return ["happy", "feliz", "alegre", "feel good", "sunshine", "pop", "disco", "funk", "ska"]
        case .sleep:
            return ["sleep", "dormir", "lullaby", "ambient", "meditation", "piano", "classical", "rain", "soft"]
        case .roadTrip:
            return ["road trip", "viaje", "carretera", "classic rock", "indie rock", "country", "pop rock", "synthwave"]
        case .nostalgic:
            return ["nostalgic", "nostalgia", "retro", "oldies", "classic", "90s", "80s", "70s", "bolero", "recuerdos"]
        case .latin:
            return ["latin", "latino", "reggaeton", "salsa", "bachata", "cumbia", "corridos", "regional", "pop latino", "urbano"]
        case .night:
            return ["night", "noche", "nocturno", "midnight", "dark", "synthwave", "r&b", "electronic", "deep house"]
        case .coffee:
            return ["coffee", "cafe", "morning", "mañana", "jazz", "bossa nova", "indie folk", "acoustic"]
        case .rainy:
            return ["rain", "lluvia", "cloudy", "indie", "acoustic", "lo-fi", "piano", "ambient"]
        }
    }

    public var displayTitle: String {
        switch self {
        case .energy: return "Con energía"
        case .focus: return "Para concentrarse"
        case .chill: return "Tranquilo"
        case .acoustic: return "Acústico"
        case .party: return "Fiesta"
        case .workout: return "Entrenamiento"
        case .romantic: return "Romántico"
        case .melancholy: return "Melancolía"
        case .happy: return "Alegre"
        case .sleep: return "Para dormir"
        case .roadTrip: return "Carretera"
        case .nostalgic: return "Nostalgia"
        case .latin: return "Ritmo latino"
        case .night: return "Nocturno"
        case .coffee: return "Café y calma"
        case .rainy: return "Día de lluvia"
        }
    }
}

public struct DjTrack: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let leadArtist: String
    public let album: String?
    public let art: String?
    public let localPath: String?
    public let durationSeconds: Int
    public let plays: Int
    public let plays30: Int
    public let lastPlayedAtMs: Int64
    public let addedAtMs: Int64
    public let genre: String?
    public let genreKey: String?
    public let year: Int?
    public let decade: Int?
    public let bpm: Double?
    public let trackNumber: Int?
    public let playlists: [String]
    public let discovery: Bool
    public let because: String?

    public init(
        id: String,
        title: String,
        artist: String,
        album: String? = nil,
        art: String? = nil,
        localPath: String? = nil,
        durationSeconds: Int = 0,
        plays: Int = 0,
        plays30: Int = 0,
        lastPlayedAtMs: Int64 = 0,
        addedAtMs: Int64 = 0,
        genre: String? = nil,
        year: Int? = nil,
        bpm: Double? = nil,
        trackNumber: Int? = nil,
        playlists: [String] = [],
        discovery: Bool = false,
        because: String? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.leadArtist = DjTrack.leadArtistOf(artist)
        self.album = album
        self.art = art
        self.localPath = localPath
        self.durationSeconds = durationSeconds
        self.plays = plays
        self.plays30 = plays30
        self.lastPlayedAtMs = lastPlayedAtMs
        self.addedAtMs = addedAtMs
        self.genre = genre
        self.genreKey = genre.flatMap { DjTrack.normalizeGenre($0) }
        self.year = year
        self.decade = year.flatMap { y in (1920...2039).contains(y) ? (y / 10) * 10 : nil }
        self.bpm = bpm
        self.trackNumber = trackNumber
        self.playlists = playlists
        self.discovery = discovery
        self.because = because
    }

    public func toSong() -> Song {
        let durText: String? = durationSeconds > 0
            ? String(format: "%d:%02d", durationSeconds / 60, durationSeconds % 60)
            : nil
        return Song(
            videoId: id,
            title: title,
            artist: artist,
            thumbnailUrl: art,
            durationText: durText,
            albumName: album,
            localPath: localPath
        )
    }

    public static func leadArtistOf(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Artista desconocido" }
        let separators = [" feat.", " ft.", " featuring ", " x ", " & ", ", "]
        var earliest = trimmed.endIndex
        for sep in separators {
            if let range = trimmed.range(of: sep, options: .caseInsensitive), range.lowerBound < earliest {
                earliest = range.lowerBound
            }
        }
        let head = String(trimmed[..<earliest]).trimmingCharacters(in: .whitespacesAndNewlines)
        return head.isEmpty ? trimmed : head
    }

    public static func normalizeGenre(_ raw: String) -> String? {
        let folded = DjRequestParser.fold(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !folded.isEmpty else { return nil }
        let table: [(String, String)] = [
            ("hip hop", "hip-hop"), ("hip-hop", "hip-hop"), ("rap", "hip-hop"), ("trap", "hip-hop"),
            ("reggaeton", "reggaeton"), ("perreo", "reggaeton"),
            ("rock", "rock"), ("alt rock", "rock"), ("indie rock", "rock"),
            ("pop", "pop"), ("synthpop", "pop"), ("electropop", "pop"),
            ("indie", "indie"), ("alternativo", "indie"), ("alternative", "indie"),
            ("electronic", "electronic"), ("electronica", "electronic"), ("edm", "electronic"), ("house", "electronic"), ("techno", "electronic"),
            ("latin", "latin"), ("latino", "latin"), ("urbano", "latin"),
            ("regional", "regional mexicano"), ("corridos", "regional mexicano"),
            ("salsa", "salsa"), ("cumbia", "cumbia"), ("bachata", "bachata"),
            ("r&b", "r&b"), ("rnb", "r&b"), ("soul", "r&b"),
            ("jazz", "jazz"), ("blues", "blues"), ("metal", "metal"), ("punk", "punk"),
            ("folk", "folk"), ("acoustic", "acoustic"), ("acustica", "acoustic"),
            ("classical", "classical"), ("clasica", "classical"),
            ("soundtrack", "soundtrack"), ("ost", "soundtrack"), ("banda sonora", "soundtrack"),
            ("lo-fi", "lo-fi"), ("lofi", "lo-fi"), ("ambient", "ambient"),
            ("bolero", "bolero"), ("balada", "balada"), ("country", "country"), ("disco", "disco"), ("funk", "funk")
        ]
        for (needle, normalized) in table where folded.contains(needle) {
            return normalized
        }
        return folded
    }
}

public enum DjThemeKind: String, Codable, Sendable {
    case artist, decade, genre, mood, album, favorites, rediscover, fresh, discover, playlist, mix, request
}

public enum DjTheme: Hashable, Sendable {
    case byArtist(String)
    case byDecade(Int)
    case byGenre(String)
    case byMood(DjMood)
    case byAlbum(album: String, artist: String)
    case favorites
    case rediscover
    case fresh
    case discover
    case byPlaylist(String)
    case mix
    case byRequest(label: String, taste: String?)

    public var key: String {
        switch self {
        case .byArtist(let a): return "artist:\(a.lowercased())"
        case .byDecade(let d): return "decade:\(d)"
        case .byGenre(let g): return "genre:\(g.lowercased())"
        case .byMood(let m): return "mood:\(m.rawValue)"
        case .byAlbum(let al, let ar): return "album:\(al.lowercased()):\(ar.lowercased())"
        case .favorites: return "favorites"
        case .rediscover: return "rediscover"
        case .fresh: return "fresh"
        case .discover: return "discover"
        case .byPlaylist(let p): return "playlist:\(p.lowercased())"
        case .mix: return "mix"
        case .byRequest(let l, _): return "request:\(l.lowercased())"
        }
    }

    public var kind: DjThemeKind {
        switch self {
        case .byArtist: return .artist
        case .byDecade: return .decade
        case .byGenre: return .genre
        case .byMood: return .mood
        case .byAlbum: return .album
        case .favorites: return .favorites
        case .rediscover: return .rediscover
        case .fresh: return .fresh
        case .discover: return .discover
        case .byPlaylist: return .playlist
        case .mix: return .mix
        case .byRequest: return .request
        }
    }
}

public struct DjBlock: Sendable {
    public let theme: DjTheme
    public let tracks: [DjTrack]
}

public struct DjRequest: Hashable, Codable, Sendable {
    public var text: String = ""
    public var artist: String? = nil
    public var decade: Int? = nil
    public var decades: [Int] = []
    public var genre: String? = nil
    public var mood: DjMood? = nil
    public var favorites: Bool = false
    public var fresh: Bool = false
    public var rediscover: Bool = false
    public var localOnly: Bool = false
    public var album: String? = nil
    public var playlist: String? = nil
    public var discover: Bool = false
    public var discoverSeed: String? = nil
    public var discoverFar: Bool = false
    public var artists: [String] = []
    public var excludeArtists: [String] = []
    public var excludeGenres: [String] = []
    public var songIds: [String] = []
    public var queries: [String] = []
    public var songQueries: [String] = []
    public var searchNames: [String] = []
    public var strict: Set<String> = []
    public var title: String? = nil
    public var catalogueOnly: Bool = false

    public var allDecades: [Int] {
        if !decades.isEmpty { return decades }
        return decade.map { [$0] } ?? []
    }

    public var needsCatalogue: Bool {
        !queries.isEmpty || !songQueries.isEmpty || !searchNames.isEmpty
    }

    public var understood: Bool {
        artist != null || !allDecades.isEmpty || genre != nil || mood != nil ||
        favorites || fresh || rediscover || localOnly || album != nil || playlist != nil ||
        discover || !artists.isEmpty || !excludeArtists.isEmpty || !excludeGenres.isEmpty ||
        !songIds.isEmpty || !queries.isEmpty || !songQueries.isEmpty
    }
}

public enum DjSection: String, CaseIterable, Hashable, Codable, Sendable {
    case start, comeBack, discover, moment, explore

    public var title: String {
        switch self {
        case .start: return "Para empezar"
        case .comeBack: return "Volver a escuchar"
        case .discover: return "Descubrir"
        case .moment: return "Según el momento"
        case .explore: return "Explora tu música"
        }
    }
}

public enum DjCardKind: String, Codable, Hashable, Sendable {
    case quickMix, surprise, favorites
    case forget, lostArtist, lostAlbum
    case discoverNear, discoverArtist, discoverFar
    case moment
    case themeArtist, themeGenre, themeDecade, themeAlbum
}

public struct DjSetCard: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let section: DjSection
    public let kind: DjCardKind
    public let subject: String?
    public let mood: DjMood?
    public let number: Int?
    public let songsCount: Int
    public let preview: [String]
    public let covers: [String]
    public let regenerable: Bool
    public let request: DjRequest?

    public var title: String {
        switch kind {
        case .quickMix: return "Mix rápido"
        case .surprise: return "Sorpréndeme"
        case .favorites: return "Tus favoritas"
        case .forget: return "Las que dejaste atrás"
        case .lostArtist: return subject.map { "Vuelve a \($0)" } ?? "Artista olvidado"
        case .lostAlbum: return subject ?? "Disco olvidado"
        case .discoverNear: return "Descubrimiento cercano"
        case .discoverArtist: return subject.map { "Como \($0)" } ?? "Para descubrir"
        case .discoverFar: return "Más lejos de lo habitual"
        case .moment: return mood?.displayTitle ?? "Para este momento"
        case .themeArtist: return subject ?? "Artista"
        case .themeGenre: return subject ?? "Género"
        case .themeDecade: return number.map { "Los \($0 >= 2000 ? "\($0)" : "\($0 % 100)")" } ?? "Década"
        case .themeAlbum: return subject ?? "Álbum"
        }
    }

    public var subtitle: String {
        var parts: [String] = []
        if songsCount > 0 { parts.append("\(songsCount) canciones") }
        if !preview.isEmpty { parts.append(preview.joined(separator: " · ")) }
        return parts.isEmpty ? (request?.text ?? "") : parts.joined(separator: " · ")
    }
}

public struct DjHome: Sendable {
    public let sections: [(DjSection, [DjSetCard])]
    public var all: [DjSetCard] { sections.flatMap { $0.1 } }
    public static let empty = DjHome(sections: [])
}

public struct DjClip: Identifiable, Hashable, Sendable {
    public let id: String
    public let text: String
    public let localPath: String?
    public let hasAudio: Bool
    public let createdAt: Date
}

public struct DjSavedEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let cardId: String?
    public let title: String
    public let subtitle: String
    public let request: DjRequest
    public let covers: [String]
    public let songs: [Song]
    public let saved: Bool
    public let startedAt: Date
}

public enum DjProblem: String, Sendable {
    case tooFewSongs
    case noPlayer
    case nothingMatched
}

public enum DjSpeechError: Equatable, Sendable {
    case noKey
    case keyRejected
    case noCredit
    case rateLimited
    case unavailable
    case network

    public var localizedDescription: String {
        switch self {
        case .noKey: return "Sin clave FISH_API_KEY: mostrando guion solo en texto."
        case .keyRejected: return "Clave de Fish Audio rechazada; usando modo texto."
        case .noCredit: return "Sin crédito en Fish Audio; usando modo texto."
        case .rateLimited: return "Límite temporal en Fish Audio; usando modo texto."
        case .unavailable: return "Fish Audio ocupado temporalmente; usando modo texto."
        case .network: return "Sin conexión con Fish Audio; usando modo texto."
        }
    }
}
