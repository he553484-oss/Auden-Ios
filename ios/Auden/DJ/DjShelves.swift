// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public enum DjShelves {
    private static let dayMs: Int64 = 24 * 60 * 60 * 1000
    private static let forgetAfterDays: Int64 = 60
    private static let lostArtistAfterDays: Int64 = 30
    private static let streamedForDiscovery = 6

    public static func buildHome(
        tracks: [DjTrack],
        genresOf: (String) -> [String] = { _ in [] },
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        calendar: Calendar = .current,
        variants: [String: Int] = [:]
    ) -> DjHome {
        let minSet = DjPlanner.minBlock
        guard tracks.count >= minSet else { return .empty }
        let date = Date(timeIntervalSince1970: Double(nowMs) / 1000.0)
        let hour = calendar.component(.hour, from: date)
        let weekday = calendar.component(.weekday, from: date)
        let weekend = weekday == 1 || weekday == 7

        func covers(from items: [DjTrack], maxCount: Int = 3) -> [String] {
            Array(NSOrderedSet(array: items.compactMap(\.art).filter { !$0.isEmpty }).array as? [String] ?? []).prefix(maxCount).map { $0 }
        }
        func previews(from items: [DjTrack]) -> [String] {
            var seen: Set<String> = []
            var out: [String] = []
            for t in items {
                let k = t.leadArtist.lowercased()
                if seen.insert(k).inserted {
                    out.append(t.leadArtist)
                    if out.count == 3 { break }
                }
            }
            return out
        }
        func rotate<T>(_ arr: [T], key: String) -> [T] {
            guard !arr.isEmpty else { return arr }
            let n = (variants[key] ?? 0) % arr.count
            return Array(arr.dropFirst(n) + arr.prefix(n))
        }

        var sections: [(DjSection, [DjSetCard])] = []

        // 1. Start
        var start: [DjSetCard] = []
        let quick = tracks.sorted { $0.plays30 * 2 + $0.plays > $1.plays30 * 2 + $1.plays }
        start.append(DjSetCard(
            id: "quick-mix", section: .start, kind: .quickMix, subject: nil, mood: nil, number: nil,
            songsCount: tracks.count, preview: previews(from: quick), covers: covers(from: quick),
            regenerable: false, request: DjRequest()
        ))
        start.append(DjSetCard(
            id: "surprise", section: .start, kind: .surprise, subject: nil, mood: nil, number: nil,
            songsCount: tracks.count, preview: [], covers: covers(from: tracks.shuffled()),
            regenerable: false, request: DjRequest()
        ))
        let favs = tracks.filter { $0.plays >= 3 }.sorted { $0.plays > $1.plays }
        if favs.count >= minSet {
            start.append(DjSetCard(
                id: "favorites", section: .start, kind: .favorites, subject: nil, mood: nil, number: nil,
                songsCount: favs.count, preview: previews(from: favs), covers: covers(from: favs),
                regenerable: false, request: DjRequest(text: "favorites", favorites: true)
            ))
        }
        sections.append((.start, start))

        // 2. Come back
        var comeBack: [DjSetCard] = []
        let forgotten = tracks
            .filter { $0.plays >= 5 && $0.lastPlayedAtMs > 0 && $0.lastPlayedAtMs < nowMs - forgetAfterDays * dayMs }
            .sorted { $0.plays > $1.plays }
        if forgotten.count >= minSet {
            comeBack.append(DjSetCard(
                id: "forget", section: .comeBack, kind: .forget, subject: nil, mood: nil, number: nil,
                songsCount: forgotten.count, preview: previews(from: forgotten), covers: covers(from: forgotten),
                regenerable: false, request: DjRequest(text: "rediscover", rediscover: true)
            ))
        }
        let artistGroups = Dictionary(grouping: tracks, by: { $0.leadArtist.lowercased() })
        let lostArtists = artistGroups.values
            .filter { ts in
                ts.count >= minSet &&
                ts.reduce(0) { $0 + $1.plays } >= 8 &&
                (ts.map(\.lastPlayedAtMs).max() ?? 0) > 0 &&
                (ts.map(\.lastPlayedAtMs).max() ?? 0) < nowMs - lostArtistAfterDays * dayMs
            }
            .sorted { $0.reduce(0) { $0 + $1.plays } > $1.reduce(0) { $0 + $1.plays } }
        for (i, group) in rotate(lostArtists, key: "lost-artist").prefix(2).enumerated() {
            let lastMs = group.map(\.lastPlayedAtMs).max() ?? nowMs
            let months = Int(max(1, (nowMs - lastMs) / dayMs / 30))
            let artist = group[0].leadArtist
            comeBack.append(DjSetCard(
                id: "lost-artist-\(i)", section: .comeBack, kind: .lostArtist, subject: artist, mood: nil,
                number: months, songsCount: group.count, preview: [], covers: covers(from: group, maxCount: 1),
                regenerable: true, request: DjRequest(text: artist, artist: artist)
            ))
        }
        let albumGroups = Dictionary(grouping: tracks.filter { !($0.album ?? "").isEmpty }, by: { "\(($0.album ?? "").lowercased()):\($0.leadArtist.lowercased())" })
        let lostAlbums = albumGroups.values
            .filter { ts in
                ts.count >= minSet &&
                ts.reduce(0) { $0 + $1.plays } >= 6 &&
                (ts.map(\.lastPlayedAtMs).max() ?? 0) > 0 &&
                (ts.map(\.lastPlayedAtMs).max() ?? 0) < nowMs - lostArtistAfterDays * dayMs
            }
            .sorted { $0.reduce(0) { $0 + $1.plays } > $1.reduce(0) { $0 + $1.plays } }
        for (i, group) in rotate(lostAlbums, key: "lost-album").prefix(2).enumerated() {
            let album = group[0].album ?? ""
            let artist = group[0].leadArtist
            let months = Int(max(1, (nowMs - (group.map(\.lastPlayedAtMs).max() ?? nowMs)) / dayMs / 30))
            comeBack.append(DjSetCard(
                id: "lost-album-\(i)", section: .comeBack, kind: .lostAlbum, subject: album, mood: nil,
                number: months, songsCount: group.count, preview: [artist], covers: covers(from: group, maxCount: 1),
                regenerable: true, request: DjRequest(text: album, artist: artist, album: album)
            ))
        }
        if !comeBack.isEmpty { sections.append((.comeBack, comeBack)) }

        // 3. Discover
        let streamed = tracks.filter { $0.plays > 0 && $0.localPath == nil }
        if streamed.count >= streamedForDiscovery {
            var discover: [DjSetCard] = [
                DjSetCard(
                    id: "discover-near", section: .discover, kind: .discoverNear, subject: nil, mood: nil, number: nil,
                    songsCount: streamed.count, preview: previews(from: streamed), covers: covers(from: streamed),
                    regenerable: false, request: DjRequest(text: "discover", discover: true)
                )
            ]
            let loved = Dictionary(grouping: streamed, by: \.leadArtist)
                .sorted { $0.value.reduce(0) { $0 + $1.plays } > $1.value.reduce(0) { $0 + $1.plays } }
            for (i, entry) in rotate(loved, key: "discover-artist").prefix(3).enumerated() {
                discover.append(DjSetCard(
                    id: i == 0 ? "discover-artist" : "discover-artist-\(i)",
                    section: .discover, kind: .discoverArtist, subject: entry.key, mood: nil, number: nil,
                    songsCount: entry.value.count, preview: [], covers: covers(from: entry.value),
                    regenerable: true, request: DjRequest(text: entry.key, discover: true, discoverSeed: entry.key)
                ))
            }
            if streamed.filter({ (1...6).contains($0.plays) }).count >= streamedForDiscovery / 2 {
                discover.append(DjSetCard(
                    id: "discover-far", section: .discover, kind: .discoverFar, subject: nil, mood: nil, number: nil,
                    songsCount: streamed.count, preview: [], covers: covers(from: streamed.filter { (1...6).contains($0.plays) }),
                    regenerable: false, request: DjRequest(text: "discover far", discover: true, discoverFar: true)
                ))
            }
            sections.append((.discover, discover))
        }

        // 4. By the moment
        let momentPairs = DjMood.allCases.compactMap { mood -> (DjMood, [DjTrack])? in
            let of = tracks.filter { DjPlanner.matchesMood($0, mood: mood, genres: genresOf($0.leadArtist)) }
            return of.count >= minSet ? (mood, of) : nil
        }.sorted { DjPlanner.moodPrior($0.0, hour: hour, weekend: weekend) > DjPlanner.moodPrior($1.0, hour: hour, weekend: weekend) }
        let moments = momentPairs.prefix(6).map { mood, of in
            DjSetCard(
                id: "moment-\(mood.rawValue)", section: .moment, kind: .moment, subject: nil, mood: mood,
                number: momentOf(hour: hour), songsCount: of.count, preview: previews(from: of), covers: covers(from: of),
                regenerable: true, request: DjRequest(text: mood.rawValue, mood: mood)
            )
        }
        if !moments.isEmpty { sections.append((.moment, moments)) }

        // 5. Explore your music
        var explore: [DjSetCard] = []
        let topArtists = artistGroups.values
            .filter { $0.count >= 5 }
            .sorted { $0.reduce(0) { $0 + $1.plays } > $1.reduce(0) { $0 + $1.plays } }
            .prefix(24)
        for (i, group) in rotate(Array(topArtists), key: "theme-artist").prefix(6).enumerated() {
            let artist = group[0].leadArtist
            explore.append(DjSetCard(
                id: "theme-artist-\(i)", section: .explore, kind: .themeArtist, subject: artist, mood: nil, number: nil,
                songsCount: group.count, preview: [], covers: covers(from: group, maxCount: 1),
                regenerable: true, request: DjRequest(text: artist, artist: artist)
            ))
        }
        let genreGroups = Dictionary(grouping: tracks.filter { $0.genreKey != nil }, by: { $0.genreKey! })
            .filter { $0.value.count >= 6 }
            .sorted { $0.value.count > $1.value.count }
        for (i, entry) in rotate(genreGroups, key: "theme-genre").prefix(4).enumerated() {
            explore.append(DjSetCard(
                id: "theme-genre-\(i)", section: .explore, kind: .themeGenre, subject: entry.key.capitalized, mood: nil, number: nil,
                songsCount: entry.value.count, preview: previews(from: entry.value), covers: covers(from: entry.value),
                regenerable: true, request: DjRequest(text: entry.key, genre: entry.key)
            ))
        }
        let decadeGroups = Dictionary(grouping: tracks.filter { $0.decade != nil }, by: { $0.decade! })
            .filter { $0.value.count >= 6 }
            .sorted { $0.value.count > $1.value.count }
        for (i, entry) in rotate(decadeGroups, key: "theme-decade").prefix(4).enumerated() {
            explore.append(DjSetCard(
                id: "theme-decade-\(i)", section: .explore, kind: .themeDecade, subject: nil, mood: nil, number: entry.key,
                songsCount: entry.value.count, preview: previews(from: entry.value), covers: covers(from: entry.value),
                regenerable: true, request: DjRequest(text: "\(entry.key)s", decade: entry.key)
            ))
        }
        let topAlbums = albumGroups.values
            .filter { $0.count >= 5 }
            .sorted { $0.reduce(0) { $0 + $1.plays } > $1.reduce(0) { $0 + $1.plays } }
        for (i, group) in rotate(topAlbums, key: "theme-album").prefix(6).enumerated() {
            let album = group[0].album ?? ""
            let artist = group[0].leadArtist
            explore.append(DjSetCard(
                id: "theme-album-\(i)", section: .explore, kind: .themeAlbum, subject: album, mood: nil, number: nil,
                songsCount: group.count, preview: [artist], covers: covers(from: group, maxCount: 1),
                regenerable: true, request: DjRequest(text: album, artist: artist, album: album)
            ))
        }
        if !explore.isEmpty { sections.append((.explore, explore)) }

        return DjHome(sections: sections)
    }

    public static func surprise(home: DjHome, recentCardIds: Set<String>) -> DjSetCard? {
        let pool = home.all.filter { $0.section != .start && $0.request != nil }
        let fresh = pool.filter { !recentCardIds.contains($0.id) }
        let source = fresh.isEmpty ? pool : fresh
        guard !source.isEmpty else { return nil }
        let weights = source.map { card -> Double in
            switch card.section {
            case .explore, .discover: return 1.3
            case .comeBack: return 1.2
            case .moment: return 1.0
            case .start: return 0.7
            }
        }
        var roll = Double.random(in: 0...max(0.0001, weights.reduce(0, +)))
        for (i, w) in weights.enumerated() {
            roll -= w
            if roll <= 0 { return source[i] }
        }
        return source.last
    }

    public static func momentOf(hour: Int) -> Int {
        switch hour {
        case 5...11: return 0
        case 12...18: return 1
        case 19...22: return 2
        default: return 3
        }
    }
}
