// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public struct ResolvedStream: Equatable, Sendable {
    public let videoId: String
    public let url: URL
    public let kbps: Int
    public let mimeType: String
    public let loudnessDb: Double?
    public let clientName: String
    public let headers: [String: String]
    public let expiresAt: Date

    public init(
        videoId: String,
        url: URL,
        kbps: Int,
        mimeType: String,
        loudnessDb: Double?,
        clientName: String,
        headers: [String: String],
        expiresAt: Date
    ) {
        self.videoId = videoId
        self.url = url
        self.kbps = kbps
        self.mimeType = mimeType
        self.loudnessDb = loudnessDb
        self.clientName = clientName
        self.headers = headers
        self.expiresAt = expiresAt
    }
}

public enum StreamResolveError: LocalizedError, Sendable {
    case unplayable(reason: String)
    case noPlayableAudioStream

    public var errorDescription: String? {
        switch self {
        case .unplayable(let reason): return reason
        case .noPlayableAudioStream: return "No se encontró un flujo de audio compatible."
        }
    }
}

/// Resolves YouTube Music audio stream URLs natively via `/youtubei/v1/player`.
/// Prioritizes M4A/AAC streams natively playable by AVFoundation without external decoders.
public actor StreamResolver {
    public static let shared = StreamResolver()

    private let client: InnertubeClient
    private var cache: [String: ResolvedStream] = [:]

    public init(client: InnertubeClient = .shared) {
        self.client = client
    }

    public func forgetResolved() {
        cache.removeAll()
    }

    public func resolve(
        videoId: String,
        maxKbps: Int = Int.max,
        requireM4a: Bool = true
    ) async throws -> ResolvedStream {
        let cacheKey = "\(videoId):\(maxKbps):\(requireM4a)"
        if let cached = cache[cacheKey], cached.expiresAt > Date().addingTimeInterval(60) {
            return cached
        }

        let signedIn = await client.isSignedIn()
        let attempts: [(profile: PlayerClientProfile, anonymous: Bool)] = signedIn
            ? [
                (.androidVR, true),
                (.androidMusic, false),
                (.tvHTML5, false),
                (.ios, true),
                (.webRemix, false)
            ]
            : [
                (.androidVR, true),
                (.androidMusic, true),
                (.ios, true),
                (.tvHTML5, true),
                (.webRemix, true)
            ]

        var lastFailureReason: String?

        for attempt in attempts {
            guard let response = try? await client.player(
                videoId: videoId,
                profile: attempt.profile,
                anonymous: attempt.anonymous
            ) else {
                continue
            }

            if let stream = Self.extractStream(
                from: response,
                videoId: videoId,
                profile: attempt.profile,
                maxKbps: maxKbps,
                requireM4a: requireM4a
            ) {
                cache[cacheKey] = stream
                return stream
            }

            if let playability = response["playabilityStatus"] as? [String: Any],
               let status = playability["status"] as? String, status != "OK" {
                lastFailureReason = playability["reason"] as? String ?? status
            }
        }

        if let reason = lastFailureReason {
            throw StreamResolveError.unplayable(reason: reason)
        }
        throw StreamResolveError.noPlayableAudioStream
    }

    public nonisolated static func extractStream(
        from response: [String: Any],
        videoId: String,
        profile: PlayerClientProfile,
        maxKbps: Int = Int.max,
        requireM4a: Bool = true,
        now: Date = Date()
    ) -> ResolvedStream? {
        if let playability = response["playabilityStatus"] as? [String: Any],
           let status = playability["status"] as? String,
           status != "OK" {
            return nil
        }

        guard let streamingData = response["streamingData"] as? [String: Any] else {
            return nil
        }

        let loudnessDb = ((response["playerConfig"] as? [String: Any])?["audioConfig"] as? [String: Any])?["loudnessDb"] as? Double
        let expiresInSeconds = Double(streamingData["expiresInSeconds"] as? String ?? "") ?? 3600.0
        let expiresAt = now.addingTimeInterval(expiresInSeconds)

        let adaptive = streamingData["adaptiveFormats"] as? [[String: Any]] ?? []
        let muxed = streamingData["formats"] as? [[String: Any]] ?? []
        let candidates = (adaptive + muxed).compactMap { fmt -> (url: URL, kbps: Int, mime: String, isM4a: Bool)? in
            guard let rawUrl = fmt["url"] as? String,
                  let url = URL(string: rawUrl),
                  let mime = fmt["mimeType"] as? String,
                  mime.hasPrefix("audio/") || !requireM4a else {
                return nil
            }
            let isAudio = mime.hasPrefix("audio/")
            guard isAudio else { return nil }
            let bitrate = (fmt["bitrate"] as? NSNumber)?.intValue ?? 0
            let kbps = max(1, bitrate / 1000)
            let isM4a = mime.contains("audio/mp4") || mime.contains("mp4a")
            return (url, kbps, mime, isM4a)
        }

        let m4aCandidates = candidates.filter(\.isM4a)
        let pool = (requireM4a && !m4aCandidates.isEmpty) ? m4aCandidates : candidates
        if let picked = pool.filter({ $0.kbps <= maxKbps }).max(by: { $0.kbps < $1.kbps })
            ?? pool.min(by: { $0.kbps < $1.kbps }) {
            return ResolvedStream(
                videoId: videoId,
                url: picked.url,
                kbps: picked.kbps,
                mimeType: picked.mime,
                loudnessDb: loudnessDb,
                clientName: profile.clientName,
                headers: profile.mediaHeaders(),
                expiresAt: expiresAt
            )
        }

        if let rawHls = streamingData["hlsManifestUrl"] as? String,
           let hlsUrl = URL(string: rawHls) {
            return ResolvedStream(
                videoId: videoId,
                url: hlsUrl,
                kbps: 128,
                mimeType: "application/x-mpegURL",
                loudnessDb: loudnessDb,
                clientName: "\(profile.clientName) HLS",
                headers: profile.mediaHeaders(),
                expiresAt: expiresAt
            )
        }

        return nil
    }
}
