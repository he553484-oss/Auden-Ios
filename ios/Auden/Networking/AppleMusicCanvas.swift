// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public struct CanvasArtwork: Equatable, Sendable {
    public let url: String
    public let fallbackUrl: String?
    public let portraitUrl: String?
    public let title: String?
    public let artist: String?
    public let album: String?

    public init(
        url: String,
        fallbackUrl: String? = nil,
        portraitUrl: String? = nil,
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil
    ) {
        self.url = url
        self.fallbackUrl = fallbackUrl
        self.portraitUrl = portraitUrl
        self.title = title
        self.artist = artist
        self.album = album
    }
}

/// Fetches Apple Music motion artwork (`editorialVideo` HLS loops) without requiring an Apple Music subscription.
/// Ported 1:1 from `AppleMusicCanvas.kt`.
public actor AppleMusicCanvas {
    public static let shared = AppleMusicCanvas()

    private static let ampBase = "https://amp-api.music.apple.com/v1/catalog"
    private static let webPlayerURL = URL(string: "https://music.apple.com/us/browse")!
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
    private static let minScore = 12
    private static let editionWords = ["deluxe", "expanded", "remastered", "remix", "version", "edit", "mix", "bonus"]
    private static let compilationMarkers = ["playlist", "set list", "essentials", "dj mix", "mixed", "apple music", "today's hits", "session"]

    private let session: URLSession
    private var cache: [String: (artwork: CanvasArtwork?, expiresAt: Date)] = [:]
    private var cachedToken: String?
    private var tokenExpiresAt: Date = .distantPast
    private var retryTokenAfter: Date = .distantPast
    private var rejectedTokens = Set<String>()

    private var storefront: String {
        let region = Locale.current.region?.identifier.lowercased() ?? ""
        return region.count == 2 ? region : "us"
    }

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 8
            self.session = URLSession(configuration: cfg)
        }
    }

    public func search(title: String, artist: String, album: String?) async -> CanvasArtwork? {
        let key = "\(title.lowercased())|\(artist.lowercased())|\(album?.lowercased() ?? "")"
        let now = Date()
        if let cached = cache[key], cached.expiresAt > now {
            return cached.artwork
        }
        guard let bearer = await token() else {
            return nil
        }
        let primaryStorefront = storefront
        var result = await performSearch(
            title: title,
            artist: artist,
            album: album,
            storefront: primaryStorefront,
            bearer: bearer
        )
        if result == nil && primaryStorefront != "us" {
            result = await performSearch(
                title: title,
                artist: artist,
                album: album,
                storefront: "us",
                bearer: bearer
            )
        }
        let ttl: TimeInterval = (result != nil) ? 43_200 : 300
        cache[key] = (result, now.addingTimeInterval(ttl))
        return result
    }

    private func performSearch(
        title: String,
        artist: String,
        album: String?,
        storefront: String,
        bearer: String
    ) async -> CanvasArtwork? {
        var termParts: [String] = []
        if !artist.isEmpty && !title.localizedCaseInsensitiveContains(artist) {
            termParts.append(artist)
        }
        termParts.append(title)
        if let album, !album.isEmpty && !title.localizedCaseInsensitiveContains(album) {
            termParts.append(album)
        }
        let term = termParts.joined(separator: " ")

        guard var comps = URLComponents(string: "\(Self.ampBase)/\(storefront)/search") else { return nil }
        comps.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "types", value: "songs"),
            URLQueryItem(name: "limit", value: "10"),
            URLQueryItem(name: "extend", value: "editorialVideo"),
            URLQueryItem(name: "include", value: "albums")
        ]
        guard let url = comps.url,
              let data = await get(url: url, bearer: bearer),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [String: Any],
              let songs = results["songs"] as? [String: Any],
              let hits = songs["data"] as? [[String: Any]] else {
            return nil
        }

        let ranked: [(Int, [String: Any])] = hits.compactMap { song in
            guard let s = score(song: song, title: title, artist: artist, album: album) else { return nil }
            return (s, song)
        }.sorted { $0.0 > $1.0 }

        for (scoreValue, song) in ranked {
            guard scoreValue >= Self.minScore else { break }
            guard let attributes = song["attributes"] as? [String: Any] else { continue }
            let songName = attributes["name"] as? String
            let songArtist = attributes["artistName"] as? String
            let albumName = attributes["albumName"] as? String

            if let video = attributes["editorialVideo"] as? [String: Any],
               let (primary, alternate) = motionUrls(video) {
                return CanvasArtwork(
                    url: primary,
                    fallbackUrl: alternate,
                    portraitUrl: tallUrl(video),
                    title: songName,
                    artist: songArtist,
                    album: albumName
                )
            }

            if let aid = albumId(from: song),
               let artwork = await fetchAlbum(albumId: aid, storefront: storefront, bearer: bearer, songTitle: songName, songArtist: songArtist) {
                return artwork
            }
        }
        return nil
    }

    private func fetchAlbum(albumId: String, storefront: String, bearer: String, songTitle: String?, songArtist: String?) async -> CanvasArtwork? {
        guard var comps = URLComponents(string: "\(Self.ampBase)/\(storefront)/albums/\(albumId)") else { return nil }
        comps.queryItems = [URLQueryItem(name: "extend", value: "editorialVideo")]
        guard let url = comps.url,
              let data = await get(url: url, bearer: bearer),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let album = (root["data"] as? [[String: Any]])?.first,
              let attributes = album["attributes"] as? [String: Any] else {
            return nil
        }
        let albumName = (attributes["name"] as? String) ?? ""
        if isCompilation(albumName) { return nil }
        guard let video = attributes["editorialVideo"] as? [String: Any],
              let (primary, alternate) = motionUrls(video) else {
            return nil
        }
        return CanvasArtwork(
            url: primary,
            fallbackUrl: alternate,
            portraitUrl: tallUrl(video),
            title: songTitle,
            artist: songArtist ?? (attributes["artistName"] as? String),
            album: albumName
        )
    }

    // MARK: - Scoring & Extraction

    private func score(song: [String: Any], title: String, artist: String, album: String?) -> Int? {
        guard let attributes = song["attributes"] as? [String: Any] else { return nil }
        let hitName = (attributes["name"] as? String) ?? ""
        let hitArtist = (attributes["artistName"] as? String) ?? ""
        let hitAlbum = (attributes["albumName"] as? String) ?? ""
        if isCompilation(hitName) || isCompilation(hitAlbum) { return nil }

        let wanted = splitArtists(artist)
        let credited = splitArtists(hitArtist)
        guard !wanted.isEmpty, !credited.isEmpty else { return nil }
        guard wanted.allSatisfy({ w in credited.contains(w) }) else { return nil }

        var points = 10
        let wantTitle = normalizeForMatch(title)
        let hitTitle = normalizeForMatch(hitName)
        if hitTitle == wantTitle {
            points += 15
        } else if hitTitle.contains(wantTitle) || wantTitle.contains(hitTitle) {
            points += 7
        } else {
            points -= 10
        }

        if let album, !album.isEmpty, !hitAlbum.isEmpty {
            let wantAlb = normalizeForMatch(album)
            let gotAlb = normalizeForMatch(hitAlbum)
            if gotAlb == wantAlb {
                points += 20
            } else if gotAlb.contains(wantAlb) || wantAlb.contains(gotAlb) {
                points += 10
            }
        }

        for word in Self.editionWords {
            let inWanted = title.localizedCaseInsensitiveContains(word)
            let inHit = hitName.localizedCaseInsensitiveContains(word)
            if inWanted && inHit { points += 5 } else if inHit { points -= 3 }
        }
        return points
    }

    private func isCompilation(_ name: String) -> Bool {
        let lower = name.lowercased()
        return Self.compilationMarkers.contains { lower.contains($0) }
    }

    private func albumId(from song: [String: Any]) -> String? {
        if let rel = song["relationships"] as? [String: Any],
           let albums = rel["albums"] as? [String: Any],
           let data = albums["data"] as? [[String: Any]],
           let id = data.first?["id"] as? String,
           !id.hasPrefix("pl.") {
            return id
        }
        guard let attrs = song["attributes"] as? [String: Any],
              let url = attrs["url"] as? String,
              let range = url.range(of: "/album/") else {
            return nil
        }
        let after = String(url[range.upperBound...]).components(separatedBy: "?").first ?? ""
        let last = after.components(separatedBy: "/").last ?? ""
        return (!last.isEmpty && last.allSatisfy(\.isNumber)) ? last : nil
    }

    private func link(_ video: [String: Any], key: String) -> String? {
        guard let asset = video[key] as? [String: Any] else { return nil }
        let candidate = (asset["video"] as? String)
            ?? (asset["videoUrl"] as? String)
            ?? (asset["hlsUrl"] as? String)
            ?? (asset["url"] as? String)
        return (candidate?.isEmpty == false) ? candidate : nil
    }

    private func tallUrl(_ video: [String: Any]) -> String? {
        link(video, key: "motionDetailTall") ?? link(video, key: "motionTallVideo3x4")
    }

    private func motionUrls(_ video: [String: Any]) -> (String, String?)? {
        let square = link(video, key: "motionDetailSquare") ?? link(video, key: "motionSquareVideo1x1")
        let raw = link(video, key: "motionDetailRaw")
        let tall = tallUrl(video)
        guard let primary = square ?? raw ?? tall else { return nil }
        let alternate = [square, raw, tall].compactMap { $0 }.first { $0 != primary }
        return (primary, alternate)
    }

    // MARK: - Token Scraper

    private func token() async -> String? {
        let now = Date()
        if let cachedToken, now < tokenExpiresAt.addingTimeInterval(-60) {
            return cachedToken
        }
        if now < retryTokenAfter { return nil }

        guard let html = await getString(url: Self.webPlayerURL) else {
            retryTokenAfter = now.addingTimeInterval(1800)
            return nil
        }
        let bundleRegex = try? NSRegularExpression(pattern: #"/assets/index(?:-legacy)?[~-][A-Za-z0-9_-]+\.js"#)
        let fallbackRegex = try? NSRegularExpression(pattern: #"/assets/[^"'\s<>]+\.js"#)
        var matches = bundleRegex?.matches(in: html, range: NSRange(html.startIndex..., in: html)) ?? []
        if matches.isEmpty {
            matches = fallbackRegex?.matches(in: html, range: NSRange(html.startIndex..., in: html)) ?? []
        }
        var paths: [String] = []
        for m in matches {
            if let r = Range(m.range, in: html) {
                let p = String(html[r])
                if !paths.contains(p) { paths.append(p) }
            }
        }

        let jwtRegex = try? NSRegularExpression(pattern: #"ey[A-Za-z0-9_-]+\.ey[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#)
        for path in paths {
            guard let bundleURL = URL(string: "https://music.apple.com\(path)"),
                  let script = await getString(url: bundleURL) else { continue }
            let jwts = jwtRegex?.matches(in: script, range: NSRange(script.startIndex..., in: script)) ?? []
            var valid: [(String, Date)] = []
            for m in jwts {
                guard let r = Range(m.range, in: script) else { continue }
                let jwt = String(script[r])
                guard !rejectedTokens.contains(jwt), let exp = expiry(of: jwt), exp > now else { continue }
                valid.append((jwt, exp))
            }
            guard !valid.isEmpty else { continue }
            let picked = valid.first { isWebPlayerToken($0.0) } ?? valid[0]
            self.cachedToken = picked.0
            self.tokenExpiresAt = picked.1
            return picked.0
        }

        retryTokenAfter = now.addingTimeInterval(1800)
        return nil
    }

    private func getString(url: URL) async -> String? {
        var req = URLRequest(url: url)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private func get(url: URL, bearer: String) async -> Data? {
        var req = URLRequest(url: url)
        req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        req.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
        req.setValue("https://music.apple.com/", forHTTPHeaderField: "Referer")
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse else {
            return nil
        }
        if http.statusCode == 401 {
            rejectedTokens.insert(bearer)
            if cachedToken == bearer {
                cachedToken = nil
                tokenExpiresAt = .distantPast
            }
            return nil
        }
        guard (200...299).contains(http.statusCode) else { return nil }
        return data
    }

    private func isWebPlayerToken(_ jwt: String) -> Bool {
        let parts = jwt.components(separatedBy: ".")
        guard parts.count >= 2,
              let hData = decodeBase64URL(parts[0]),
              let pData = decodeBase64URL(parts[1]),
              let h = String(data: hData, encoding: .utf8),
              let p = String(data: pData, encoding: .utf8) else {
            return false
        }
        return h.contains("WebPlayKid") || p.contains("AMPWebPlay")
    }

    private func expiry(of jwt: String) -> Date? {
        let parts = jwt.components(separatedBy: ".")
        guard parts.count >= 2,
              let pData = decodeBase64URL(parts[1]),
              let json = try? JSONSerialization.jsonObject(with: pData) as? [String: Any],
              let exp = (json["exp"] as? NSNumber)?.doubleValue else {
            return nil
        }
        return Date(timeIntervalSince1970: exp)
    }

    private func decodeBase64URL(_ input: String) -> Data? {
        var s = input.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let rem = s.count % 4
        if rem > 0 { s += String(repeating: "=", count: 4 - rem) }
        return Data(base64Encoded: s)
    }

    // MARK: - Normalization

    private func normalizeForMatch(_ raw: String) -> String {
        let folded = raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        let scalars = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(scalars)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private func splitArtists(_ raw: String) -> [String] {
        let pattern = #"(?:\s*,\s*|\s*&\s*|\s+×\s+|\s+x\s+|\bfeat\.?\b|\bft\.?\b|\bfeaturing\b|\bwith\b)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return [normalizeForMatch(raw)].filter { !$0.isEmpty }
        }
        let range = NSRange(raw.startIndex..., in: raw)
        let replaced = regex.stringByReplacingMatches(in: raw, range: range, withTemplate: "|")
        return replaced.components(separatedBy: "|")
            .map { normalizeForMatch($0) }
            .filter { !$0.isEmpty }
    }
}
