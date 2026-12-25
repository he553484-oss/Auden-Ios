// SPDX-License-Identifier: GPL-3.0-or-later
// Auden Sing — Apple Music Sing-style vocal/instrumental separation:
// 1. Instant real-time frequency-selective Mid-Side DSP (AUAudioUnit effect, zero latency, zero JIT)
// 2. On-demand full-track Open-Unmix UMX-HQ (MIT) ONNX stem separation using shared Automix model

import Accelerate
import AudioToolbox
import AVFoundation
import Combine
import Foundation
#if canImport(OnnxRuntimeBindings)
import OnnxRuntimeBindings
#endif

// MARK: - Public Sing State & Presets

public enum VocalSingState: Equatable, Sendable {
    case off
    case dspRealtime
    case preparingAudio
    case separatingAI(progress: Double)
    case aiStemsReady
    case failed(String)

    public var isBusy: Bool {
        switch self {
        case .preparingAudio, .separatingAI:
            return true
        default:
            return false
        }
    }

    public var badgeText: String {
        switch self {
        case .off: return "Apagado"
        case .dspRealtime: return "DSP Instantáneo"
        case .preparingAudio: return "Preparando audio…"
        case .separatingAI(let p): return "IA Vocal \(Int((min(1, max(0, p)) * 100).rounded()))%"
        case .aiStemsReady: return "IA Open-Unmix"
        case .failed: return "DSP (respaldo)"
        }
    }
}

public enum VocalSingPreset: String, CaseIterable, Identifiable, Sendable {
    case instrumental
    case sing
    case original
    case vocalsOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .instrumental: return "Instrumental"
        case .sing: return "Sing"
        case .original: return "Original"
        case .vocalsOnly: return "Solo voz"
        }
    }

    public var systemImage: String {
        switch self {
        case .instrumental: return "pianokeys"
        case .sing: return "music.mic"
        case .original: return "waveform"
        case .vocalsOnly: return "person.wave.2.fill"
        }
    }

    public var vocalLevel: Float {
        switch self {
        case .instrumental: return 0.0
        case .sing: return 0.20
        case .original: return 1.0
        case .vocalsOnly: return 1.0
        }
    }

    public var instrumentalLevel: Float {
        switch self {
        case .instrumental: return 1.0
        case .sing: return 1.0
        case .original: return 1.0
        case .vocalsOnly: return 0.0
        }
    }

    public static func closest(vocal: Float, instrumental: Float) -> VocalSingPreset? {
        if instrumental < 0.12 && vocal > 0.85 { return .vocalsOnly }
        if instrumental > 0.85 && vocal < 0.06 { return .instrumental }
        if instrumental > 0.85 && abs(vocal - 0.20) <= 0.10 { return .sing }
        if instrumental > 0.85 && vocal > 0.94 { return .original }
        return nil
    }
}

public struct SeparatedStemFiles: Equatable, Sendable {
    public let videoId: String
    public let vocalsURL: URL
    public let instrumentalURL: URL
    public let usedAI: Bool

    public init(videoId: String, vocalsURL: URL, instrumentalURL: URL, usedAI: Bool) {
        self.videoId = videoId
        self.vocalsURL = vocalsURL
        self.instrumentalURL = instrumentalURL
        self.usedAI = usedAI
    }
}

// MARK: - Real-Time Frequency-Selective Mid-Side Vocal Isolation DSP

public struct BiquadState: Sendable {
    public var b0: Float = 1
    public var b1: Float = 0
    public var b2: Float = 0
    public var a1: Float = 0
    public var a2: Float = 0
    public var z1: Float = 0
    public var z2: Float = 0

    @inline(__always)
    public mutating func process(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    public mutating func reset() {
        z1 = 0
        z2 = 0
    }

    public static func butterworthLowPass(cutoffHz: Double, sampleRate: Double) -> BiquadState {
        let sr = max(8_000.0, sampleRate)
        let fc = min(cutoffHz, sr * 0.45)
        let k = tan(Double.pi * fc / sr)
        let k2 = k * k
        let q = 0.7071067811865476
        let norm = 1.0 / (1.0 + k / q + k2)
        var s = BiquadState()
        s.b0 = Float(k2 * norm)
        s.b1 = Float(2.0 * k2 * norm)
        s.b2 = Float(k2 * norm)
        s.a1 = Float(2.0 * (k2 - 1.0) * norm)
        s.a2 = Float((1.0 - k / q + k2) * norm)
        return s
    }

    public static func butterworthHighPass(cutoffHz: Double, sampleRate: Double) -> BiquadState {
        let sr = max(8_000.0, sampleRate)
        let fc = min(cutoffHz, sr * 0.45)
        let k = tan(Double.pi * fc / sr)
        let k2 = k * k
        let q = 0.7071067811865476
        let norm = 1.0 / (1.0 + k / q + k2)
        var s = BiquadState()
        s.b0 = Float(norm)
        s.b1 = Float(-2.0 * norm)
        s.b2 = Float(norm)
        s.a1 = Float(2.0 * (k2 - 1.0) * norm)
        s.a2 = Float((1.0 - k / q + k2) * norm)
        return s
    }
}

public struct VocalDSPState: Sendable {
    public var targetVocalLevel: Float = 1.0
    public var targetInstrumentalLevel: Float = 1.0
    public var smoothedVocalLevel: Float = 1.0
    public var smoothedInstrumentalLevel: Float = 1.0
    public var sampleRate: Double = 44_100
    public var lowPass: BiquadState
    public var highPass: BiquadState

