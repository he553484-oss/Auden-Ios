// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import CryptoKit
import Foundation

public struct PartyMember: Identifiable, Codable, Equatable, Sendable {
    public var id: String { memberId }
    public let memberId: String
    public let userId: String?
    public let name: String
    public let avatar: String?
    public let isHost: Bool?
}

public struct PartyTrack: Identifiable, Codable, Equatable, Sendable {
    public var id: String { videoId }
    public let videoId: String
    public let title: String
    public let artist: String
    public let album: String?
    public let durationMs: Int64?
    public let artwork: String?

    public func toSong() -> Song {
        let secs = Int((durationMs ?? 0) / 1000)
        let durText = secs > 0 ? String(format: "%d:%02d", secs / 60, secs % 60) : nil
        return Song(
            videoId: videoId,
            title: title,
            artist: artist,
            thumbnailUrl: artwork,
            durationText: durText,
            albumName: album
        )
    }

    public static func fromSong(_ s: Song) -> PartyTrack {
        PartyTrack(
            videoId: s.videoId,
            title: s.title,
            artist: s.artist,
            album: s.albumName,
            durationMs: s.durationMillis > 0 ? s.durationMillis : nil,
            artwork: s.thumbnailUrl
        )
    }
}

public struct PartyPlayback: Codable, Equatable, Sendable {
    public let seq: Int64
    public let queueSeq: Int64
    public let track: PartyTrack?
    public let positionMs: Int64
    public let anchorMs: Int64
    public let isPlaying: Bool

    public static let empty = PartyPlayback(seq: 0, queueSeq: 0, track: nil, positionMs: 0, anchorMs: 0, isPlaying: false)
}

public struct PartyQueueState: Codable, Equatable, Sendable {
    public let seq: Int64
    public let index: Int
    public let tracks: [PartyTrack]

    public static let empty = PartyQueueState(seq: 0, index: 0, tracks: [])
}

public enum PartyConnectionStatus: String, Sendable {
    case offline
    case connecting
    case live
}

public final class PartyClockOffset: Sendable {
    private let lock = NSLock()
    private var bestRttMs: Int64 = .max
    private var offsetMs: Int64 = 0
    private var syncedFlag = false

    public init() {}

    public func reset() {
        lock.lock(); defer { lock.unlock() }
        bestRttMs = .max
        offsetMs = 0
        syncedFlag = false
    }

    public func recordSample(sentClientMs: Int64, serverMs: Int64, receivedClientMs: Int64) {
        let rtt = max(0, receivedClientMs - sentClientMs)
        let estimate = serverMs - (sentClientMs + rtt / 2)
        lock.lock(); defer { lock.unlock() }
        if !syncedFlag || rtt <= bestRttMs + 20 {
            bestRttMs = min(bestRttMs, rtt)
            offsetMs = estimate
            syncedFlag = true
        }
    }

    public var isSynced: Bool { lock.lock(); defer { lock.unlock() }; return syncedFlag }
    public var roundTripMs: Int64 { lock.lock(); defer { lock.unlock() }; return bestRttMs == .max ? 0 : bestRttMs }

    public func serverNowMs(clientNowMs: Int64 = PartyClockOffset.nowMs()) -> Int64? {
        lock.lock(); defer { lock.unlock() }
        guard syncedFlag else { return nil }
        return clientNowMs + offsetMs
    }

    public static func nowMs() -> Int64 {
        Int64(ProcessInfo.processInfo.systemUptime * 1000)
    }
}

@MainActor
public final class ListenTogetherClient: ObservableObject {
    public static let shared = ListenTogetherClient()

    public static let defaultServerUrl = "https://auden-listen-together.onrender.com"
    public static let nicknameKey = "auden.party.nickname.v1"
    public static let customServerKey = "auden.party.customServer.v1"
    private static let deviceIdKey = "auden.party.deviceId.v1"

