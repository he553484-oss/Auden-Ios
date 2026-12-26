// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Combine
import CryptoKit
import Foundation

public struct AutomixModelSpec: Equatable, Codable, Sendable {
    public let name: String
    public let size: Int64
    public let sha256: String
    public let url: URL

    public var hashDirectoryName: String {
        String(sha256.prefix(16)).lowercased()
    }
}

public struct AutomixManifest: Equatable, Codable, Sendable {
    public let repo: String
    public let tag: String
    public let version: String
    public let models: [AutomixModelSpec]

    public var totalSize: Int64 {
        models.reduce(0) { $0 + $1.size }
    }

    public static let upstream = AutomixManifest(
        repo: "Yahel0506/Auden",
        tag: "automix-engine-1",
        version: "1",
        models: [
            AutomixModelSpec(
                name: "beat_this_final0_q8.onnx",
                size: 23_138_816,
                sha256: "7801f9c1adfd5ff193f37ececa3320bf1fda1ddee2bf7de341cea4c25ffd0acd",
                url: URL(string: "https://github.com/Yahel0506/Auden/releases/download/automix-engine-1/beat_this_final0_q8.onnx")!
            ),
            AutomixModelSpec(
                name: "vocals_umxhq_int8.onnx",
                size: 9_054_206,
                sha256: "a2be987b55a29bc149d3a6ae99b08175d81f85ee292a8ea21f96c3a473bc94cb",
                url: URL(string: "https://github.com/Yahel0506/Auden/releases/download/automix-engine-1/vocals_umxhq_int8.onnx")!
            )
        ]
    )
}

/// Manages on-demand downloading, resumable `.part` transfer, SHA-256 verification,
/// and hash-addressed disk storage of Auden's Automix ONNX engine models
/// (`beat_this_final0_q8.onnx` and `vocals_umxhq_int8.onnx`), matching `AutomixEngine.kt`.
@MainActor
public final class AutomixEngine: ObservableObject {
    public static let shared = AutomixEngine()

    public enum State: Equatable, Sendable {
        case missing
        case downloading(done: Int64, total: Int64)
        case ready
        case failed(String)

        public var fraction: Float {
            switch self {
            case .downloading(let done, let total):
                guard total > 0 else { return 0 }
                return min(1, max(0, Float(done) / Float(total)))
            case .ready:
                return 1
            default:
                return 0
            }
        }
    }

    @Published public private(set) var state: State = .missing
    @Published public var promptVisible: Bool = false
    @Published public var enableWhenReady: Bool = false

    public let manifest: AutomixManifest
    public let storeRootURL: URL

    private let fileManager = FileManager.default
    private var downloadTask: Task<Void, Never>?

    public init(manifest: AutomixManifest = .upstream, storeRootURL: URL? = nil) {
        self.manifest = manifest
        if let storeRootURL {
            self.storeRootURL = storeRootURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.storeRootURL = appSupport.appendingPathComponent("Auden/automix/store", isDirectory: true)
        }
        try? fileManager.createDirectory(at: self.storeRootURL, withIntermediateDirectories: true)
        refreshStateFromDisk()
    }

    public var isReady: Bool {
        if case .ready = state { return true }
        return false
    }

    public var version: String { manifest.version }

    public func modelURL(named name: String) -> URL? {
        guard let spec = manifest.models.first(where: { $0.name == name }) else { return nil }
        let url = finalURL(for: spec)
        return isValidModelFile(at: url, spec: spec) ? url : nil
    }

    public func bytesToFetch() -> Int64 {
        var remaining: Int64 = 0
        for spec in manifest.models {
            let final = finalURL(for: spec)
            if isValidModelFile(at: final, spec: spec) {
                continue
            }
            let part = partURL(for: spec)
            let have = fileSize(at: part)
            remaining += max(0, spec.size - min(have, spec.size))
        }
        return remaining > 0 ? remaining : manifest.totalSize
    }

    /// Invoked whenever the user flips Automix on from the Player Queue pill, Track Menu, or Settings.
    public func requestOn() {
        refreshStateFromDisk()
        if isReady {
            AudioPlayerEngine.shared.setCrossfadeMode(.automix)
            promptVisible = false
            return
        }
        enableWhenReady = true
        promptVisible = true
    }