    public var isBypassed: Bool {
        targetVocalLevel >= 0.99 && targetInstrumentalLevel >= 0.99
            && smoothedVocalLevel >= 0.99 && smoothedInstrumentalLevel >= 0.99
    }
}

public enum VocalIsolationDSP {
    public static func makeState(sampleRate: Double = 44_100) -> VocalDSPState {
        let sr = max(8_000.0, sampleRate)
        return VocalDSPState(
            targetVocalLevel: 1.0,
            targetInstrumentalLevel: 1.0,
            smoothedVocalLevel: 1.0,
            smoothedInstrumentalLevel: 1.0,
            sampleRate: sr,
            lowPass: .butterworthLowPass(cutoffHz: 175.0, sampleRate: sr),
            highPass: .butterworthHighPass(cutoffHz: 4_400.0, sampleRate: sr)
        )
    }

    public static func updateParameters(
        state: inout VocalDSPState,
        vocalLevel: Float,
        instrumentalLevel: Float,
        immediate: Bool = false
    ) {
        let v = min(1.0, max(0.0, vocalLevel))
        let inst = min(1.0, max(0.0, instrumentalLevel))
        state.targetVocalLevel = v
        state.targetInstrumentalLevel = inst
        if immediate {
            state.smoothedVocalLevel = v
            state.smoothedInstrumentalLevel = inst
        }
    }

    public static func processInPlace(
        state: inout VocalDSPState,
        left: UnsafeMutablePointer<Float>,
        right: UnsafeMutablePointer<Float>,
        frameCount: Int
    ) {
        guard frameCount > 0 else { return }
        if state.isBypassed {
            return
        }

        let targetV = state.targetVocalLevel
        let targetI = state.targetInstrumentalLevel
        var v = state.smoothedVocalLevel
        var inst = state.smoothedInstrumentalLevel
        let smooth: Float = 0.0045

        for i in 0..<frameCount {
            v += (targetV - v) * smooth
            inst += (targetI - inst) * smooth

            let l = left[i]
            let r = right[i]

            let mid = 0.5 * (l + r)
            let side = 0.5 * (l - r)

            // Preserve sub-bass (<175 Hz) and air (>4.4 kHz) in the center channel while attenuating the vocal band.
            let midLow = state.lowPass.process(mid)
            let midHigh = state.highPass.process(mid)
            let midVocal = mid - midLow - midHigh

            let outMid = (midLow + midHigh * (0.65 + 0.35 * v)) * inst + midVocal * v
            let stereoSpread: Float = 1.0 + 0.14 * (1.0 - v)
            let outSide = side * inst * stereoSpread

            var outL = outMid + outSide
            var outR = outMid - outSide
            if abs(outL) > 0.96 { outL = 0.96 * tanhf(outL / 0.96) }
            if abs(outR) > 0.96 { outR = 0.96 * tanhf(outR / 0.96) }

            left[i] = outL
            right[i] = outR
        }

        if abs(targetV - v) < 0.001 { v = targetV }
        if abs(targetI - inst) < 0.001 { inst = targetI }
        state.smoothedVocalLevel = v
        state.smoothedInstrumentalLevel = inst
    }

    public static func processStereo(
        left: [Float],
        right: [Float],
        sampleRate: Double = 44_100,
        vocalLevel: Float,
        instrumentalLevel: Float
    ) -> (left: [Float], right: [Float]) {
        let count = min(left.count, right.count)
        guard count > 0 else { return ([], []) }
        var outL = Array(left.prefix(count))
        var outR = Array(right.prefix(count))
        var state = makeState(sampleRate: sampleRate)
        updateParameters(state: &state, vocalLevel: vocalLevel, instrumentalLevel: instrumentalLevel, immediate: true)
        outL.withUnsafeMutableBufferPointer { lPtr in
            outR.withUnsafeMutableBufferPointer { rPtr in
                guard let lBase = lPtr.baseAddress, let rBase = rPtr.baseAddress else { return }
                processInPlace(state: &state, left: lBase, right: rBase, frameCount: count)
            }
        }
        return (outL, outR)
    }
}

final class VocalDSPBox: @unchecked Sendable {
    let ptr: UnsafeMutablePointer<VocalDSPState>
    var renderBuffer: AVAudioPCMBuffer?

    init(sampleRate: Double) {
        ptr = UnsafeMutablePointer<VocalDSPState>.allocate(capacity: 1)
        ptr.initialize(to: VocalIsolationDSP.makeState(sampleRate: sampleRate))
        if let defaultFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) {
            renderBuffer = AVAudioPCMBuffer(pcmFormat: defaultFormat, frameCapacity: 4096)
        }
    }

    func updateSampleRate(_ sr: Double) {
        let prevV = ptr.pointee.targetVocalLevel
        let prevI = ptr.pointee.targetInstrumentalLevel
        var next = VocalIsolationDSP.makeState(sampleRate: sr)
        VocalIsolationDSP.updateParameters(state: &next, vocalLevel: prevV, instrumentalLevel: prevI, immediate: true)
        ptr.pointee = next
    }

    func configureRenderBuffer(format: AVAudioFormat, capacity: Int) {
        renderBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(capacity, 4096)))
    }

    func setLevels(vocal: Float, instrumental: Float) {
        VocalIsolationDSP.updateParameters(state: &ptr.pointee, vocalLevel: vocal, instrumentalLevel: instrumental)
    }

    deinit {
        ptr.deinitialize(count: 1)
        ptr.deallocate()
    }
}

