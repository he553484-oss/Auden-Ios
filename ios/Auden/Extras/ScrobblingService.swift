// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Combine
import CryptoKit
import Foundation

public struct ScrobbleSettings: Codable, Equatable, Sendable {
    public var lastFmEnabled: Bool = false
    public var lastFmEndpoint: String = "https://ws.audioscrobbler.com/2.0/"
    public var lastFmUsername: String = ""
    public var listenBrainzEnabled: Bool = false
    public var delayPercent: Double = 0.5
    public var minSongDurationSeconds: Int = 30
    public var delaySecondsCap: Int = 180

    public init() {}
}

public struct PendingScrobbleItem: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let artist: String
    public let title: String
    public let album: String?
    public let durationSeconds: Int
    public let timestampSec: Int
    public let sendLastFm: Bool
    public let sendListenBrainz: Bool
}

@MainActor
public final class ScrobblingService: ObservableObject {
    public static let shared = ScrobblingService()

    @Published public private(set) var settings: ScrobbleSettings
    @Published public private(set) var pendingQueue: [PendingScrobbleItem] = []
    @Published public private(set) var lastStatusMessage: String?

    private static let settingsKey = "auden.scrobble.settings.v1"
    private static let pendingKey = "auden.scrobble.pending.v1"
    private static let lastFmApiKeyKey = "auden.scrobble.lastfm.apiKey"
    private static let lastFmSecretKey = "auden.scrobble.lastfm.secret"
    private static let lastFmSessionKey = "auden.scrobble.lastfm.sessionKey"
    private static let listenBrainzTokenKey = "auden.scrobble.listenbrainz.token"

    private let player: AudioPlayerEngine
    private var cancellables: Set<AnyCancellable> = []
    private var trackedSongId: String?
    private var trackedStartTimestamp: Int = 0
    private var scrobbledCurrentTrack = false

    public init(player: AudioPlayerEngine? = nil) {
        self.player = player ?? .shared
        if let data = UserDefaults.standard.data(forKey: Self.settingsKey),
           let decoded = try? JSONDecoder().decode(ScrobbleSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = ScrobbleSettings()
        }
        if let pData = UserDefaults.standard.data(forKey: Self.pendingKey),
           let pDecoded = try? JSONDecoder().decode([PendingScrobbleItem].self, from: pData) {
            self.pendingQueue = pDecoded
        }
        observePlayback()
    }

