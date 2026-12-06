// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation
import WebKit

public struct SpotifyPlaylistItem: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let owner: String?
    public let imageUrl: String?

    public init(id: String, name: String, owner: String?, imageUrl: String?) {
        self.id = id
        self.name = name
        self.owner = owner
        self.imageUrl = imageUrl
    }
}

public struct SpotifyAlbumItem: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let artist: String
    public let imageUrl: String?
}

public struct SpotifyArtistItem: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let imageUrl: String?
}

public struct SpotifyTrackItem: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let album: String?
    public let durationMs: Int
    public let imageUrl: String?

    public init(id: String, title: String, artist: String, album: String? = nil, durationMs: Int = 0, imageUrl: String? = nil) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = durationMs
        self.imageUrl = imageUrl
    }
}

public enum SpotifyClientError: LocalizedError, Sendable {
    case signedOut
    case expired
    case rateLimited(retryAfterSec: Int?)
    case invalidLink
    case network(String)

    public var errorDescription: String? {
        switch self {
        case .signedOut: return "Conecta tu cuenta de Spotify o pega un enlace público."
        case .expired: return "La sesión de Spotify caducó; vuelve a iniciar sesión."
        case .rateLimited(let s): return s.map { "Límite de Spotify; reintenta en \($0)s." } ?? "Límite de peticiones de Spotify."
        case .invalidLink: return "No se reconoció el enlace o ID de playlist de Spotify."
        case .network(let msg): return msg
        }
    }
}

public final class SpotifyAuthSession: ObservableObject {
    public static let shared = SpotifyAuthSession()

    @Published public private(set) var isSignedIn: Bool = false
    @Published public private(set) var lastError: String?

    private static let spdcKey = "auden.spotify.spdc.v1"
    private static let deviceIdKey = "auden.spotify.deviceId.v1"

    private var cachedBearer: String?
    private var bearerExpiresAt: Date = .distantPast
    private var cachedClientId: String?
    private var cachedClientToken: String?
    private var clientTokenExpiresAt: Date = .distantPast

    public init() {
        let cookie = UserDefaults.standard.string(forKey: Self.spdcKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        isSignedIn = !cookie.isEmpty
    }

    public func setSpdcCookie(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            signOut()
            return
        }
        UserDefaults.standard.set(trimmed, forKey: Self.spdcKey)
        cachedBearer = nil
        bearerExpiresAt = .distantPast
        cachedClientToken = nil
        clientTokenExpiresAt = .distantPast
        isSignedIn = true
        lastError = nil
    }

    public func signOut() {
        UserDefaults.standard.removeObject(forKey: Self.spdcKey)
        cachedBearer = nil
        bearerExpiresAt = .distantPast
        cachedClientToken = nil
        clientTokenExpiresAt = .distantPast
        isSignedIn = false
    }

    public func invalidateCachedTokens() {
        cachedBearer = nil
        bearerExpiresAt = .distantPast
        cachedClientToken = nil
        clientTokenExpiresAt = .distantPast
    }

    @MainActor
    public func mintTokens() async throws -> (bearer: String, clientToken: String?) {
        guard let spdc = UserDefaults.standard.string(forKey: Self.spdcKey), !spdc.isEmpty else {
            throw SpotifyClientError.signedOut
        }
        if let bearer = cachedBearer, Date() < bearerExpiresAt.addingTimeInterval(-30) {
            return (bearer, await ensureClientToken())
        }

        let harvester = SpotifyTokenHarvester(spdcCookie: spdc)
        guard let minted = await harvester.harvest() else {
            lastError = "No se pudo obtener token web de Spotify"
            throw SpotifyClientError.expired
        }
        cachedBearer = minted.accessToken
        bearerExpiresAt = minted.expiresAt
        if let cid = minted.clientId { cachedClientId = cid }
        return (minted.accessToken, await ensureClientToken())
    }

