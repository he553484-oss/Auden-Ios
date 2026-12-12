// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Accelerate
import AVFoundation
import Foundation

public struct VocalEnvelope: Equatable, Sendable {
    public let frameRate: Double
    public let durationMs: Int64
    public let vocalEnergy: [Float]
    public let onsetStrength: [Float]

    public init(
        frameRate: Double = 50.0,
        durationMs: Int64,
        vocalEnergy: [Float],
        onsetStrength: [Float]
    ) {
        self.frameRate = frameRate
        self.durationMs = durationMs
        self.vocalEnergy = vocalEnergy
        self.onsetStrength = onsetStrength
    }

    public func frameIndex(forMs ms: Int64) -> Int {
        guard !vocalEnergy.isEmpty else { return 0 }
        let idx = Int((Double(max(0, ms)) / 1000.0) * frameRate)
        return min(vocalEnergy.count - 1, max(0, idx))
    }

    public func ms(forFrame frame: Int) -> Int64 {
        Int64((Double(max(0, frame)) / max(1.0, frameRate)) * 1000.0)
    }
}

/// On-device DSP audio aligner (300–3500 Hz vocal-band energy & spectral-flux onsets via Accelerate/vDSP)
/// that aligns plain unsynced lyrics to singing regions and snaps line-synced words onto vocal onsets.
public actor AudioLyricsAligner {
    public static let shared = AudioLyricsAligner()

    private static let sampleRate = 16_000.0
    private static let fftSize = 512
    private static let hop = 320 // 50 fps (20ms/frame)

    private var envelopeCache: [String: VocalEnvelope] = [:]

    public init() {}

    // MARK: - Async Entry Point

    public func align(
        result: LyricsResult,
        videoId: String,
        audioURL: URL
    ) async -> LyricsResult? {
        guard !result.isNativeWordSynced else { return nil }

        let envelope: VocalEnvelope?
        if let cached = envelopeCache[videoId] {
            envelope = cached
        } else {
            let trackAnalysis = await AutomixAnalyzer.shared.cachedAnalysis(for: videoId)
            let computed = await Task.detached(priority: .utility) {
                Self.extractVocalEnvelope(from: audioURL, vocalActivityMask: trackAnalysis?.vocalActivity)
            }.value
            if let computed {
                envelopeCache[videoId] = computed
            }
            envelope = computed
        }

        guard let envelope else { return nil }

        let baseLines = result.artifact?.lines ?? result.lines
        let isLineSynced = baseLines.contains { $0.timeMs > 0 }
        let alignedLines: [LyricLine]

        if isLineSynced {
            alignedLines = Self.alignLineWords(baseLines, envelope: envelope)
        } else {
            alignedLines = Self.alignPlainLyrics(baseLines, envelope: envelope)
        }

        guard !alignedLines.isEmpty else { return nil }
        return LyricsResult(
            source: result.source,
            lines: alignedLines.withInstrumentalGaps().indexedIds(),
            artifact: result.artifact,
            isNativeWordSynced: false,
            isAutoEstimated: true,
            isAudioAligned: true
        )
    }

    // MARK: - Pure Testable Alignment Algorithms

    /// Aligns plain (unsynced) lyrics to detected vocal islands and snaps starts to local vocal onsets.
    public nonisolated static func alignPlainLyrics(
        _ lines: [LyricLine],
        envelope: VocalEnvelope
    ) -> [LyricLine] {
        let singableIndices = lines.indices.filter { idx in
            let t = lines[idx].text.trimmingCharacters(in: .whitespacesAndNewlines)
            return !t.isEmpty && !isGeniusSectionHeader(t)
        }
        guard !singableIndices.isEmpty, envelope.durationMs >= 10_000, !envelope.vocalEnergy.isEmpty else {
            return lines.withEstimatedLineAndWordTimings(trackDurationMs: envelope.durationMs)
        }

        let islands = detectVocalIslands(in: envelope)
        let activeSpans: [(startMs: Int64, endMs: Int64)]
        if islands.isEmpty {
            let intro = min(Int64(10_000), Int64(Double(envelope.durationMs) * 0.08))
            let outro = min(Int64(10_000), Int64(Double(envelope.durationMs) * 0.07))
            activeSpans = [(intro, max(intro + 2_000, envelope.durationMs - outro))]
        } else {
            activeSpans = islands
        }

        let totalActiveMs = activeSpans.reduce(Int64(0)) { $0 + max(0, $1.endMs - $1.startMs) }
        guard totalActiveMs >= Int64(singableIndices.count * 400) else {
            return lines.withEstimatedLineAndWordTimings(trackDurationMs: envelope.durationMs)
        }

        let weights = singableIndices.map { idx -> Double in
            let tokens = lines[idx].text.split(whereSeparator: \.isWhitespace).map(String.init)
            let syl = tokens.reduce(0) { $0 + LyricsTimingSynthesizer.syllableCount(of: $1) }
            return Double(max(2, syl)) + 1.0
        }
        let totalW = max(1.0, weights.reduce(0, +))

        // Map cumulative active vocal milliseconds across the chain of vocal islands
        func activeMsToWallMs(_ targetActiveMs: Double) -> Int64 {
            var remaining = targetActiveMs
            for span in activeSpans {
                let len = Double(max(1, span.endMs - span.startMs))
                if remaining <= len {
                    return span.startMs + Int64(remaining.rounded())
                }
                remaining -= len
            }
            return activeSpans.last?.endMs ?? envelope.durationMs
        }

        var cursorActiveMs = 0.0
        var assigned: [Int: (start: Int64, end: Int64)] = [:]
        for (pos, idx) in singableIndices.enumerated() {
            let spanMs = (weights[pos] / totalW) * Double(totalActiveMs)
            let rawStart = activeMsToWallMs(cursorActiveMs)
            let minBound = (pos > 0 ? (assigned[singableIndices[pos - 1]]?.start ?? 0) + 350 : 0)
            let snappedStart = snapToOnset(
                aroundMs: rawStart,
                searchWindowMs: 280,
                minMs: minBound,
                maxMs: rawStart + 280,
                envelope: envelope
            )
            let rawEnd = activeMsToWallMs(cursorActiveMs + spanMs * 0.90)
            let endMs = max(snappedStart + 500, rawEnd)
            assigned[idx] = (snappedStart, endMs)
            cursorActiveMs += spanMs
        }

        var mapped: [LyricLine] = []
        mapped.reserveCapacity(singableIndices.count)
        for idx in lines.indices {
            let line = lines[idx]
            if let t = assigned[idx] {
                let refinedWords = alignWordsInWindow(
                    text: line.text,
                    startMs: t.start,
                    endMs: t.end,
                    envelope: envelope
                )
                mapped.append(
                    LyricLine(
                        id: idx,
                        timeMs: t.start,
                        text: line.text,
                        words: refinedWords,
                        sungUntilMs: refinedWords.last?.endMs ?? t.end,
                        alignment: line.alignment
                    )
                )
            } else if isGeniusSectionHeader(line.text),
                      let nextSingable = singableIndices.first(where: { $0 > idx }),
                      let nextT = assigned[nextSingable] {
                mapped.append(
                    LyricLine(
                        id: idx,
                        timeMs: max(0, nextT.start - 50),
                        text: line.text,
                        sungUntilMs: nextT.start,
                        alignment: line.alignment
                    )
                )
            }
        }
        return mapped
    }

    /// Snaps word-by-word boundaries inside line-synced lyrics onto detected vocal onsets & trims trailing silence.
    public nonisolated static func alignLineWords(
        _ lines: [LyricLine],
        envelope: VocalEnvelope
    ) -> [LyricLine] {
        guard !lines.isEmpty, !envelope.vocalEnergy.isEmpty else {
            return lines.withSynthesizedWordTimings()
        }

        var result: [LyricLine] = []
        result.reserveCapacity(lines.count)

        for idx in lines.indices {
            let line = lines[idx]
            guard line.timeMs > 0, !line.isGap, !isGeniusSectionHeader(line.text) else {
                result.append(line)
                continue
            }
            if !line.words.isEmpty && line.words.allSatisfy({ $0.endMs > $0.startMs }) {
                result.append(line)
                continue
            }

            let nextTimeMs = ((idx + 1)..<lines.count)
                .map { lines[$0] }
                .first { $0.timeMs > line.timeMs }?
                .timeMs

            let trimmedEnd = trimTrailingVocalSilence(
                startMs: line.timeMs,
                explicitEndMs: line.sungUntilMs,
                nextLineMs: nextTimeMs,
                text: line.text,
                envelope: envelope
            )
            let words = alignWordsInWindow(
                text: line.text,
                startMs: line.timeMs,
                endMs: trimmedEnd,
                envelope: envelope
            )

            var bgLine = line.background
            if let bg = line.background, bg.words.isEmpty, !bg.text.isEmpty {
                let bgStart = max(line.timeMs, words.last?.startMs ?? line.timeMs)
                let bgWords = alignWordsInWindow(
                    text: bg.text,
                    startMs: bgStart,
                    endMs: max(bgStart + 400, trimmedEnd),
                    envelope: envelope
                )
                bgLine = LyricLine(
                    id: bg.id,
                    timeMs: bg.timeMs,
                    text: bg.text,
                    words: bgWords,
                    sungUntilMs: bgWords.last?.endMs ?? trimmedEnd,
                    alignment: bg.alignment
                )
            }

            result.append(
                LyricLine(
                    id: line.id,
                    timeMs: line.timeMs,
                    text: line.text,
                    words: words,
                    sungUntilMs: words.last?.endMs ?? trimmedEnd,
                    background: bgLine,
                    alignment: line.alignment
                )
            )
        }
        return result
    }

    private nonisolated static func alignWordsInWindow(
        text: String,
        startMs: Int64,
        endMs: Int64,
        envelope: VocalEnvelope
    ) -> [LyricWord] {
        let baseline = LyricsTimingSynthesizer.synthesizeWords(
            text: text,
            startMs: startMs,
            sungUntilMs: endMs,
            nextLineTimeMs: nil
        )
        guard baseline.count >= 2 else { return baseline }

        var snappedStarts = baseline.map(\.startMs)
        let windowEnd = baseline.last?.endMs ?? endMs

        for i in 1..<baseline.count {
            let expected = baseline[i].startMs
            let prevBound = snappedStarts[i - 1] + 75
            let remainingMin = Int64(baseline.count - i) * 75
            let maxBound = max(prevBound, windowEnd - remainingMin)
            guard maxBound > prevBound else {
                snappedStarts[i] = prevBound
                continue
            }
            let snapped = snapToOnset(
                aroundMs: expected,
                searchWindowMs: 240,
                minMs: prevBound,
                maxMs: maxBound,
                envelope: envelope
            )
            snappedStarts[i] = snapped
        }

        var out: [LyricWord] = []
        out.reserveCapacity(baseline.count)
        for i in baseline.indices {
            let wStart = snappedStarts[i]
            let wEnd = (i + 1 < baseline.count)
                ? max(wStart + 70, snappedStarts[i + 1])
                : max(wStart + 80, windowEnd)
            let syls = LyricsTimingSynthesizer.buildWordSyllables(
                wordText: baseline[i].text,
                startMs: wStart,
                endMs: wEnd
            )
            out.append(LyricWord(startMs: wStart, endMs: wEnd, text: baseline[i].text, syllables: syls))
        }
        return out
    }

    private nonisolated static func trimTrailingVocalSilence(
        startMs: Int64,
        explicitEndMs: Int64?,
        nextLineMs: Int64?,
        text: String,
        envelope: VocalEnvelope
    ) -> Int64 {
        let syllables = text.split(whereSeparator: \.isWhitespace).reduce(0) {
            $0 + LyricsTimingSynthesizer.syllableCount(of: String($1))
        }
        let naturalMax = Int64(min(7_500, max(1_100, syllables * 320)))
        let ceiling: Int64
        if let explicitEndMs, explicitEndMs > startMs + 250 {
            ceiling = explicitEndMs
        } else if let nextLineMs, nextLineMs > startMs + 250 {
            ceiling = min(nextLineMs - 100, startMs + naturalMax)
        } else {
            ceiling = startMs + naturalMax
        }

        let fStart = envelope.frameIndex(forMs: startMs)
        let fEnd = envelope.frameIndex(forMs: ceiling)
        guard fEnd > fStart + 5 else { return ceiling }

        let noiseThreshold: Float = 0.14
        var lastVocalFrame = fStart + 5
        for f in stride(from: fEnd, through: fStart + 5, by: -1) {
            if envelope.vocalEnergy[f] >= noiseThreshold {
                lastVocalFrame = f
                break
            }
        }
        let detectedEnd = envelope.ms(forFrame: min(fEnd, lastVocalFrame + 4))
        return max(startMs + 500, min(ceiling, detectedEnd))
    }

    private nonisolated static func detectVocalIslands(in envelope: VocalEnvelope) -> [(startMs: Int64, endMs: Int64)] {
        let energy = envelope.vocalEnergy
        guard energy.count > 25 else { return [] }

        let activeThresh: Float = 0.16
        let minIslandFrames = Int(0.8 * envelope.frameRate)
        let mergeGapFrames = Int(1.2 * envelope.frameRate)

        var raw: [(start: Int, end: Int)] = []
        var curStart: Int?
        for i in energy.indices {
            if energy[i] >= activeThresh {
                if curStart == nil { curStart = i }
            } else if let s = curStart {
                raw.append((s, i))
                curStart = nil
            }
        }
        if let s = curStart {
            raw.append((s, energy.count - 1))
        }

        var merged: [(start: Int, end: Int)] = []
        for seg in raw {
            if let last = merged.last, seg.start - last.end <= mergeGapFrames {
                merged[merged.count - 1] = (last.start, seg.end)
            } else {
                merged.append(seg)
            }
        }
        return merged
            .filter { ($0.end - $0.start) >= minIslandFrames }
            .map { (envelope.ms(forFrame: $0.start), envelope.ms(forFrame: $0.end)) }
    }

    private nonisolated static func snapToOnset(
        aroundMs targetMs: Int64,
        searchWindowMs: Int64,
        minMs: Int64,
        maxMs: Int64,
        envelope: VocalEnvelope
    ) -> Int64 {
        let loMs = max(minMs, targetMs - searchWindowMs)
        let hiMs = min(maxMs, targetMs + searchWindowMs)
        guard hiMs > loMs, !envelope.onsetStrength.isEmpty else {
            return min(maxMs, max(minMs, targetMs))
        }

        let loFrame = envelope.frameIndex(forMs: loMs)
        let hiFrame = envelope.frameIndex(forMs: hiMs)
        guard hiFrame > loFrame else {
            return min(maxMs, max(minMs, targetMs))
        }

        var bestFrame = envelope.frameIndex(forMs: targetMs)
        var bestScore: Float = -1
        for f in loFrame...hiFrame {
            let onset = envelope.onsetStrength[f]
            let energy = envelope.vocalEnergy[f]
            let distSec = abs(Double(envelope.ms(forFrame: f) - targetMs)) / max(1.0, Double(searchWindowMs))
            // Prefer strong vocal onset near anchor without jumping wildly across silence
            let score = (onset * 0.72 + energy * 0.28) * Float(1.0 - 0.35 * distSec)
            if score > bestScore {
                bestScore = score
                bestFrame = f
            }
        }
        guard bestScore > 0.12 else {
            return min(maxMs, max(minMs, targetMs))
        }
        let snapped = envelope.ms(forFrame: bestFrame)
        return min(maxMs, max(minMs, snapped))
    }

    // MARK: - Accelerate/vDSP Feature Extraction

    private nonisolated static func extractVocalEnvelope(
        from audioURL: URL,
        vocalActivityMask: [Float]?
    ) -> VocalEnvelope? {
        let asset = AVURLAsset(url: audioURL)
        guard let track = asset.tracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else {
            return nil
        }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }

        var pcm: [Float] = []
        let capSamples = Int(sampleRate * 480.0)
        while reader.status == .reading, pcm.count < capSamples {
            guard let sb = output.copyNextSampleBuffer(),
                  let bb = CMSampleBufferGetDataBuffer(sb) else {
                break
            }
            let bytes = CMBlockBufferGetDataLength(bb)
            let count = bytes / MemoryLayout<Float>.stride
            var chunk = [Float](repeating: 0, count: count)
            chunk.withUnsafeMutableBytes { ptr in
                if let base = ptr.baseAddress {
                    CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: bytes, destination: base)
                }
            }
            pcm.append(contentsOf: chunk)
        }

        guard pcm.count > fftSize else { return nil }
        let frames = 1 + (pcm.count - fftSize) / hop
        guard frames > 4 else { return nil }

        let halfN = fftSize / 2
        let lowBin = max(1, Int(floor(300.0 * Double(fftSize) / sampleRate)))
        let highBin = min(halfN - 1, Int(ceil(3500.0 * Double(fftSize) / sampleRate)))

        let hann = (0..<fftSize).map { Float(0.5 - 0.5 * cos(2.0 * Double.pi * Double($0) / Double(fftSize))) }
        guard let setup = vDSP_create_fftsetup(vDSP_Length(9), FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(setup) }

        var realBuf = [Float](repeating: 0, count: halfN)
        var imagBuf = [Float](repeating: 0, count: halfN)
        var windowed = [Float](repeating: 0, count: fftSize)
        var prevMag = [Float](repeating: 0, count: halfN)

        var rawEnergy = [Float](repeating: 0, count: frames)
        var rawFlux = [Float](repeating: 0, count: frames)

        realBuf.withUnsafeMutableBufferPointer { realPtr in
            imagBuf.withUnsafeMutableBufferPointer { imagPtr in
                var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)

                for f in 0..<frames {
                    let start = f * hop
                    for i in 0..<fftSize {
                        windowed[i] = pcm[start + i] * hann[i]
                    }
                    windowed.withUnsafeBufferPointer { wPtr in
                        wPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfN) { cPtr in
                            vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(halfN))
                        }
                    }
                    vDSP_fft_zrip(setup, &split, 1, vDSP_Length(9), FFTDirection(kFFTDirection_Forward))

                    var bandEnergy: Float = 0
                    var bandFlux: Float = 0
                    for k in lowBin...highBin {
                        let mag = hypot(split.realp[k] * 0.5, split.imagp[k] * 0.5)
                        bandEnergy += mag * mag
                        let diff = mag - prevMag[k]
                        if diff > 0 { bandFlux += diff }
                        prevMag[k] = mag
                    }
                    rawEnergy[f] = sqrt(bandEnergy / Float(max(1, highBin - lowBin + 1)))
                    rawFlux[f] = bandFlux
                }
            }
        }

        // Normalize by 95th percentile so quiet and loud masters share [0, 1] dynamic range
        let normEnergy = percentileNormalize(rawEnergy, percentile: 0.95)
        var smoothedEnergy = movingAverage(normEnergy, radius: 3)
        let normFlux = percentileNormalize(rawFlux, percentile: 0.95)

        // Fuse with Open-Unmix ONNX vocal mask (2 Hz) when cached
        if let mask = vocalActivityMask, !mask.isEmpty {
            let fps = sampleRate / Double(hop)
            for f in smoothedEnergy.indices {
                let sec = Double(f) / fps
                let maskIdx = min(mask.count - 1, max(0, Int(sec * 2.0)))
                smoothedEnergy[f] = min(1.0, smoothedEnergy[f] * (0.65 + 0.70 * mask[maskIdx]))
            }
        }

        let durationMs = Int64((Double(pcm.count) / sampleRate) * 1000.0)
        return VocalEnvelope(
            frameRate: sampleRate / Double(hop),
            durationMs: durationMs,
            vocalEnergy: smoothedEnergy,
            onsetStrength: normFlux
        )
    }

    private nonisolated static func percentileNormalize(_ values: [Float], percentile: Double) -> [Float] {
        guard !values.isEmpty else { return [] }
        let sorted = values.sorted()
        let idx = min(sorted.count - 1, max(0, Int(Double(sorted.count - 1) * percentile)))
        let scale = max(1e-5, sorted[idx])
        return values.map { min(1.0, max(0.0, $0 / scale)) }
    }

    private nonisolated static func movingAverage(_ values: [Float], radius: Int) -> [Float] {
        guard !values.isEmpty else { return [] }
        var out = [Float](repeating: 0, count: values.count)
        for i in values.indices {
            let lo = max(0, i - radius)
            let hi = min(values.count - 1, i + radius)
            var sum: Float = 0
            for k in lo...hi { sum += values[k] }
            out[i] = sum / Float(hi - lo + 1)
        }
        return out
    }
}
