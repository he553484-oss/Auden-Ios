// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Accelerate
import AVFoundation
import Foundation
#if canImport(OnnxRuntimeBindings)
import OnnxRuntimeBindings
#endif

public struct TrackAnalysis: Codable, Equatable, Sendable {
    public let trackId: String
    public let durationSec: Double
    public let bpm: Double
    public let beats: [Double]
    public let downbeats: [Double]
    public let vocalActivity: [Float]
    public let tailSafeStartSec: Double
    public let headSafeEndSec: Double
    public let analyzedWithONNX: Bool

    public var isUsable: Bool {
        bpm > 0 && beats.count >= 4 && durationSec > 5
    }

    public init(
        trackId: String,
        durationSec: Double,
        bpm: Double,
        beats: [Double],
        downbeats: [Double],
        vocalActivity: [Float],
        tailSafeStartSec: Double,
        headSafeEndSec: Double,
        analyzedWithONNX: Bool
    ) {
        self.trackId = trackId
        self.durationSec = durationSec
        self.bpm = bpm
        self.beats = beats
        self.downbeats = downbeats
        self.vocalActivity = vocalActivity
        self.tailSafeStartSec = tailSafeStartSec
        self.headSafeEndSec = headSafeEndSec
        self.analyzedWithONNX = analyzedWithONNX
    }
}

public struct AutomixTransitionPlan: Equatable, Sendable {
    public let fadeStartSec: Double
    public let incomingStartSec: Double
    public let overlapDurationSec: Double
    public let outgoingTempoRatio: Float
    public let beatAligned: Bool

    public init(
        fadeStartSec: Double,
        incomingStartSec: Double,
        overlapDurationSec: Double,
        outgoingTempoRatio: Float,
        beatAligned: Bool
    ) {
        self.fadeStartSec = fadeStartSec
        self.incomingStartSec = incomingStartSec
        self.overlapDurationSec = overlapDurationSec
        self.outgoingTempoRatio = outgoingTempoRatio
        self.beatAligned = beatAligned
    }
}

public struct MelSpectrogramData: Equatable, Sendable {
    public let values: [Float]
    public let frames: Int
    public let mels: Int

    public init(values: [Float], frames: Int, mels: Int) {
        self.values = values
        self.frames = frames
        self.mels = mels
    }
}

public struct VocalSpectrogramData: Equatable, Sendable {
    public let values: [Float]
    public let frames: Int
    public let bins: Int

    public init(values: [Float], frames: Int, bins: Int) {
        self.values = values
        self.frames = frames
        self.bins = bins
    }
}

