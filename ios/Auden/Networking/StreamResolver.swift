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
    public let isHLS: Bool
    public let contentLength: Int64?
    public let approxDurationMs: Int64?
    public let initRange: Range<Int64>?
    public let indexRange: Range<Int64>?
    public let itag: Int?
    public let initialHeaderBytes: Data?
    public let isVideoStream: Bool

    public init(
        videoId: String,
        url: URL,
        kbps: Int,
        mimeType: String,
        loudnessDb: Double?,
        clientName: String,
        headers: [String: String],
        expiresAt: Date,
        isHLS: Bool = false,
        contentLength: Int64? = nil,
        approxDurationMs: Int64? = nil,
        initRange: Range<Int64>? = nil,
        indexRange: Range<Int64>? = nil,
        itag: Int? = nil,
        initialHeaderBytes: Data? = nil,
        isVideoStream: Bool = false
    ) {
        self.videoId = videoId
        self.url = url
        self.kbps = kbps
        self.mimeType = mimeType
        self.loudnessDb = loudnessDb
        self.clientName = clientName
        self.headers = headers
        self.expiresAt = expiresAt
        self.isHLS = isHLS
        self.contentLength = contentLength
        self.approxDurationMs = approxDurationMs
        self.initRange = initRange
        self.indexRange = indexRange
        self.itag = itag
        self.initialHeaderBytes = initialHeaderBytes
        self.isVideoStream = isVideoStream
    }

    public func withContentLength(_ length: Int64?) -> ResolvedStream {
        ResolvedStream(
            videoId: videoId,
            url: url,
            kbps: kbps,
            mimeType: mimeType,
            loudnessDb: loudnessDb,
            clientName: clientName,
            headers: headers,
            expiresAt: expiresAt,
            isHLS: isHLS,
            contentLength: length,
            approxDurationMs: approxDurationMs,
            initRange: initRange,
            indexRange: indexRange,
            itag: itag,
            initialHeaderBytes: initialHeaderBytes,
            isVideoStream: isVideoStream
        )
    }

    public func withURL(_ newURL: URL) -> ResolvedStream {
        ResolvedStream(
            videoId: videoId,
            url: newURL,
            kbps: kbps,
            mimeType: mimeType,
            loudnessDb: loudnessDb,
            clientName: clientName,
            headers: headers,
            expiresAt: expiresAt,
            isHLS: isHLS,
            contentLength: contentLength,
            approxDurationMs: approxDurationMs,
            initRange: initRange,
            indexRange: indexRange,
            itag: itag,
            initialHeaderBytes: initialHeaderBytes,
            isVideoStream: isVideoStream
        )
    }

    public func withProbeMetadata(contentLength: Int64?, initialHeaderBytes: Data?) -> ResolvedStream {
        ResolvedStream(
            videoId: videoId,
            url: url,
            kbps: kbps,
            mimeType: mimeType,
            loudnessDb: loudnessDb,
            clientName: clientName,
            headers: headers,
            expiresAt: expiresAt,
            isHLS: isHLS,
            contentLength: contentLength ?? self.contentLength,
            approxDurationMs: approxDurationMs,
            initRange: initRange,
            indexRange: indexRange,
            itag: itag,
            initialHeaderBytes: initialHeaderBytes ?? self.initialHeaderBytes,
            isVideoStream: isVideoStream
        )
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

/// Resolves YouTube Music audio stream URLs natively via InnerTubeX client ladder,
/// ZemerCipher (`sig` + `n` deobfuscation), BotGuard PoToken minting, HLS audio
/// playlist extraction, and 2-point progressive range verification.
public actor StreamResolver {
    public static let shared = StreamResolver()

    private static let refusalTTL: TimeInterval = 10 * 60

    private let client: InnertubeClient
    private let session: URLSession
    private let skipProbe: Bool
    private var cache: [String: ResolvedStream] = [:]
    private var refusedClients: [String: Date] = [:]

    public init(
        client: InnertubeClient = .shared,
        session: URLSession? = nil,
        skipProbe: Bool = false
    ) {
        self.client = client
        self.skipProbe = skipProbe
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 12
            cfg.timeoutIntervalForResource = 20
            self.session = URLSession(configuration: cfg)
        }
    }

    public func forgetResolved() {
        cache.removeAll()
    }

    public func forgetResolved(videoId: String) {
        let prefix = "\(videoId):"
        cache = cache.filter { !$0.key.hasPrefix(prefix) }
    }

    public func markRefused(videoId: String, clientName: String) {
        let normalized = Self.normalizeClientKey(clientName)
        let expiry = Date().addingTimeInterval(Self.refusalTTL)
        refusedClients["\(videoId):\(normalized)"] = expiry
        forgetResolved(videoId: videoId)
    }

    public func isRefused(videoId: String, clientName: String, now: Date = Date()) -> Bool {
        let normalized = Self.normalizeClientKey(clientName)
        guard let until = refusedClients["\(videoId):\(normalized)"] else { return false }
        if until <= now {
            refusedClients.removeValue(forKey: "\(videoId):\(normalized)")
            return false
        }
        return true
    }

    public func resolve(
        videoId: String,
        maxKbps: Int = Int.max,
        requireM4a: Bool = true
    ) async throws -> ResolvedStream {
        pruneExpiredRefusals()
        let cacheKey = "\(videoId):\(maxKbps):\(requireM4a)"
        if let cached = cache[cacheKey],
           cached.expiresAt > Date().addingTimeInterval(60),
           !isRefused(videoId: videoId, clientName: cached.clientName) {
            return cached
        }

        let signedIn = await client.isSignedIn()
        var lastFailureReason: String?

        // Phase A: Fast direct clients (zero JS/WebView overhead)
        var phaseA: [(profile: PlayerClientProfile, anonymous: Bool)] = [
            (.visionOS, true),
            (.visionOS103, true),
            (.visionOS101, true),
            (.androidVR161, true),
            (.androidVR, true),
            (.androidVRLegacy, true),
            (.ios, true),
            (.iosRecent, true)
        ]
        if signedIn {
            phaseA.insert((.androidMusic, false), at: 3)
        } else {
            phaseA.append((.androidMusic, true))
        }

        for attempt in phaseA {
            if isRefused(videoId: videoId, clientName: attempt.profile.clientName) {
                continue
            }
            if let hit = await tryAttempt(
                videoId: videoId,
                profile: attempt.profile,
                anonymous: attempt.anonymous,
                signatureTimestamp: nil,
                tokens: nil,
                maxKbps: maxKbps,
                requireM4a: requireM4a,
                lastFailureReason: &lastFailureReason
            ) {
                cache[cacheKey] = hit
                return hit
            }
        }

        // Phase B: Cipher + BotGuard PoToken ladder (required for commercial/protected YTM tracks)
        async let stsTask = ZemerCipherService.shared.signatureTimestamp()
        async let visitorTask = client.currentVisitorData(anonymous: false)
        let sts = await stsTask
        var vData = await visitorTask
        if vData == nil {
            vData = await client.ensureVisitorData(refresh: true)
        }
        let tokens: BotGuardTokens?
        if let vData, !vData.isEmpty {
            tokens = await BotGuardPoTokenService.shared.mintTokens(visitorData: vData, videoId: videoId)
        } else {
            tokens = nil
        }

        var phaseB: [(profile: PlayerClientProfile, anonymous: Bool)] = []
        if signedIn {
            phaseB.append(contentsOf: [
                (.webRemix, false),
                (.tvHTML5Simply, false),
                (.tvHTML5Downgraded, false),
                (.tvHTML5, false),
                (.webCreator, false)
            ])
        }
        phaseB.append(contentsOf: [
            (.webRemix, true),
            (.tvHTML5Simply, true),
            (.tvHTML5Downgraded, true),
            (.tvHTML5, true),
            (.webCreator, true)
        ])

        for attempt in phaseB {
            if isRefused(videoId: videoId, clientName: attempt.profile.clientName) {
                continue
            }
            if let hit = await tryAttempt(
                videoId: videoId,
                profile: attempt.profile,
                anonymous: attempt.anonymous,
                signatureTimestamp: sts,
                tokens: tokens,
                maxKbps: maxKbps,
                requireM4a: requireM4a,
                lastFailureReason: &lastFailureReason
            ) {
                cache[cacheKey] = hit
                return hit
            }
        }

        if let reason = lastFailureReason {
            throw StreamResolveError.unplayable(reason: reason)
        }
        throw StreamResolveError.noPlayableAudioStream
    }

    /// Resolves a natively playable iOS music video stream (adaptive HLS master playlist preferred,
    /// falling back to muxed H.264/AAC MP4 `formats`).
    public func resolveVideo(
        videoId: String,
        preferredMaxHeight: Int = 1080
    ) async throws -> ResolvedStream {
        pruneExpiredRefusals()
        let cacheKey = "video:\(videoId):\(preferredMaxHeight)"
        if let cached = cache[cacheKey],
           cached.expiresAt > Date().addingTimeInterval(60),
           !isRefused(videoId: videoId, clientName: "video:\(cached.clientName)") {
            return cached
        }

        let signedIn = await client.isSignedIn()
        var lastFailureReason: String?

        var phaseA: [(profile: PlayerClientProfile, anonymous: Bool)] = [
            (.ios, true),
            (.iosRecent, true),
            (.visionOS, true),
            (.visionOS103, true),
            (.androidVR161, true),
            (.androidVR, true)
        ]
        if signedIn {
            phaseA.insert((.ios, false), at: 0)
        }

        for attempt in phaseA {
            if isRefused(videoId: videoId, clientName: "video:\(attempt.profile.clientName)") {
                continue
            }
            if let hit = await tryVideoAttempt(
                videoId: videoId,
                profile: attempt.profile,
                anonymous: attempt.anonymous,
                signatureTimestamp: nil,
                tokens: nil,
                preferredMaxHeight: preferredMaxHeight,
                lastFailureReason: &lastFailureReason
            ) {
                cache[cacheKey] = hit
                return hit
            }
        }

        async let stsTask = ZemerCipherService.shared.signatureTimestamp()
        async let visitorTask = client.currentVisitorData(anonymous: false)
        let sts = await stsTask
        var vData = await visitorTask
        if vData == nil {
            vData = await client.ensureVisitorData(refresh: true)
        }
        let tokens: BotGuardTokens?
        if let vData, !vData.isEmpty {
            tokens = await BotGuardPoTokenService.shared.mintTokens(visitorData: vData, videoId: videoId)
        } else {
            tokens = nil
        }

        var phaseB: [(profile: PlayerClientProfile, anonymous: Bool)] = []
        if signedIn {
            phaseB.append(contentsOf: [
                (.webRemix, false),
                (.tvHTML5Simply, false),
                (.tvHTML5, false)
            ])
        }
        phaseB.append(contentsOf: [
            (.webRemix, true),
            (.tvHTML5Simply, true),
            (.tvHTML5, true)
        ])

        for attempt in phaseB {
            if isRefused(videoId: videoId, clientName: "video:\(attempt.profile.clientName)") {
                continue
            }
            if let hit = await tryVideoAttempt(
                videoId: videoId,
                profile: attempt.profile,
                anonymous: attempt.anonymous,
                signatureTimestamp: sts,
                tokens: tokens,
                preferredMaxHeight: preferredMaxHeight,
                lastFailureReason: &lastFailureReason
            ) {
                cache[cacheKey] = hit
                return hit
            }
        }

        if let reason = lastFailureReason {
            throw StreamResolveError.unplayable(reason: reason)
        }
        throw StreamResolveError.noPlayableAudioStream
    }

    private func tryVideoAttempt(
        videoId: String,
        profile: PlayerClientProfile,
        anonymous: Bool,
        signatureTimestamp: Int?,
        tokens: BotGuardTokens?,
        preferredMaxHeight: Int,
        lastFailureReason: inout String?
    ) async -> ResolvedStream? {
        guard let response = try? await client.player(
            videoId: videoId,
            profile: profile,
            anonymous: anonymous,
            signatureTimestamp: profile.requiresCipher ? signatureTimestamp : nil,
            poToken: profile.requiresPoToken ? tokens?.playerRequestPoToken : nil
        ) else {
            return nil
        }
        if let playability = response["playabilityStatus"] as? [String: Any],
           let status = playability["status"] as? String,
           status != "OK" {
            lastFailureReason = playability["reason"] as? String ?? status
            return nil
        }
        guard let candidate = await extractVideoStream(
            from: response,
            videoId: videoId,
            profile: profile,
            poToken: profile.requiresPoToken ? tokens?.streamingDataPoToken : nil,
            preferredMaxHeight: preferredMaxHeight
        ) else {
            return nil
        }
        if skipProbe {
            return candidate
        }
        if let verified = await probeStream(candidate) {
            return verified
        }
        markRefused(videoId: videoId, clientName: "video:\(profile.clientName)")
        return nil
    }

    private func extractVideoStream(
        from response: [String: Any],
        videoId: String,
        profile: PlayerClientProfile,
        poToken: String?,
        preferredMaxHeight: Int
    ) async -> ResolvedStream? {
        guard let streamingData = response["streamingData"] as? [String: Any] else {
            return nil
        }
        let loudnessDb = ((response["playerConfig"] as? [String: Any])?["audioConfig"] as? [String: Any])?["loudnessDb"] as? Double
        let expiresInSeconds = Double(streamingData["expiresInSeconds"] as? String ?? "") ?? 3600.0
        let expiresAt = Date().addingTimeInterval(expiresInSeconds)
        let detailsDurationMs = (Double((response["videoDetails"] as? [String: Any])?["lengthSeconds"] as? String ?? "")).map { Int64($0 * 1000.0) }

        // 1. Prefer adaptive HLS master manifest (native H.264/AAC video + audio in AVPlayer, zero remux)
        if let rawHls = streamingData["hlsManifestUrl"] as? String,
           let masterURL = URL(string: rawHls) {
            return ResolvedStream(
                videoId: videoId,
                url: masterURL,
                kbps: 1500,
                mimeType: "application/vnd.apple.mpegurl",
                loudnessDb: loudnessDb,
                clientName: "\(profile.clientName) HLS",
                headers: profile.mediaHeaders(),
                expiresAt: expiresAt,
                isHLS: true,
                contentLength: nil,
                approxDurationMs: detailsDurationMs,
                isVideoStream: true
            )
        }

        // 2. Fallback to muxed progressive MP4 (`formats`, e.g., itag 22 720p / itag 18 360p)
        let muxed = streamingData["formats"] as? [[String: Any]] ?? []
        var rawEntries: [(rawURL: URL?, cipher: String?, itag: Int?, height: Int, kbps: Int, mime: String, contentLength: Int64?, approxMs: Int64?)] = []
        for fmt in muxed {
            guard let mime = fmt["mimeType"] as? String else { continue }
            let lower = mime.lowercased()
            guard lower.contains("video/") else { continue }
            let rawURL = (fmt["url"] as? String).flatMap(URL.init(string:))
            let cipher = (fmt["signatureCipher"] as? String) ?? (fmt["cipher"] as? String)
            guard rawURL != nil || (cipher?.isEmpty == false) else { continue }
            let height = (fmt["height"] as? NSNumber)?.intValue ?? 0
            let bitrate = (fmt["bitrate"] as? NSNumber)?.intValue ?? 0
            let kbps = max(1, bitrate / 1000)
            let itag = (fmt["itag"] as? NSNumber)?.intValue
            let len: Int64?
            if let s = fmt["contentLength"] as? String, let v = Int64(s), v > 0 {
                len = v
            } else if let n = fmt["contentLength"] as? NSNumber, n.int64Value > 0 {
                len = n.int64Value
            } else {
                len = rawURL.flatMap(Self.extractClen(from:))
            }
            let approxMs = Self.parseInt64Field(fmt["approxDurationMs"]) ?? detailsDurationMs
            rawEntries.append((rawURL, cipher, itag, height, kbps, mime, len, approxMs))
        }

        let ranked = Self.rankMuxedVideoCandidates(
            rawEntries.map { (itag: $0.itag, height: $0.height, kbps: $0.kbps, mime: $0.mime) },
            preferredMaxHeight: preferredMaxHeight
        )
        for idx in ranked {
            let picked = rawEntries[idx]
            guard var finalURL = await ZemerCipherService.shared.deobfuscate(
                url: picked.rawURL,
                signatureCipher: picked.cipher
            ) else {
                continue
            }
            if let poToken, !poToken.isEmpty {
                finalURL = Self.appendingQueryItemIfMissing(name: "pot", value: poToken, to: finalURL)
            }
            let clen = picked.contentLength ?? Self.extractClen(from: finalURL)
            return ResolvedStream(
                videoId: videoId,
                url: finalURL,
                kbps: picked.kbps,
                mimeType: picked.mime,
                loudnessDb: loudnessDb,
                clientName: "\(profile.clientName) \(picked.height)p",
                headers: profile.mediaHeaders(),
                expiresAt: expiresAt,
                isHLS: false,
                contentLength: clen,
                approxDurationMs: picked.approxMs,
                itag: picked.itag,
                isVideoStream: true
            )
        }
        return nil
    }

    public nonisolated static func rankMuxedVideoCandidates(
        _ candidates: [(itag: Int?, height: Int, kbps: Int, mime: String)],
        preferredMaxHeight: Int = 1080
    ) -> [Int] {
        let scored: [(idx: Int, mp4: Int, avc: Int, withinCap: Int, height: Int, kbps: Int)] = candidates.enumerated().map { idx, c in
            let lower = c.mime.lowercased()
            let isMp4 = lower.contains("video/mp4") ? 1 : 0
            let isAvc = lower.contains("avc1") ? 1 : 0
            let withinCap = (c.height > 0 && c.height <= preferredMaxHeight) ? 1 : 0
            return (idx, isMp4, isAvc, withinCap, c.height, c.kbps)
        }
        return scored.sorted { a, b in
            if a.mp4 != b.mp4 { return a.mp4 > b.mp4 }
            if a.avc != b.avc { return a.avc > b.avc }
            if a.withinCap != b.withinCap { return a.withinCap > b.withinCap }
            if a.height != b.height { return a.height > b.height }
            return a.kbps > b.kbps
        }.map(\.idx)
    }

    private func tryAttempt(
        videoId: String,
        profile: PlayerClientProfile,
        anonymous: Bool,
        signatureTimestamp: Int?,
        tokens: BotGuardTokens?,
        maxKbps: Int,
        requireM4a: Bool,
        lastFailureReason: inout String?
    ) async -> ResolvedStream? {
        guard let response = try? await client.player(
            videoId: videoId,
            profile: profile,
            anonymous: anonymous,
            signatureTimestamp: profile.requiresCipher ? signatureTimestamp : nil,
            poToken: profile.requiresPoToken ? tokens?.playerRequestPoToken : nil
        ) else {
            return nil
        }

        if let playability = response["playabilityStatus"] as? [String: Any],
           let status = playability["status"] as? String,
           status != "OK" {
            lastFailureReason = playability["reason"] as? String ?? status
            return nil
        }

        guard let candidate = await extractDeobfuscatedStream(
            from: response,
            videoId: videoId,
            profile: profile,
            poToken: profile.requiresPoToken ? tokens?.streamingDataPoToken : nil,
            maxKbps: maxKbps,
            requireM4a: requireM4a
        ) else {
            return nil
        }

        if skipProbe {
            return candidate
        }

        if let verified = await probeStream(candidate) {
            return verified
        }
        markRefused(videoId: videoId, clientName: profile.clientName)
        return nil
    }

    // MARK: - Extraction + Cipher / HLS

    private func extractDeobfuscatedStream(
        from response: [String: Any],
        videoId: String,
        profile: PlayerClientProfile,
        poToken: String?,
        maxKbps: Int,
        requireM4a: Bool
    ) async -> ResolvedStream? {
        guard let streamingData = response["streamingData"] as? [String: Any] else {
            return nil
        }
        let loudnessDb = ((response["playerConfig"] as? [String: Any])?["audioConfig"] as? [String: Any])?["loudnessDb"] as? Double
        let expiresInSeconds = Double(streamingData["expiresInSeconds"] as? String ?? "") ?? 3600.0
        let expiresAt = Date().addingTimeInterval(expiresInSeconds)

        let adaptive = streamingData["adaptiveFormats"] as? [[String: Any]] ?? []
        let muxed = streamingData["formats"] as? [[String: Any]] ?? []
        let detailsDurationMs = (Double((response["videoDetails"] as? [String: Any])?["lengthSeconds"] as? String ?? "")).map { Int64($0 * 1000.0) }

        let candidates: [StreamCandidate] = (adaptive + muxed).compactMap { fmt in
            guard let mime = fmt["mimeType"] as? String,
                  Self.isPlayableAudioMime(mime) else {
                return nil
            }
            let rawURL = (fmt["url"] as? String).flatMap(URL.init(string:))
            let cipher = (fmt["signatureCipher"] as? String) ?? (fmt["cipher"] as? String)
            guard rawURL != nil || (cipher?.isEmpty == false) else { return nil }

            let lower = mime.lowercased()
            let bitrate = (fmt["bitrate"] as? NSNumber)?.intValue ?? 0
            let kbps = max(1, bitrate / 1000)
            let isM4a = lower.contains("audio/mp4") || lower.contains("mp4a") || lower.contains("m4a") || lower.contains("aac")
            let len: Int64?
            if let s = fmt["contentLength"] as? String, let v = Int64(s), v > 0 {
                len = v
            } else if let n = fmt["contentLength"] as? NSNumber, n.int64Value > 0 {
                len = n.int64Value
            } else {
                len = rawURL.flatMap(Self.extractClen(from:))
            }

            let approxMs = Self.parseInt64Field(fmt["approxDurationMs"]) ?? detailsDurationMs
            let initRange = Self.parseByteRangeObject(fmt["initRange"])
            let indexRange = Self.parseByteRangeObject(fmt["indexRange"])
            let itag = (fmt["itag"] as? NSNumber)?.intValue
            let isDrc = (fmt["isDrc"] as? Bool == true)
                || ((fmt["xtags"] as? String)?.localizedCaseInsensitiveContains("drc=1") == true)
            let audioTrack = fmt["audioTrack"] as? [String: Any]
            let isNonDefaultTrack = (audioTrack?["audioIsDefault"] as? Bool) == false

            return StreamCandidate(
                rawURL: rawURL,
                cipher: cipher,
                kbps: kbps,
                mime: mime,
                isM4a: isM4a,
                contentLength: len,
                approxDurationMs: approxMs,
                initRange: initRange,
                indexRange: indexRange,
                itag: itag,
                isDrc: isDrc,
                isNonDefaultTrack: isNonDefaultTrack
            )
        }

        let m4aPool = candidates.filter(\.isM4a)
        let pool = requireM4a ? m4aPool : candidates
        let orderedPool = Self.rankCandidates(pool, maxKbps: maxKbps)

        for picked in orderedPool {
            guard var finalURL = await ZemerCipherService.shared.deobfuscate(
                url: picked.rawURL,
                signatureCipher: picked.cipher
            ) else {
                continue
            }
            if let poToken, !poToken.isEmpty {
                finalURL = Self.appendingQueryItemIfMissing(name: "pot", value: poToken, to: finalURL)
            }
            let clen = picked.contentLength ?? Self.extractClen(from: finalURL)
            return ResolvedStream(
                videoId: videoId,
                url: finalURL,
                kbps: picked.kbps,
                mimeType: picked.mime,
                loudnessDb: loudnessDb,
                clientName: profile.clientName,
                headers: profile.mediaHeaders(),
                expiresAt: expiresAt,
                isHLS: false,
                contentLength: clen,
                approxDurationMs: picked.approxDurationMs,
                initRange: picked.initRange,
                indexRange: picked.indexRange,
                itag: picked.itag
            )
        }

        if let rawHls = streamingData["hlsManifestUrl"] as? String,
           let masterURL = URL(string: rawHls) {
            let finalHlsURL = await resolveAudioPlaylistURL(masterURL: masterURL, headers: profile.mediaHeaders()) ?? masterURL
            return ResolvedStream(
                videoId: videoId,
                url: finalHlsURL,
                kbps: 128,
                mimeType: "application/vnd.apple.mpegurl",
                loudnessDb: loudnessDb,
                clientName: "\(profile.clientName) HLS",
                headers: profile.mediaHeaders(),
                expiresAt: expiresAt,
                isHLS: true,
                contentLength: nil,
                approxDurationMs: detailsDurationMs
            )
        }

        return nil
    }

    private func resolveAudioPlaylistURL(masterURL: URL, headers: [String: String]) async -> URL? {
        var req = URLRequest(url: masterURL)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let manifest = String(data: data, encoding: .utf8) else {
            return nil
        }
        return Self.extractAudioPlaylistURL(from: manifest, baseURL: masterURL)
    }

    // MARK: - 2-Point Stream Verification

    private func probeStream(_ stream: ResolvedStream) async -> ResolvedStream? {
        if stream.isHLS {
            var req = URLRequest(url: stream.url)
            for (k, v) in stream.headers { req.setValue(v, forHTTPHeaderField: k) }
            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let text = String(data: data, encoding: .utf8),
                  text.contains("#EXTM3U") else {
                return nil
            }
            return stream
        }

        // Point 1: Bounded initial chunk (32KB–64KB) both verifies HTTP 200/206 AND captures
        // `ftyp` + `moov` + `sidx` boxes in one RTT for LocalDashHlsProxy / fMP4 detection.
        let indexEnd = stream.indexRange?.upperBound ?? 0
        let probeEnd = min(max(Int64(32_767), indexEnd + 4095), Int64(65_535))
        var headReq = URLRequest(url: stream.url)
        for (k, v) in stream.headers { headReq.setValue(v, forHTTPHeaderField: k) }
        headReq.setValue("bytes=0-\(probeEnd)", forHTTPHeaderField: "Range")

        guard let (firstData, firstResp) = try? await session.data(for: headReq),
              let http1 = firstResp as? HTTPURLResponse,
              (http1.statusCode == 200 || http1.statusCode == 206),
              !firstData.isEmpty else {
            return nil
        }

        var discoveredLength = stream.contentLength ?? Self.extractClen(from: stream.url)
        if let cr = http1.value(forHTTPHeaderField: "Content-Range"),
           let parsedTotal = Self.parseTotalFromContentRange(cr) {
            discoveredLength = parsedTotal
        }

        // Point 2: Tail 8KB range probe catches clients like ANDROID_VR that fail mid-stream
        if let total = discoveredLength, total > 65_536,
           stream.url.host?.lowercased().hasSuffix("googlevideo.com") == true {
            let tailStart = max(0, total - 8192)
            let tailEnd = total - 1
            var tailReq = URLRequest(url: stream.url)
            for (k, v) in stream.headers { tailReq.setValue(v, forHTTPHeaderField: k) }
            tailReq.setValue("bytes=\(tailStart)-\(tailEnd)", forHTTPHeaderField: "Range")
            guard let (tailData, tailResp) = try? await session.data(for: tailReq),
                  let http2 = tailResp as? HTTPURLResponse,
                  (http2.statusCode == 206 || http2.statusCode == 200),
                  !tailData.isEmpty else {
                return nil
            }
        }

        let headerSlice = firstData.count > 65_536 ? firstData.prefix(65_536) : firstData
        return stream.withProbeMetadata(contentLength: discoveredLength, initialHeaderBytes: Data(headerSlice))
    }

    // MARK: - Pure Helpers (Testable)

    /// Largest safe HTTP Range chunk for googlevideo URLs matching Android `PlayerClient.rangeBytesFor`.
    public nonisolated static func recommendedChunkBytes(for url: URL) -> Int64 {
        guard let host = url.host?.lowercased(), host.hasSuffix("googlevideo.com") else {
            return 2 * 1024 * 1024
        }
        let clientParam = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == "c" })?
            .value?
            .uppercased()
        if clientParam == "ANDROID_VR" || clientParam?.hasPrefix("TVHTML5_SIMPLY") == true {
            return 512 * 1024
        }
        return 1024 * 1024
    }

    /// Parses `#EXT-X-MEDIA:TYPE=AUDIO,...URI="..."` from an HLS master playlist.
    public nonisolated static func extractAudioPlaylistURL(from manifest: String, baseURL: URL) -> URL? {
        let lines = manifest.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var candidates: [(uri: String, score: Int)] = []

        for line in lines where line.hasPrefix("#EXT-X-MEDIA:") && line.contains("TYPE=AUDIO") {
            guard let uri = extractQuotedAttribute(named: "URI", in: line), !uri.isEmpty else { continue }
            var score = 0
            if uri.contains("itag/234") || uri.contains("itag=234") { score += 50 }
            if line.contains("DEFAULT=YES") { score += 20 }
            if line.contains("AUTOSELECT=YES") { score += 10 }
            if line.localizedCaseInsensitiveContains("mp4a") { score += 5 }
            candidates.append((uri, score))
        }

        if let best = candidates.max(by: { $0.score < $1.score }),
           let resolved = URL(string: best.uri, relativeTo: baseURL)?.absoluteURL {
            return resolved
        }

        // Fallback: if this is already a media playlist or variant playlist with stream-inf
        var bestBW = -1
        var bestURI: String?
        for idx in lines.indices {
            if lines[idx].hasPrefix("#EXT-X-STREAM-INF:") {
                let bw = extractIntAttribute(named: "BANDWIDTH", in: lines[idx]) ?? 0
                let nextIdx = idx + 1
                if nextIdx < lines.count, !lines[nextIdx].isEmpty, !lines[nextIdx].hasPrefix("#") {
                    if bw >= bestBW {
                        bestBW = bw
                        bestURI = lines[nextIdx]
                    }
                }
            }
        }
        if let bestURI, let resolved = URL(string: bestURI, relativeTo: baseURL)?.absoluteURL {
            return resolved
        }
        return nil
    }

    public nonisolated static func extractClen(from url: URL) -> Int64? {
        guard let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == "clen" })?
            .value,
              let parsed = Int64(raw),
              parsed > 0 else {
            return nil
        }
        return parsed
    }

    public nonisolated static func parseTotalFromContentRange(_ header: String) -> Int64? {
        guard let slash = header.lastIndex(of: "/") else { return nil }
        let tail = header[header.index(after: slash)...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard let val = Int64(tail), val > 0 else { return nil }
        return val
    }

    private nonisolated static func extractQuotedAttribute(named name: String, in line: String) -> String? {
        let token = "\(name)=\""
        guard let startRange = line.range(of: token) else { return nil }
        let rest = line[startRange.upperBound...]
        guard let endQuote = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<endQuote])
    }

    private nonisolated static func extractIntAttribute(named name: String, in line: String) -> Int? {
        let token = "\(name)="
        guard let startRange = line.range(of: token) else { return nil }
        let rest = line[startRange.upperBound...]
        let digits = rest.prefix(while: { $0.isNumber })
        return Int(digits)
    }

    private nonisolated static func appendingQueryItemIfMissing(name: String, value: String, to url: URL) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = comps.queryItems ?? []
        guard !items.contains(where: { $0.name == name }) else { return url }
        items.append(URLQueryItem(name: name, value: value))
        comps.queryItems = items
        return comps.url ?? url
    }

    private nonisolated static func normalizeClientKey(_ raw: String) -> String {
        raw.replacingOccurrences(of: " HLS", with: "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private func pruneExpiredRefusals(now: Date = Date()) {
        refusedClients = refusedClients.filter { $0.value > now }
    }

    private nonisolated static func isPlayableAudioMime(_ mime: String) -> Bool {
        let lower = mime.lowercased()
        guard lower.hasPrefix("audio/") else { return false }
        if lower.contains("webm") || lower.contains("opus") { return false }
        return lower.contains("mp4")
            || lower.contains("m4a")
            || lower.contains("mp4a")
            || lower.contains("aac")
            || lower.contains("mpeg")
            || lower.contains("mp3")
            || lower.contains("flac")
            || lower.contains("wav")
            || lower.contains("alac")
    }

    private struct StreamCandidate {
        let rawURL: URL?
        let cipher: String?
        let kbps: Int
        let mime: String
        let isM4a: Bool
        let contentLength: Int64?
        let approxDurationMs: Int64?
        let initRange: Range<Int64>?
        let indexRange: Range<Int64>?
        let itag: Int?
        let isDrc: Bool
        let isNonDefaultTrack: Bool
    }

    private nonisolated static func parseInt64Field(_ value: Any?) -> Int64? {
        if let s = value as? String, let v = Int64(s), v > 0 { return v }
        if let n = value as? NSNumber, n.int64Value > 0 { return n.int64Value }
        return nil
    }

    private nonisolated static func parseByteRangeObject(_ value: Any?) -> Range<Int64>? {
        guard let dict = value as? [String: Any],
              let start = parseInt64Field(dict["start"]) ?? (dict["start"] as? String == "0" ? 0 : nil),
              let end = parseInt64Field(dict["end"]),
              end >= start else {
            return nil
        }
        return start..<(end + 1)
    }

    private nonisolated static func rankCandidates(
        _ candidates: [StreamCandidate],
        maxKbps: Int
    ) -> [StreamCandidate] {
        // Prefer default audio track and non-DRC over DRC/dubbed alternatives
        let sorted = candidates.sorted { lhs, rhs in
            if lhs.isNonDefaultTrack != rhs.isNonDefaultTrack {
                return !lhs.isNonDefaultTrack
            }
            if lhs.isDrc != rhs.isDrc {
                return !lhs.isDrc
            }
            let lWithin = lhs.kbps <= maxKbps
            let rWithin = rhs.kbps <= maxKbps
            if lWithin != rWithin {
                return lWithin
            }
            return lWithin ? (lhs.kbps > rhs.kbps) : (lhs.kbps < rhs.kbps)
        }
        return sorted
    }

    /// Synchronous helper preserved for unit tests & direct inspection when formats already expose `url`.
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
        let candidates = (adaptive + muxed).compactMap { fmt -> (url: URL, kbps: Int, mime: String, isM4a: Bool, clen: Int64?)? in
            guard let rawUrl = fmt["url"] as? String,
                  let url = URL(string: rawUrl),
                  let mime = fmt["mimeType"] as? String,
                  Self.isPlayableAudioMime(mime) else {
                return nil
            }
            let lower = mime.lowercased()
            let bitrate = (fmt["bitrate"] as? NSNumber)?.intValue ?? 0
            let kbps = max(1, bitrate / 1000)
            let isM4a = lower.contains("audio/mp4") || lower.contains("mp4a") || lower.contains("m4a") || lower.contains("aac")
            let clen = (fmt["contentLength"] as? String).flatMap(Int64.init)
                ?? (fmt["contentLength"] as? NSNumber)?.int64Value
                ?? Self.extractClen(from: url)
            return (url, kbps, mime, isM4a, clen)
        }

        let m4aCandidates = candidates.filter(\.isM4a)
        let pool = requireM4a ? m4aCandidates : candidates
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
                expiresAt: expiresAt,
                isHLS: false,
                contentLength: picked.clen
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
                expiresAt: expiresAt,
                isHLS: true,
                contentLength: nil
            )
        }

        return nil
    }
}
