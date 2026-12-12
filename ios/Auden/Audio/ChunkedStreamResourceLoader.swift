// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// Serves progressive `googlevideo.com` audio URLs to `AVPlayer` using bounded HTTP Range chunks
/// (512 KB / 1 MB) and exact client headers so AVFoundation never sends `HEAD` or open-ended
/// `Range: bytes=0-` probes that YouTube Music rejects with HTTP 403.
public final class ChunkedStreamResourceLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    public static let customScheme = "auden-stream"
    private static let maxCacheBytes = 4 * 1024 * 1024

    public let delegateQueue = DispatchQueue(label: "dev.auden.chunkedStreamLoader", qos: .userInitiated)

    private let stateLock = NSLock()
    private var stream: ResolvedStream
    private var knownContentLength: Int64?
    private var activeTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var chunkCache: [Int64: Data] = [:]
    private var chunkLRUOrder: [Int64] = []
    private var cachedTotalBytes = 0
    private var isInvalidated = false
    private let session: URLSession

    public init(stream: ResolvedStream, session: URLSession? = nil) {
        self.stream = stream
        self.knownContentLength = stream.contentLength ?? StreamResolver.extractClen(from: stream.url)
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 15
            cfg.timeoutIntervalForResource = 30
            self.session = URLSession(configuration: cfg)
        }
        super.init()
    }

    public static func shouldUseLoader(for stream: ResolvedStream) -> Bool {
        guard !stream.isHLS else { return false }
        return stream.url.host?.lowercased().hasSuffix("googlevideo.com") == true
    }

    public static func rewriteURL(_ url: URL) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        comps.scheme = customScheme
        return comps.url ?? url
    }

    public func invalidate() {
        stateLock.lock()
        isInvalidated = true
        let tasks = activeTasks.values
        activeTasks.removeAll()
        chunkCache.removeAll()
        chunkLRUOrder.removeAll()
        cachedTotalBytes = 0
        stateLock.unlock()

        for task in tasks {
            task.cancel()
        }
    }

    // MARK: - AVAssetResourceLoaderDelegate

    public func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        let invalidated: Bool = stateLock.withLock { isInvalidated }
        guard !invalidated else { return false }

        let reqKey = ObjectIdentifier(loadingRequest)
        let task = Task { [weak self] in
            guard let self else { return }
            await self.handle(loadingRequest: loadingRequest, key: reqKey)
        }
        stateLock.withLock {
            activeTasks[reqKey] = task
        }
        return true
    }

    public func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        let key = ObjectIdentifier(loadingRequest)
        let task = stateLock.withLock { activeTasks.removeValue(forKey: key) }
        task?.cancel()
    }

    // MARK: - Request Handling

    private func handle(loadingRequest: AVAssetResourceLoadingRequest, key: ObjectIdentifier) async {
        defer {
            _ = stateLock.withLock { activeTasks.removeValue(forKey: key) }
        }

        do {
            let currentStream = stateLock.withLock { self.stream }
            var totalLength = stateLock.withLock { self.knownContentLength }

            if loadingRequest.contentInformationRequest != nil {
                if totalLength == nil {
                    totalLength = try await discoverContentLength(for: currentStream)
                    if let totalLength {
                        stateLock.withLock { self.knownContentLength = totalLength }
                    }
                }
                if let info = loadingRequest.contentInformationRequest {
                    info.isByteRangeAccessSupported = true
                    info.contentType = Self.uti(forMimeType: currentStream.mimeType)
                    if let totalLength {
                        info.contentLength = totalLength
                    }
                }
            }

            if let dataReq = loadingRequest.dataRequest {
                if totalLength == nil && dataReq.requestsAllDataToEndOfResource {
                    totalLength = try await discoverContentLength(for: currentStream)
                    if let totalLength {
                        stateLock.withLock { self.knownContentLength = totalLength }
                    }
                }

                let startOffset = dataReq.currentOffset > dataReq.requestedOffset
                    ? dataReq.currentOffset
                    : dataReq.requestedOffset
                let desiredLength: Int64
                if dataReq.requestsAllDataToEndOfResource {
                    if let totalLength {
                        desiredLength = max(0, totalLength - startOffset)
                    } else {
                        desiredLength = Int64(dataReq.requestedLength)
                    }
                } else {
                    desiredLength = Int64(dataReq.requestedLength)
                }

                if desiredLength > 0 {
                    try await streamRange(
                        start: startOffset,
                        length: desiredLength,
                        to: dataReq
                    )
                }
            }

            if !Task.isCancelled && !loadingRequest.isCancelled {
                loadingRequest.finishLoading()
            }
        } catch is CancellationError {
            // Cancelled cleanly by AVFoundation
        } catch {
            if !loadingRequest.isCancelled && !loadingRequest.isFinished {
                loadingRequest.finishLoading(with: error)
            }
        }
    }

    private func discoverContentLength(for currentStream: ResolvedStream) async throws -> Int64? {
        if let len = currentStream.contentLength ?? StreamResolver.extractClen(from: currentStream.url) {
            return len
        }
        // Bounded 32 KB probe — NEVER send HEAD to googlevideo.com
        var req = URLRequest(url: currentStream.url)
        for (k, v) in currentStream.headers { req.setValue(v, forHTTPHeaderField: k) }
        req.setValue("bytes=0-32767", forHTTPHeaderField: "Range")

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse,
              (http.statusCode == 200 || http.statusCode == 206) else {
            return nil
        }
        if !data.isEmpty {
            storeChunkInCache(alignedOffset: 0, data: data)
        }
        if let cr = http.value(forHTTPHeaderField: "Content-Range"),
           let total = StreamResolver.parseTotalFromContentRange(cr) {
            return total
        }
        return http.expectedContentLength > 0 ? http.expectedContentLength : nil
    }

    private func streamRange(
        start: Int64,
        length: Int64,
        to dataRequest: AVAssetResourceLoadingDataRequest
    ) async throws {
        let endExclusive = start + length
        var cursor = start
        var didReresolveOn403 = false

        while cursor < endExclusive {
            try Task.checkCancellation()
            if dataRequest.requestedLength == 0 && !dataRequest.requestsAllDataToEndOfResource {
                break
            }

            let activeStream = stateLock.withLock { self.stream }
            let chunkSize = max(Int64(64 * 1024), StreamResolver.recommendedChunkBytes(for: activeStream.url))
            let chunkIndex = (cursor / chunkSize) * chunkSize

            // Serve from 4 MB LRU cache when aligned hit exists
            if let cachedChunk = cachedChunk(at: chunkIndex) {
                let offsetInChunk = Int(cursor - chunkIndex)
                if offsetInChunk >= 0 && offsetInChunk < cachedChunk.count {
                    let needed = Int(min(Int64(cachedChunk.count - offsetInChunk), endExclusive - cursor))
                    if needed > 0 {
                        let slice = cachedChunk.subdata(in: offsetInChunk..<(offsetInChunk + needed))
                        dataRequest.respond(with: slice)
                        cursor += Int64(needed)
                        continue
                    }
                }
            }

            var fetchEnd = chunkIndex + chunkSize - 1
            if let known = stateLock.withLock({ self.knownContentLength }), known > 0 {
                fetchEnd = min(fetchEnd, known - 1)
            }
            if fetchEnd < cursor {
                break
            }

            var req = URLRequest(url: activeStream.url)
            for (k, v) in activeStream.headers { req.setValue(v, forHTTPHeaderField: k) }
            req.setValue("bytes=\(chunkIndex)-\(fetchEnd)", forHTTPHeaderField: "Range")

            let (data, response) = try await session.data(for: req)
            try Task.checkCancellation()

            let http = response as? HTTPURLResponse
            let code = http?.statusCode ?? 0

            if (code == 403 || code == 410), !didReresolveOn403 {
                didReresolveOn403 = true
                await StreamResolver.shared.markRefused(videoId: activeStream.videoId, clientName: activeStream.clientName)
                if let replacement = try? await StreamResolver.shared.resolve(
                    videoId: activeStream.videoId,
                    maxKbps: activeStream.kbps > 0 ? activeStream.kbps : Int.max,
                    requireM4a: false
                ) {
                    stateLock.withLock {
                        self.stream = replacement
                        self.knownContentLength = replacement.contentLength ?? StreamResolver.extractClen(from: replacement.url)
                        self.chunkCache.removeAll()
                        self.chunkLRUOrder.removeAll()
                        self.cachedTotalBytes = 0
                    }
                    continue
                }
            }

            guard (code == 200 || code == 206), !data.isEmpty else {
                throw NSError(
                    domain: "AudenStreamLoader",
                    code: code,
                    userInfo: [NSLocalizedDescriptionKey: "Error HTTP \(code) al transmitir audio."]
                )
            }

            if let cr = http?.value(forHTTPHeaderField: "Content-Range"),
               let total = StreamResolver.parseTotalFromContentRange(cr) {
                stateLock.withLock { self.knownContentLength = total }
            }

            // If server ignored Range (200 full body from byte 0), base offset is 0;
            // if a proxy CDN returned 200 for just the sliced chunk, base offset is chunkIndex.
            let expectedSliceLen = Int(fetchEnd - chunkIndex + 1)
            let dataBaseOffset: Int64
            if code == 206 {
                dataBaseOffset = chunkIndex
                if data.count <= Int(chunkSize) {
                    storeChunkInCache(alignedOffset: chunkIndex, data: data)
                }
            } else {
                dataBaseOffset = (chunkIndex > 0 && data.count <= expectedSliceLen) ? chunkIndex : 0
            }

            let offsetInData = Int(cursor - dataBaseOffset)
            guard offsetInData >= 0, offsetInData < data.count else {
                break
            }
            let avail = data.count - offsetInData
            let toWrite = min(avail, Int(endExclusive - cursor))
            guard toWrite > 0 else { break }

            let slice = data.subdata(in: offsetInData..<(offsetInData + toWrite))
            dataRequest.respond(with: slice)
            cursor += Int64(toWrite)

            if data.count < Int(fetchEnd - chunkIndex + 1) && cursor < endExclusive {
                // Reached actual EOF
                break
            }
        }
    }

    // MARK: - 4 MB LRU Chunk Cache

    private func cachedChunk(at alignedOffset: Int64) -> Data? {
        stateLock.withLock {
            guard let data = chunkCache[alignedOffset] else { return nil }
            if let idx = chunkLRUOrder.firstIndex(of: alignedOffset) {
                chunkLRUOrder.remove(at: idx)
            }
            chunkLRUOrder.append(alignedOffset)
            return data
        }
    }

    private func storeChunkInCache(alignedOffset: Int64, data: Data) {
        guard data.count <= Self.maxCacheBytes else { return }
        stateLock.withLock {
            if let existing = chunkCache.removeValue(forKey: alignedOffset) {
                cachedTotalBytes -= existing.count
            }
            chunkLRUOrder.removeAll { $0 == alignedOffset }

            chunkCache[alignedOffset] = data
            chunkLRUOrder.append(alignedOffset)
            cachedTotalBytes += data.count

            while cachedTotalBytes > Self.maxCacheBytes, !chunkLRUOrder.isEmpty {
                let oldest = chunkLRUOrder.removeFirst()
                if let removed = chunkCache.removeValue(forKey: oldest) {
                    cachedTotalBytes -= removed.count
                }
            }
        }
    }

    private static func uti(forMimeType mime: String) -> String {
        let lower = mime.lowercased()
        if lower.contains("mp3") || lower.contains("mpeg") {
            return UTType.mp3.identifier
        }
        if lower.contains("flac") {
            return "org.xiph.flac"
        }
        if lower.contains("wav") {
            return UTType.wav.identifier
        }
        return UTType.mpeg4Audio.identifier
    }
}

private extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