/// Offline / background beat, downbeat, vocal activity, and transition planner ported from
/// Auden's `BeatTracker.kt`, `VocalTracker.kt`, and `TrackAnalyzer.kt`, backed by
/// `Accelerate` (`vDSP`) DSP front-ends and `OnnxRuntimeBindings` (with pure-vDSP fallback).
public actor AutomixAnalyzer {
    public static let shared = AutomixAnalyzer()

    private static let beatSampleRate = 22_050.0
    private static let beatFFTSize = 1024
    private static let beatHop = 441 // 50 fps
    private static let beatMels = 128
    private static let beatChunkFrames = 1500
    private static let beatBorderFrames = 6

    private static let vocalSampleRate = 44_100.0
    private static let vocalFFTSize = 4096
    private static let vocalHop = 1024 // ~43.066 fps
    private static let vocalBins = 2049
    private static let vocalFixedFrames = 960

    private let analysisDirectory: URL
    private var memoryCache: [String: TrackAnalysis] = [:]
    private var inFlight: [String: Task<TrackAnalysis?, Never>] = [:]

    public init(analysisDirectory: URL? = nil) {
        if let analysisDirectory {
            self.analysisDirectory = analysisDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.analysisDirectory = appSupport.appendingPathComponent("Auden/automix/analysis", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.analysisDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Public Analysis API

    public func cachedAnalysis(for trackId: String) -> TrackAnalysis? {
        if let mem = memoryCache[trackId] { return mem }
        let fileURL = cacheFileURL(for: trackId)
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(TrackAnalysis.self, from: data) else {
            return nil
        }
        memoryCache[trackId] = decoded
        return decoded
    }

    public func analyzeIfNeeded(trackId: String, audioURL: URL) async -> TrackAnalysis? {
        if let cached = cachedAnalysis(for: trackId) {
            return cached
        }
        if let existingTask = inFlight[trackId] {
            return await existingTask.value
        }

        let modelPaths = await MainActor.run {
            (
                beat: AutomixEngine.shared.modelURL(named: "beat_this_final0_q8.onnx")?.path,
                vocal: AutomixEngine.shared.modelURL(named: "vocals_umxhq_int8.onnx")?.path
            )
        }

        let task = Task<TrackAnalysis?, Never>.detached(priority: .utility) { [analysisDir = analysisDirectory] in
            let result = Self.runOfflineAnalysis(
                trackId: trackId,
                audioURL: audioURL,
                beatModelPath: modelPaths.beat,
                vocalModelPath: modelPaths.vocal
            )
            if let result, let data = try? JSONEncoder().encode(result) {
                let target = Self.cacheFileURL(in: analysisDir, trackId: trackId)
                try? data.write(to: target, options: .atomic)
            }
            return result
        }

        inFlight[trackId] = task
        let analyzed = await task.value
        inFlight.removeValue(forKey: trackId)
        if let analyzed {
            memoryCache[trackId] = analyzed
        }
        return analyzed
    }

    // MARK: - Transition Planner

    public nonisolated static func planTransition(
        outgoing: TrackAnalysis?,
        incoming: TrackAnalysis?,
        outgoingDuration: Double,
        maxOverlapSeconds: Double
    ) -> AutomixTransitionPlan {
        let clampedOverlapMax = min(12.0, max(3.0, maxOverlapSeconds))
        let dur = outgoing?.durationSec ?? outgoingDuration
        guard dur > clampedOverlapMax + 2.0 else {
            return AutomixTransitionPlan(
                fadeStartSec: max(0, dur - 3.0),
                incomingStartSec: 0,
                overlapDurationSec: 3.0,
                outgoingTempoRatio: 1.0,
                beatAligned: false
            )
        }

        guard let out = outgoing, let inc = incoming, out.isUsable, inc.isUsable else {
            let overlap = min(clampedOverlapMax, max(3.0, dur * 0.25))
            return AutomixTransitionPlan(
                fadeStartSec: max(0, dur - overlap),
                incomingStartSec: 0,
                overlapDurationSec: overlap,
                outgoingTempoRatio: 1.0,
                beatAligned: false
            )
        }

        // Compute best tempo match ratio (clamped +-6%, supporting half/double time)
        let tempoRatio = computeTempoRatio(outgoingBpm: out.bpm, incomingBpm: inc.bpm)
        let incomingBeatInterval = 60.0 / inc.bpm
        let candidatesBars = [8, 16, 4, 32]
        var chosenOverlap = min(clampedOverlapMax, 6.0)
        for beatsCount in candidatesBars {
            let span = incomingBeatInterval * Double(beatsCount)
            if span >= 3.0 && span <= clampedOverlapMax {
                chosenOverlap = span
            }
        }

        // Find low-vocal mix-out anchor in last 22s (prefer downbeat, then beat)
        let searchMin = max(out.tailSafeStartSec, dur - 22.0)
        let searchMax = max(searchMin, dur - max(3.0, chosenOverlap * 0.65))
        let outDownbeats = out.downbeats.filter { $0 >= searchMin && $0 <= searchMax }
        let outBeats = out.beats.filter { $0 >= searchMin && $0 <= searchMax }

        let anchorOut: Double
        if let bestDB = outDownbeats.min(by: {
            scoreAnchor(time: $0, duration: dur, isOut: true, vocalActivity: out.vocalActivity)
                < scoreAnchor(time: $1, duration: dur, isOut: true, vocalActivity: out.vocalActivity)
        }) {
            anchorOut = bestDB
        } else if let bestB = outBeats.min(by: {
            scoreAnchor(time: $0, duration: dur, isOut: true, vocalActivity: out.vocalActivity)
                < scoreAnchor(time: $1, duration: dur, isOut: true, vocalActivity: out.vocalActivity)
        }) {
            anchorOut = bestB
        } else {
            anchorOut = max(0, dur - chosenOverlap)
        }

        // Limit actual overlap so we don't exceed outgoing track end
        let effectiveOverlap = min(chosenOverlap, max(3.0, dur - anchorOut))

        // Pick incoming start aligned to earliest low-vocal downbeat in first 12s (or 0)
        let incAnchor = inc.downbeats.first { $0 >= 0.0 && $0 <= min(10.0, inc.headSafeEndSec + 6.0) }
            ?? inc.beats.first { $0 >= 0.0 && $0 <= 4.0 }
            ?? 0.0

        return AutomixTransitionPlan(
            fadeStartSec: anchorOut,
            incomingStartSec: min(8.0, max(0, incAnchor)),
            overlapDurationSec: effectiveOverlap,
            outgoingTempoRatio: tempoRatio,
            beatAligned: true
        )
    }

    private nonisolated static func scoreAnchor(
        time: Double,
        duration: Double,
        isOut: Bool,
        vocalActivity: [Float]
    ) -> Double {
        let vocalPenalty: Double
        if vocalActivity.isEmpty {
            vocalPenalty = 0.25
        } else {
            // 2 Hz resolution -> 0.5s per bin
            let idx = min(vocalActivity.count - 1, max(0, Int(time * 2.0)))
            vocalPenalty = Double(vocalActivity[idx])
        }
        let targetTail = max(0, duration - 10.0)
        let distancePenalty = isOut ? abs(time - targetTail) * 0.03 : time * 0.05
        return vocalPenalty * 2.0 + distancePenalty
    }

    private nonisolated static func computeTempoRatio(outgoingBpm: Double, incomingBpm: Double) -> Float {
        guard outgoingBpm > 0, incomingBpm > 0 else { return 1.0 }
        let candidates = [incomingBpm / outgoingBpm, (incomingBpm * 2.0) / outgoingBpm, (incomingBpm * 0.5) / outgoingBpm]
        if let best = candidates.min(by: { abs($0 - 1.0) < abs($1 - 1.0) }), abs(best - 1.0) <= 0.06 {
            return Float(min(1.06, max(0.94, best)))
        }
        return 1.0
    }

    // MARK: - DSP Front-Ends (Accelerate / vDSP)

    /// Exact Beat This! 128-bin Slaney log-mel spectrogram at 22,050 Hz, FFT 1024, hop 441.
    public nonisolated static func computeMelSpectrogram(mono22k: [Float]) -> MelSpectrogramData? {
        guard mono22k.count >= 64 else { return nil }
        let fftN = beatFFTSize // 1024
        let halfN = fftN / 2   // 512
        let bins = halfN + 1   // 513
        let hop = beatHop      // 441
        let pad = halfN        // 512

        let padded = reflectPad(mono22k, pad: pad)
        guard padded.count >= fftN else { return nil }
        let frames = 1 + (padded.count - fftN) / hop
        guard frames > 0 else { return nil }

        let hann = periodicHannWindow(size: fftN)
        let fftSetup = vDSP_create_fftsetup(vDSP_Length(10), FFTRadix(kFFTRadix2))
        defer { if let fftSetup { vDSP_destroy_fftsetup(fftSetup) } }
        guard let fftSetup else { return nil }

        let melFilterBank = slaneyMelFilterBank(
            sampleRate: beatSampleRate,
            fftSize: fftN,
            nMels: beatMels,
            fMin: 30.0,
            fMax: 11_000.0
        )

        var realBuf = [Float](repeating: 0, count: halfN)
        var imagBuf = [Float](repeating: 0, count: halfN)
        var windowed = [Float](repeating: 0, count: fftN)
        var mags = [Float](repeating: 0, count: bins)
        let normFactor: Float = 1.0 / sqrt(Float(fftN))

        var out = [Float](repeating: 0, count: frames * beatMels)

        realBuf.withUnsafeMutableBufferPointer { realPtr in
            imagBuf.withUnsafeMutableBufferPointer { imagPtr in
                var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)

                melFilterBank.withUnsafeBufferPointer { bankPtr in
                    mags.withUnsafeMutableBufferPointer { magsPtr in
                        guard let bankBase = bankPtr.baseAddress, let magsBase = magsPtr.baseAddress else { return }

                        for f in 0..<frames {
                            let start = f * hop
                            for i in 0..<fftN {
                                windowed[i] = padded[start + i] * hann[i]
                            }

                            windowed.withUnsafeBufferPointer { wPtr in
                                wPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfN) { cPtr in
                                    vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(halfN))
                                }
                            }

                            vDSP_fft_zrip(fftSetup, &split, 1, vDSP_Length(10), FFTDirection(kFFTDirection_Forward))

                            // Recover exact DFT magnitude / sqrt(fftN)
                            magsBase[0] = abs(split.realp[0] * 0.5) * normFactor
                            magsBase[halfN] = abs(split.imagp[0] * 0.5) * normFactor
                            for k in 1..<halfN {
                                let re = split.realp[k] * 0.5
                                let im = split.imagp[k] * 0.5
                                magsBase[k] = hypot(re, im) * normFactor
                            }

                            let rowOffset = f * beatMels
                            for m in 0..<beatMels {
                                let filterOffset = m * bins
                                var dot: Float = 0
                                vDSP_dotpr(
                                    bankBase + filterOffset,
                                    1,
                                    magsBase,
                                    1,
                                    &dot,
                                    vDSP_Length(bins)
                                )
                                out[rowOffset + m] = log1p(1000.0 * max(dot, 1e-10))
                            }
                        }
                    }
                }
            }
        }

        return MelSpectrogramData(values: out, frames: frames, mels: beatMels)
    }

    /// Exact Open-Unmix stereo STFT front-end at 44,100 Hz, FFT 4096, hop 1024, bin-major layout `[2, 2049, frames]`.
    public nonisolated static func computeVocalSpectrogram(left44k: [Float], right44k: [Float]) -> VocalSpectrogramData? {
        guard left44k.count >= 128, left44k.count == right44k.count else { return nil }
        let fftN = vocalFFTSize // 4096
        let halfN = fftN / 2    // 2048
        let bins = vocalBins    // 2049
        let hop = vocalHop      // 1024
        let pad = halfN         // 2048

        let padL = reflectPad(left44k, pad: pad)
        let padR = reflectPad(right44k, pad: pad)
        guard padL.count >= fftN else { return nil }
        let frames = min(vocalFixedFrames, 1 + (padL.count - fftN) / hop)
        guard frames > 0 else { return nil }

        let hann = periodicHannWindow(size: fftN)
        let fftSetup = vDSP_create_fftsetup(vDSP_Length(12), FFTRadix(kFFTRadix2))
        defer { if let fftSetup { vDSP_destroy_fftsetup(fftSetup) } }
        guard let fftSetup else { return nil }

        var out = [Float](repeating: 0, count: 2 * bins * frames)
        var realBuf = [Float](repeating: 0, count: halfN)
        var imagBuf = [Float](repeating: 0, count: halfN)
        var windowed = [Float](repeating: 0, count: fftN)

        let channels = [padL, padR]
        realBuf.withUnsafeMutableBufferPointer { realPtr in
            imagBuf.withUnsafeMutableBufferPointer { imagPtr in
                var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)

                for c in 0..<2 {
                    let sig = channels[c]
                    for f in 0..<frames {
                        let start = f * hop
                        for i in 0..<fftN {
                            windowed[i] = sig[start + i] * hann[i]
                        }
                        windowed.withUnsafeBufferPointer { wPtr in
                            wPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfN) { cPtr in
                                vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(halfN))
                            }
                        }
                        vDSP_fft_zrip(fftSetup, &split, 1, vDSP_Length(12), FFTDirection(kFFTDirection_Forward))

                        out[(c * bins + 0) * frames + f] = abs(split.realp[0] * 0.5)
                        out[(c * bins + halfN) * frames + f] = abs(split.imagp[0] * 0.5)
                        for k in 1..<halfN {
                            out[(c * bins + k) * frames + f] = hypot(split.realp[k] * 0.5, split.imagp[k] * 0.5)
                        }
                    }
                }
            }
        }

        return VocalSpectrogramData(values: out, frames: frames, bins: bins)
    }

    // MARK: - Peak Picking & Tempo Estimation (BeatTracker.kt port)

    public nonisolated static func pickPeaks(logits: [Float], window: Int = 7) -> [Double] {
        guard !logits.isEmpty else { return [] }
        let half = window / 2
        var rawPeaks: [Int] = []
        for idx in logits.indices {
            if logits[idx] <= 0 { continue }
            var isMax = true
            let lo = max(0, idx - half)
            let hi = min(logits.count - 1, idx + half)
            for nb in lo...hi {
                if logits[nb] > logits[idx] {
                    isMax = false
                    break
                }
            }
            if isMax { rawPeaks.append(idx) }
        }

        var deduped: [Int] = []
        var i = 0
        while i < rawPeaks.count {
            var mean = Double(rawPeaks[i])
            var count = 1
            while i + 1 < rawPeaks.count && Double(rawPeaks[i + 1]) - mean <= 1.0 {
                i += 1
                count += 1
                mean += (Double(rawPeaks[i]) - mean) / Double(count)
            }
            deduped.append(Int(mean.rounded()))
            i += 1
        }

        return deduped.map { frame in
            guard frame > 0 && frame + 1 < logits.count else { return Double(frame) }
            let left = Double(logits[frame - 1])
            let center = Double(logits[frame])
            let right = Double(logits[frame + 1])
            let denom = left - 2.0 * center + right
            guard abs(denom) > 1e-9 else { return Double(frame) }
            let shift = min(0.5, max(-0.5, 0.5 * (left - right) / denom))
            return Double(frame) + shift
        }
    }

    public nonisolated static func tempoFromBeats(_ beats: [Double]) -> Double {
        guard beats.count >= 6 else { return 0 }
        let gaps = zip(beats, beats.dropFirst()).map { $1 - $0 }
        let sorted = gaps.sorted()
        let rough = sorted[sorted.count / 2]
        guard rough > 0 else { return 0 }
        let kept = gaps.filter { abs($0 - rough) <= rough * 0.2 }
        let refined = (kept.count >= 4 ? kept : gaps).sorted()
        let interval = refined[refined.count / 2]
        guard interval > 0 else { return 0 }
        var bpm = 60.0 / interval
        while bpm < 60.0 { bpm *= 2.0 }
        while bpm > 190.0 { bpm *= 0.5 }
        return (bpm >= 40.0 && bpm <= 220.0) ? bpm : 0
    }

    // MARK: - Full Track Decode + Inference

    private nonisolated static func runOfflineAnalysis(
        trackId: String,
        audioURL: URL,
        beatModelPath: String?,
        vocalModelPath: String?
    ) -> TrackAnalysis? {
        guard let mono22k = decodePCM(url: audioURL, sampleRate: beatSampleRate, channels: 1) else {
            return nil
        }
        let durationSec = Double(mono22k.left.count) / beatSampleRate
        guard durationSec > 5.0 else { return nil }

        guard let mel = computeMelSpectrogram(mono22k: mono22k.left) else { return nil }
        let fps = beatSampleRate / Double(beatHop) // 50 Hz

        var beats: [Double] = []
        var downbeats: [Double] = []
        var usedONNX = false

        #if canImport(OnnxRuntimeBindings)
        if let beatModelPath, FileManager.default.fileExists(atPath: beatModelPath),
           let onnxBeats = inferBeatModel(modelPath: beatModelPath, spectrogram: mel) {
            usedONNX = true
            beats = pickPeaks(logits: onnxBeats.beat).map { $0 / fps }
            let rawDown = pickPeaks(logits: onnxBeats.downbeat).map { $0 / fps }
            if !beats.isEmpty {
                var snapped: [Double] = []
                for db in rawDown {
                    if let nearest = beats.min(by: { abs($0 - db) < abs($1 - db) }),
                       !snapped.contains(where: { abs($0 - nearest) < 0.01 }) {
                        snapped.append(nearest)
                    }
                }
                downbeats = snapped.sorted()
            }
        }
        #endif

        // Native vDSP fallback peak picker if ONNX not yet downloaded
        if beats.count < 8 {
            let fallbackBeats = detectOnsetBeatsFromMel(mel, fps: fps)
            beats = fallbackBeats.beats
            downbeats = fallbackBeats.downbeats
        }

        let bpm = tempoFromBeats(beats)

        // Compute 2 Hz vocal activity (via Open-Unmix ONNX on tail+head or vDSP 300-3500 Hz ratio)
        let bins2Hz = max(1, Int((durationSec * 2.0).rounded(.up)))
        var vocalActivity = [Float](repeating: 0.35, count: bins2Hz)

        #if canImport(OnnxRuntimeBindings)
        if let vocalModelPath, FileManager.default.fileExists(atPath: vocalModelPath),
           let stereo44k = decodePCM(url: audioURL, sampleRate: vocalSampleRate, channels: 2) {
            if let vMask = inferVocalMaskTail(
                modelPath: vocalModelPath,
                left44k: stereo44k.left,
                right44k: stereo44k.right,
                durationSec: durationSec,
                bins2Hz: bins2Hz
            ) {
                vocalActivity = vMask
                usedONNX = true
            } else {
                vocalActivity = estimateVocalEnergyBand2Hz(mel: mel, durationSec: durationSec, bins2Hz: bins2Hz)
            }
        } else {
            vocalActivity = estimateVocalEnergyBand2Hz(mel: mel, durationSec: durationSec, bins2Hz: bins2Hz)
        }
        #else
        vocalActivity = estimateVocalEnergyBand2Hz(mel: mel, durationSec: durationSec, bins2Hz: bins2Hz)
        #endif

        let tailSafe = max(0, durationSec - 20.0)
        let headSafe = min(12.0, durationSec * 0.25)

        return TrackAnalysis(
            trackId: trackId,
            durationSec: durationSec,
            bpm: bpm,
            beats: beats,
            downbeats: downbeats,
            vocalActivity: vocalActivity,
            tailSafeStartSec: tailSafe,
            headSafeEndSec: headSafe,
            analyzedWithONNX: usedONNX
        )
    }

    #if canImport(OnnxRuntimeBindings)
    private nonisolated static func inferBeatModel(
        modelPath: String,
        spectrogram: MelSpectrogramData
    ) -> (beat: [Float], downbeat: [Float])? {
        guard let env = try? ORTEnv(loggingLevel: .warning),
              let opts = try? ORTSessionOptions() else { return nil }
        _ = try? opts.setIntraOpNumThreads(2)
        _ = try? opts.setGraphOptimizationLevel(.all)

        guard let session = try? ORTSession(env: env, modelPath: modelPath, sessionOptions: opts),
              let inputNames = try? session.inputNames(),
              let outputNames = try? session.outputNames(),
              let inName = inputNames.first,
              outputNames.count >= 2 else {
            return nil
        }

        let beatOutName = outputNames.first(where: {
            $0.localizedCaseInsensitiveContains("beat") && !$0.localizedCaseInsensitiveContains("down")
        }) ?? outputNames[0]
        let downOutName = outputNames.first(where: {
            $0.localizedCaseInsensitiveContains("down")
        }) ?? outputNames[1]

        var beatLogits = [Float](repeating: -10, count: spectrogram.frames)
        var downLogits = [Float](repeating: -10, count: spectrogram.frames)

        let stride = beatChunkFrames - 2 * beatBorderFrames
        var start = 0

        while start < spectrogram.frames {
            let length = min(beatChunkFrames, spectrogram.frames - start)
            if length <= 2 * beatBorderFrames && start > 0 { break }

            let slice = Array(spectrogram.values[(start * spectrogram.mels)..<((start + length) * spectrogram.mels)])
            let byteCount = slice.count * MemoryLayout<Float>.stride
            let mutData = NSMutableData(capacity: byteCount) ?? NSMutableData()
            slice.withUnsafeBytes { ptr in
                if let base = ptr.baseAddress {
                    mutData.append(base, length: byteCount)
                }
            }

            let shape: [NSNumber] = [1, NSNumber(value: length), NSNumber(value: spectrogram.mels)]
            guard let inTensor = try? ORTValue(tensorData: mutData, elementType: .float, shape: shape),
                  let outputs = try? session.run(
                    withInputs: [inName: inTensor],
                    outputNames: Set([beatOutName, downOutName]),
                    runOptions: nil
                  ),
                  let beatData = try? outputs[beatOutName]?.tensorData(),
                  let downData = try? outputs[downOutName]?.tensorData() else {
                return nil
            }

            let bCount = beatData.length / MemoryLayout<Float>.stride
            let dCount = downData.length / MemoryLayout<Float>.stride
            guard bCount >= length, dCount >= length else { return nil }

            let bPtr = beatData.bytes.assumingMemoryBound(to: Float.self)
            let dPtr = downData.bytes.assumingMemoryBound(to: Float.self)

            let keepFrom = start == 0 ? 0 : beatBorderFrames
            let keepTo = (start + length >= spectrogram.frames) ? length : (length - beatBorderFrames)
            for idx in keepFrom..<keepTo {
                let target = start + idx
                if target >= beatLogits.count { break }
                beatLogits[target] = bPtr[idx]
                downLogits[target] = dPtr[idx]
            }

            if start + length >= spectrogram.frames { break }
            start += stride
        }

        return (beatLogits, downLogits)
    }

    private nonisolated static func inferVocalMaskTail(
        modelPath: String,
        left44k: [Float],
        right44k: [Float],
        durationSec: Double,
        bins2Hz: Int
    ) -> [Float]? {
        // Analyze final 21.5s window with open-unmix [1, 2, 2049, 960]
        let windowSamples = min(left44k.count, Int(21.5 * vocalSampleRate))
        guard windowSamples >= 4096 else { return nil }
        let startIdx = left44k.count - windowSamples
        let tailStartSec = Double(startIdx) / vocalSampleRate

        let lSlice = Array(left44k[startIdx...])
        let rSlice = Array(right44k[startIdx...])
        guard let spec = computeVocalSpectrogram(left44k: lSlice, right44k: rSlice) else { return nil }

        guard let env = try? ORTEnv(loggingLevel: .warning),
              let opts = try? ORTSessionOptions() else { return nil }
        _ = try? opts.setIntraOpNumThreads(2)
        _ = try? opts.setGraphOptimizationLevel(.all)

        guard let session = try? ORTSession(env: env, modelPath: modelPath, sessionOptions: opts),
              let inName = (try? session.inputNames())?.first,
              let outName = (try? session.outputNames())?.first else {
            return nil
        }

        let totalFloats = 2 * vocalBins * vocalFixedFrames
        var mixPadded = [Float](repeating: 0, count: totalFloats)
        for c in 0..<2 {
            for b in 0..<vocalBins {
                let srcOffset = (c * vocalBins + b) * spec.frames
                let dstOffset = (c * vocalBins + b) * vocalFixedFrames
                for f in 0..<spec.frames {
                    mixPadded[dstOffset + f] = spec.values[srcOffset + f]
                }
            }
        }

        let mutData = NSMutableData(capacity: totalFloats * MemoryLayout<Float>.stride) ?? NSMutableData()
        mixPadded.withUnsafeBytes { ptr in
            if let base = ptr.baseAddress {
                mutData.append(base, length: totalFloats * MemoryLayout<Float>.stride)
            }
        }

        let shape: [NSNumber] = [1, 2, NSNumber(value: vocalBins), NSNumber(value: vocalFixedFrames)]
        guard let inTensor = try? ORTValue(tensorData: mutData, elementType: .float, shape: shape),
              let outputs = try? session.run(withInputs: [inName: inTensor], outputNames: [outName], runOptions: nil),
              let outData = try? outputs[outName]?.tensorData(),
              outData.length / MemoryLayout<Float>.stride >= totalFloats else {
            return nil
        }

        let outPtr = outData.bytes.assumingMemoryBound(to: Float.self)
        let lowBin = max(0, Int(floor(200.0 * Double(vocalFFTSize) / vocalSampleRate)))
        let highBin = min(vocalBins - 1, Int(ceil(4000.0 * Double(vocalFFTSize) / vocalSampleRate)))
        let frameRate = vocalSampleRate / Double(vocalHop)

        var result = [Float](repeating: 0.4, count: bins2Hz)
        var counts = [Int](repeating: 0, count: bins2Hz)
        var sums = [Float](repeating: 0, count: bins2Hz)

        for frame in 0..<spec.frames {
            var sumRatio: Double = 0
            var countRatio = 0
            for c in 0..<2 {
                for b in lowBin...highBin {
                    let index = (c * vocalBins + b) * vocalFixedFrames + frame
                    let mixVal = mixPadded[index]
                    guard mixVal > 1e-6 else { continue }
                    let ratio = min(1.0, max(0.0, Double(outPtr[index] / mixVal)))
                    sumRatio += ratio
                    countRatio += 1
                }
            }
            let val = countRatio > 0 ? Float(sumRatio / Double(countRatio)) : 0
            let sec = tailStartSec + Double(frame) / frameRate
            let bin = min(bins2Hz - 1, max(0, Int(sec * 2.0)))
            sums[bin] += val
            counts[bin] += 1
        }
        for b in 0..<bins2Hz where counts[b] > 0 {
            result[b] = sums[b] / Float(counts[b])
        }
        return result
    }
    #endif

    // MARK: - Pure vDSP Fallback Beat & Vocal Estimators

    private nonisolated static func detectOnsetBeatsFromMel(
        _ mel: MelSpectrogramData,
        fps: Double
    ) -> (beats: [Double], downbeats: [Double]) {
        guard mel.frames > 8 else { return ([], []) }
        var flux = [Float](repeating: 0, count: mel.frames)
        for f in 1..<mel.frames {
            var sum: Float = 0
            let curr = f * mel.mels
            let prev = (f - 1) * mel.mels
            for m in 0..<mel.mels {
                let d = mel.values[curr + m] - mel.values[prev + m]
                if d > 0 { sum += d }
            }
            flux[f] = sum / Float(mel.mels)
        }

        // Local mean adaptive threshold
        var logits = [Float](repeating: -1, count: mel.frames)
        for f in 0..<mel.frames {
            let lo = max(0, f - 15)
            let hi = min(mel.frames - 1, f + 15)
            var mean: Float = 0
            for k in lo...hi { mean += flux[k] }
            mean /= Float(hi - lo + 1)
            logits[f] = (flux[f] - mean * 1.35) * 4.0
        }

        let rawFrames = pickPeaks(logits: logits, window: 11)
        let beats = rawFrames.map { $0 / fps }
        let downbeats = stride(from: 0, to: beats.count, by: 4).map { beats[$0] }
        return (beats, downbeats)
    }

    private nonisolated static func estimateVocalEnergyBand2Hz(
        mel: MelSpectrogramData,
        durationSec: Double,
        bins2Hz: Int
    ) -> [Float] {
        // Midrange mel bins (~300 Hz to 3.4 kHz sit roughly in mel indices 18...78)
        let lo = min(18, mel.mels - 1)
        let hi = min(78, mel.mels - 1)
        var sums = [Float](repeating: 0, count: bins2Hz)
        var counts = [Int](repeating: 0, count: bins2Hz)
        let fps = beatSampleRate / Double(beatHop)

        for f in 0..<mel.frames {
            let base = f * mel.mels
            var vSum: Float = 0
            var totalSum: Float = 0
            for m in 0..<mel.mels {
                let val = mel.values[base + m]
                totalSum += val
                if m >= lo && m <= hi { vSum += val }
            }
            let ratio = totalSum > 1e-5 ? min(1.0, (vSum / totalSum) * 1.7) : 0
            let sec = Double(f) / fps
            let idx = min(bins2Hz - 1, max(0, Int(sec * 2.0)))
            sums[idx] += ratio
            counts[idx] += 1
        }
        return (0..<bins2Hz).map { i in
            counts[i] > 0 ? sums[i] / Float(counts[i]) : 0.35
        }
    }

    // MARK: - AVAssetReader PCM Decoder & Helpers

    private nonisolated static func decodePCM(
        url: URL,
        sampleRate: Double,
        channels: Int
    ) -> (left: [Float], right: [Float])? {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else {
            return nil
        }

        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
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

        var left: [Float] = []
        var right: [Float] = []
        let maxSamples = Int(sampleRate * 360.0) // cap at 6 min to keep memory bounded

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
            if channels == 1 {
                left.append(contentsOf: temp)
            } else {
                let frameCount = floatCount / 2
                left.reserveCapacity(left.count + frameCount)
                right.reserveCapacity(right.count + frameCount)
                for f in 0..<frameCount {
                    left.append(temp[f * 2])
                    right.append(temp[f * 2 + 1])
                }
            }
        }

        return left.isEmpty ? nil : (left, channels == 1 ? left : right)
    }

    private nonisolated static func reflectPad(_ signal: [Float], pad: Int) -> [Float] {
        guard !signal.isEmpty else { return [] }
        let n = signal.count
        var out = [Float](repeating: 0, count: n + 2 * pad)
        for i in 0..<pad {
            let leftIdx = reflectIndex(pad - i, count: n)
            out[i] = signal[leftIdx]
        }
        for i in 0..<n {
            out[pad + i] = signal[i]
        }
        for i in 0..<pad {
            let rightIdx = reflectIndex(n - 2 - i, count: n)
            out[pad + n + i] = signal[rightIdx]
        }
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

    private nonisolated static func slaneyMelFilterBank(
        sampleRate: Double,
        fftSize: Int,
        nMels: Int,
        fMin: Double,
        fMax: Double
    ) -> [Float] {
        let bins = fftSize / 2 + 1
        let melMin = hzToSlaneyMel(fMin)
        let melMax = hzToSlaneyMel(fMax)
        let melPoints = (0...(nMels + 1)).map { i in
            melMin + (melMax - melMin) * Double(i) / Double(nMels + 1)
        }
        let hzPoints = melPoints.map(slaneyMelToHz(_:))
        let binFreqs = (0..<bins).map { Double($0) * sampleRate / Double(fftSize) }

        var bank = [Float](repeating: 0, count: nMels * bins)
        for m in 0..<nMels {
            let fLeft = hzPoints[m]
            let fCenter = hzPoints[m + 1]
            let fRight = hzPoints[m + 2]
            let enorm = 2.0 / max(1e-9, fRight - fLeft)
            let row = m * bins
            for k in 0..<bins {
                let f = binFreqs[k]
                let lower = (f - fLeft) / max(1e-9, fCenter - fLeft)
                let upper = (fRight - f) / max(1e-9, fRight - fCenter)
                bank[row + k] = Float(max(0.0, min(lower, upper)) * enorm)
            }
        }
        return bank
    }

    private nonisolated static func hzToSlaneyMel(_ hz: Double) -> Double {
        let fSp = 200.0 / 3.0
        let minLogHz = 1000.0
        let minLogMel = minLogHz / fSp
        let logstep = log(6.4) / 27.0
        return hz >= minLogHz ? (minLogMel + log(hz / minLogHz) / logstep) : (hz / fSp)
    }

    private nonisolated static func slaneyMelToHz(_ mel: Double) -> Double {
        let fSp = 200.0 / 3.0
        let minLogHz = 1000.0
        let minLogMel = minLogHz / fSp
        let logstep = log(6.4) / 27.0
        return mel >= minLogMel ? (minLogHz * exp(logstep * (mel - minLogMel))) : (fSp * mel)
    }

    private func cacheFileURL(for trackId: String) -> URL {
        Self.cacheFileURL(in: analysisDirectory, trackId: trackId)
    }

    private nonisolated static func cacheFileURL(in dir: URL, trackId: String) -> URL {
        let safe = trackId.replacingOccurrences(
            of: "[^A-Za-z0-9._-]",
            with: "_",
            options: .regularExpression
        )
        return dir.appendingPathComponent("\(safe).json")
    }
}