    private func ensureClientToken() async -> String? {
        if let token = cachedClientToken, Date() < clientTokenExpiresAt.addingTimeInterval(-30) {
            return token
        }
        guard let clientId = cachedClientId else { return nil }
        let deviceId = persistentDeviceId()
        let payload: [String: Any] = [
            "client_data": [
                "client_version": "1.2.46.25.g7f189073",
                "client_id": clientId,
                "js_sdk_data": [
                    "device_brand": "Apple",
                    "device_model": "iPhone",
                    "os": "ios",
                    "os_version": "16.0",
                    "device_id": deviceId,
                    "device_type": "smartphone"
                ]
            ]
        ]
        guard let url = URL(string: "https://clienttoken.spotify.com/v1/clienttoken"),
              let body = try? JSONSerialization.data(withJSONObject: payload) else {
            return nil
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = body
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let granted = root["granted_token"] as? [String: Any],
              let token = granted["token"] as? String else {
            return nil
        }
        let ttl = (granted["expires_after_seconds"] as? Double) ?? 3600
        cachedClientToken = token
        clientTokenExpiresAt = Date().addingTimeInterval(ttl)
        return token
    }

    private func persistentDeviceId() -> String {
        if let id = UserDefaults.standard.string(forKey: Self.deviceIdKey) { return id }
        let created = UUID().uuidString
        UserDefaults.standard.set(created, forKey: Self.deviceIdKey)
        return created
    }
}

public final class SpotifyClient: Sendable {
    public static let shared = SpotifyClient()

    public static let likedPlaylistId = "liked"
    private static let likedCoverUrl = "https://misc.scdn.co/liked-songs/liked-songs-640.png"
    private static let gqlURL = URL(string: "https://api-partner.spotify.com/pathfinder/v2/query")!
    private static let libraryHash = "973e511ca44261fda7eebac8b653155e7caee3675abb4fb110cc1b8c78b091c3"
    private static let playlistHash = "346811f856fb0b7e4f6c59f8ebea78dd081c6e2fb01b77c954b26259d5fc6763"
    private static let likedHash = "087278b20b743578a6262c2b0b4bcd20d879c503cc359a2285baf083ef944240"

    public init() {}

    public static func extractPlaylistId(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed == likedPlaylistId { return likedPlaylistId }
        if let rx = try? NSRegularExpression(pattern: #"open\.spotify\.com/(?:intl-[a-z-]+/)?playlist/([A-Za-z0-9]+)"#) {
            let ns = trimmed as NSString
            if let m = rx.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) {
                return ns.substring(with: m.range(at: 1))
            }
        }
        if trimmed.hasPrefix("spotify:playlist:") {
            return String(trimmed.dropFirst("spotify:playlist:".count))
        }
        if trimmed.allSatisfy({ $0.isLetter || $0.isNumber }) && trimmed.count >= 16 {
            return trimmed
        }
        return nil
    }

    public func fetchPublicPlaylist(input: String) async throws -> (playlist: SpotifyPlaylistItem, tracks: [SpotifyTrackItem]) {
        guard let playlistId = Self.extractPlaylistId(from: input), playlistId != Self.likedPlaylistId else {
            throw SpotifyClientError.invalidLink
        }
        if await MainActor.run(body: { SpotifyAuthSession.shared.isSignedIn }) {
            do {
                let tracks = try await playlistTracks(playlistId: playlistId)
                return (SpotifyPlaylistItem(id: playlistId, name: "Playlist de Spotify", owner: nil, imageUrl: tracks.first?.imageUrl), tracks)
            } catch SpotifyClientError.signedOut, SpotifyClientError.expired {
                // Fall back cleanly to public embed HTML
            }
        }

        let embedUrl = URL(string: "https://open.spotify.com/embed/playlist/\(playlistId)")!
        var req = URLRequest(url: embedUrl)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let html = String(data: data, encoding: .utf8) else {
            throw SpotifyClientError.network("No se pudo abrir esa playlist pública de Spotify.")
        }
        return try Self.parseEmbedHtml(html, playlistId: playlistId)
    }

