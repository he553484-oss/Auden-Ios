// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public final class DjPlanner {
    public static let defaultBlockSize = 8
    public static let minBlock = 4
    private static let recentThemesCap = 4
    private static let artistCooldownSets = 2
    private static let recentPenaltyWeight = 3.0
    private static let nearRecentCount = 60
    private static let openerMemoryCap = 40
    private static let familiarShare = 0.7
    private static let favoriteMinPlays = 3
    private static let rediscoverMinPlays = 5
    private static let dayMs: Int64 = 24 * 60 * 60 * 1000
    private static let rediscoverAfterMs: Int64 = 90 * dayMs
    private static let freshMs: Int64 = 45 * dayMs

    private var pool: [DjTrack]
    private var genresOf: (String) -> [String]
    private var nowMs: Int64
    private var calendar: Calendar
    private var blockSize: Int

    private var usedIds: Set<String> = []
    private var recentlyIds: Set<String>
    private var nearRecentIds: Set<String>
    private var recentArtists: [[String]] = []
    private var recentThemes: [DjTheme] = []
    private var pastOpeners: [String] = []
    private var pastOpenerSet: Set<String> = []
    private var previousBlock: DjBlock?
    private var bias: [String: Double] = [:]
    private var avoidedArtists: Set<String> = []

    public private(set) var lastRelaxed: Bool = false

    public init(
        pool: [DjTrack],
        genresOf: @escaping (String) -> [String] = { _ in [] },
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        calendar: Calendar = .current,
        blockSize: Int = DjPlanner.defaultBlockSize,
        recentlyPlayedIds: [String] = []
    ) {
        self.pool = pool
        self.genresOf = genresOf
        self.nowMs = nowMs
        self.calendar = calendar
        self.blockSize = max(1, blockSize)
        self.recentlyIds = Set(recentlyPlayedIds)
        self.nearRecentIds = Set(recentlyPlayedIds.prefix(DjPlanner.nearRecentCount))
    }

    public func updatePool(_ tracks: [DjTrack]) {
        self.pool = tracks
    }

    public func markPlayed(_ ids: [String]) {
        for id in ids {
            usedIds.insert(id)
            nearRecentIds.insert(id)
            recentlyIds.insert(id)
        }
    }

    public func noteFeedback(track: DjTrack, delta: Double) {
        let key = "artist:\(track.leadArtist.lowercased())"
        let current = bias[key] ?? 1.0
        bias[key] = min(3.0, max(0.2, current * (delta >= 0 ? 1.5 : 0.45)))
        if delta < -0.5 {
            avoidedArtists.insert(track.leadArtist.lowercased())
        }
    }

    public func nextBlock(request: DjRequest? = nil, allowEmpty: Bool = false) -> DjBlock? {
        lastRelaxed = false
        let scope = scopedPool(for: request)
        guard !scope.isEmpty else { return nil }

        let surprise = request == nil || !(request?.understood ?? false)
        var pickedTracks: [DjTrack] = []
        var pickedTheme: DjTheme = .mix

        // If user asked for specific songs, open with them
        if let req = request, !req.songIds.isEmpty {
            let songMap = Dictionary(uniqueKeysWithValues: scope.map { ($0.id, $0) })
            let explicit = req.songIds.compactMap { songMap[$0] }.filter { !usedIds.contains($0.id) }
            pickedTracks.append(contentsOf: explicit)
        }

        let candidates = candidateThemes(in: scope, request: request, surprise: surprise)
        var bestScore = -Double.infinity
        var bestTheme: DjTheme?
        var bestEligible: [DjTrack] = []

        for theme in candidates {
            let tracks = eligibleTracks(for: theme, in: scope, surprise: surprise, allowResting: false)
            guard tracks.count >= DjPlanner.minBlock || (!surprise && !tracks.isEmpty) else { continue }
            let score = scoreTheme(theme, tracks: tracks, request: request)
            if score > bestScore {
                bestScore = score
                bestTheme = theme
                bestEligible = tracks
            }
        }

        if bestTheme == nil {
            for theme in candidates {
                let tracks = eligibleTracks(for: theme, in: scope, surprise: surprise, allowResting: true)
                guard !tracks.isEmpty else { continue }
                let score = scoreTheme(theme, tracks: tracks, request: request)
                if score > bestScore {
                    bestScore = score
                    bestTheme = theme
                    bestEligible = tracks
                }
            }
        }

        if let theme = bestTheme, !bestEligible.isEmpty {
            pickedTheme = theme
            let assembled = assembleSet(theme: theme, eligible: bestEligible, surprise: surprise)
            for t in assembled where !pickedTracks.contains(where: { $0.id == t.id }) {
                pickedTracks.append(t)
            }
        } else {
            let fallback = scope.filter { !usedIds.contains($0.id) && !avoidedArtists.contains($0.leadArtist.lowercased()) }
            let use = fallback.isEmpty ? scope : fallback
            guard !use.isEmpty || allowEmpty else { return nil }
            pickedTheme = (request?.understood == true)
                ? .byRequest(label: request?.title ?? request?.text ?? "Tu selección", taste: nil)
                : .mix
            pickedTracks = assembleSet(theme: pickedTheme, eligible: use, surprise: surprise)
        }

        guard !pickedTracks.isEmpty else { return nil }
        let limited = Array(pickedTracks.prefix(blockSize))
        recordBlock(theme: pickedTheme, tracks: limited)
        let block = DjBlock(theme: pickedTheme, tracks: limited)
        previousBlock = block
        return block
    }

    private func recordBlock(theme: DjTheme, tracks: [DjTrack]) {
        for t in tracks { usedIds.insert(t.id) }
        recentThemes.append(theme)
        if recentThemes.count > DjPlanner.recentThemesCap { recentThemes.removeFirst() }
        let artists = Array(Set(tracks.map { $0.leadArtist.lowercased() }))
        recentArtists.append(artists)
        if recentArtists.count > DjPlanner.artistCooldownSets { recentArtists.removeFirst() }
        if let opener = tracks.first {
            pastOpeners.append(opener.id)
            pastOpenerSet.insert(opener.id)
            if pastOpeners.count > DjPlanner.openerMemoryCap {
                let dropped = pastOpeners.removeFirst()
                if !pastOpeners.contains(dropped) { pastOpenerSet.remove(dropped) }
            }
        }
    }

    private func candidateThemes(in scope: [DjTrack], request: DjRequest?, surprise: BooleanProxy) -> [DjTheme] {
        var out: [DjTheme] = []
        if let album = request?.album, let artist = request?.artist ?? scope.first(where: { $0.album?.caseInsensitiveCompare(album) == .orderedSame })?.leadArtist {
            out.append(.byAlbum(album: album, artist: artist))
        }
        if let playlist = request?.playlist {
            out.append(.byPlaylist(playlist))
        }

        let byArtist = Dictionary(grouping: scope, by: { $0.leadArtist.lowercased() })
        for (_, ts) in byArtist where ts.count >= DjPlanner.minBlock {
            out.append(.byArtist(ts[0].leadArtist))
        }
        let decCounts = Dictionary(grouping: scope.compactMap(\.decade), by: { $0 })
        for (d, items) in decCounts where items.count >= DjPlanner.minBlock {
            out.append(.byDecade(d))
        }
        let genCounts = Dictionary(grouping: scope.compactMap(\.genreKey), by: { $0 })
        for (g, items) in genCounts where items.count >= DjPlanner.minBlock {
            out.append(.byGenre(g))
        }
        for mood in DjMood.allCases {
            if scope.filter({ Self.matchesMood($0, mood: mood, genres: genresOf($0.leadArtist)) }).count >= DjPlanner.minBlock {
                out.append(.byMood(mood))
            }
        }
        let albumGroups = Dictionary(grouping: scope.filter { !($0.album ?? "").isEmpty }, by: { "\(($0.album ?? "").lowercased()):\($0.leadArtist.lowercased())" })
        for (_, ts) in albumGroups where ts.count >= DjPlanner.minBlock {
            if let al = ts[0].album {
                out.append(.byAlbum(album: al, artist: ts[0].leadArtist))
            }
        }
        out.append(.favorites)
        out.append(.rediscover)
        out.append(.fresh)
        if request?.discover == true && scope.contains(where: \.discovery) {
            out.append(.discover)
        }

        let recentKeys = Set(recentThemes.map(\.key))
        let lastKind = previousBlock?.theme.kind
        let fresh = out.filter { !recentKeys.contains($0.key) && ($0.kind != lastKind || (!surprise && request?.understood == true)) }
        return fresh.isEmpty ? out.filter { !recentKeys.contains($0.key) } : fresh
    }

    private func eligibleTracks(for theme: DjTheme, in scope: [DjTrack], surprise: Bool, allowResting: Bool) -> [DjTrack] {
        let base = scope.filter { t in
            !usedIds.contains(t.id) &&
            !avoidedArtists.contains(t.leadArtist.lowercased()) &&
            matches(theme: theme, track: t)
        }
        guard surprise else { return base }
        let fresher = base.filter { !recentlyIds.contains($0.id) }
        let open = Set(fresher.map { $0.leadArtist.lowercased() }).count >= 2 * DjPlanner.minBlock ? fresher : base
        if !recentArtists.isEmpty {
            for depth in stride(from: recentArtists.count, through: 1, by: -1) {
                let resting = Set(recentArtists.suffix(depth).flatMap { $0 })
                let rested = open.filter { !resting.contains($0.leadArtist.lowercased()) }
                if Set(rested.map { $0.leadArtist.lowercased() }).count >= DjPlanner.minBlock {
                    return rested
                }
            }
        }
        return allowResting ? open : []
    }

    private func matches(theme: DjTheme, track t: DjTrack) -> Bool {
        switch theme {
        case .byArtist(let a): return t.leadArtist.caseInsensitiveCompare(a) == .orderedSame
        case .byDecade(let d): return t.decade == d
        case .byGenre(let g): return t.genreKey == g
        case .byMood(let m): return Self.matchesMood(t, mood: m, genres: genresOf(t.leadArtist))
        case .byAlbum(let al, let ar):
            return (t.album ?? "").caseInsensitiveCompare(al) == .orderedSame && t.leadArtist.caseInsensitiveCompare(ar) == .orderedSame
        case .favorites: return t.plays >= DjPlanner.favoriteMinPlays
        case .rediscover:
            return t.plays >= DjPlanner.rediscoverMinPlays && t.lastPlayedAtMs > 0 && t.lastPlayedAtMs < nowMs - DjPlanner.rediscoverAfterMs
        case .fresh:
            return t.addedAtMs > 0 && (nowMs - t.addedAtMs) <= DjPlanner.freshMs && t.localPath != nil
        case .discover: return t.discovery
        case .byPlaylist(let p): return t.playlists.contains(where: { $0.caseInsensitiveCompare(p) == .orderedSame })
        case .mix, .byRequest: return true
        }
    }

    private func scoreTheme(_ theme: DjTheme, tracks: [DjTrack], request: DjRequest?) -> Double {
        let date = Date(timeIntervalSince1970: Double(nowMs) / 1000.0)
        let hour = calendar.component(.hour, from: date)
        let weekday = calendar.component(.weekday, from: date)
        let weekend = weekday == 1 || weekday == 7

        let p: Double = {
            switch theme {
            case .byMood(let m): return Self.moodPrior(m, hour: hour, weekend: weekend)
            case .favorites, .fresh: return 0.6
            case .rediscover: return (19...22).contains(hour) || !(5...11).contains(hour) ? 0.9 : 0.4
            case .discover: return 0.7
            case .byPlaylist: return 0.9
            case .byRequest: return 0.0
            default: return 0.5
            }
        }()
        let aff = tracks.map(fit).sorted(by: >).prefix(blockSize).reduce(0, +) / Double(max(1, blockSize))
        let nov = theme.kind == previousBlock?.theme.kind ? 0.4 : 1.0
        let rel = relatedness(tracks)
        let reqScore = requestMatch(theme, request: request)
        let aBias: Double = {
            if case .byArtist(let a) = theme { return bias["artist:\(a.lowercased())"] ?? 1.0 }
            return 1.0
        }()
        return (p + 0.5 * aff + 0.4 * nov + 0.4 * rel + 3.0 * reqScore) * aBias
    }

    private func requestMatch(_ theme: DjTheme, request: DjRequest?) -> Double {
        guard let r = request else { return 0 }
        switch theme {
        case .favorites: return r.favorites ? 1 : 0
        case .fresh: return r.fresh ? 1 : 0
        case .rediscover: return r.rediscover ? 1 : 0
        case .byArtist(let a):
            return (r.artist?.caseInsensitiveCompare(a) == .orderedSame || r.artists.contains { $0.caseInsensitiveCompare(a) == .orderedSame }) ? 1 : 0
        case .byDecade(let d): return r.allDecades.contains(d) ? 1 : 0
        case .byGenre(let g): return r.genre == g ? 1 : 0
        case .byMood(let m): return r.mood == m ? 1 : 0
        case .byAlbum(let al, _): return r.album?.caseInsensitiveCompare(al) == .orderedSame ? 1 : 0
        case .byPlaylist(let p): return r.playlist?.caseInsensitiveCompare(p) == .orderedSame ? 1 : 0
        case .discover: return r.discover ? 1 : 0
        default: return 0
        }
    }

    private func fit(_ t: DjTrack) -> Double {
        log(1.0 + Double(t.plays)) + 1.5 * log(1.0 + Double(t.plays30))
    }

    private func relatedness(_ tracks: [DjTrack]) -> Double {
        guard let before = previousBlock else { return 0.5 }
        let a = attributes(of: before.tracks)
        let b = attributes(of: tracks)
        let unionCount = a.union(b).count
        return unionCount == 0 ? 0 : Double(a.intersection(b).count) / Double(unionCount)
    }

    private func attributes(of tracks: [DjTrack]) -> Set<String> {
        var set: Set<String> = []
        for t in tracks {
            set.insert("artist:\(t.leadArtist.lowercased())")
            if let g = t.genreKey { set.insert("genre:\(g)") }
            if let d = t.decade { set.insert("decade:\(d)") }
        }
        return set
    }

    private func assembleSet(theme: DjTheme, eligible: [DjTrack], surprise: Bool) -> [DjTrack] {
        let artistsCount = Set(eligible.map { $0.leadArtist.lowercased() }).count
        let n: Int
        if case .mix = theme { n = min(blockSize, eligible.count) }
        else if surprise { n = min(blockSize, artistsCount) }
        else { n = min(blockSize, eligible.count) }

        if case .byAlbum = theme {
            return Array(eligible.sorted { ($0.trackNumber ?? Int.max) < ($1.trackNumber ?? Int.max) }.prefix(n))
        }
        if case .fresh = theme {
            return Array(eligible.sorted { $0.addedAtMs > $1.addedAtMs }.prefix(n))
        }

        let artistCap: Int
        switch theme {
        case .mix, .byArtist: artistCap = max(1, n)
        default: artistCap = surprise ? 1 : 2
        }

        let ranked = eligible.map { t -> (DjTrack, Double) in
            let jitter = Double.random(in: -1.6...1.6)
            let pen: Double = nearRecentIds.contains(t.id) ? (2 * DjPlanner.recentPenaltyWeight) : (recentlyIds.contains(t.id) ? DjPlanner.recentPenaltyWeight : 0)
            return (t, 0.3 * fit(t) + jitter - pen)
        }.sorted { $0.1 > $1.1 }.map(\.0)

        let familiar = ranked.filter { !$0.discovery && $0.plays > 0 }
        let newer = ranked.filter { $0.discovery || $0.plays == 0 }
        let familiarTarget = surprise ? Int((Double(n) * DjPlanner.familiarShare).rounded()) : n

        var perArtist: [String: Int] = [:]
        var picked: [DjTrack] = []
        func take(from source: [DjTrack], limit: Int) {
            for t in source {
                if picked.count >= limit { break }
                if picked.contains(where: { $0.id == t.id }) { continue }
                let key = t.leadArtist.lowercased()
                let count = perArtist[key] ?? 0
                if count >= artistCap { continue }
                perArtist[key] = count + 1
                picked.append(t)
            }
        }

        if surprise {
            take(from: familiar, limit: familiarTarget)
            take(from: newer, limit: n)
            take(from: familiar, limit: n)
        } else {
            take(from: ranked, limit: n)
            if picked.count < n {
                for t in ranked where !picked.contains(where: { $0.id == t.id }) && picked.count < n {
                    picked.append(t)
                }
            }
        }
        return flow(picked, surprise: surprise)
    }

    private func flow(_ tracks: [DjTrack], surprise: Bool) -> [DjTrack] {
        guard tracks.count > 2 else { return tracks }
        var left = tracks
        let opener = pickOpener(from: left)
        var out: [DjTrack] = [opener]
        if let idx = left.firstIndex(where: { $0.id == opener.id }) { left.remove(at: idx) }
        while !left.isEmpty {
            let last = out.last!
            var bestIdx = 0
            var bestDist = Double.infinity
            for i in left.indices {
                let d = flowDistance(last, left[i], surprise: surprise)
                if d < bestDist { bestDist = d; bestIdx = i }
            }
            out.append(left.remove(at: bestIdx))
        }
        return out
    }

    private func pickOpener(from tracks: [DjTrack]) -> DjTrack {
        let open = tracks.filter { !pastOpenerSet.contains($0.id) }
        let source = open.isEmpty ? tracks : open
        let weights = source.map { (fit($0) + 1.0) * (nearRecentIds.contains($0.id) ? 0.4 : 1.0) }
        let total = weights.reduce(0, +)
        var roll = Double.random(in: 0...max(0.0001, total))
        for (i, w) in weights.enumerated() {
            roll -= w
            if roll <= 0 { return source[i] }
        }
        return source.last ?? tracks[0]
    }

    private func flowDistance(_ a: DjTrack, _ b: DjTrack, surprise: Bool) -> Double {
        var d = 0.0
        if a.leadArtist.caseInsensitiveCompare(b.leadArtist) == .orderedSame { d += surprise ? 4.0 : 2.0 }
        if let alA = a.album, !alA.isEmpty, alA.caseInsensitiveCompare(b.album ?? "") == .orderedSame {
            d += surprise ? 6.0 : 1.0
        }
        if let bpmA = a.bpm, let bpmB = b.bpm { d += abs(bpmA - bpmB) / 40.0 }
        return d + Double.random(in: 0...0.01)
    }

    private func scopedPool(for request: DjRequest?) -> [DjTrack] {
        guard let req = request, req.understood else { return pool }
        let keepMood = req.strict.contains("mood")
        let keepGenre = req.strict.contains("genres") || req.strict.contains("genre")
        let keepDecade = req.strict.contains("decades") || req.strict.contains("decade")

        var r1 = req
        var r2 = req; r2.localOnly = false
        var r3 = r2; if !keepMood { r3.mood = nil }
        var r4 = r3; if !keepGenre { r4.genre = nil }
        var r5 = r4; if !keepDecade { r5.decade = nil; r5.decades = [] }

        for (idx, step) in [r1, r2, r3, r4, r5].enumerated() {
            let filtered = pool.filter { passesFilter($0, step) }
            if filtered.count >= DjPlanner.minBlock {
                lastRelaxed = idx > 0
                return filtered
            }
        }
        lastRelaxed = true
        let allowed = pool.filter { allowedByExclusions($0, req) }
        return allowed.count >= DjPlanner.minBlock ? allowed : pool
    }

    private func allowedByExclusions(_ t: DjTrack, _ r: DjRequest) -> Bool {
        if !r.excludeArtists.isEmpty {
            if r.excludeArtists.contains(where: { t.leadArtist.caseInsensitiveCompare($0) == .orderedSame || t.artist.localizedCaseInsensitiveContains($0) }) {
                return false
            }
        }
        if !r.excludeGenres.isEmpty {
            let own = [t.genreKey].compactMap { $0 } + genresOf(t.leadArtist).compactMap { DjTrack.normalizeGenre($0) }
            let folded = own.map { DjRequestParser.fold($0) }
            if r.excludeGenres.contains(where: { ex in folded.contains { $0 == ex || $0.contains(ex) } }) {
                return false
            }
        }
        return true
    }

    private func passesFilter(_ t: DjTrack, _ r: DjRequest) -> Bool {
        guard allowedByExclusions(t, r) else { return false }
        if let a = r.artist, t.leadArtist.caseInsensitiveCompare(a) != .orderedSame { return false }
        if !r.artists.isEmpty, !r.artists.contains(where: { t.leadArtist.caseInsensitiveCompare($0) == .orderedSame }) { return false }
        if !r.allDecades.isEmpty, let d = t.decade, !r.allDecades.contains(d) { return false }
        if !r.allDecades.isEmpty && t.decade == nil { return false }
        if let g = r.genre, t.genreKey != g { return false }
        if let m = r.mood, !Self.matchesMood(t, mood: m, genres: genresOf(t.leadArtist)) { return false }
        if let al = r.album, (t.album ?? "").caseInsensitiveCompare(al) != .orderedSame { return false }
        if let p = r.playlist, !t.playlists.contains(where: { $0.caseInsensitiveCompare(p) == .orderedSame }) { return false }
        if r.discover && !t.discovery { return false }
        if r.localOnly && t.localPath == nil { return false }
        return true
    }

    public static func matchesMood(_ t: DjTrack, mood: DjMood, genres: [String]) -> Bool {
        let text = ([t.genre, t.title, t.album].compactMap { $0 } + genres)
            .joined(separator: " ")
            .lowercased()
        return mood.keywords.contains { text.contains($0) }
    }

    public static func moodPrior(_ mood: DjMood, hour: Int, weekend: Bool) -> Double {
        let morning = (5...11).contains(hour)
        let afternoon = (12...18).contains(hour)
        let evening = (19...22).contains(hour)
        switch mood {
        case .energy: return morning ? 1.0 : (afternoon ? (weekend ? 0.9 : 0.6) : (evening ? (weekend ? 0.9 : 0.5) : 0.2))
        case .focus: return (afternoon && !weekend) ? 1.0 : ((morning && !weekend) ? 0.7 : 0.3)
        case .chill: return (evening || !morning) ? 1.0 : 0.5
        case .acoustic: return (evening || !morning) ? 0.9 : 0.6
        case .party: return (weekend && !morning && !afternoon) || (weekend && evening) ? 1.0 : (evening ? 0.5 : 0.15)
        case .workout: return morning ? (weekend ? 0.8 : 1.0) : (afternoon ? 0.8 : (evening ? 0.6 : 0.1))
        case .romantic: return (evening || !(5...18).contains(hour)) ? 1.0 : 0.4
        case .melancholy: return !(5...22).contains(hour) ? 0.9 : (evening ? 0.8 : 0.35)
        case .happy: return morning ? 1.0 : (afternoon ? 0.9 : (evening ? 0.6 : 0.2))
        case .sleep: return !(5...22).contains(hour) ? 1.0 : (evening ? 0.6 : 0.1)
        case .roadTrip: return weekend ? 1.0 : (afternoon ? 0.6 : 0.4)
        case .nostalgic: return evening ? 0.8 : 0.5
        case .latin: return (weekend && evening) ? 1.0 : 0.6
        case .night: return !(5...22).contains(hour) ? 1.0 : (evening ? 0.8 : 0.15)
        case .coffee: return morning ? 1.0 : (afternoon ? 0.7 : 0.3)
        case .rainy: return (evening || !(5...22).contains(hour)) ? 0.7 : 0.4
        }
    }
}

private typealias BooleanProxy = Bool