    public func dismissPrompt() {
        promptVisible = false
    }

    public func start() {
        guard downloadTask == nil else { return }
        refreshStateFromDisk()
        if isReady {
            if enableWhenReady {
                AudioPlayerEngine.shared.setCrossfadeMode(.automix)
                enableWhenReady = false
            }
            promptVisible = false
            return
        }

        let missing = manifest.models.filter { !isValidModelFile(at: finalURL(for: $0), spec: $0) }
        let totalExpected = manifest.totalSize
        let alreadyVerified = manifest.models
            .filter { isValidModelFile(at: finalURL(for: $0), spec: $0) }
            .reduce(Int64(0)) { $0 + $1.size }
        let initialPart = missing.reduce(Int64(0)) { $0 + min(fileSize(at: partURL(for: $1)), $1.size) }
        state = .downloading(done: alreadyVerified + initialPart, total: totalExpected)

        downloadTask = Task { [weak self] in
            guard let self else { return }
            await self.performDownload(models: missing, verifiedBaseBytes: alreadyVerified, totalBytes: totalExpected)
        }
    }

    public func cancel() {
        downloadTask?.cancel()
        downloadTask = nil
        enableWhenReady = false
        refreshStateFromDisk()
    }

    public func delete() {
        downloadTask?.cancel()
        downloadTask = nil
        enableWhenReady = false
        try? fileManager.removeItem(at: storeRootURL)
        try? fileManager.createDirectory(at: storeRootURL, withIntermediateDirectories: true)
        state = .missing
        if AudioPlayerEngine.shared.crossfadeMode == .automix {
            AudioPlayerEngine.shared.setCrossfadeMode(.off)
        }
    }

    public func refreshStateFromDisk() {
        let allValid = manifest.models.allSatisfy { spec in
            isValidModelFile(at: finalURL(for: spec), spec: spec)
        }
        if allValid {
            pruneStaleDirectories()
            state = .ready
        } else if downloadTask == nil {
            if case .failed = state { return }
            state = .missing
        }
    }

    // MARK: - Resumable Parallel Download Engine

    private func performDownload(
        models: [AutomixModelSpec],
        verifiedBaseBytes: Int64,
        totalBytes: Int64
    ) async {
        defer { downloadTask = nil }

        let tracker = ConcurrentProgressTracker(
            verifiedBaseBytes: verifiedBaseBytes,
            initialPerModel: Dictionary(uniqueKeysWithValues: models.map { spec in
                let segBytes = FastResumableDownloader.existingPartialBytes(for: partURL(for: spec), expectedSize: spec.size)
                return (spec.name, segBytes)
            })
        )

        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for spec in models {
                    let dir = modelDirectory(for: spec)
                    try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
                    let final = finalURL(for: spec)
                    let part = partURL(for: spec)

                    group.addTask { [weak self] in
                        try await FastResumableDownloader.download(
                            url: spec.url,
                            expectedSize: spec.size,
                            partURL: part,
                            finalURL: final,
                            expectedSHA256: spec.sha256
                        ) { receivedBytes in
                            let aggregate = tracker.update(model: spec.name, bytes: receivedBytes)
                            Task { @MainActor [weak self] in
                                guard let self else { return }
                                self.state = .downloading(done: min(totalBytes, aggregate), total: totalBytes)
                            }
                        }
                        let aggregate = tracker.update(model: spec.name, bytes: spec.size)
                        await MainActor.run { [weak self] in
                            self?.state = .downloading(done: min(totalBytes, aggregate), total: totalBytes)
                        }
                    }
                }
                try await group.waitForAll()
            }