    public static func parseEmbedHtml(_ html: String, playlistId: String) throws -> (SpotifyPlaylistItem, [SpotifyTrackItem]) {
        guard let rx = try? NSRegularExpression(pattern: #"<script[^>]*id="__NEXT_DATA__"[^>]*>(.*?)</script>"#, options: [.dotMatchesLineSeparators]) else {
            throw SpotifyClientError.invalidLink
        }
        let ns = html as NSString
        guard let m = rx.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
              let jsonData = ns.substring(with: m.range(at: 1)).data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let props = root["props"] as? [String: Any],
              let pageProps = props["pageProps"] as? [String: Any],
              let state = pageProps["state"] as? [String: Any],
              let data = state["data"] as? [String: Any],
              let entity = data["entity"] as? [String: Any] else {
            throw SpotifyClientError.invalidLink
        }

        let name = (entity["name"] as? String) ?? (entity["title"] as? String) ?? "Playlist de Spotify"
        let owner = (entity["subtitle"] as? String)
        let cover = ((entity["visualIdentity"] as? [String: Any])?["image"] as? [[String: Any]])?.last?["url"] as? String
            ?? (entity["coverArt"] as? [String: Any]).flatMap { ($0["sources"] as? [[String: Any]])?.last?["url"] as? String }
        let trackList = (entity["trackList"] as? [[String: Any]]) ?? []
        let tracks = trackList.enumerated().compactMap { idx, item -> SpotifyTrackItem? in
            let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty else { return nil }
            let artist = (item["subtitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let uri = (item["uri"] as? String) ?? "track:\(idx)"
            let id = uri.components(separatedBy: ":").last ?? "\(idx)"
            let durationMs = (item["duration"] as? Int) ?? 0
            return SpotifyTrackItem(id: id, title: title, artist: artist, album: nil, durationMs: durationMs, imageUrl: cover)
        }
        return (SpotifyPlaylistItem(id: playlistId, name: name, owner: owner, imageUrl: cover), tracks)
    }

    public func playlists() async throws -> [SpotifyPlaylistItem] {
        var out: [SpotifyPlaylistItem] = [
            SpotifyPlaylistItem(id: Self.likedPlaylistId, name: "Canciones que te gustan", owner: nil, imageUrl: Self.likedCoverUrl)
        ]
        var offset = 0
        while true {
            let root = try await gql(operation: "libraryV3", hash: Self.libraryHash, variables: [
                "filters": ["Playlists"],
                "order": NSNull(),
                "textFilter": "",
                "features": ["LIKED_SONGS", "YOUR_EPISODES_V2", "PRERELEASES", "EVENTS"],
                "limit": 50,
                "offset": offset,
                "flatten": true,
                "expandedFolders": [],
                "folderUri": NSNull(),
                "includeFoldersWhenFlattening": false
            ])
            let (items, total, rawCount) = Self.parsePlaylistPage(root)
            out.append(contentsOf: items)
            offset += rawCount
            if rawCount == 0 || offset >= total { break }
        }
        return out
    }

    public func albums() async throws -> [SpotifyAlbumItem] {
        var out: [SpotifyAlbumItem] = []
        var offset = 0
        while true {
            let root = try await gql(operation: "libraryV3", hash: Self.libraryHash, variables: [
                "filters": ["Albums"],
                "order": NSNull(),
                "textFilter": "",
                "features": ["LIKED_SONGS", "YOUR_EPISODES_V2", "PRERELEASES", "EVENTS"],
                "limit": 50,
                "offset": offset,
                "flatten": true,
                "expandedFolders": [],
                "folderUri": NSNull(),
                "includeFoldersWhenFlattening": false
            ])
            let (items, total, rawCount) = Self.parseAlbumPage(root)
            out.append(contentsOf: items)
            offset += rawCount
            if rawCount == 0 || offset >= total { break }
        }
        return out
    }

    public func artists() async throws -> [SpotifyArtistItem] {
        var out: [SpotifyArtistItem] = []
        var offset = 0
        while true {
            let root = try await gql(operation: "libraryV3", hash: Self.libraryHash, variables: [
                "filters": ["Artists"],
                "order": NSNull(),
                "textFilter": "",
                "features": ["LIKED_SONGS", "YOUR_EPISODES_V2", "PRERELEASES", "EVENTS"],
                "limit": 50,
                "offset": offset,
                "flatten": true,
                "expandedFolders": [],
                "folderUri": NSNull(),
                "includeFoldersWhenFlattening": false
            ])
            let (items, total, rawCount) = Self.parseArtistPage(root)
            out.append(contentsOf: items)
            offset += rawCount
            if rawCount == 0 || offset >= total { break }
        }
        return out
    }

    public func playlistTracks(playlistId: String) async throws -> [SpotifyTrackItem] {
        var out: [SpotifyTrackItem] = []
        var offset = 0
        while true {
            let page: ([SpotifyTrackItem], Int, Int)
            if playlistId == Self.likedPlaylistId {
                let root = try await gql(operation: "fetchLibraryTracks", hash: Self.likedHash, variables: [
                    "offset": offset,
                    "limit": 100
                ])
                page = Self.parseLikedPage(root)
            } else {
                let root = try await gql(operation: "fetchPlaylist", hash: Self.playlistHash, variables: [
                    "uri": "spotify:playlist:\(playlistId)",
                    "offset": offset,
                    "limit": 100,
                    "enableWatchFeedEntrypoint": false
                ])
                page = Self.parseTrackPage(root)
            }
            out.append(contentsOf: page.0)
            offset += page.2
            if page.2 == 0 || offset >= page.1 { break }
        }
        return out
    }

    private func gql(operation: String, hash: String, variables: [String: Any]) async throws -> [String: Any] {
        for attempt in 0...1 {
            let tokens = try await SpotifyAuthSession.shared.mintTokens()
            let body: [String: Any] = [
                "variables": variables,
                "operationName": operation,
                "extensions": ["persistedQuery": ["version": 1, "sha256Hash": hash]]
            ]
            var req = URLRequest(url: Self.gqlURL)
            req.httpMethod = "POST"
            req.setValue("Bearer \(tokens.bearer)", forHTTPHeaderField: "Authorization")
            if let ct = tokens.clientToken { req.setValue(ct, forHTTPHeaderField: "client-token") }
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)

            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 && attempt == 0 {
                await MainActor.run { SpotifyAuthSession.shared.invalidateCachedTokens() }
                continue
            }
            if code == 401 { throw SpotifyClientError.expired }
            if code == 429 {
                let retryAfter = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
                throw SpotifyClientError.rateLimited(retryAfterSec: retryAfter)
            }
            guard (200...299).contains(code),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw SpotifyClientError.network("Spotify Pathfinder HTTP \(code)")
            }
            return root
        }
        throw SpotifyClientError.expired
    }