    @Published public private(set) var partyCode: String?
    @Published public private(set) var you: PartyMember?
    @Published public private(set) var members: [PartyMember] = []
    @Published public private(set) var maxMembers: Int = 5
    @Published public private(set) var hostOnlyControl: Bool = false
    @Published public private(set) var playback: PartyPlayback = .empty
    @Published public private(set) var queue: PartyQueueState = .empty
    @Published public private(set) var connection: PartyConnectionStatus = .offline
    @Published public private(set) var clockSynced: Bool = false
    @Published public private(set) var roundTripMs: Int64 = 0
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var serverOnline: Bool?
    @Published public private(set) var serverLatencyMs: Int64?
    @Published public var nickname: String {
        didSet { UserDefaults.standard.set(nickname, forKey: Self.nicknameKey) }
    }
    @Published public var customServerUrl: String {
        didSet { UserDefaults.standard.set(customServerUrl, forKey: Self.customServerKey) }
    }

    public let clock = PartyClockOffset()
    private var token: String?
    private var activeServerBase: String = defaultServerUrl
    private var socketTask: URLSessionWebSocketTask?
    private var socketRunTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var reportTask: Task<Void, Never>?
    private var lastAppliedTrackId: String?

    public init() {
        self.nickname = UserDefaults.standard.string(forKey: Self.nicknameKey) ?? ""
        self.customServerUrl = UserDefaults.standard.string(forKey: Self.customServerKey) ?? ""
    }

    public static func normalizeServerUrl(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = comps.host, !host.isEmpty else { return nil }
        return trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    public var effectiveServerBase: String {
        Self.normalizeServerUrl(customServerUrl) ?? Self.defaultServerUrl
    }

    public func probeHealth() async {
        let base = effectiveServerBase
        guard let url = URL(string: "\(base)/health") else { return }
        let start = PartyClockOffset.nowMs()
        var req = URLRequest(url: url)
        req.timeoutInterval = 5
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            let ok = (resp as? HTTPURLResponse).map { (200...499).contains($0.statusCode) } ?? false
            serverOnline = ok
            serverLatencyMs = ok ? max(1, PartyClockOffset.nowMs() - start) : nil
        } catch {
            serverOnline = false
            serverLatencyMs = nil
        }
    }

    public func createParty() async throws {
        errorMessage = nil
        let base = effectiveServerBase
        let ident = buildIdentity()
        let body: [String: Any] = [
            "userId": ident.userId,
            "deviceId": ident.deviceId,
            "name": ident.name,
            "avatar": ident.avatar as Any,
            "maxMembers": maxMembers,
            "autoplayEnabled": AudioPlayerEngine.shared.autoplayEnabled
        ]
        try await openMembership(urlString: "\(base)/api/parties", base: base, body: body)
    }

    public func joinParty(code: String) async throws {
        errorMessage = nil
        let cleaned = code.uppercased().filter { $0.isLetter || $0.isNumber }
        guard cleaned.count == 6 else {
            throw NSError(domain: "Auden.ListenTogether", code: 1, userInfo: [NSLocalizedDescriptionKey: "El código de sala debe tener 6 caracteres."])
        }
        let base = effectiveServerBase
        let ident = buildIdentity()
        let body: [String: Any] = [
            "userId": ident.userId,
            "deviceId": ident.deviceId,
            "name": ident.name,
            "avatar": ident.avatar as Any
        ]
        try await openMembership(urlString: "\(base)/api/parties/\(cleaned)/join", base: base, body: body)
    }

    public func leaveParty() {
        socketRunTask?.cancel()
        pingTask?.cancel()
        reportTask?.cancel()
        socketTask?.cancel(with: .normalClosure, reason: nil)
        socketTask = nil
        token = nil
        partyCode = nil
        members = []
        playback = .empty
        queue = .empty
        connection = .offline
        clock.reset()
        clockSynced = false
        roundTripMs = 0
        lastAppliedTrackId = nil
    }

    public func sendPlay(positionMs: Int64? = nil) {
        var extra: [String: Any] = [:]
        if let pos = positionMs { extra["positionMs"] = pos }
        sendControl("play", extra: extra)
    }

    public func sendPause(positionMs: Int64? = nil) {
        var extra: [String: Any] = [:]
        if let pos = positionMs { extra["positionMs"] = pos }
        sendControl("pause", extra: extra)
    }

    public func sendSeek(positionMs: Int64) { sendControl("seek", extra: ["positionMs": positionMs]) }
    public func sendNext() { sendControl("next", extra: [:]) }
    public func sendPrevious() { sendControl("previous", extra: [:]) }