// MARK: - In-Process AUAudioUnit Subclass

public final class VocalIsolationAudioUnit: AUAudioUnit {
    public static let componentDescription = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: 0x766F636C,     // 'vocl'
        componentManufacturer: 0x6175646E, // 'audn'
        componentFlags: 0,
        componentFlagsMask: 0
    )

    private static let registerLock = NSLock()
    private static var didRegister = false

    public static func registerOnce() {
        registerLock.lock()
        defer { registerLock.unlock() }
        guard !didRegister else { return }
        AUAudioUnit.registerSubclass(
            VocalIsolationAudioUnit.self,
            as: componentDescription,
            name: "Auden Vocal Sing",
            version: 1
        )
        didRegister = true
    }

    private let dspBox = VocalDSPBox(sampleRate: 44_100)
    private var _inputBus: AUAudioUnitBus!
    private var _outputBus: AUAudioUnitBus!
    private var _inputBusArray: AUAudioUnitBusArray!
    private var _outputBusArray: AUAudioUnitBusArray!

    public override init(
        componentDescription: AudioComponentDescription,
        options: AudioComponentInstantiationOptions = []
    ) throws {
        let defaultFormat = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        _inputBus = try AUAudioUnitBus(format: defaultFormat)
        _outputBus = try AUAudioUnitBus(format: defaultFormat)
        try super.init(componentDescription: componentDescription, options: options)
        _inputBus.maximumChannelCount = 2
        _outputBus.maximumChannelCount = 2
        _inputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [_inputBus])
        _outputBusArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [_outputBus])
        self.maximumFramesToRender = 4096
    }

    public func setLevels(vocal: Float, instrumental: Float) {
        dspBox.setLevels(vocal: vocal, instrumental: instrumental)
    }

    public override var inputBusses: AUAudioUnitBusArray { _inputBusArray }
    public override var outputBusses: AUAudioUnitBusArray { _outputBusArray }
    public override var canProcessInPlace: Bool { false }

    public override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        let outFmt = _outputBus.format
        dspBox.updateSampleRate(outFmt.sampleRate)
        dspBox.configureRenderBuffer(format: outFmt, capacity: Int(maximumFramesToRender))
    }

    public override func deallocateRenderResources() {
        dspBox.renderBuffer = nil
        super.deallocateRenderResources()
    }

    public override var internalRenderBlock: AUInternalRenderBlock {
        let box = dspBox
        return { actionFlags, timestamp, frameCount, _, outputData, _, pullInputBlock in
            guard let pullInputBlock else {
                return kAudioUnitErr_NoConnection
            }

            let frames = Int(frameCount)
            if let buffer = box.renderBuffer, frames <= Int(buffer.frameCapacity) {
                buffer.frameLength = frameCount
                var pullFlags = AudioUnitRenderActionFlags(rawValue: 0)
                let pullStatus = pullInputBlock(&pullFlags, timestamp, frameCount, 0, buffer.mutableAudioBufferList)
                guard pullStatus == noErr else { return pullStatus }

                let abl = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
                let outAbl = UnsafeMutableAudioBufferListPointer(outputData)

                if abl.count >= 2,
                   let inL = abl[0].mData?.assumingMemoryBound(to: Float.self),
                   let inR = abl[1].mData?.assumingMemoryBound(to: Float.self) {
                    VocalIsolationDSP.processInPlace(state: &box.ptr.pointee, left: inL, right: inR, frameCount: frames)
                }

                let byteCount = frames * MemoryLayout<Float>.stride
                let copyCount = min(abl.count, outAbl.count)
                for ch in 0..<copyCount {
                    if let src = abl[ch].mData {
                        if let dst = outAbl[ch].mData {
                            if dst != src {
                                memcpy(dst, src, byteCount)
                            }
                        } else {
                            outAbl[ch].mData = src
                        }
                        outAbl[ch].mDataByteSize = UInt32(byteCount)
                    }
                }
                return noErr
            }

            var pullFlags = AudioUnitRenderActionFlags(rawValue: 0)
            let pullStatus = pullInputBlock(&pullFlags, timestamp, frameCount, 0, outputData)
            guard pullStatus == noErr else { return pullStatus }
            let outAbl = UnsafeMutableAudioBufferListPointer(outputData)
            if outAbl.count >= 2,
               let outL = outAbl[0].mData?.assumingMemoryBound(to: Float.self),
               let outR = outAbl[1].mData?.assumingMemoryBound(to: Float.self) {
                VocalIsolationDSP.processInPlace(state: &box.ptr.pointee, left: outL, right: outR, frameCount: frames)
            }
            return noErr
        }
    }
}

// MARK: - Shared Open-Unmix UMX-HQ Vocal Model Manager (Shares Automix Store!)

@MainActor
public final class VocalSingModelManager: ObservableObject {
    public static let shared = VocalSingModelManager()

    public static let vocalSpec: AutomixModelSpec = AutomixManifest.upstream.models.first {
        $0.name == "vocals_umxhq_int8.onnx"
    } ?? AutomixModelSpec(
        name: "vocals_umxhq_int8.onnx",
        size: 9_054_206,
        sha256: "a2be987b55a29bc149d3a6ae99b08175d81f85ee292a8ea21f96c3a473bc94cb",
        url: URL(string: "https://github.com/Yahel0506/Auden/releases/download/automix-engine-1/vocals_umxhq_int8.onnx")!
    )

