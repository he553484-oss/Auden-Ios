// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation
import Network

/// Localhost (`127.0.0.1`) HTTP VOD HLS bridge that converts YouTube DASH fragmented MP4
/// streams (`itag 140` + `sidx` + sanitized `init.mp4`) into a compliant RFC 8216bis
/// HLS audio stream for `AVPlayer`. Eliminates Apple CoreMedia progressive fMP4 bugs
/// (2x/3x phantom duration & silent playback) with instant start and bounded range fetches.
public final class LocalDashHlsProxy: @unchecked Sendable {
    public static let shared = LocalDashHlsProxy()

    private final class DashSession {
        var stream: ResolvedStream
        let initData: Data
        let sidx: Mp4Sidx
        let playlistText: String
        var chunkCache: [Int64: Data] = [:]
        var chunkOrder: [Int64] = []
        var cacheBytes: Int = 0
        static let maxCacheBytes = 4 * 1024 * 1024

        init(stream: ResolvedStream, initData: Data, sidx: Mp4Sidx, playlistText: String) {
            self.stream = stream
            self.initData = initData
            self.sidx = sidx
            self.playlistText = playlistText
        }

        func cachedSlice(offset: Int64, length: Int) -> Data? {
            let chunkSize = max(Int64(64 * 1024), StreamResolver.recommendedChunkBytes(for: stream.url))
            let aligned = (offset / chunkSize) * chunkSize
            guard let chunk = chunkCache[aligned] else { return nil }
            let inner = Int(offset - aligned)
            guard inner >= 0, inner + length <= chunk.count else { return nil }
            if let idx = chunkOrder.firstIndex(of: aligned) {
                chunkOrder.remove(at: idx)
                chunkOrder.append(aligned)
            }
            return chunk.subdata(in: inner..<(inner + length))
        }

        func storeChunk(aligned: Int64, data: Data) {
            guard !data.isEmpty, data.count <= Self.maxCacheBytes else { return }
            if let existing = chunkCache.removeValue(forKey: aligned) {
                cacheBytes -= existing.count
            }
            chunkOrder.removeAll { $0 == aligned }
            chunkCache[aligned] = data
            chunkOrder.append(aligned)
            cacheBytes += data.count
            while cacheBytes > Self.maxCacheBytes, !chunkOrder.isEmpty {
                let oldest = chunkOrder.removeFirst()
                if let removed = chunkCache.removeValue(forKey: oldest) {
                    cacheBytes -= removed.count
                }
            }
        }
    }

    private let stateLock = NSLock()
    private let queue = DispatchQueue(label: "dev.auden.dashhlsproxy", qos: .userInitiated)
    private let urlSession: URLSession