    public var lastFmApiKey: String {
        get {
            UserDefaults.standard.string(forKey: Self.lastFmApiKeyKey)
                ?? (Bundle.main.object(forInfoDictionaryKey: "LastFmAPIKey") as? String)
                ?? ""
        }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.lastFmApiKeyKey) }
    }

    public var lastFmSecret: String {
        get {
            UserDefaults.standard.string(forKey: Self.lastFmSecretKey)
                ?? (Bundle.main.object(forInfoDictionaryKey: "LastFmSecret") as? String)
                ?? ""
        }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.lastFmSecretKey) }
    }

    public var lastFmSessionKey: String {
        get { UserDefaults.standard.string(forKey: Self.lastFmSessionKey) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.lastFmSessionKey) }
    }

    public var listenBrainzToken: String {
        get { UserDefaults.standard.string(forKey: Self.listenBrainzTokenKey) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.listenBrainzTokenKey) }
    }

    public func updateSettings(_ next: ScrobbleSettings) {
        settings = next
        if let data = try? JSONEncoder().encode(next) {
            UserDefaults.standard.set(data, forKey: Self.settingsKey)
        }
    }

    public func signInLastFm(username: String, password: String) async throws {
        guard !lastFmApiKey.isEmpty, !lastFmSecret.isEmpty else {
            throw NSError(domain: "Auden.Scrobble", code: 1, userInfo: [NSLocalizedDescriptionKey: "Faltan API Key y Shared Secret de Last.fm."])
        }
        let params = Self.signedParams(
            method: "auth.getMobileSession",
            apiKey: lastFmApiKey,
            secret: lastFmSecret,
            extra: ["username": username, "password": password]
        )
        let data = try await postForm(endpoint: settings.lastFmEndpoint, params: params)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let session = root["session"] as? [String: Any],
              let key = session["key"] as? String else {
            throw NSError(domain: "Auden.Scrobble", code: 2, userInfo: [NSLocalizedDescriptionKey: "No se pudo iniciar sesión en Last.fm."])
        }
        lastFmSessionKey = key
        var s = settings
        s.lastFmUsername = (session["name"] as? String) ?? username
        s.lastFmEnabled = true
        updateSettings(s)
        lastStatusMessage = "Conectado como \(s.lastFmUsername)"
    }

    public func signOutLastFm() {
        lastFmSessionKey = ""
        var s = settings
        s.lastFmEnabled = false
        s.lastFmUsername = ""
        updateSettings(s)
    }

    public static func apiSignature(params: [String: String], secret: String) -> String {
        let canonical = params
            .filter { $0.key != "format" }
            .sorted { $0.key < $1.key }
            .map { "\($0.key)\($0.value)" }
            .joined() + secret
        let digest = Insecure.MD5.hash(data: Data(canonical.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func signedParams(
        method: String,
        apiKey: String,
        secret: String,
        sessionKey: String? = nil,
        extra: [String: String] = [:]
    ) -> [String: String] {
        var params = extra
        params["method"] = method
        params["api_key"] = apiKey
        if let sk = sessionKey, !sk.isEmpty { params["sk"] = sk }
        params["api_sig"] = apiSignature(params: params, secret: secret)
        params["format"] = "json"
        return params
    }

    public static func listenBrainzPayload(
        artist: String,
        track: String,
        album: String?,
        durationMs: Int,
        listenedAt: Int?
    ) -> Data? {
        var additional: [String: Any] = ["submission_client": "Auden iOS"]
        if durationMs > 0 { additional["duration_ms"] = durationMs }
        var meta: [String: Any] = [
            "artist_name": artist,
            "track_name": track,
            "additional_info": additional
        ]
        if let album, !album.isEmpty { meta["release_name"] = album }
        var listen: [String: Any] = ["track_metadata": meta]
        if let ts = listenedAt { listen["listened_at"] = ts }
        let root: [String: Any] = [
            "listen_type": listenedAt == nil ? "playing_now" : "single",
            "payload": [listen]
        ]
        return try? JSONSerialization.data(withJSONObject: root)
    }

    public func flushPendingQueue() async {
        guard !pendingQueue.isEmpty else { return }
        var remaining: [PendingScrobbleItem] = []
        for item in pendingQueue {
            let ok = await submit(item: item)
            if !ok { remaining.append(item) }
        }
        pendingQueue = remaining
        persistPending()
    }

    private func observePlayback() {
        Publishers.CombineLatest3(player.$timeline, player.$currentIndex, player.positionSubject)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, currentTime in
                self?.evaluatePlayback(currentTime: currentTime)
            }
            .store(in: &cancellables)
    }

    private func evaluatePlayback(currentTime: TimeInterval) {
        guard let song = player.currentSong,
              !song.isDjClip,
              !song.videoId.hasPrefix("dj-clip-"),
              player.playbackState == .playing else { return }

        if trackedSongId != song.videoId {
            trackedSongId = song.videoId
            trackedStartTimestamp = Int(Date().timeIntervalSince1970)
            scrobbledCurrentTrack = false
            Task { await sendNowPlaying(for: song) }
        }

        let songDurSec = Int(song.durationMillis / 1000)
        let trackDur = max(Int(player.duration), songDurSec)
        guard !scrobbledCurrentTrack, trackDur >= settings.minSongDurationSeconds else { return }
        let threshold = min(Double(trackDur) * settings.delayPercent, Double(settings.delaySecondsCap))
        if currentTime >= max(5, threshold) {
            scrobbledCurrentTrack = true
            let item = PendingScrobbleItem(
                id: UUID().uuidString,
                artist: song.artist,
                title: song.title,
                album: song.albumName,
                durationSeconds: trackDur,
                timestampSec: trackedStartTimestamp,
                sendLastFm: settings.lastFmEnabled && !lastFmSessionKey.isEmpty,
                sendListenBrainz: settings.listenBrainzEnabled && !listenBrainzToken.isEmpty
            )
            guard item.sendLastFm || item.sendListenBrainz else { return }
            Task {
                let ok = await submit(item: item)
                if !ok {
                    pendingQueue.append(item)
                    persistPending()
                } else {
                    await flushPendingQueue()
                }
            }
        }
    }

    private func sendNowPlaying(for song: Song) async {
        let songDurSec = Int(song.durationMillis / 1000)
        if settings.lastFmEnabled && !lastFmSessionKey.isEmpty && !lastFmApiKey.isEmpty && !lastFmSecret.isEmpty {
            var extra: [String: String] = ["artist": song.artist, "track": song.title]
            if let album = song.albumName, !album.isEmpty { extra["album"] = album }
            if songDurSec > 0 { extra["duration"] = "\(songDurSec)" }
            let params = Self.signedParams(
                method: "track.updateNowPlaying",
                apiKey: lastFmApiKey,
                secret: lastFmSecret,
                sessionKey: lastFmSessionKey,
                extra: extra
            )
            _ = try? await postForm(endpoint: settings.lastFmEndpoint, params: params)
        }
        if settings.listenBrainzEnabled && !listenBrainzToken.isEmpty,
           let body = Self.listenBrainzPayload(
               artist: song.artist, track: song.title, album: song.albumName,
               durationMs: songDurSec * 1000, listenedAt: nil
           ) {
            _ = await postListenBrainz(body: body, token: listenBrainzToken)
        }
    }

    private func submit(item: PendingScrobbleItem) async -> Bool {
        var success = true
        if item.sendLastFm && !lastFmSessionKey.isEmpty && !lastFmApiKey.isEmpty && !lastFmSecret.isEmpty {
            var extra: [String: String] = [
                "artist[0]": item.artist,
                "track[0]": item.title,
                "timestamp[0]": "\(item.timestampSec)"
            ]
            if let album = item.album, !album.isEmpty { extra["album[0]"] = album }
            if item.durationSeconds > 0 { extra["duration[0]"] = "\(item.durationSeconds)" }
            let params = Self.signedParams(
                method: "track.scrobble",
                apiKey: lastFmApiKey,
                secret: lastFmSecret,
                sessionKey: lastFmSessionKey,
                extra: extra
            )
            if (try? await postForm(endpoint: settings.lastFmEndpoint, params: params)) == nil {
                success = false
            }
        }
        if item.sendListenBrainz && !listenBrainzToken.isEmpty {
            if let body = Self.listenBrainzPayload(
                artist: item.artist, track: item.title, album: item.album,
                durationMs: item.durationSeconds * 1000, listenedAt: item.timestampSec
            ) {
                if !(await postListenBrainz(body: body, token: listenBrainzToken)) {
                    success = false
                }
            }
        }
        if success {
            lastStatusMessage = "Scrobble enviado: \(item.title)"
        }
        return success
    }

    private func postForm(endpoint: String, params: [String: String]) async throws -> Data {
        guard let url = URL(string: endpoint) else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let parts: [String] = params
            .sorted { $0.key < $1.key }
            .map { key, val in
                let k = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
                let v = val.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? val
                return "\(k)=\(v)"
            }
        let bodyStr: String = parts.joined(separator: "&")
        req.httpBody = Data(bodyStr.utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private func postListenBrainz(body: Data, token: String) async -> Bool {
        var req = URLRequest(url: URL(string: "https://api.listenbrainz.org/1/submit-listens")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = body
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else { return false }
        return (200...299).contains(http.statusCode)
    }

    private func persistPending() {
        if let data = try? JSONEncoder().encode(pendingQueue) {
            UserDefaults.standard.set(data, forKey: Self.pendingKey)
        }
    }
}