    @Published public private(set) var state: AutomixEngine.State = .missing

    public let storeRootURL: URL
    private let fileManager = FileManager.default
    private var downloadTask: Task<Void, Never>?

    public init(storeRootURL: URL? = nil) {
        self.storeRootURL = storeRootURL ?? AutomixEngine.shared.storeRootURL
        try? fileManager.createDirectory(at: self.storeRootURL, withIntermediateDirectories: true)
        refreshState()
    }

    public var isModelReady: Bool {
        if case .ready = state { return true }
        return false
    }

    public var modelPath: String? {
        let url = finalURL()
        return isValidModelFile(at: url) ? url.path : nil
    }

    public var modelSizeBytes: Int64 {
        Self.vocalSpec.size
    }

    public func refreshState() {
        if isValidModelFile(at: finalURL()) {
            state = .ready
        } else if downloadTask == nil {
            if case .failed = state { return }
            state = .missing
        }
    }

    public func startDownload(onReady: (() -> Void)? = nil) {
        guard downloadTask == nil else { return }
        refreshState()
        if isModelReady {
            onReady?()
            return
        }

        let part = partURL()
        let existing = min(fileSize(at: part), Self.vocalSpec.size)
        state = .downloading(done: existing, total: Self.vocalSpec.size)

        downloadTask = Task { [weak self] in
            guard let self else { return }
            defer { self.downloadTask = nil }
            do {
                try await self.performResumableDownload()
                self.state = .ready
                if self.storeRootURL == AutomixEngine.shared.storeRootURL {
                    AutomixEngine.shared.refreshStateFromDisk()
                }
                onReady?()
                AudioPlayerEngine.shared.triggerSingAIUpgradeIfReady()
            } catch is CancellationError {
                self.refreshState()
            } catch {
                self.state = .failed(error.localizedDescription)
            }
        }
    }

    public func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        refreshState()
    }

    private func performResumableDownload() async throws {
        let spec = Self.vocalSpec
        let dir = storeRootURL.appendingPathComponent(spec.hashDirectoryName, isDirectory: true)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)

        let part = partURL()
        let final = finalURL()
        var existingBytes = fileSize(at: part)
        if existingBytes > spec.size {
            try? fileManager.removeItem(at: part)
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
                    domain: "AudenSing",
                    code: code,
                    userInfo: [NSLocalizedDescriptionKey: "HTTP \(code) al descargar modelo vocal IA"]
                )
            }

            if http.statusCode == 200 && existingBytes > 0 {
                try? fileManager.removeItem(at: part)
                existingBytes = 0
            }

            if !fileManager.fileExists(atPath: part.path) {
                fileManager.createFile(atPath: part.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: part)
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
                        state = .downloading(done: min(spec.size, currentBytes), total: spec.size)
                    }
                }
            }
            if !buffer.isEmpty {
                try handle.write(contentsOf: buffer)
                currentBytes += Int64(buffer.count)
                state = .downloading(done: min(spec.size, currentBytes), total: spec.size)
            }
        }

        guard fileSize(at: part) == spec.size,
              AutomixEngine.verifyFileSHA256(at: part, expected: spec.sha256) else {
            try? fileManager.removeItem(at: part)
            throw NSError(
                domain: "AudenSing",
                code: -20,
                userInfo: [NSLocalizedDescriptionKey: "Verificación SHA-256 fallida para \(spec.name)"]
            )
        }

        try? fileManager.removeItem(at: final)
        try fileManager.moveItem(at: part, to: final)
    }

    private func finalURL() -> URL {
        storeRootURL
            .appendingPathComponent(Self.vocalSpec.hashDirectoryName, isDirectory: true)
            .appendingPathComponent(Self.vocalSpec.name)
    }

    private func partURL() -> URL {
        storeRootURL
            .appendingPathComponent(Self.vocalSpec.hashDirectoryName, isDirectory: true)
            .appendingPathComponent("\(Self.vocalSpec.name).part")
    }

    private func fileSize(at url: URL) -> Int64 {
        guard let attrs = try? fileManager.attributesOfItem(atPath: url.path),
              let num = attrs[.size] as? NSNumber else { return 0 }
        return num.int64Value
    }

    private func isValidModelFile(at url: URL) -> Bool {
        guard fileManager.fileExists(atPath: url.path) else { return false }
        return fileSize(at: url) == Self.vocalSpec.size
            && AutomixEngine.verifyFileSHA256(at: url, expected: Self.vocalSpec.sha256)
    }
}

// MARK: - Full-Track Complex STFT + Open-Unmix ONNX Stem Separator

public struct ComplexStereoSTFT: Sendable {
    public let real: [Float] // [2, bins, frames] bin-major matching vocal_spectrogram.cpp
    public let imag: [Float] // [2, bins, frames]
    public let frames: Int
    public let bins: Int
    public let originalSampleCount: Int
}

