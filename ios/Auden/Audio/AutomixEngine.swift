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

    // MARK: - Resumable Download Engine

    private func performDownload(
        models: [AutomixModelSpec],
        verifiedBaseBytes: Int64,
        totalBytes: Int64
    ) async {
        defer { downloadTask = nil }

        var completedModelsBytes = verifiedBaseBytes
        do {
            for spec in models {
                try Task.checkCancellation()
                let dir = modelDirectory(for: spec)
                try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)

                let final = finalURL(for: spec)
                let part = partURL(for: spec)

                try await downloadSingleModel(
                    spec: spec,
                    partURL: part,
                    finalURL: final
                ) { [weak self] currentPartBytes in
                    guard let self else { return }
                    let done = min(totalBytes, completedModelsBytes + currentPartBytes)
                    self.state = .downloading(done: done, total: totalBytes)
                }

                completedModelsBytes += spec.size
                state = .downloading(done: min(totalBytes, completedModelsBytes), total: totalBytes)
            }

            pruneStaleDirectories()
            state = .ready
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

    private func downloadSingleModel(
        spec: AutomixModelSpec,
        partURL: URL,
        finalURL: URL,
        onProgress: @escaping @MainActor (Int64) -> Void
    ) async throws {
        var existingBytes = fileSize(at: partURL)
        if existingBytes > spec.size {
            try? fileManager.removeItem(at: partURL)
            existingBytes = 0
        }

        if existingBytes < spec.size {
            var req = URLRequest(url: spec.url)
            req.timeoutInterval = 30
            if existingBytes > 0 {
                req.setValue("bytes=\(existingBytes)-", forHTTPHeaderField: "Range")
            }

            let (byteStream, response) = try await URLSession.shared.bytes(for: req)
            guard let http = response as? HTTPURLResponse,
                  (http.statusCode == 200 || http.statusCode == 206) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw NSError(
                    domain: "AudenAutomix",
                    code: code,
                    userInfo: [NSLocalizedDescriptionKey: "HTTP \(code) al descargar \(spec.name)"]
                )
            }

            if http.statusCode == 200 && existingBytes > 0 {
                // Server ignored Range: restart from byte 0
                try? fileManager.removeItem(at: partURL)
                existingBytes = 0
            }

            if !fileManager.fileExists(atPath: partURL.path) {
                fileManager.createFile(atPath: partURL.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: partURL)
            defer { try? handle.close() }
            try handle.seekToEnd()

            var buffer = Data()
            buffer.reserveCapacity(64 * 1024)
            var currentBytes = existingBytes
            var lastEmit = ProcessInfo.processInfo.systemUptime

            for try await byte in byteStream {
                try Task.checkCancellation()
                buffer.append(byte)
                if buffer.count >= 64 * 1024 {
                    try handle.write(contentsOf: buffer)
                    currentBytes += Int64(buffer.count)
                    buffer.removeAll(keepingCapacity: true)
                    let now = ProcessInfo.processInfo.systemUptime
                    if now - lastEmit >= 0.08 {
                        lastEmit = now
                        await MainActor.run { onProgress(currentBytes) }
                    }
                }
            }
            if !buffer.isEmpty {
                try handle.write(contentsOf: buffer)
                currentBytes += Int64(buffer.count)
                await MainActor.run { onProgress(currentBytes) }
            }
        }

        guard fileSize(at: partURL) == spec.size,
              Self.verifyFileSHA256(at: partURL, expected: spec.sha256) else {
            try? fileManager.removeItem(at: partURL)
            throw NSError(
                domain: "AudenAutomix",
                code: -20,
                userInfo: [NSLocalizedDescriptionKey: "Verificación SHA-256 fallida para \(spec.name)"]
            )
        }

        try? fileManager.removeItem(at: finalURL)
        try fileManager.moveItem(at: partURL, to: finalURL)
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