    private var listener: NWListener?
    private var port: UInt16 = 0
    private var listenerReadyWaiters: [CheckedContinuation<UInt16?, Never>] = []
    private var sessions: [String: DashSession] = [:]
    private var sessionOrder: [String] = []
    private let maxSessions = 4

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 14
        cfg.timeoutIntervalForResource = 45
        self.urlSession = URLSession(configuration: cfg)
    }

    /// Registers a YouTube DASH fMP4 stream and returns a loopback HLS playlist URL
    /// (`http://127.0.0.1:<port>/s/<sessionId>/playlist.m3u8`), or `nil` if loopback binding fails.
    public func register(stream: ResolvedStream, initData: Data, sidx: Mp4Sidx) async -> URL? {
        guard let activePort = await ensureListeningPort() else {
            return nil
        }

        let sessionId = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let playlist = Self.buildVodPlaylist(sessionId: sessionId, sidx: sidx)
        let session = DashSession(stream: stream, initData: initData, sidx: sidx, playlistText: playlist)

        stateLock.withLock {
            sessions[sessionId] = session
            sessionOrder.removeAll { $0 == sessionId }
            sessionOrder.append(sessionId)
            while sessionOrder.count > maxSessions {
                let evicted = sessionOrder.removeFirst()
                sessions.removeValue(forKey: evicted)
            }
        }

        return URL(string: "http://127.0.0.1:\(activePort)/s/\(sessionId)/playlist.m3u8")
    }

    public static func buildVodPlaylist(sessionId: String, sidx: Mp4Sidx) -> String {
        let maxSeg = sidx.segments.map(\.durationSeconds).max() ?? 5.0
        let targetDur = max(1, Int(ceil(maxSeg)))
        var lines: [String] = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-TARGETDURATION:\(targetDur)",
            "#EXT-X-MEDIA-SEQUENCE:0",
            "#EXT-X-PLAYLIST-TYPE:VOD",
            "#EXT-X-MAP:URI=\"/s/\(sessionId)/init.mp4\""
        ]
        lines.reserveCapacity(lines.count + sidx.segments.count * 2 + 2)
        for seg in sidx.segments {
            lines.append(String(format: "#EXTINF:%.3f,", seg.durationSeconds))
            lines.append("/s/\(sessionId)/seg/\(seg.index).m4s")
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Loopback Listener Lifecycle

    private func ensureListeningPort() async -> UInt16? {
        let existing: UInt16? = stateLock.withLock {
            if let listener, case .ready = listener.state, port > 0 {
                return port
            }
            return nil
        }
        if let existing { return existing }

        return await withCheckedContinuation { continuation in
            var shouldStart = false
            stateLock.withLock {
                if let listener, case .ready = listener.state, port > 0 {
                    continuation.resume(returning: port)
                    return
                }
                listenerReadyWaiters.append(continuation)
                if listener == nil {
                    shouldStart = true
                }
            }
            if shouldStart {
                startListener()
            }
        }
    }

    private func startListener() {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)

        let newListener: NWListener
        do {
            newListener = try NWListener(using: params)
        } catch {
            resolveWaiters(with: nil)
            return
        }

        stateLock.withLock {
            listener?.cancel()
            listener = newListener
            port = 0
        }

        newListener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                let boundPort = newListener.port?.rawValue ?? 0
                self.stateLock.withLock {
                    self.port = boundPort
                }
                self.resolveWaiters(with: boundPort > 0 ? boundPort : nil)
            case .failed, .cancelled:
                self.stateLock.withLock {
                    if self.listener === newListener {
                        self.listener = nil
                        self.port = 0
                    }
                }
                self.resolveWaiters(with: nil)
            default:
                break
            }
        }

        newListener.newConnectionHandler = { [weak self] conn in
            self?.handleConnection(conn)
        }
        newListener.start(queue: queue)
    }

    private func resolveWaiters(with port: UInt16?) {
        let waiters: [CheckedContinuation<UInt16?, Never>] = stateLock.withLock {
            let w = listenerReadyWaiters
            listenerReadyWaiters.removeAll()
            return w
        }
        for waiter in waiters {
            waiter.resume(returning: port)
        }
    }

    // MARK: - HTTP Connection Handling

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        readHTTPRequest(on: connection, buffer: Data())
    }

    private func readHTTPRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var accum = buffer
            if let data { accum.append(data) }

            let separator = Data([13, 10, 13, 10]) // \r\n\r\n
            if let sepRange = accum.range(of: separator) {
                let headerData = accum[..<sepRange.lowerBound]
                let headerText = String(data: headerData, encoding: .utf8) ?? ""
                Task.detached(priority: .userInitiated) { [weak self] in
                    await self?.processHTTPRequest(headerText: headerText, on: connection)
                }
                return
            }
            if isComplete || error != nil || accum.count > 32_768 {
                connection.cancel()
                return
            }
            self.readHTTPRequest(on: connection, buffer: accum)
        }
    }

    private func processHTTPRequest(headerText: String, on connection: NWConnection) async {
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendResponse(status: 400, statusText: "Bad Request", contentType: "text/plain", body: Data(), isHead: false, on: connection)
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendResponse(status: 400, statusText: "Bad Request", contentType: "text/plain", body: Data(), isHead: false, on: connection)
            return
        }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        let path = rawTarget.split(separator: "?").first.map(String.init) ?? rawTarget
        let isHead = (method == "HEAD")
        guard method == "GET" || isHead else {
            sendResponse(status: 405, statusText: "Method Not Allowed", contentType: "text/plain", body: Data(), isHead: isHead, on: connection)
            return
        }

        var rangeHeader: String?
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let name = line[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if name == "range" {
                    rangeHeader = line[line.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
                    break
                }
            }
        }

        // Route: /s/<sessionId>/playlist.m3u8 | /s/<sessionId>/init.mp4 | /s/<sessionId>/seg/<idx>.m4s
        let comps = path.split(separator: "/").map(String.init)
        guard comps.count >= 3, comps[0] == "s",
              let session = stateLock.withLock({ sessions[comps[1]] }) else {
            sendResponse(status: 404, statusText: "Not Found", contentType: "text/plain", body: Data(), isHead: isHead, on: connection)
            return
        }

        switch comps[2] {
        case "playlist.m3u8":
            let body = Data(session.playlistText.utf8)
            sendDataResponse(data: body, contentType: "application/vnd.apple.mpegurl", rangeHeader: rangeHeader, isHead: isHead, on: connection)
        case "init.mp4":
            sendDataResponse(data: session.initData, contentType: "video/mp4", rangeHeader: rangeHeader, isHead: isHead, on: connection)
        case "seg":
            guard comps.count >= 4 else {
                sendResponse(status: 404, statusText: "Not Found", contentType: "text/plain", body: Data(), isHead: isHead, on: connection)
                return
            }
            let numStr = comps[3].replacingOccurrences(of: ".m4s", with: "")
            guard let segIdx = Int(numStr), session.sidx.segments.indices.contains(segIdx) else {
                sendResponse(status: 404, statusText: "Not Found", contentType: "text/plain", body: Data(), isHead: isHead, on: connection)
                return
            }
            let segment = session.sidx.segments[segIdx]
            do {
                let segData = try await fetchSegmentBytes(segment: segment, session: session)
                sendDataResponse(data: segData, contentType: "video/iso.segment", rangeHeader: rangeHeader, isHead: isHead, on: connection)
            } catch {
                sendResponse(status: 502, statusText: "Bad Gateway", contentType: "text/plain", body: Data(), isHead: isHead, on: connection)
            }
        default:
            sendResponse(status: 404, statusText: "Not Found", contentType: "text/plain", body: Data(), isHead: isHead, on: connection)
        }
    }

    private func fetchSegmentBytes(segment: Mp4SidxSegment, session: DashSession) async throws -> Data {
        let neededLen = Int(segment.byteSize)
        if let hit = stateLock.withLock({ session.cachedSlice(offset: segment.byteOffset, length: neededLen) }) {
            return hit
        }

        let endExclusive = segment.byteOffset + segment.byteSize
        var out = Data()
        out.reserveCapacity(neededLen)
        var cursor = segment.byteOffset
        var didRefresh403 = false

        while cursor < endExclusive {
            if let hit = stateLock.withLock({
                let rem = Int(endExclusive - cursor)
                let chunkSize = max(Int64(64 * 1024), StreamResolver.recommendedChunkBytes(for: session.stream.url))
                let aligned = (cursor / chunkSize) * chunkSize
                let maxInChunk = Int((aligned + chunkSize) - cursor)
                return session.cachedSlice(offset: cursor, length: min(rem, maxInChunk))
            }) {
                out.append(hit)
                cursor += Int64(hit.count)
                continue
            }

            let activeStream = stateLock.withLock { session.stream }
            let chunkSize = max(Int64(64 * 1024), StreamResolver.recommendedChunkBytes(for: activeStream.url))
            let chunkStart = (cursor / chunkSize) * chunkSize
            var fetchEnd = chunkStart + chunkSize - 1
            if let total = activeStream.contentLength, total > 0 {
                fetchEnd = min(fetchEnd, total - 1)
            }
            if fetchEnd < endExclusive - 1 {
                // Ensure chunk covers up to segment end when possible within safe chunk bounds
                fetchEnd = max(fetchEnd, chunkStart + min(chunkSize - 1, (endExclusive - chunkStart) - 1))
            }

            var req = URLRequest(url: activeStream.url)
            for (k, v) in activeStream.headers { req.setValue(v, forHTTPHeaderField: k) }
            req.setValue("bytes=\(chunkStart)-\(fetchEnd)", forHTTPHeaderField: "Range")

            let (data, resp) = try await urlSession.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0

            if (code == 403 || code == 410), !didRefresh403 {
                didRefresh403 = true
                await StreamResolver.shared.markRefused(videoId: activeStream.videoId, clientName: activeStream.clientName)
                if let refreshed = try? await StreamResolver.shared.resolve(
                    videoId: activeStream.videoId,
                    maxKbps: activeStream.kbps > 0 ? activeStream.kbps : Int.max,
                    requireM4a: true
                ) {
                    stateLock.withLock {
                        session.stream = refreshed
                        session.chunkCache.removeAll()
                        session.chunkOrder.removeAll()
                        session.cacheBytes = 0
                    }
                    continue
                }
            }

            guard (code == 200 || code == 206), !data.isEmpty else {
                throw NSError(domain: "AudenDashProxy", code: code)
            }

            let baseOffset: Int64
            if code == 206 {
                baseOffset = chunkStart
                if data.count <= Int(chunkSize) {
                    stateLock.withLock { session.storeChunk(aligned: chunkStart, data: data) }
                }
            } else {
                let expected = Int(fetchEnd - chunkStart + 1)
                baseOffset = (chunkStart > 0 && data.count <= expected) ? chunkStart : 0
            }

            let innerStart = Int(cursor - baseOffset)
            guard innerStart >= 0, innerStart < data.count else {
                throw NSError(domain: "AudenDashProxy", code: -2)
            }
            let take = min(data.count - innerStart, Int(endExclusive - cursor))
            guard take > 0 else { break }
            out.append(data.subdata(in: innerStart..<(innerStart + take)))
            cursor += Int64(take)
        }

        return out
    }

    private func sendDataResponse(
        data: Data,
        contentType: String,
        rangeHeader: String?,
        isHead: Bool,
        on connection: NWConnection
    ) {
        let total = data.count
        if let rangeHeader,
           let (start, end) = Self.parseByteRange(rangeHeader, totalLength: total) {
            let slice = isHead ? Data() : data.subdata(in: start..<(end + 1))
            let headers = [
                "HTTP/1.1 206 Partial Content",
                "Content-Type: \(contentType)",
                "Content-Length: \(end - start + 1)",
                "Content-Range: bytes \(start)-\(end)/\(total)",
                "Accept-Ranges: bytes",
                "Connection: close"
            ]
            writeRaw(headers: headers, body: slice, on: connection)
            return
        }

        sendResponse(
            status: 200,
            statusText: "OK",
            contentType: contentType,
            contentLengthOverride: total,
            body: isHead ? Data() : data,
            isHead: isHead,
            on: connection
        )
    }

    private func sendResponse(
        status: Int,
        statusText: String,
        contentType: String,
        contentLengthOverride: Int? = nil,
        body: Data,
        isHead: Bool,
        on connection: NWConnection
    ) {
        let len = contentLengthOverride ?? body.count
        let headers = [
            "HTTP/1.1 \(status) \(statusText)",
            "Content-Type: \(contentType)",
            "Content-Length: \(len)",
            "Accept-Ranges: bytes",
            "Connection: close"
        ]
        writeRaw(headers: headers, body: isHead ? Data() : body, on: connection)
    }

    private func writeRaw(headers: [String], body: Data, on connection: NWConnection) {
        var packet = Data((headers.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        if !body.isEmpty { packet.append(body) }
        connection.send(content: packet, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    public static func parseByteRange(_ header: String, totalLength: Int) -> (Int, Int)? {
        guard totalLength > 0 else { return nil }
        let trimmed = header.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.hasPrefix("bytes=") else { return nil }
        let spec = trimmed.dropFirst("bytes=".count).split(separator: ",").first.map(String.init) ?? ""
        let parts = spec.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return nil }

        if parts[0].isEmpty, let suffix = Int(parts[1]), suffix > 0 {
            let start = max(0, totalLength - suffix)
            return (start, totalLength - 1)
        }
        guard let start = Int(parts[0]), start >= 0, start < totalLength else { return nil }
        if parts[1].isEmpty {
            return (start, totalLength - 1)
        }
        guard let reqEnd = Int(parts[1]), reqEnd >= start else { return nil }
        return (start, min(reqEnd, totalLength - 1))
    }
}

private extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