    // MARK: - Parsers

    public static func parsePlaylistPage(_ root: [String: Any]) -> ([SpotifyPlaylistItem], Int, Int) {
        let library = ((root["data"] as? [String: Any])?["me"] as? [String: Any])?["libraryV3"] as? [String: Any]
        let rawItems = (library?["items"] as? [[String: Any]]) ?? []
        let items = rawItems.compactMap { el -> SpotifyPlaylistItem? in
            let wrapper = el["item"] as? [String: Any]
            let typeName = (wrapper?["__typename"] as? String) ?? ""
            guard typeName.localizedCaseInsensitiveContains("Playlist"),
                  let data = wrapper?["data"] as? [String: Any],
                  let uri = (wrapper?["_uri"] as? String) ?? (data["uri"] as? String),
                  let name = data["name"] as? String, !name.isEmpty else { return nil }
            let owner = ((data["ownerV2"] as? [String: Any])?["data"] as? [String: Any])?["name"] as? String
            let imageUrl = largestCover(data["images"] as? [String: Any])
            return SpotifyPlaylistItem(id: uri.components(separatedBy: ":").last ?? uri, name: name, owner: owner, imageUrl: imageUrl)
        }
        return (items, (library?["totalCount"] as? Int) ?? rawItems.count, rawItems.count)
    }

    public static func parseAlbumPage(_ root: [String: Any]) -> ([SpotifyAlbumItem], Int, Int) {
        let library = ((root["data"] as? [String: Any])?["me"] as? [String: Any])?["libraryV3"] as? [String: Any]
        let rawItems = (library?["items"] as? [[String: Any]]) ?? []
        let items = rawItems.compactMap { el -> SpotifyAlbumItem? in
            let wrapper = el["item"] as? [String: Any]
            let typeName = (wrapper?["__typename"] as? String) ?? ""
            guard typeName.localizedCaseInsensitiveContains("Album"),
                  let data = wrapper?["data"] as? [String: Any],
                  let uri = (wrapper?["_uri"] as? String) ?? (data["uri"] as? String),
                  let name = data["name"] as? String, !name.isEmpty else { return nil }
            let artistItems = ((data["artists"] as? [String: Any])?["items"] as? [[String: Any]]) ?? []
            let artists = artistItems.compactMap { ($0["profile"] as? [String: Any])?["name"] as? String }.joined(separator: ", ")
            let cover = largestSource((data["coverArt"] as? [String: Any])?["sources"] as? [[String: Any]])
            return SpotifyAlbumItem(id: uri.components(separatedBy: ":").last ?? uri, name: name, artist: artists, imageUrl: cover)
        }
        return (items, (library?["totalCount"] as? Int) ?? rawItems.count, rawItems.count)
    }