            pruneStaleDirectories()
            state = .ready
            if storeRootURL == VocalSingModelManager.shared.storeRootURL {
                VocalSingModelManager.shared.refreshState()
            }
            if enableWhenReady {
                AudioPlayerEngine.shared.setCrossfadeMode(.automix)
                enableWhenReady = false
            }
            promptVisible = false
        } catch is CancellationError {
            refreshStateFromDisk()
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    // MARK: - Verification & Paths

    private func modelDirectory(for spec: AutomixModelSpec) -> URL {
        storeRootURL.appendingPathComponent(spec.hashDirectoryName, isDirectory: true)
    }

    private func finalURL(for spec: AutomixModelSpec) -> URL {
        modelDirectory(for: spec).appendingPathComponent(spec.name)
    }

    private func partURL(for spec: AutomixModelSpec) -> URL {
        modelDirectory(for: spec).appendingPathComponent("\(spec.name).part")
    }

    private func fileSize(at url: URL) -> Int64 {
        guard let attrs = try? fileManager.attributesOfItem(atPath: url.path),
              let num = attrs[.size] as? NSNumber else {
            return 0
        }
        return num.int64Value
    }

    private func isValidModelFile(at url: URL, spec: AutomixModelSpec) -> Bool {
        guard fileManager.fileExists(atPath: url.path) else { return false }
        let actualSize = fileSize(at: url)
        guard actualSize == spec.size else { return false }
        return Self.verifyFileSHA256(at: url, expected: spec.sha256)
    }

    private func pruneStaleDirectories() {
        let validDirs = Set(manifest.models.map(\.hashDirectoryName))
        guard let contents = try? fileManager.contentsOfDirectory(
            at: storeRootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: .skipsHiddenFiles
        ) else { return }
        for url in contents {
            if !validDirs.contains(url.lastPathComponent) {
                try? fileManager.removeItem(at: url)
            }
        }
    }

    public nonisolated static func verifyFileSHA256(at url: URL, expected: String) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            guard let chunk = try? handle.read(upToCount: 256 * 1024), !chunk.isEmpty else {
                return false
            }
            hasher.update(data: chunk)
            return true
        }) {}
        let digest = hasher.finalize()
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return hex.caseInsensitiveCompare(expected) == .orderedSame
    }
}

// MARK: - Fast Parallel Resumable Downloader

private final class ConcurrentProgressTracker: @unchecked Sendable {
    private let lock = NSLock()
    private let verifiedBaseBytes: Int64
    private var perModelBytes: [String: Int64]

    init(verifiedBaseBytes: Int64, initialPerModel: [String: Int64]) {
        self.verifiedBaseBytes = verifiedBaseBytes
        self.perModelBytes = initialPerModel
    }

    func update(model: String, bytes: Int64) -> Int64 {
        lock.lock()
        perModelBytes[model] = max(perModelBytes[model] ?? 0, bytes)
        let sum = perModelBytes.values.reduce(verifiedBaseBytes, +)
        lock.unlock()
        return sum
    }
}

public enum FastResumableDownloader {
    public static let defaultSegmentCount = 4
    public static let parallelThresholdBytes: Int64 = 4_000_000

    private struct RangeNotSupportedError: Error {}