    public func sendTrack(_ song: Song) {
        let track: [String: Any] = [
            "videoId": song.videoId,
            "title": song.title,
            "artist": song.artist,
            "album": song.albumName as Any,
            "durationMs": song.durationMillis > 0 ? song.durationMillis : NSNull(),
            "artwork": song.thumbnailUrl as Any
        ]
        sendControl("setTrack", extra: ["track": track, "positionMs": 0, "isPlaying": true])
    }

    public func sendHostOnlyControl(_ enabled: Bool) {
        sendControl("setHostOnlyControl", extra: ["enabled": enabled])
    }

    public func kick(memberId: String) {
        sendControl("kick", extra: ["memberId": memberId])
    }

    public func computedPositionMs() -> Int64? {
        guard playback.track != nil else { return nil }
        guard playback.isPlaying else { return playback.positionMs }
        guard let sNow = clock.serverNowMs() else { return playback.positionMs }
        return playback.positionMs + max(0, sNow - playback.anchorMs)
    }

    // MARK: - Private transport

    private struct MembershipResponse: Codable {
        let code: String
        let token: String
        let you: PartyMember?
        let party: PartySnapshot
    }

    private struct PartySnapshot: Codable {
        let code: String
        let members: [PartyMember]
        let maxMembers: Int?
        let hostOnlyControl: Bool?
        let playback: PartyPlayback?
        let queue: PartyQueueState?
    }

    private func openMembership(urlString: String, base: String, body: [String: Any]) async throws {
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "No se pudo conectar a la sala"
            errorMessage = msg
            throw NSError(domain: "Auden.ListenTogether", code: 2, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        let decoded = try JSONDecoder().decode(MembershipResponse.self, from: data)
        activeServerBase = base
        token = decoded.token
        partyCode = decoded.code
        you = decoded.you
        members = decoded.party.members
        maxMembers = decoded.party.maxMembers ?? 5
        hostOnlyControl = decoded.party.hostOnlyControl ?? false
        if let pb = decoded.party.playback { playback = pb }
        if let q = decoded.party.queue { queue = q }
        connection = .connecting
        connectSocketLoop()
    }

    private func connectSocketLoop() {
        socketRunTask?.cancel()
        socketRunTask = Task<Void, Never> { [weak self] in
            guard let self else { return }
            var backoffMs: UInt64 = 1_000
            while !Task.isCancelled, let code = self.partyCode, let tok = self.token {
                self.connection = .connecting
                let wsBase = self.activeServerBase
                    .replacingOccurrences(of: "https://", with: "wss://")
                    .replacingOccurrences(of: "http://", with: "ws://")
                guard let url = URL(string: "\(wsBase)/ws/parties/\(code)") else { break }
                var req = URLRequest(url: url)
                req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
                let ws = URLSession.shared.webSocketTask(with: req)
                self.socketTask = ws
                ws.resume()
                self.connection = .live
                backoffMs = 1_000
                self.startLoops(on: ws)

                while !Task.isCancelled {
                    do {
                        let msg = try await ws.receive()
                        if case .string(let text) = msg {
                            self.handleFrame(text)
                        }
                    } catch {
                        break
                    }
                }
                self.pingTask?.cancel()
                self.reportTask?.cancel()
                self.clock.reset()
                self.clockSynced = false
                if Task.isCancelled || self.partyCode == nil { break }
                try? await Task.sleep(nanoseconds: backoffMs * 1_000_000)
                backoffMs = min(30_000, backoffMs * 2)
            }
        }
    }

    private func startLoops(on ws: URLSessionWebSocketTask) {
        pingTask?.cancel()
        reportTask?.cancel()
        pingTask = Task<Void, Never> { [weak self] in
            for _ in 0..<4 {
                self?.sendRawJSON(["type": "ping", "clientMs": PartyClockOffset.nowMs()], on: ws)
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                self?.sendRawJSON(["type": "ping", "clientMs": PartyClockOffset.nowMs()], on: ws)
            }
        }
        reportTask = Task<Void, Never> { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, let pos = self.computedPositionMs() else { continue }
                self.sendRawJSON(["type": "report", "positionMs": pos, "isPlaying": self.playback.isPlaying], on: ws)
            }
        }
    }