public actor VocalStemSeparator {
    public static let shared = VocalStemSeparator()

    public static let sampleRate = 44_100.0
    public static let fftSize = 4096
    public static let log2n = vDSP_Length(12)
    public static let hop = 1024
    public static let bins = 2049
    public static let chunkFrames = 960
    public static let chunkMarginFrames = 96
    private static let maxTrackSeconds = 480.0
    private static let maxCacheBytes: Int64 = 300 * 1024 * 1024
    private static let maxCachedSongs = 8

    private let cacheRoot: URL
    private let fileManager = FileManager.default
    private var inFlight: [String: Task<SeparatedStemFiles?, Never>] = [:]

    public init(cacheRoot: URL? = nil) {
        if let cacheRoot {
            self.cacheRoot = cacheRoot
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.cacheRoot = caches.appendingPathComponent("AudenStems", isDirectory: true)
        }
        try? fileManager.createDirectory(at: self.cacheRoot, withIntermediateDirectories: true)
    }

    public func cachedStems(for videoId: String) -> SeparatedStemFiles? {
        let dir = trackDirectory(for: videoId)
        let voc = dir.appendingPathComponent("vocals.caf")
        let inst = dir.appendingPathComponent("instrumental.caf")
        guard fileManager.fileExists(atPath: voc.path),
              fileManager.fileExists(atPath: inst.path) else {
            return nil
        }
        try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: dir.path)
        return SeparatedStemFiles(videoId: videoId, vocalsURL: voc, instrumentalURL: inst, usedAI: true)
    }

    public func cacheSizeBytes() -> Int64 {
        guard let enumerator = fileManager.enumerator(
            at: cacheRoot,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            if let sz = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(sz)
            }
        }
        return total
    }

    public func clearCache() {
        try? fileManager.removeItem(at: cacheRoot)
        try? fileManager.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
    }

    /// Complementary soft Wiener-style ratio mask ensuring `vocalMask + (1 - vocalMask) == 1.0`.
    public nonisolated static func softWienerMask(
        vocalMag: Float,
        mixMag: Float,
        power: Float = 1.35
    ) -> Float {
        let denom = max(mixMag, 1e-7)
        let r = min(1.0, max(0.0, vocalMag / denom))
        let vp = powf(r, power)
        let ip = powf(1.0 - r, power)
        let sum = vp + ip
        return sum > 1e-8 ? (vp / sum) : 0.0
    }

    public func separate(
        videoId: String,
        audioURL: URL,
        modelPath: String,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async -> SeparatedStemFiles? {
        if let cached = cachedStems(for: videoId) {
            onProgress?(1.0)
            return cached
        }
        if let existing = inFlight[videoId] {
            return await existing.value
        }

        let targetDir = trackDirectory(for: videoId)
        let task = Task.detached(priority: .utility) { [weak self] () -> SeparatedStemFiles? in
            let result = Self.runSeparation(
                videoId: videoId,
                audioURL: audioURL,
                modelPath: modelPath,
                outputDir: targetDir,
                onProgress: onProgress
            )
            await self?.pruneCache()
            return result
        }
        inFlight[videoId] = task
        let result = await task.value
        inFlight[videoId] = nil
        return result
    }

    // MARK: - Complex STFT & COLA iSTFT (Accelerate vDSP)

    public nonisolated static func computeComplexSTFT(
        left: [Float],
        right: [Float]
    ) -> ComplexStereoSTFT? {
        let sampleCount = min(left.count, right.count)
        let pad = fftSize / 2
        guard sampleCount > pad + 1 else { return nil }
        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        let window = periodicHannWindow(size: fftSize)
        let paddedLen = sampleCount + 2 * pad
        guard paddedLen >= fftSize else { return nil }
        let frames = (paddedLen - fftSize) / hop + 1
        let totalCount = 2 * bins * frames

        var realOut = [Float](repeating: 0, count: totalCount)
        var imagOut = [Float](repeating: 0, count: totalCount)

        let halfN = fftSize / 2
        var frameBuf = [Float](repeating: 0, count: fftSize)
        var realPart = [Float](repeating: 0, count: halfN)
        var imagPart = [Float](repeating: 0, count: halfN)

        let channels = [left, right]
        for c in 0..<2 {
            let src = reflectPad(Array(channels[c].prefix(sampleCount)), pad: pad)
            let channelBase = c * bins * frames
            for f in 0..<frames {
                let start = f * hop
                src.withUnsafeBufferPointer { sPtr in
                    window.withUnsafeBufferPointer { wPtr in
                        frameBuf.withUnsafeMutableBufferPointer { fPtr in
                            vDSP_vmul(
                                sPtr.baseAddress! + start, 1,
                                wPtr.baseAddress!, 1,
                                fPtr.baseAddress!, 1,
                                vDSP_Length(fftSize)
                            )
                        }
                    }
                }
                realPart.withUnsafeMutableBufferPointer { rPtr in
                    imagPart.withUnsafeMutableBufferPointer { iPtr in
                        var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                        frameBuf.withUnsafeBufferPointer { fPtr in
                            fPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfN) { cPtr in
                                vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(halfN))
                            }
                        }
                        vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(kFFTDirection_Forward))

                        // Match vocal_spectrogram.cpp unnormalized DFT scaling (0.5 undoes vDSP forward 2x factor)
                        realOut[channelBase + 0 * frames + f] = split.realp[0] * 0.5
                        imagOut[channelBase + 0 * frames + f] = 0
                        realOut[channelBase + halfN * frames + f] = split.imagp[0] * 0.5
                        imagOut[channelBase + halfN * frames + f] = 0
                        for k in 1..<halfN {
                            let idx = channelBase + k * frames + f
                            realOut[idx] = split.realp[k] * 0.5
                            imagOut[idx] = split.imagp[k] * 0.5
                        }
                    }
                }
            }
        }

        return ComplexStereoSTFT(
            real: realOut,
            imag: imagOut,
            frames: frames,
            bins: bins,
            originalSampleCount: sampleCount
        )
    }

    public nonisolated static func inverseComplexSTFT(
        _ stft: ComplexStereoSTFT,
        targetSampleCount: Int? = nil
    ) -> (left: [Float], right: [Float]) {
        let outCount = targetSampleCount ?? stft.originalSampleCount
        let pad = fftSize / 2
        let frames = stft.frames
        let paddedLen = (frames - 1) * hop + fftSize
        guard frames > 0, paddedLen > 2 * pad else { return ([], []) }
        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return ([], []) }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        let window = periodicHannWindow(size: fftSize)
        var winSq = [Float](repeating: 0, count: fftSize)
        vDSP_vsq(window, 1, &winSq, 1, vDSP_Length(fftSize))

        var winNorm = [Float](repeating: 0, count: paddedLen)
        for f in 0..<frames {
            let start = f * hop
            winNorm.withUnsafeMutableBufferPointer { nPtr in
                winSq.withUnsafeBufferPointer { wPtr in
                    vDSP_vadd(nPtr.baseAddress! + start, 1, wPtr.baseAddress!, 1, nPtr.baseAddress! + start, 1, vDSP_Length(fftSize))
                }
            }
        }

        let halfN = fftSize / 2
        var realPart = [Float](repeating: 0, count: halfN)
        var imagPart = [Float](repeating: 0, count: halfN)
        var frameBuf = [Float](repeating: 0, count: fftSize)
        var scaledBuf = [Float](repeating: 0, count: fftSize)
        var invScale: Float = 1.0 / Float(fftSize)

        var channelsOut: [[Float]] = [[], []]
        for c in 0..<2 {
            var acc = [Float](repeating: 0, count: paddedLen)
            let channelBase = c * stft.bins * frames
            for f in 0..<frames {
                realPart[0] = stft.real[channelBase + 0 * frames + f]
                imagPart[0] = stft.real[channelBase + halfN * frames + f]
                for k in 1..<halfN {
                    let idx = channelBase + k * frames + f
                    realPart[k] = stft.real[idx]
                    imagPart[k] = stft.imag[idx]
                }

                realPart.withUnsafeMutableBufferPointer { rPtr in
                    imagPart.withUnsafeMutableBufferPointer { iPtr in
                        var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                        vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(kFFTDirection_Inverse))
                        frameBuf.withUnsafeMutableBufferPointer { fPtr in
                            fPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfN) { cPtr in
                                vDSP_ztoc(&split, 1, cPtr, 2, vDSP_Length(halfN))
                            }
                        }
                    }
                }

                // Scale by 1/N (matching 0.5 forward scale) and apply synthesis Hann window for COLA overlap-add
                vDSP_vsmul(frameBuf, 1, &invScale, &scaledBuf, 1, vDSP_Length(fftSize))
                vDSP_vmul(scaledBuf, 1, window, 1, &frameBuf, 1, vDSP_Length(fftSize))

                let start = f * hop
                acc.withUnsafeMutableBufferPointer { aPtr in
                    frameBuf.withUnsafeBufferPointer { fPtr in
                        vDSP_vadd(aPtr.baseAddress! + start, 1, fPtr.baseAddress!, 1, aPtr.baseAddress! + start, 1, vDSP_Length(fftSize))
                    }
                }
            }

            let safeCount = min(outCount, paddedLen - pad)
            var trimmed = [Float](repeating: 0, count: max(0, safeCount))
            for i in 0..<trimmed.count {
                let denom = winNorm[pad + i]
                trimmed[i] = denom > 1e-6 ? (acc[pad + i] / denom) : acc[pad + i]
            }
            channelsOut[c] = trimmed
        }

        return (channelsOut[0], channelsOut[1])
    }

    // MARK: - Full-Track ONNX Pipeline

    private nonisolated static func runSeparation(
        videoId: String,
        audioURL: URL,
        modelPath: String,
        outputDir: URL,
        onProgress: (@Sendable (Double) -> Void)?
    ) -> SeparatedStemFiles? {
        #if canImport(OnnxRuntimeBindings)
        guard FileManager.default.fileExists(atPath: modelPath) else { return nil }
        onProgress?(0.04)

        guard let stereo = decodeStereoPCM(url: audioURL, sampleRate: sampleRate, maxSeconds: maxTrackSeconds),
              stereo.left.count > fftSize else {
            return nil
        }
        onProgress?(0.12)

        guard let stft = computeComplexSTFT(left: stereo.left, right: stereo.right) else {
            return nil
        }
        let total = stft.real.count
        var mixMag = [Float](repeating: 0, count: total)
        stft.real.withUnsafeBufferPointer { rPtr in
            stft.imag.withUnsafeBufferPointer { iPtr in
                mixMag.withUnsafeMutableBufferPointer { mPtr in
                    var split = DSPSplitComplex(
                        realp: UnsafeMutablePointer(mutating: rPtr.baseAddress!),
                        imagp: UnsafeMutablePointer(mutating: iPtr.baseAddress!)
                    )
                    vDSP_zvabs(&split, 1, mPtr.baseAddress!, 1, vDSP_Length(total))
                }
            }
        }

        guard let env = try? ORTEnv(loggingLevel: .warning),
              let opts = try? ORTSessionOptions() else { return nil }
        _ = try? opts.setIntraOpNumThreads(2)
        _ = try? opts.setGraphOptimizationLevel(.all)
        guard let session = try? ORTSession(env: env, modelPath: modelPath, sessionOptions: opts),
              let inName = (try? session.inputNames())?.first,
              let outName = (try? session.outputNames())?.first else {
            return nil
        }

        let frames = stft.frames
        var maskAcc = [Float](repeating: 0, count: total)
        var weightAcc = [Float](repeating: 0, count: frames)

        let chunkLen = chunkFrames
        let margin = chunkMarginFrames
        let strideFrames = max(128, chunkLen - 2 * margin)
        let numChunks = max(1, Int(ceil(Double(max(1, frames - chunkLen)) / Double(strideFrames))) + (frames > chunkLen ? 1 : 0))

        let tensorFloats = 2 * bins * chunkLen
        let tensorBytes = tensorFloats * MemoryLayout<Float>.stride
        var mixChunk = [Float](repeating: 0, count: tensorFloats)
        let shape: [NSNumber] = [1, 2, NSNumber(value: bins), NSNumber(value: chunkLen)]

        var chunkStart = 0
        var chunkIdx = 0
        while chunkStart < frames {
            let validFrames = min(chunkLen, frames - chunkStart)
            if validFrames <= 0 { break }

            // Zero fill and copy [2, bins, validFrames] into fixed [1, 2, bins, 960] tensor
            mixChunk.withUnsafeMutableBufferPointer { dst in
                memset(dst.baseAddress!, 0, tensorBytes)
                for c in 0..<2 {
                    for b in 0..<bins {
                        let srcOffset = (c * bins + b) * frames + chunkStart
                        let dstOffset = (c * bins + b) * chunkLen
                        for f in 0..<validFrames {
                            dst[dstOffset + f] = mixMag[srcOffset + f]
                        }
                    }
                }
            }

            let inData = NSMutableData(capacity: tensorBytes) ?? NSMutableData()
            mixChunk.withUnsafeBytes { raw in
                if let base = raw.baseAddress { inData.append(base, length: tensorBytes) }
            }

            guard let inTensor = try? ORTValue(tensorData: inData, elementType: .float, shape: shape),
                  let outputs = try? session.run(withInputs: [inName: inTensor], outputNames: Set([outName]), runOptions: nil),
                  let outData = try? outputs[outName]?.tensorData(),
                  outData.length / MemoryLayout<Float>.stride >= tensorFloats else {
                return nil
            }

            let outPtr = outData.bytes.assumingMemoryBound(to: Float.self)
            let isFirst = (chunkStart == 0)
            let isLast = (chunkStart + validFrames >= frames)

            // Crossfade margins smoothly so chunk borders never audibly pump
            for f in 0..<validFrames {
                var w: Float = 1.0
                if !isFirst && f < margin {
                    w = Float(f + 1) / Float(margin + 1)
                } else if !isLast && f >= validFrames - margin {
                    let rem = validFrames - f
                    w = Float(rem) / Float(margin + 1)
                }
                weightAcc[chunkStart + f] += w

                for c in 0..<2 {
                    for b in 0..<bins {
                        let localIdx = (c * bins + b) * chunkLen + f
                        let globalIdx = (c * bins + b) * frames + chunkStart + f
                        let m = softWienerMask(vocalMag: max(0, outPtr[localIdx]), mixMag: mixChunk[localIdx])
                        maskAcc[globalIdx] += m * w
                    }
                }
            }

            chunkIdx += 1
            let p = 0.14 + 0.68 * min(1.0, Double(chunkIdx) / Double(max(1, numChunks)))
            onProgress?(p)

            if isLast { break }
            chunkStart += strideFrames
        }

        // Apply normalized complementary masks to complex STFT
        var vocReal = [Float](repeating: 0, count: total)
        var vocImag = [Float](repeating: 0, count: total)
        var instReal = [Float](repeating: 0, count: total)
        var instImag = [Float](repeating: 0, count: total)

        for f in 0..<frames {
            let invW = weightAcc[f] > 1e-6 ? (1.0 / weightAcc[f]) : 1.0
            for c in 0..<2 {
                for b in 0..<bins {
                    let idx = (c * bins + b) * frames + f
                    let vm = min(1.0, max(0.0, maskAcc[idx] * invW))
                    let im = 1.0 - vm
                    let r = stft.real[idx]
                    let iv = stft.imag[idx]
                    vocReal[idx] = r * vm
                    vocImag[idx] = iv * vm
                    instReal[idx] = r * im
                    instImag[idx] = iv * im
                }
            }
        }

        onProgress?(0.86)
        let vocPCM = inverseComplexSTFT(
            ComplexStereoSTFT(real: vocReal, imag: vocImag, frames: frames, bins: bins, originalSampleCount: stft.originalSampleCount)
        )
        onProgress?(0.92)
        let instPCM = inverseComplexSTFT(
            ComplexStereoSTFT(real: instReal, imag: instImag, frames: frames, bins: bins, originalSampleCount: stft.originalSampleCount)
        )

        let fm = FileManager.default
        try? fm.createDirectory(at: outputDir, withIntermediateDirectories: true)
        let vocURL = outputDir.appendingPathComponent("vocals.caf")
        let instURL = outputDir.appendingPathComponent("instrumental.caf")
        let tmpVoc = outputDir.appendingPathComponent("vocals.tmp.caf")
        let tmpInst = outputDir.appendingPathComponent("instrumental.tmp.caf")
        defer {
            try? fm.removeItem(at: tmpVoc)
            try? fm.removeItem(at: tmpInst)
        }

        guard writeStereoCAF(left: vocPCM.left, right: vocPCM.right, sampleRate: sampleRate, to: tmpVoc),
              writeStereoCAF(left: instPCM.left, right: instPCM.right, sampleRate: sampleRate, to: tmpInst) else {
            return nil
        }

        try? fm.removeItem(at: vocURL)
        try? fm.removeItem(at: instURL)
        do {
            try fm.moveItem(at: tmpVoc, to: vocURL)
            try fm.moveItem(at: tmpInst, to: instURL)
        } catch {
            return nil
        }

        onProgress?(1.0)
        return SeparatedStemFiles(videoId: videoId, vocalsURL: vocURL, instrumentalURL: instURL, usedAI: true)
        #else
        return nil
        #endif
    }

    private nonisolated static func writeStereoCAF(
        left: [Float],
        right: [Float],
        sampleRate: Double,
        to url: URL
    ) -> Bool {
        let count = min(left.count, right.count)
        guard count > 0 else { return false }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        guard let file = try? AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false) else {
            return false
        }
        let format = file.processingFormat
        let blockSize = 16_384
        var offset = 0
        while offset < count {
            let chunk = min(blockSize, count - offset)
            guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunk)),
                  let chData = buf.floatChannelData else { return false }
            buf.frameLength = AVAudioFrameCount(chunk)
            left.withUnsafeBufferPointer { lPtr in
                right.withUnsafeBufferPointer { rPtr in
                    memcpy(chData[0], lPtr.baseAddress! + offset, chunk * MemoryLayout<Float>.stride)
                    memcpy(chData[1], rPtr.baseAddress! + offset, chunk * MemoryLayout<Float>.stride)
                }
            }
            do {
                try file.write(from: buf)
            } catch {
                return false
            }
            offset += chunk
        }
        return true
    }

    private nonisolated static func decodeStereoPCM(
        url: URL,
        sampleRate: Double,
        maxSeconds: Double
    ) -> (left: [Float], right: [Float])? {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else {
            return nil
        }
        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }

        let maxSamples = Int(sampleRate * maxSeconds)
        var left: [Float] = []
        var right: [Float] = []

        while reader.status == .reading, left.count < maxSamples {
            guard let sampleBuffer = output.copyNextSampleBuffer(),
                  let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else {
                break
            }
            let byteLength = CMBlockBufferGetDataLength(blockBuffer)
            let floatCount = byteLength / MemoryLayout<Float>.stride
            var temp = [Float](repeating: 0, count: floatCount)
            temp.withUnsafeMutableBytes { rawPtr in
                if let base = rawPtr.baseAddress {
                    CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: byteLength, destination: base)
                }
            }
            let frameCount = floatCount / 2
            left.reserveCapacity(left.count + frameCount)
            right.reserveCapacity(right.count + frameCount)
            for f in 0..<frameCount {
                left.append(temp[f * 2])
                right.append(temp[f * 2 + 1])
            }
        }

        return left.isEmpty ? nil : (left, right)
    }

    private nonisolated static func reflectPad(_ signal: [Float], pad: Int) -> [Float] {
        guard !signal.isEmpty else { return [] }
        let n = signal.count
        var out = [Float](repeating: 0, count: n + 2 * pad)
        for i in 0..<pad { out[i] = signal[reflectIndex(pad - i, count: n)] }
        for i in 0..<n { out[pad + i] = signal[i] }
        for i in 0..<pad { out[pad + n + i] = signal[reflectIndex(n - 2 - i, count: n)] }
        return out
    }

    private nonisolated static func reflectIndex(_ idx: Int, count: Int) -> Int {
        guard count > 1 else { return 0 }
        var cur = idx
        while cur < 0 || cur >= count {
            if cur < 0 { cur = -cur }
            if cur >= count { cur = 2 * count - 2 - cur }
        }
        return cur
    }

    private nonisolated static func periodicHannWindow(size: Int) -> [Float] {
        guard size > 0 else { return [] }
        let factor = 2.0 * Double.pi / Double(size)
        return (0..<size).map { Float(0.5 - 0.5 * cos(factor * Double($0))) }
    }

    private func trackDirectory(for videoId: String) -> URL {
        let safe = videoId.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
        return cacheRoot.appendingPathComponent(safe, isDirectory: true)
    }

    private func pruneCache() {
        guard let dirs = try? fileManager.contentsOfDirectory(
            at: cacheRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: .skipsHiddenFiles
        ) else { return }

        let entries: [(url: URL, date: Date, size: Int64)] = dirs.compactMap { url in
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            guard vals?.isDirectory == true else { return nil }
            let sz = (try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey]))?
                .reduce(Int64(0)) { acc, f in
                    acc + Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                } ?? 0
            return (url, vals?.contentModificationDate ?? .distantPast, sz)
        }.sorted { $0.date > $1.date }

        var keptSize: Int64 = 0
        for (idx, item) in entries.enumerated() {
            keptSize += item.size
            if idx >= Self.maxCachedSongs || keptSize > Self.maxCacheBytes {
                try? fileManager.removeItem(at: item.url)
            }
        }
    }
}