    private static let sharedDelegate = MultiplexingDownloadDelegate()
    private static let sharedSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 8
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 600
        config.waitsForConnectivity = true
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let queue = OperationQueue()
        queue.name = "com.auden.modeldownloader"
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return URLSession(configuration: config, delegate: sharedDelegate, delegateQueue: queue)
    }()

    public static func byteRanges(totalSize: Int64, segments: Int = defaultSegmentCount) -> [(start: Int64, end: Int64)] {
        guard totalSize > 0 else { return [] }
        let count = max(1, min(segments, Int(totalSize)))
        let base = totalSize / Int64(count)
        let remainder = totalSize % Int64(count)
        var ranges: [(start: Int64, end: Int64)] = []
        ranges.reserveCapacity(count)
        var cursor: Int64 = 0
        for i in 0..<count {
            let chunk = base + (Int64(i) < remainder ? 1 : 0)
            let end = cursor + chunk - 1
            ranges.append((start: cursor, end: end))
            cursor = end + 1
        }
        return ranges
    }

    public static func existingPartialBytes(for partURL: URL, expectedSize: Int64) -> Int64 {
        let fm = FileManager.default
        let segURLs = (0..<defaultSegmentCount).map { URL(fileURLWithPath: partURL.path + ".seg\($0)") }
        let hasSegments = segURLs.contains { fm.fileExists(atPath: $0.path) }
        if hasSegments {
            let total = segURLs.reduce(Int64(0)) { $0 + fileSize(at: $1) }
            return min(expectedSize, total)
        }
        return min(expectedSize, fileSize(at: partURL))
    }

    public static func download(
        url: URL,
        expectedSize: Int64,
        partURL: URL,
        finalURL: URL,
        expectedSHA256: String,
        onProgress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: partURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let segURLs = (0..<defaultSegmentCount).map { URL(fileURLWithPath: partURL.path + ".seg\($0)") }
        let hasLegacyPart = fileSize(at: partURL) > 0 && !segURLs.contains { fm.fileExists(atPath: $0.path) }
        let useParallel = expectedSize >= parallelThresholdBytes && !hasLegacyPart

        if useParallel {
            do {
                try await downloadSegmented(
                    url: url,
                    expectedSize: expectedSize,
                    partURL: partURL,
                    segURLs: segURLs,
                    onProgress: onProgress
                )
                try await Task.detached(priority: .userInitiated) {
                    try assembleSegments(segURLs, into: partURL, expectedSize: expectedSize, expectedSHA256: expectedSHA256)
                }.value
                try finalizeMove(from: partURL, to: finalURL)
                cleanupSegments(segURLs)
                onProgress(expectedSize)
                return
            } catch is RangeNotSupportedError {
                cleanupSegments(segURLs)
            }
        }

        try await downloadSingleStream(
            url: url,
            expectedSize: expectedSize,
            partURL: partURL,
            onProgress: onProgress
        )
        let verified = await Task.detached(priority: .userInitiated) {
            fileSize(at: partURL) == expectedSize && AutomixEngine.verifyFileSHA256(at: partURL, expected: expectedSHA256)
        }.value
        guard verified else {
            try? fm.removeItem(at: partURL)
            throw NSError(
                domain: "AudenDownload",
                code: -20,
                userInfo: [NSLocalizedDescriptionKey: "Verificación SHA-256 fallida para \(finalURL.lastPathComponent)"]
            )
        }
        try finalizeMove(from: partURL, to: finalURL)
        cleanupSegments(segURLs)
        onProgress(expectedSize)
    }

    public static func assembleSegments(
        _ segmentURLs: [URL],
        into partURL: URL,
        expectedSize: Int64,
        expectedSHA256: String
    ) throws {
        let fm = FileManager.default
        let tempURL = URL(fileURLWithPath: partURL.path + ".assembling")
        try? fm.removeItem(at: tempURL)
        fm.createFile(atPath: tempURL.path, contents: nil)
        let writer = try FileHandle(forWritingTo: tempURL)
        var writerClosed = false
        defer {
            if !writerClosed { try? writer.close() }
        }

        var hasher = SHA256()
        var totalWritten: Int64 = 0
        for segURL in segmentURLs {
            let reader = try FileHandle(forReadingFrom: segURL)
            defer { try? reader.close() }
            while autoreleasepool(invoking: {
                guard let chunk = try? reader.read(upToCount: 256 * 1024), !chunk.isEmpty else {
                    return false
                }
                do {
                    try writer.write(contentsOf: chunk)
                    hasher.update(data: chunk)
                    totalWritten += Int64(chunk.count)
                } catch {
                    return false
                }
                return true
            }) {}
        }
        try writer.close()
        writerClosed = true

        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard totalWritten == expectedSize,
              hex.caseInsensitiveCompare(expectedSHA256) == .orderedSame else {
            try? fm.removeItem(at: tempURL)
            try? fm.removeItem(at: partURL)
            for seg in segmentURLs { try? fm.removeItem(at: seg) }
            throw NSError(
                domain: "AudenDownload",
                code: -20,
                userInfo: [NSLocalizedDescriptionKey: "Verificación SHA-256 fallida para \(partURL.lastPathComponent)"]
            )
        }
        try? fm.removeItem(at: partURL)
        try fm.moveItem(at: tempURL, to: partURL)
    }

    private static func downloadSegmented(
        url: URL,
        expectedSize: Int64,
        partURL: URL,
        segURLs: [URL],
        onProgress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        let ranges = byteRanges(totalSize: expectedSize, segments: segURLs.count)
        let segTracker = ConcurrentProgressTracker(
            verifiedBaseBytes: 0,
            initialPerModel: Dictionary(uniqueKeysWithValues: ranges.enumerated().map { idx, range in
                let segExpected = range.end - range.start + 1
                let have = min(segExpected, fileSize(at: segURLs[idx]))
                return ("\(idx)", have)
            })
        )

        try await withThrowingTaskGroup(of: Void.self) { group in
            for (idx, range) in ranges.enumerated() {
                let segURL = segURLs[idx]
                let segExpected = range.end - range.start + 1
                var have = fileSize(at: segURL)
                if have > segExpected {
                    try? FileManager.default.removeItem(at: segURL)
                    have = 0
                }
                if have == segExpected {
                    continue
                }
                let reqStart = range.start + have
                let reqEnd = range.end

                group.addTask {
                    try await streamRange(
                        url: url,
                        rangeStart: reqStart,
                        rangeEnd: reqEnd,
                        requirePartialContent: true,
                        existingOffset: have,
                        destinationURL: segURL
                    ) { segBytes in
                        let total = segTracker.update(model: "\(idx)", bytes: segBytes)
                        onProgress(min(expectedSize, total))
                    }
                    let total = segTracker.update(model: "\(idx)", bytes: segExpected)
                    onProgress(min(expectedSize, total))
                }
            }
            try await group.waitForAll()
        }
    }

    private static func downloadSingleStream(
        url: URL,
        expectedSize: Int64,
        partURL: URL,
        onProgress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        var existing = fileSize(at: partURL)
        if existing > expectedSize {
            try? FileManager.default.removeItem(at: partURL)
            existing = 0
        }
        if existing == expectedSize {
            onProgress(expectedSize)
            return
        }
        try await streamRange(
            url: url,
            rangeStart: existing > 0 ? existing : nil,
            rangeEnd: nil,
            requirePartialContent: false,
            existingOffset: existing,
            destinationURL: partURL,
            onProgress: onProgress
        )
    }

    private static func streamRange(
        url: URL,
        rangeStart: Int64?,
        rangeEnd: Int64?,
        requirePartialContent: Bool,
        existingOffset: Int64,
        destinationURL: URL,
        onProgress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        if let start = rangeStart {
            if let end = rangeEnd {
                req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
            } else {
                req.setValue("bytes=\(start)-", forHTTPHeaderField: "Range")
            }
        }

        let taskBox = DataTaskBox()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let task = sharedSession.dataTask(with: req)
                taskBox.set(task)
                let ctx = StreamContext(
                    destinationURL: destinationURL,
                    initialOffset: existingOffset,
                    requirePartialContent: requirePartialContent,
                    onProgress: onProgress,
                    continuation: continuation
                )
                sharedDelegate.register(taskID: task.taskIdentifier, context: ctx)
                if Task.isCancelled {
                    sharedDelegate.cancel(taskID: task.taskIdentifier)
                    return
                }
                task.resume()
            }
        } onCancel: {
            if let task = taskBox.get() {
                sharedDelegate.cancel(taskID: task.taskIdentifier)
            }
        }
    }

    private static func finalizeMove(from partURL: URL, to finalURL: URL) throws {
        let fm = FileManager.default
        try? fm.removeItem(at: finalURL)
        try fm.moveItem(at: partURL, to: finalURL)
    }

    private static func cleanupSegments(_ segURLs: [URL]) {
        let fm = FileManager.default
        for seg in segURLs {
            try? fm.removeItem(at: seg)
        }
    }

    private static func fileSize(at url: URL) -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let num = attrs[.size] as? NSNumber else { return 0 }
        return num.int64Value
    }

    private final class DataTaskBox: @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionDataTask?
        func set(_ t: URLSessionDataTask) {
            lock.lock()
            task = t
            lock.unlock()
        }
        func get() -> URLSessionDataTask? {
            lock.lock()
            let t = task
            lock.unlock()
            return t
        }
    }

    private final class StreamContext: @unchecked Sendable {
        let destinationURL: URL
        var currentBytes: Int64
        let requirePartialContent: Bool
        let onProgress: @Sendable (Int64) -> Void
        var continuation: CheckedContinuation<Void, Error>?
        var handle: FileHandle?
        var task: URLSessionDataTask?
        var lastEmitUptime: TimeInterval = 0
        var finished = false
        private let lock = NSLock()

        init(
            destinationURL: URL,
            initialOffset: Int64,
            requirePartialContent: Bool,
            onProgress: @escaping @Sendable (Int64) -> Void,
            continuation: CheckedContinuation<Void, Error>
        ) {
            self.destinationURL = destinationURL
            self.currentBytes = initialOffset
            self.requirePartialContent = requirePartialContent
            self.onProgress = onProgress
            self.continuation = continuation
        }

        func openFile(truncate: Bool) throws {
            lock.lock()
            defer { lock.unlock() }
            let fm = FileManager.default
            if truncate {
                try? fm.removeItem(at: destinationURL)
                currentBytes = 0
            }
            if !fm.fileExists(atPath: destinationURL.path) {
                fm.createFile(atPath: destinationURL.path, contents: nil)
            }
            let h = try FileHandle(forWritingTo: destinationURL)
            if truncate {
                try h.truncate(atOffset: 0)
            } else {
                try h.seekToEnd()
            }
            handle = h
        }

        func writeChunk(_ data: Data) throws {
            lock.lock()
            guard !finished, let h = handle else {
                lock.unlock()
                return
            }
            try h.write(contentsOf: data)
            currentBytes += Int64(data.count)
            let bytesNow = currentBytes
            let now = ProcessInfo.processInfo.systemUptime
            let shouldEmit = (now - lastEmitUptime) >= 0.08
            if shouldEmit {
                lastEmitUptime = now
            }
            lock.unlock()
            if shouldEmit {
                onProgress(bytesNow)
            }
        }

        func finish(with result: Result<Void, Error>) {
            lock.lock()
            guard !finished else {
                lock.unlock()
                return
            }
            finished = true
            let cont = continuation
            continuation = nil
            let h = handle
            handle = nil
            let bytesFinal = currentBytes
            lock.unlock()

            try? h?.close()
            switch result {
            case .success:
                onProgress(bytesFinal)
                cont?.resume()
            case .failure(let err):
                cont?.resume(throwing: err)
            }
        }
    }

    private final class MultiplexingDownloadDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var contexts: [Int: StreamContext] = [:]

        func register(taskID: Int, context: StreamContext) {
            lock.lock()
            contexts[taskID] = context
            lock.unlock()
        }

        func cancel(taskID: Int) {
            lock.lock()
            let ctx = contexts.removeValue(forKey: taskID)
            lock.unlock()
            ctx?.task?.cancel()
            ctx?.finish(with: .failure(CancellationError()))
        }

        private func context(for task: URLSessionTask) -> StreamContext? {
            lock.lock()
            let ctx = contexts[task.taskIdentifier]
            if let ctx, let dt = task as? URLSessionDataTask {
                ctx.task = dt
            }
            lock.unlock()
            return ctx
        }

        private func removeContext(for task: URLSessionTask) -> StreamContext? {
            lock.lock()
            let ctx = contexts.removeValue(forKey: task.taskIdentifier)
            lock.unlock()
            return ctx
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            guard let ctx = context(for: dataTask) else {
                completionHandler(.cancel)
                return
            }
            guard let http = response as? HTTPURLResponse,
                  (http.statusCode == 200 || http.statusCode == 206) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                _ = removeContext(for: dataTask)
                ctx.finish(with: .failure(NSError(
                    domain: "AudenDownload",
                    code: code,
                    userInfo: [NSLocalizedDescriptionKey: "HTTP \(code) al descargar modelo"]
                )))
                completionHandler(.cancel)
                return
            }

            if ctx.requirePartialContent && http.statusCode == 200 {
                _ = removeContext(for: dataTask)
                ctx.finish(with: .failure(RangeNotSupportedError()))
                completionHandler(.cancel)
                return
            }

            let shouldTruncate = (http.statusCode == 200)
            do {
                try ctx.openFile(truncate: shouldTruncate)
                completionHandler(.allow)
            } catch {
                _ = removeContext(for: dataTask)
                ctx.finish(with: .failure(error))
                completionHandler(.cancel)
            }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard let ctx = context(for: dataTask) else { return }
            do {
                try ctx.writeChunk(data)
            } catch {
                _ = removeContext(for: dataTask)
                dataTask.cancel()
                ctx.finish(with: .failure(error))
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            guard let ctx = removeContext(for: task) else { return }
            if let error {
                let ns = error as NSError
                if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled {
                    ctx.finish(with: .failure(CancellationError()))
                } else {
                    ctx.finish(with: .failure(error))
                }
            } else {
                ctx.finish(with: .success(()))
            }
        }
    }
}