    private func handleFrame(_ text: String) {
        let received = PartyClockOffset.nowMs()
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = root["type"] as? String else { return }

        switch type {
        case "pong":
            if let clientMs = root["clientMs"] as? Int64, let serverMs = root["serverMs"] as? Int64 {
                clock.recordSample(sentClientMs: clientMs, serverMs: serverMs, receivedClientMs: received)
                clockSynced = clock.isSynced
                roundTripMs = clock.roundTripMs
            }
        case "welcome":
            if let p = root["party"], let pData = try? JSONSerialization.data(withJSONObject: p),
               let snap = try? JSONDecoder().decode(PartySnapshot.self, from: pData) {
                members = snap.members
                maxMembers = snap.maxMembers ?? maxMembers
                hostOnlyControl = snap.hostOnlyControl ?? false
                if let pb = snap.playback { applyPlayback(pb) }
                if let q = snap.queue { queue = q }
                connection = .live
            }
        case "state":
            if let p = root["playback"], let pData = try? JSONSerialization.data(withJSONObject: p),
               let pb = try? JSONDecoder().decode(PartyPlayback.self, from: pData) {
                if pb.seq >= playback.seq { applyPlayback(pb) }
            }
        case "queue":
            if let q = root["queue"], let qData = try? JSONSerialization.data(withJSONObject: q),
               let qs = try? JSONDecoder().decode(PartyQueueState.self, from: qData),
               qs.seq >= queue.seq {
                queue = qs
            }
        case "members":
            if let m = root["members"], let mData = try? JSONSerialization.data(withJSONObject: m),
               let list = try? JSONDecoder().decode([PartyMember].self, from: mData) {
                members = list
                if let mine = you, let refreshed = list.first(where: { $0.memberId == mine.memberId }) {
                    you = refreshed
                }
            }
            if let locked = root["hostOnlyControl"] as? Bool { hostOnlyControl = locked }
        case "error":
            errorMessage = root["message"] as? String
            let reason = root["error"] as? String
            if reason == "bad_token" || reason == "no_such_party" { leaveParty() }
        case "bye":
            leaveParty()
        default: break
        }
    }

    private func applyPlayback(_ pb: PartyPlayback) {
        playback = pb
        guard let track = pb.track else { return }
        let engine = AudioPlayerEngine.shared
        if lastAppliedTrackId != track.videoId {
            lastAppliedTrackId = track.videoId
            engine.playSong(track.toSong(), source: QueueSource(title: "Escuchar juntos · \(partyCode ?? "")", type: .queue))
        }
        if pb.isPlaying && engine.playbackState != .playing {
            engine.resume()
        } else if !pb.isPlaying && engine.playbackState == .playing {
            engine.pause()
        }
        if let targetMs = computedPositionMs() {
            let driftSec = abs(engine.currentTime - Double(targetMs) / 1000.0)
            if driftSec > 1.8 {
                engine.seek(to: Double(targetMs) / 1000.0)
            }
        }
    }

    private func sendControl(_ action: String, extra: [String: Any]) {
        guard let ws = socketTask else { return }
        var frame: [String: Any] = ["type": "control", "action": action]
        for (k, v) in extra { frame[k] = v }
        sendRawJSON(frame, on: ws)
    }

    private func sendRawJSON(_ dict: [String: Any], on ws: URLSessionWebSocketTask) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let text = String(data: data, encoding: .utf8) else { return }
        ws.send(.string(text)) { _ in }
    }

    private func buildIdentity() -> (userId: String, deviceId: String, name: String, avatar: String?) {
        let devId: String
        if let existing = UserDefaults.standard.string(forKey: Self.deviceIdKey) {
            devId = existing
        } else {
            devId = UUID().uuidString
            UserDefaults.standard.set(devId, forKey: Self.deviceIdKey)
        }
        let acc = YtMusicAuthStore.shared.account
        let rawSeed = acc.map { "\($0.name):\($0.email)" } ?? "guest:\(devId)"
        let hash = SHA256.hash(data: Data(rawSeed.utf8)).map { String(format: "%02x", $0) }.joined().prefix(32)
        let displayName = nickname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (acc?.name ?? "Invitado")
            : nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        return (String(hash), devId, displayName, acc?.thumbnailUrl)
    }
}