    public static func parseArtistPage(_ root: [String: Any]) -> ([SpotifyArtistItem], Int, Int) {
        let library = ((root["data"] as? [String: Any])?["me"] as? [String: Any])?["libraryV3"] as? [String: Any]
        let rawItems = (library?["items"] as? [[String: Any]]) ?? []
        let items = rawItems.compactMap { el -> SpotifyArtistItem? in
            let wrapper = el["item"] as? [String: Any]
            let typeName = (wrapper?["__typename"] as? String) ?? ""
            guard typeName.localizedCaseInsensitiveContains("Artist"),
                  let data = wrapper?["data"] as? [String: Any],
                  let uri = (wrapper?["_uri"] as? String) ?? (data["uri"] as? String),
                  let name = ((data["profile"] as? [String: Any])?["name"] as? String) ?? (data["name"] as? String),
                  !name.isEmpty else { return nil }
            let cover = largestSource(((data["visuals"] as? [String: Any])?["avatarImage"] as? [String: Any])?["sources"] as? [[String: Any]])
            return SpotifyArtistItem(id: uri.components(separatedBy: ":").last ?? uri, name: name, imageUrl: cover)
        }
        return (items, (library?["totalCount"] as? Int) ?? rawItems.count, rawItems.count)
    }

    public static func parseTrackPage(_ root: [String: Any]) -> ([SpotifyTrackItem], Int, Int) {
        let content = ((root["data"] as? [String: Any])?["playlistV2"] as? [String: Any])?["content"] as? [String: Any]
        let rawItems = (content?["items"] as? [[String: Any]]) ?? []
        let items = rawItems.compactMap { el -> SpotifyTrackItem? in
            guard let data = (el["itemV2"] as? [String: Any])?["data"] as? [String: Any],
                  let title = data["name"] as? String, !title.isEmpty,
                  let uri = (data["uri"] as? String) ?? (data["_uri"] as? String) else { return nil }
            let artistItems = ((data["artists"] as? [String: Any])?["items"] as? [[String: Any]]) ?? []
            let artist = artistItems.compactMap { ($0["profile"] as? [String: Any])?["name"] as? String }.joined(separator: ", ")
            let album = data["albumOfTrack"] as? [String: Any]
            let cover = largestSource((album?["coverArt"] as? [String: Any])?["sources"] as? [[String: Any]])
            let dur = (data["duration"] as? [String: Any])?["totalMilliseconds"] as? Int ?? 0
            return SpotifyTrackItem(
                id: uri.components(separatedBy: ":").last ?? uri,
                title: title,
                artist: artist,
                album: album?["name"] as? String,
                durationMs: dur,
                imageUrl: cover
            )
        }
        return (items, (content?["totalCount"] as? Int) ?? rawItems.count, rawItems.count)
    }

