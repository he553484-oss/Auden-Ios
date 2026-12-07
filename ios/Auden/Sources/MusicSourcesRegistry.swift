// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public enum MusicSourceKind: String, Codable, CaseIterable, Sendable {
    case addon
    case jiosaavn
    case youtube

    public var label: String {
        switch self {
        case .addon: return "Addon HTTP"
        case .jiosaavn: return "JioSaavn"
        case .youtube: return "YouTube Music"
        }
    }

    public var detail: String {
        switch self {
        case .addon: return "Servidor HTTP externo compatible con BitChord/Auden (/manifest.json, FLAC/Lossless)."
        case .jiosaavn: return "Catálogo JioSaavn en AAC hasta 320 kbps sin clave ni cuenta."
        case .youtube: return "Fuente principal de YouTube Music (M4A / HLS)."
        }
    }
}

public struct MusicSourceConfig: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var kind: MusicSourceKind
    public var label: String
    public var baseUrl: String
    public var enabled: Bool

    public init(id: String = UUID().uuidString, kind: MusicSourceKind, label: String = "", baseUrl: String = "", enabled: Bool) {
        self.id = id
        self.kind = kind
        self.label = label
        self.baseUrl = baseUrl
        self.enabled = enabled
    }

    public var displayName: String {
        if !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return label }
        if kind == .addon, let host = URL(string: baseUrl)?.host { return host }
        return kind.label
    }
}

/// Persistent music source priority & addon registry ported from `SourceRegistry.kt`.
@MainActor
public final class MusicSourcesRegistry: ObservableObject {
    public static let shared = MusicSourcesRegistry()

    @Published public private(set) var sources: [MusicSourceConfig] = [] {
        didSet { save() }
    }

    private let defaults: UserDefaults
    private let key = "auden.music.sources.v1"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    private func load() {
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([MusicSourceConfig].self, from: data),
           !decoded.isEmpty {
            self.sources = decoded
        } else {
            self.sources = [
                MusicSourceConfig(id: "jiosaavn", kind: .jiosaavn, label: "JioSaavn", baseUrl: "", enabled: false),
                MusicSourceConfig(id: "youtube", kind: .youtube, label: "YouTube Music", baseUrl: "", enabled: true)
            ]
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(sources) {
            defaults.set(data, forKey: key)
        }
    }

    public func toggleEnabled(id: String) {
        guard let idx = sources.firstIndex(where: { $0.id == id }) else { return }
        if sources[idx].kind == .youtube { return } // YouTube Music stays available as baseline
        sources[idx].enabled.toggle()
    }

    public func addAddon(label: String, baseUrl: String) async throws -> MusicSourceConfig {
        let client = AddonClient(rawBaseUrl: baseUrl)
        let manifest = try await client.manifest()
        let normalized = client.baseUrl
        let config = MusicSourceConfig(
            kind: .addon,
            label: label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (manifest.name ?? normalized) : label,
            baseUrl: normalized,
            enabled: true
        )
        sources.insert(config, at: 0)
        return config
    }

    public func removeAddon(id: String) {
        sources.removeAll { $0.id == id && $0.kind == .addon }
    }

    public func moveSources(from offsets: IndexSet, to destination: Int) {
        sources.move(fromOffsets: offsets, toOffset: destination)
    }
}

/// Resolves playable streams across configured music sources (Addons -> JioSaavn -> YouTube Music).
public enum MultiSourceStreamResolver {
    public static func resolve(for song: Song) async throws -> ResolvedStream {
        let configs = await MainActor.run { MusicSourcesRegistry.shared.sources.filter(\.enabled) }

        for cfg in configs {
            switch cfg.kind {
            case .addon:
                let client = AddonClient(rawBaseUrl: cfg.baseUrl)
                let q = "\(song.title) \(song.artist)".trimmingCharacters(in: .whitespacesAndNewlines)
                if let tracks = try? await client.search(query: q, title: song.title, artist: song.artist),
                   let match = pickBestAddonMatch(tracks, target: song),
                   let stream = try? await client.stream(trackId: match.id),
                   let url = URL(string: stream.url) {
                    return ResolvedStream(
                        videoId: song.videoId,
                        url: url,
                        kbps: stream.bitrateKbps ?? 320,
                        mimeType: stream.codec ?? "audio/flac",
                        loudnessDb: nil,
                        clientName: cfg.displayName,
                        headers: stream.headers ?? [:],
                        expiresAt: Date().addingTimeInterval(3600)
                    )
                }

            case .jiosaavn:
                let q = "\(song.title) \(song.artist)".trimmingCharacters(in: .whitespacesAndNewlines)
                let results = await JioSaavnService.shared.searchSongs(query: q, limit: 8)
                if let match = pickBestSaavnMatch(results, target: song),
                   let stream = await JioSaavnService.shared.streamURL(trackId: match.id) {
                    return ResolvedStream(
                        videoId: song.videoId,
                        url: stream.url,
                        kbps: stream.kbps ?? 320,
                        mimeType: "audio/mp4",
                        loudnessDb: nil,
                        clientName: "JioSaavn",
                        headers: [:],
                        expiresAt: Date().addingTimeInterval(3600)
                    )
                }

            case .youtube:
                return try await StreamResolver.shared.resolve(videoId: song.videoId)
            }
        }

        return try await StreamResolver.shared.resolve(videoId: song.videoId)
    }

    private static func pickBestSaavnMatch(_ candidates: [SaavnTrack], target: Song) -> SaavnTrack? {
        let targetSongs = candidates.map { $0.toSong(sourceId: "jiosaavn") }
        let mTarget = TrackMatcher.Target(
            title: target.title,
            artist: target.artist,
            album: target.albumName,
            durationSeconds: Int(target.durationMillis / 1000)
        )
        guard let matched = TrackMatcher.pickBest(target: mTarget, candidates: targetSongs),
              let idx = targetSongs.firstIndex(where: { $0.videoId == matched.song.videoId }) else {
            return nil
        }
        return candidates[idx]
    }

    private static func pickBestAddonMatch(_ candidates: [AddonTrack], target: Song) -> AddonTrack? {
        let songs = candidates.map { item in
            Song(
                videoId: item.id,
                title: item.title,
                artist: item.artist ?? "",
                thumbnailUrl: item.artwork,
                durationText: item.resolvedDurationSeconds.map { "\($0 / 60):\(String(format: "%02d", $0 % 60))" },
                albumName: item.album
            )
        }
        let mTarget = TrackMatcher.Target(
            title: target.title,
            artist: target.artist,
            album: target.albumName,
            durationSeconds: Int(target.durationMillis / 1000)
        )
        guard let matched = TrackMatcher.pickBest(target: mTarget, candidates: songs),
              let idx = songs.firstIndex(where: { $0.videoId == matched.song.videoId }) else {
            return nil
        }
        return candidates[idx]
    }
}