    public static func parseLikedPage(_ root: [String: Any]) -> ([SpotifyTrackItem], Int, Int) {
        let tracks = (((root["data"] as? [String: Any])?["me"] as? [String: Any])?["library"] as? [String: Any])?["tracks"] as? [String: Any]
        let rawItems = (tracks?["items"] as? [[String: Any]]) ?? []
        let items = rawItems.compactMap { el -> SpotifyTrackItem? in
            guard let wrapper = el["track"] as? [String: Any],
                  let data = wrapper["data"] as? [String: Any],
                  let title = data["name"] as? String, !title.isEmpty,
                  let uri = (wrapper["_uri"] as? String) ?? (data["uri"] as? String) else { return nil }
            let artistItems = ((data["artists"] as? [String: Any])?["items"] as? [[String: Any]]) ?? []
            let artist = artistItems.compactMap { ($0["profile"] as? [String: Any])?["name"] as? String }.joined(separator: ", ")
            let album = data["albumOfTrack"] as? [String: Any]
            let cover = largestSource((album?["coverArt"] as? [String: Any])?["sources"] as? [[String: Any]])
            let dur = (data["duration"] as? [String: Any])?["totalMilliseconds"] as? Int ?? 0
            return SpotifyTrackItem(
                id: uri.components(separatedBy: ":").last ?? uri,
                title: title,
                artist: artist,
                album: album?["name"] as? String,
                durationMs: dur,
                imageUrl: cover
            )
        }
        return (items, (tracks?["totalCount"] as? Int) ?? rawItems.count, rawItems.count)
    }

    private static func largestCover(_ images: [String: Any]?) -> String? {
        guard let items = images?["items"] as? [[String: Any]] else { return nil }
        for item in items {
            if let src = largestSource(item["sources"] as? [[String: Any]]) { return src }
        }
        return nil
    }

    private static func largestSource(_ sources: [[String: Any]]?) -> String? {
        sources?.max { ($0["width"] as? Int ?? 0) < ($1["width"] as? Int ?? 0) }?["url"] as? String
    }
}

@MainActor
private final class SpotifyTokenHarvester: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    struct Harvested {
        let accessToken: String
        let expiresAt: Date
        let clientId: String?
    }

    private let spdcCookie: String
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<Harvested?, Never>?

    init(spdcCookie: String) {
        self.spdcCookie = spdcCookie
    }

    func harvest() async -> Harvested? {
        await withCheckedContinuation { cont in
            self.continuation = cont
            let store = WKWebsiteDataStore.default()
            let cookie1 = HTTPCookie(properties: [
                .domain: ".spotify.com", .path: "/", .name: "sp_dc", .value: spdcCookie, .secure: "TRUE"
            ])
            let group = DispatchGroup()
            if let cookie1 {
                group.enter()
                store.httpCookieStore.setCookie(cookie1) { group.leave() }
            }
            group.notify(queue: .main) {
                let cfg = WKWebViewConfiguration()
                cfg.websiteDataStore = store
                let hookJs = """
                (function() {
                  function report(raw) {
                    try {
                      var obj = JSON.parse(raw);
                      if (obj && obj.accessToken) {
                        window.webkit.messageHandlers.AudenSpotifyToken.postMessage(JSON.stringify(obj));
                      }
                    } catch (e) {}
                  }
                  var origFetch = window.fetch;
                  if (origFetch) {
                    window.fetch = function(input) {
                      var url = typeof input === 'string' ? input : (input && input.url ? input.url : '');
                      var res = origFetch.apply(this, arguments);
                      if (url.indexOf('/api/token') !== -1 || url.indexOf('get_access_token') !== -1) {
                        res.then(function(r) { r.clone().text().then(report).catch(function(){}); });
                      }
                      return res;
                    };
                  }
                })();
                """
                let script = WKUserScript(source: hookJs, injectionTime: .atDocumentStart, forMainFrameOnly: false)
                cfg.userContentController.addUserScript(script)
                cfg.userContentController.add(self, name: "AudenSpotifyToken")
                let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: cfg)
                wv.navigationDelegate = self
                self.webView = wv
                wv.load(URLRequest(url: URL(string: "https://open.spotify.com/")!))

                DispatchQueue.main.asyncAfter(deadline: .now() + 18) { [weak self] in
                    self?.finish(nil)
                }
            }
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? String,
              let data = body.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = obj["accessToken"] as? String else { return }
        let expMs = (obj["accessTokenExpirationTimestampMs"] as? Double) ?? (Date().timeIntervalSince1970 * 1000 + 3600_000)
        let clientId = obj["clientId"] as? String
        finish(Harvested(accessToken: token, expiresAt: Date(timeIntervalSince1970: expMs / 1000.0), clientId: clientId))
    }

    private func finish(_ value: Harvested?) {
        guard let cont = continuation else { return }
        continuation = nil
        webView?.stopLoading()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "AudenSpotifyToken")
        webView = nil
        cont.resume(returning: value)
    }
}
