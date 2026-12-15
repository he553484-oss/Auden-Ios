// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Accelerate
import AVFoundation
import CoreMedia
import Foundation

public struct VocalEnvelope: Equatable, Sendable {
    public let frameRate: Double
    public let durationMs: Int64
    public let vocalEnergy: [Float]
    public let onsetStrength: [Float]
    public let vocalConfidence: [Float]
    public let adaptiveThreshold: Float

    public init(
        frameRate: Double = 50.0,
        durationMs: Int64,
        vocalEnergy: [Float],
        onsetStrength: [Float],
        vocalConfidence: [Float] = [],
        adaptiveThreshold: Float = 0.16
    ) {
        self.frameRate = frameRate
        self.durationMs = durationMs
        self.vocalEnergy = vocalEnergy
        self.onsetStrength = onsetStrength
        self.vocalConfidence = vocalConfidence
        self.adaptiveThreshold = adaptiveThreshold
    }

    public func frameIndex(forMs ms: Int64) -> Int {
        guard !vocalEnergy.isEmpty else { return 0 }
        let idx = Int((Double(max(0, ms)) / 1000.0) * frameRate)
        return min(vocalEnergy.count - 1, max(0, idx))
    }

    public func ms(forFrame frame: Int) -> Int64 {
        Int64((Double(max(0, frame)) / max(1.0, frameRate)) * 1000.0)
    }

    public func confidence(at frame: Int) -> Float {
        guard vocalConfidence.indices.contains(frame) else { return 1.0 }
        return vocalConfidence[frame]
    }
}

/// On-device DSP + Dynamic Programming audio lyrics aligner:
/// - Stereo Mid/Side center-vocal weighting (isolates centered vocals from wide instruments)
/// - Spectral flatness percussion rejection & vocal formant (750–2800 Hz) weighting via Accelerate/vDSP
/// - Log-compressed vocal spectral flux onsets + Open-Unmix ONNX fusion when available
/// - Adaptive hysteresis VAD & stanza-aware 2D DP plain-lyrics alignment
/// - Global monotonic Viterbi word-boundary alignment + energy-guided syllable timing
public actor AudioLyricsAligner {
    public static let shared = AudioLyricsAligner()

    private static let sampleRate = 16_000.0
    private static let fftSize = 512
    private static let fftLog2N = vDSP_Length(9)
    private static let hop = 320 // 50 fps (20ms/frame)
    private static let maxCachedEnvelopes = 24
    private static let maxStreamProbeBytes: Int64 = 12 * 1024 * 1024

    private var envelopeCache: [String: VocalEnvelope] = [:]
    private var cacheOrder: [String] = []

    public init() {}

    // MARK: - Async Entry Point

    public func align(
        result: LyricsResult,
        videoId: String,
        audioURL: URL?,
        stream: ResolvedStream? = nil
    ) async -> LyricsResult? {
        guard !result.isNativeWordSynced else { return nil }

        let envelope: VocalEnvelope?
        if let cached = envelopeCache[videoId] {
            envelope = cached
        } else {
            let trackAnalysis = await AutomixAnalyzer.shared.cachedAnalysis(for: videoId)
            let mask = trackAnalysis?.vocalActivity
            let computed: VocalEnvelope?
            if let audioURL {
                computed = await Task.detached(priority: .utility) {
                    Self.extractVocalEnvelope(from: audioURL, vocalActivityMask: mask)
                }.value
            } else if let stream, !stream.isHLS, stream.url.scheme?.hasPrefix("http") == true {
                computed = await Self.extractEnvelopeFromStream(stream, videoId: videoId, vocalActivityMask: mask)
            } else {
                computed = nil
            }
            if let computed {
                cacheEnvelope(computed, for: videoId)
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

    private func cacheEnvelope(_ env: VocalEnvelope, for videoId: String) {
        if envelopeCache[videoId] == nil {
            cacheOrder.append(videoId)
        }
        envelopeCache[videoId] = env
        while cacheOrder.count > Self.maxCachedEnvelopes {
            let evicted = cacheOrder.removeFirst()
            envelopeCache.removeValue(forKey: evicted)
        }
    }

    // MARK: - Stanza-Aware 2D DP Plain Lyrics Alignment

    /// Aligns plain (unsynced) lyrics to detected vocal islands via stanza-aware dynamic programming,
    /// snapping each line and word cleanly to vocal onsets.
    public nonisolated static func alignPlainLyrics(
        _ lines: [LyricLine],
        envelope: VocalEnvelope
    ) -> [LyricLine] {
        let singableIndices = lines.indices.filter { idx in
            let t = lines[idx].text.trimmingCharacters(in: .whitespacesAndNewlines)
            return !t.isEmpty && !isGeniusSectionHeader(t)
        }
        guard !singableIndices.isEmpty, envelope.durationMs >= 8_000, !envelope.vocalEnergy.isEmpty else {
            return lines.withEstimatedLineAndWordTimings(trackDurationMs: envelope.durationMs)
        }

        // Detect which singable line boundaries correspond to structural stanza breaks
        var stanzaBreakAfter = Set<Int>()
        for pos in 0..<(singableIndices.count - 1) {
            let rawA = singableIndices[pos]
            let rawB = singableIndices[pos + 1]
            if rawB > rawA + 1 {
                for mid in (rawA + 1)..<rawB {
                    let midTrim = lines[mid].text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if midTrim.isEmpty || isGeniusSectionHeader(midTrim) {
                        stanzaBreakAfter.insert(pos)
                        break
                    }
                }
            }
        }

        let rawIslands = detectVocalIslands(in: envelope)
        var activeIslands: [(startMs: Int64, endMs: Int64)]
        if rawIslands.isEmpty {
            let intro = min(Int64(8_000), Int64(Double(envelope.durationMs) * 0.08))
            let outro = min(Int64(8_000), Int64(Double(envelope.durationMs) * 0.07))
            activeIslands = [(intro, max(intro + 2_000, envelope.durationMs - outro))]
        } else {
            activeIslands = rawIslands
        }

        // Merge narrowest inter-island gaps when there are more islands than lines (or too many tiny islands)
        let maxIslands = min(singableIndices.count, 32)
        while activeIslands.count > maxIslands, activeIslands.count >= 2 {
            var bestGapIdx = 0
            var minGap = Int64.max
            for j in 0..<(activeIslands.count - 1) {
                let gap = activeIslands[j + 1].startMs - activeIslands[j].endMs
                if gap < minGap {
                    minGap = gap
                    bestGapIdx = j
                }
            }
            let merged = (activeIslands[bestGapIdx].startMs, activeIslands[bestGapIdx + 1].endMs)
            activeIslands.replaceSubrange(bestGapIdx...(bestGapIdx + 1), with: [merged])
        }

        let totalActiveMs = activeIslands.reduce(Int64(0)) { $0 + max(0, $1.endMs - $1.startMs) }
        guard totalActiveMs >= Int64(singableIndices.count * 350) else {
            return lines.withEstimatedLineAndWordTimings(trackDurationMs: envelope.durationMs)
        }

        let weights = singableIndices.map { idx -> Double in
            let tokens = lines[idx].text.split(whereSeparator: \.isWhitespace).map(String.init)
            let syl = tokens.reduce(0) { $0 + LyricsTimingSynthesizer.syllableCount(of: $1) }
            let punctBonus: Double = tokens.last.flatMap {
                [",", ".", "!", "?", "…"].contains(String($0.suffix(1))) ? 0.45 : nil
            } ?? 0.0
            return Double(max(2, syl)) + 1.0 + punctBonus
        }

        let islandBoundaries = dpAssignLinesToIslands(
            weights: weights,
            stanzaBreakAfter: stanzaBreakAfter,
            islands: activeIslands
        )

        var assigned: [Int: (start: Int64, end: Int64)] = [:]
        for (islandIdx, island) in activeIslands.enumerated() {
            let lineLo = islandBoundaries[islandIdx]
            let lineHi = islandBoundaries[islandIdx + 1]
            guard lineHi > lineLo else { continue }
            assignLinesInsideIsland(
                singableIndices: singableIndices,
                lineRange: lineLo..<lineHi,
                weights: weights,
                island: island,
                envelope: envelope,
                assigned: &assigned
            )
        }

        var mapped: [LyricLine] = []
        mapped.reserveCapacity(singableIndices.count)
        for idx in lines.indices {
            let line = lines[idx]
            if let t = assigned[idx] {
                let trimmedEnd = trimTrailingVocalSilence(
                    startMs: t.start,
                    explicitEndMs: t.end,
                    nextLineMs: nil,
                    text: line.text,
                    envelope: envelope
                )
                let refinedWords = alignWordsInWindow(
                    text: line.text,
                    startMs: t.start,
                    endMs: trimmedEnd,
                    envelope: envelope
                )
                mapped.append(
                    LyricLine(
                        id: idx,
                        timeMs: t.start,
                        text: line.text,
                        words: refinedWords,
                        sungUntilMs: refinedWords.last?.endMs ?? trimmedEnd,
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

    private nonisolated static func dpAssignLinesToIslands(
        weights: [Double],
        stanzaBreakAfter: Set<Int>,
        islands: [(startMs: Int64, endMs: Int64)]
    ) -> [Int] {
        let n = weights.count
        let m = islands.count
        guard m > 1, n >= m else { return [0, n] }

        var prefW = [Double](repeating: 0, count: n + 1)
        for i in 0..<n { prefW[i + 1] = prefW[i] + weights[i] }
        let totalW = max(1.0, prefW[n])

        var prefDur = [Double](repeating: 0, count: m + 1)
        for j in 0..<m {
            prefDur[j + 1] = prefDur[j] + Double(max(400, islands[j].endMs - islands[j].startMs)) / 1000.0
        }
        let totalDurSec = max(1.0, prefDur[m])
        let globalRate = totalW / totalDurSec

        let inf = 1e9
        var dp = Array(repeating: Array(repeating: inf, count: n + 1), count: m + 1)
        var back = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        dp[0][0] = 0

        for j in 1...m {
            let islandDurSec = Double(max(400, islands[j - 1].endMs - islands[j - 1].startMs)) / 1000.0
            let expectedSliceW = max(1.0, globalRate * islandDurSec)
            let cumDurFrac = prefDur[j] / totalDurSec
            let gapFromPrevMs = j >= 2 ? (islands[j - 1].startMs - islands[j - 2].endMs) : 0

            let minEnd = j
            let maxEnd = n - (m - j)
            guard minEnd <= maxEnd else { continue }

            for endI in minEnd...maxEnd {
                let minPrev = j - 1
                let maxPrev = endI - 1
                var bestCost = inf
                var bestPrev = minPrev

                for prevI in minPrev...maxPrev {
                    let prevCost = dp[j - 1][prevI]
                    if prevCost >= inf * 0.5 { continue }

                    let sliceW = max(1.0, prefW[endI] - prefW[prevI])
                    let rateRatio = sliceW / expectedSliceW
                    let rateCost = abs(log(max(0.2, rateRatio))) * (1.1 + 0.35 * min(5.0, islandDurSec))
                    let driftCost = 3.2 * abs((prefW[endI] / totalW) - cumDurFrac)

                    var stanzaReward = 0.0
                    if j >= 2 && gapFromPrevMs >= 1_400 {
                        if stanzaBreakAfter.contains(prevI - 1) {
                            stanzaReward = -1.8
                        } else if !stanzaBreakAfter.isEmpty {
                            stanzaReward = 0.45
                        }
                    }

                    let candidate = prevCost + rateCost + driftCost + stanzaReward
                    if candidate < bestCost {
                        bestCost = candidate
                        bestPrev = prevI
                    }
                }
                dp[j][endI] = bestCost
                back[j][endI] = bestPrev
            }
        }

        var boundaries = Array(repeating: 0, count: m + 1)
        boundaries[m] = n
        var cursor = n
        for j in stride(from: m, through: 1, by: -1) {
            let p = back[j][cursor]
            boundaries[j - 1] = p
            cursor = p
        }
        return boundaries
    }

    private nonisolated static func assignLinesInsideIsland(
        singableIndices: [Int],
        lineRange: Range<Int>,
        weights: [Double],
        island: (startMs: Int64, endMs: Int64),
        envelope: VocalEnvelope,
        assigned: inout [Int: (start: Int64, end: Int64)]
    ) {
        let count = lineRange.count
        let islandSpan = max(Int64(count * 450), island.endMs - island.startMs)
        let sliceTotalW = max(1.0, weights[lineRange].reduce(0, +))

        var cursorW = 0.0
        for pos in lineRange {
            let lineIdx = singableIndices[pos]
            let prevStart = pos > 0 ? (assigned[singableIndices[pos - 1]]?.start ?? 0) : 0
            let minBound = pos > 0 ? prevStart + 360 : island.startMs - 140
            let expectedStart = island.startMs + Int64(((cursorW / sliceTotalW) * Double(islandSpan)).rounded())
            let maxBound = max(minBound, island.endMs - Int64((lineRange.upperBound - pos) * 380))

            let snappedStart: Int64
            if pos == lineRange.lowerBound {
                // First line in island locks onto the vocal entrance onset
                snappedStart = snapToOnset(
                    aroundMs: island.startMs + 40,
                    searchWindowMs: 220,
                    minMs: max(minBound, island.startMs - 120),
                    maxMs: min(maxBound, island.startMs + 280),
                    envelope: envelope
                )
            } else {
                snappedStart = snapToOnset(
                    aroundMs: expectedStart,
                    searchWindowMs: 340,
                    minMs: max(minBound, expectedStart - 340),
                    maxMs: min(maxBound, expectedStart + 340),
                    envelope: envelope
                )
            }

            let nextExpected = island.startMs + Int64((((cursorW + weights[pos]) / sliceTotalW) * Double(islandSpan)).rounded())
            let rawEnd = max(snappedStart + 480, min(island.endMs, nextExpected - 70))
            assigned[lineIdx] = (snappedStart, rawEnd)
            cursorW += weights[pos]
        }
    }

    // MARK: - Monotonic Viterbi DP Word-Boundary Alignment

    /// Aligns word boundaries inside line-synced lyrics via global monotonic DP over onset + breath valleys.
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
        guard !baseline.isEmpty else { return baseline }

        let windowEnd = baseline.last?.endMs ?? endMs
        if baseline.count == 1 {
            let syls = buildEnergyGuidedSyllables(
                wordText: baseline[0].text,
                startMs: baseline[0].startMs,
                endMs: max(baseline[0].startMs + 80, windowEnd),
                envelope: envelope
            )
            return [LyricWord(startMs: baseline[0].startMs, endMs: max(baseline[0].startMs + 80, windowEnd), text: baseline[0].text, syllables: syls)]
        }

        let k = baseline.count
        let searchRadiusMs: Int64 = 420
        let minWordDurMs: Int64 = 75

        // Build discrete candidate frames (20ms step) for word starts 0..<k
        var candidates = Array(repeating: [Int](), count: k)
        candidates[0] = [envelope.frameIndex(forMs: baseline[0].startMs)]

        for i in 1..<k {
            let expected = baseline[i].startMs
            let minMs = max(baseline[0].startMs + Int64(i) * minWordDurMs, expected - searchRadiusMs)
            let maxMs = min(windowEnd - Int64(k - i) * minWordDurMs, expected + searchRadiusMs)
            let loFrame = envelope.frameIndex(forMs: minMs)
            let hiFrame = envelope.frameIndex(forMs: max(minMs, maxMs))
            var list: [Int] = []
            list.reserveCapacity(max(1, hiFrame - loFrame + 1))
            if hiFrame >= loFrame {
                for f in loFrame...hiFrame {
                    list.append(f)
                }
            } else {
                list.append(envelope.frameIndex(forMs: expected))
            }
            candidates[i] = list
        }

        // Precompute unary onset + energy-rise scores for each candidate
        var unary = Array(repeating: [Double](), count: k)
        unary[0] = [0.0]
        for i in 1..<k {
            let expected = baseline[i].startMs
            unary[i] = candidates[i].map { f in
                let msF = envelope.ms(forFrame: f)
                let prev2 = max(0, f - 2)
                let energyRise = max(0, envelope.vocalEnergy[f] - envelope.vocalEnergy[prev2])
                let onset = envelope.onsetStrength[f]
                let conf = envelope.confidence(at: f)
                let distNorm = Double(abs(msF - expected)) / Double(searchRadiusMs)
                let acoustic = Double(onset) * 0.60 + Double(energyRise) * 0.25 + Double(conf) * 0.15
                return acoustic - 0.34 * distNorm
            }
        }

        // Monotonic Viterbi forward pass maximizing total onset + cadence + breath-valley alignment
        let negInf = -1e9
        var dp = unary
        var back = candidates.map { Array(repeating: 0, count: $0.count) }

        for i in 1..<k {
            let expectedDurMs = max(80.0, Double(baseline[i].startMs - baseline[i - 1].startMs))
            for cIdx in candidates[i].indices {
                let fCurr = candidates[i][cIdx]
                let msCurr = (i == 0) ? baseline[0].startMs : envelope.ms(forFrame: fCurr)

                var bestScore = negInf
                var bestPrevIdx = 0

                for pIdx in candidates[i - 1].indices {
                    let prevDp = dp[i - 1][pIdx]
                    if prevDp <= negInf * 0.5 { continue }

                    let fPrev = candidates[i - 1][pIdx]
                    let msPrev = (i == 1) ? baseline[0].startMs : envelope.ms(forFrame: fPrev)
                    let durMs = msCurr - msPrev
                    guard durMs >= minWordDurMs else { continue }

                    let ratio = Double(durMs) / expectedDurMs
                    let ratioDev = ratio - 1.0
                    var transition = -0.22 * ratioDev * ratioDev
                    if ratio < 0.45 || ratio > 2.25 {
                        transition -= 0.65 * abs(ratioDev)
                    }

                    // Bonus if a breath dip occurs right before fCurr
                    if fCurr >= fPrev + 3 && fCurr - 1 < envelope.vocalEnergy.count {
                        let preDip = min(envelope.vocalEnergy[fCurr - 1], envelope.vocalEnergy[max(0, fCurr - 2)])
                        if preDip < envelope.vocalEnergy[fCurr] * 0.72 {
                            transition += 0.16
                        }
                    }

                    let candidateScore = prevDp + unary[i][cIdx] + transition
                    if candidateScore > bestScore {
                        bestScore = candidateScore
                        bestPrevIdx = pIdx
                    }
                }

                dp[i][cIdx] = bestScore
                back[i][cIdx] = bestPrevIdx
            }
        }

        // Backtrack optimal boundaries; fall back gracefully to baseline if path invalid
        var snappedStarts = baseline.map(\.startMs)
        var bestFinalIdx = 0
        var bestFinalScore = negInf
        for cIdx in dp[k - 1].indices where dp[k - 1][cIdx] > bestFinalScore {
            bestFinalScore = dp[k - 1][cIdx]
            bestFinalIdx = cIdx
        }

        if bestFinalScore > negInf * 0.5 {
            var curIdx = bestFinalIdx
            for i in stride(from: k - 1, through: 1, by: -1) {
                let f = candidates[i][curIdx]
                snappedStarts[i] = envelope.ms(forFrame: f)
                curIdx = back[i][curIdx]
            }
            // Enforce strict monotonic clearance
            for i in 1..<k {
                let floorMs = snappedStarts[i - 1] + minWordDurMs
                let ceilMs = windowEnd - Int64(k - i) * minWordDurMs
                snappedStarts[i] = min(max(snappedStarts[i], floorMs), max(floorMs, ceilMs))
            }
        }

        var out: [LyricWord] = []
        out.reserveCapacity(k)
        for i in baseline.indices {
            let wStart = snappedStarts[i]
            let wEnd = (i + 1 < k)
                ? max(wStart + 70, snappedStarts[i + 1])
                : max(wStart + 80, windowEnd)
            let syls = buildEnergyGuidedSyllables(
                wordText: baseline[i].text,
                startMs: wStart,
                endMs: wEnd,
                envelope: envelope
            )
            out.append(LyricWord(startMs: wStart, endMs: wEnd, text: baseline[i].text, syllables: syls))
        }
        return out
    }

    private nonisolated static func buildEnergyGuidedSyllables(
        wordText: String,
        startMs: Int64,
        endMs: Int64,
        envelope: VocalEnvelope
    ) -> [LyricSyllable] {
        let base = LyricsTimingSynthesizer.buildWordSyllables(wordText: wordText, startMs: startMs, endMs: endMs)
        guard base.count >= 2, endMs - startMs >= 260, !envelope.vocalEnergy.isEmpty else {
            return base
        }

        var blendedWeights: [Double] = []
        blendedWeights.reserveCapacity(base.count)
        let totalDur = Double(max(1, endMs - startMs))

        for syl in base {
            let lingW = max(0.05, Double(syl.endMs - syl.startMs) / totalDur)
            let f0 = envelope.frameIndex(forMs: syl.startMs)
            let f1 = max(f0, envelope.frameIndex(forMs: syl.endMs))
            var sumE: Float = 0
            for f in f0...f1 { sumE += envelope.vocalEnergy[f] }
            let meanE = Double(sumE / Float(f1 - f0 + 1))
            let acousticW = max(0.15, meanE + 0.18)
            blendedWeights.append(0.58 * lingW + 0.42 * (acousticW * lingW * 2.2))
        }

        let normSum = max(0.001, blendedWeights.reduce(0, +))
        var cursor = Double(startMs)
        var adjusted: [LyricSyllable] = []
        adjusted.reserveCapacity(base.count)
        for idx in base.indices {
            let share = (blendedWeights[idx] / normSum) * totalDur
            let sMs = Int64(cursor.rounded())
            let eMs = (idx == base.count - 1) ? endMs : max(sMs + 22, Int64((cursor + share).rounded()))
            adjusted.append(
                LyricSyllable(
                    startMs: sMs,
                    endMs: eMs,
                    startChar: base[idx].startChar,
                    endChar: base[idx].endChar
                )
            )
            cursor += share
        }
        return LyricSyllable.normalized(adjusted, length: wordText.count)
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
        let naturalMax = Int64(min(8_000, max(1_100, syllables * 340)))
        let ceiling: Int64
        if let explicitEndMs, explicitEndMs > startMs + 250 {
            ceiling = explicitEndMs
        } else if let nextLineMs, nextLineMs > startMs + 250 {
            ceiling = min(nextLineMs - 90, startMs + naturalMax)
        } else {
            ceiling = startMs + naturalMax
        }

        let fStart = envelope.frameIndex(forMs: startMs)
        let fEnd = envelope.frameIndex(forMs: ceiling)
        guard fEnd > fStart + 5 else { return ceiling }

        let sustainFloor = max(Float(0.10), envelope.adaptiveThreshold * 0.72)
        var lastVocalFrame = fStart + 5
        for f in stride(from: fEnd, through: fStart + 5, by: -1) {
            if envelope.vocalEnergy[f] >= sustainFloor {
                lastVocalFrame = f
                break
            }
        }
        // Preserve +4 frames (~80ms) hangover for vibrato/breath decay
        let detectedEnd = envelope.ms(forFrame: min(fEnd, lastVocalFrame + 4))
        return max(startMs + 480, min(ceiling, detectedEnd))
    }

    /// Dual-threshold hysteresis voice activity detector detecting singing regions across the track.
    private nonisolated static func detectVocalIslands(in envelope: VocalEnvelope) -> [(startMs: Int64, endMs: Int64)] {
        let energy = envelope.vocalEnergy
        guard energy.count > 20 else { return [] }

        let enterThresh = max(Float(0.12), envelope.adaptiveThreshold)
        let exitThresh = enterThresh * 0.62
        let minIslandFrames = Int(0.55 * envelope.frameRate)
        let mergeGapFrames = Int(0.65 * envelope.frameRate)

        var raw: [(start: Int, end: Int)] = []
        var activeStart: Int?
        for i in energy.indices {
            if activeStart == nil {
                if energy[i] >= enterThresh {
                    activeStart = max(0, i - 1)
                }
            } else if energy[i] < exitThresh {
                raw.append((activeStart!, i))
                activeStart = nil
            }
        }
        if let s = activeStart {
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
            let conf = envelope.confidence(at: f)
            let distSec = abs(Double(envelope.ms(forFrame: f) - targetMs)) / max(1.0, Double(searchWindowMs))
            let score = (onset * 0.62 + energy * 0.24 + conf * 0.14) * Float(1.0 - 0.35 * distSec)
            if score > bestScore {
                bestScore = score
                bestFrame = f
            }
        }
        guard bestScore > 0.10 else {
            return min(maxMs, max(minMs, targetMs))
        }
        let snapped = envelope.ms(forFrame: bestFrame)
        return min(maxMs, max(minMs, snapped))
    }

    // MARK: - Stream Download & Audio Extraction

    private static func extractEnvelopeFromStream(
        _ stream: ResolvedStream,
        videoId: String,
        vocalActivityMask: [Float]?
    ) async -> VocalEnvelope? {
        let partURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("auden-lyrics-\(videoId)-\(UUID().uuidString).part")
        let exportURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("auden-lyrics-\(videoId)-\(UUID().uuidString).m4a")
        defer {
            try? FileManager.default.removeItem(at: partURL)
            try? FileManager.default.removeItem(at: exportURL)
        }

        do {
            FileManager.default.createFile(atPath: partURL.path, contents: nil)
            let handle = try FileHandle(forWritingTo: partURL)
            defer { try? handle.close() }

            let totalBytes = stream.contentLength ?? StreamResolver.extractClen(from: stream.url) ?? 0
            let byteLimit = totalBytes > 0 ? min(totalBytes, maxStreamProbeBytes) : maxStreamProbeBytes
            var offset: Int64 = 0

            while offset < byteLimit {
                try Task.checkCancellation()
                let chunkSize = max(Int64(64 * 1024), StreamResolver.recommendedChunkBytes(for: stream.url))
                let endByte = min(byteLimit - 1, offset + chunkSize - 1)
                let requestedCount = Int(endByte - offset + 1)

                var req = URLRequest(url: stream.url)
                for (k, v) in stream.headers { req.setValue(v, forHTTPHeaderField: k) }
                req.setValue("bytes=\(offset)-\(endByte)", forHTTPHeaderField: "Range")

                let (data, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard (code == 200 || code == 206), !data.isEmpty else { break }

                try handle.write(contentsOf: data)
                offset += Int64(data.count)
                if code == 200 { break }
                if totalBytes <= 0 && data.count < requestedCount { break }
            }

            try handle.synchronize()
            _ = try? Mp4FragmentRemuxer.remuxFileInPlace(at: partURL)

            let extracted = await Task.detached(priority: .utility) {
                Self.extractVocalEnvelope(from: partURL, vocalActivityMask: vocalActivityMask)
            }.value
            if let extracted {
                return extracted
            }

            // Last-resort AVAssetExportSession container repair if moof table was partial
            try? await Mp4MediaTagger.exportToM4a(sourceURL: partURL, destinationURL: exportURL)
            return await Task.detached(priority: .utility) {
                Self.extractVocalEnvelope(from: exportURL, vocalActivityMask: vocalActivityMask)
            }.value
        } catch {
            return nil
        }
    }

    // MARK: - Accelerate/vDSP Feature Extraction (Stereo Mid/Side + Formant + Flatness)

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
            AVNumberOfChannelsKey: 2,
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

        var mid: [Float] = []
        var side: [Float] = []
        var sawStereo = false
        let capSamples = Int(sampleRate * 600.0)

        while reader.status == .reading, mid.count < capSamples {
            guard let sb = output.copyNextSampleBuffer(),
                  let bb = CMSampleBufferGetDataBuffer(sb) else {
                break
            }
            let channels: Int = {
                guard let fmt = CMSampleBufferGetFormatDescription(sb),
                      let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fmt) else {
                    return 2
                }
                return max(1, Int(asbd.pointee.mChannelsPerFrame))
            }()

            let bytes = CMBlockBufferGetDataLength(bb)
            let floatCount = bytes / MemoryLayout<Float>.stride
            guard floatCount > 0 else { continue }
            var interleaved = [Float](repeating: 0, count: floatCount)
            interleaved.withUnsafeMutableBytes { ptr in
                if let base = ptr.baseAddress {
                    CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: bytes, destination: base)
                }
            }

            if channels >= 2 {
                sawStereo = true
                let framesInChunk = floatCount / channels
                mid.reserveCapacity(mid.count + framesInChunk)
                side.reserveCapacity(side.count + framesInChunk)
                for i in 0..<framesInChunk {
                    let l = interleaved[i * channels]
                    let r = interleaved[i * channels + 1]
                    mid.append(0.5 * (l + r))
                    side.append(0.5 * (l - r))
                }
            } else {
                mid.append(contentsOf: interleaved)
                if sawStereo {
                    side.append(contentsOf: repeatElement(0, count: interleaved.count))
                }
            }
        }

        let peak = mid.map { abs($0) }.max() ?? 0
        guard peak > 1e-5 else { return nil }
        return computeEnvelopeFromPCM(
            mid: mid,
            side: sawStereo && side.count == mid.count ? side : nil,
            vocalActivityMask: vocalActivityMask
        )
    }

    /// Pure testable DSP kernel: extracts Mid/Side-weighted vocal energy, spectral-flatness drum rejection,
    /// log spectral flux onsets, and adaptive VAD threshold.
    public nonisolated static func computeEnvelopeFromPCM(
        mid: [Float],
        side: [Float]? = nil,
        vocalActivityMask: [Float]? = nil
    ) -> VocalEnvelope? {
        guard mid.count > fftSize else { return nil }
        let frames = 1 + (mid.count - fftSize) / hop
        guard frames > 4 else { return nil }

        let halfN = fftSize / 2
        let lowBin = max(2, Int(floor(300.0 * Double(fftSize) / sampleRate)))
        let highBin = min(halfN - 1, Int(ceil(3500.0 * Double(fftSize) / sampleRate)))
        let presLow = max(lowBin, Int(floor(750.0 * Double(fftSize) / sampleRate)))
        let presHigh = min(highBin, Int(ceil(2800.0 * Double(fftSize) / sampleRate)))
        let bassHigh = max(2, lowBin - 1)
        let hasStereoSide = (side?.count ?? 0) >= mid.count

        let hann = (0..<fftSize).map { Float(0.5 - 0.5 * cos(2.0 * Double.pi * Double($0) / Double(fftSize))) }
        guard let setup = vDSP_create_fftsetup(fftLog2N, FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(setup) }

        var realBuf = [Float](repeating: 0, count: halfN)
        var imagBuf = [Float](repeating: 0, count: halfN)
        var sideRealBuf = [Float](repeating: 0, count: halfN)
        var sideImagBuf = [Float](repeating: 0, count: halfN)
        var windowedMid = [Float](repeating: 0, count: fftSize)
        var windowedSide = [Float](repeating: 0, count: fftSize)
        var prevLogMag = [Float](repeating: 0, count: halfN)

        var rawEnergy = [Float](repeating: 0, count: frames)
        var rawFlux = [Float](repeating: 0, count: frames)
        var rawConfidence = [Float](repeating: 0, count: frames)
        let vocalBinCount = Float(max(1, highBin - lowBin + 1))

        realBuf.withUnsafeMutableBufferPointer { rPtr in
            imagBuf.withUnsafeMutableBufferPointer { iPtr in
                sideRealBuf.withUnsafeMutableBufferPointer { srPtr in
                    sideImagBuf.withUnsafeMutableBufferPointer { siPtr in
                        var midSplit = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                        var sideSplit = DSPSplitComplex(realp: srPtr.baseAddress!, imagp: siPtr.baseAddress!)

                        for f in 0..<frames {
                            let start = f * hop
                            for i in 0..<fftSize {
                                windowedMid[i] = mid[start + i] * hann[i]
                            }
                            windowedMid.withUnsafeBufferPointer { wPtr in
                                wPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfN) { cPtr in
                                    vDSP_ctoz(cPtr, 2, &midSplit, 1, vDSP_Length(halfN))
                                }
                            }
                            vDSP_fft_zrip(setup, &midSplit, 1, fftLog2N, FFTDirection(kFFTDirection_Forward))

                            if hasStereoSide, let side {
                                for i in 0..<fftSize {
                                    windowedSide[i] = side[start + i] * hann[i]
                                }
                                windowedSide.withUnsafeBufferPointer { wsPtr in
                                    wsPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfN) { cPtr in
                                        vDSP_ctoz(cPtr, 2, &sideSplit, 1, vDSP_Length(halfN))
                                    }
                                }
                                vDSP_fft_zrip(setup, &sideSplit, 1, fftLog2N, FFTDirection(kFFTDirection_Forward))
                            }

                            var bassEnergy: Float = 0
                            for k in 2...bassHigh {
                                let mag = hypot(midSplit.realp[k] * 0.5, midSplit.imagp[k] * 0.5)
                                bassEnergy += mag * mag
                            }

                            var bandEnergy: Float = 0
                            var sideBandEnergy: Float = 0
                            var presEnergy: Float = 0
                            var logPowerSum: Float = 0
                            var bandFlux: Float = 0

                            for k in lowBin...highBin {
                                let mag = hypot(midSplit.realp[k] * 0.5, midSplit.imagp[k] * 0.5)
                                let pwr = mag * mag
                                bandEnergy += pwr
                                logPowerSum += logf(max(pwr, 1e-12))

                                if k >= presLow && k <= presHigh {
                                    presEnergy += pwr
                                }
                                if hasStereoSide {
                                    let sMag = hypot(sideSplit.realp[k] * 0.5, sideSplit.imagp[k] * 0.5)
                                    sideBandEnergy += sMag * sMag
                                }

                                let logMag = log1pf(mag * 4.0)
                                let diff = logMag - prevLogMag[k]
                                if diff > 0 {
                                    let weight: Float = (k >= presLow && k <= presHigh) ? 1.28 : 1.0
                                    bandFlux += diff * weight
                                }
                                prevLogMag[k] = logMag
                            }

                            // Spectral flatness inside 300–3500 Hz suppresses wideband drum/hi-hat hits
                            let meanPower = max(1e-12, bandEnergy / vocalBinCount)
                            let geomMean = expf(logPowerSum / vocalBinCount)
                            let flatness = min(1.0, max(0.0, geomMean / meanPower))
                            let tonalScore = max(0.18, min(1.0, 1.0 - flatness * 1.12))

                            // Stereo center weighting rewards vocals centered in the mix over wide side ambience
                            let centerWeight: Float = hasStereoSide
                                ? max(0.18, min(1.0, (bandEnergy - 0.35 * sideBandEnergy) / (bandEnergy + sideBandEnergy + 1e-9)))
                                : 1.0

                            // Formant clarity ratio emphasizes 750–2800 Hz vocal presence over bass mud
                            let formantRatio = max(0.28, min(1.0, presEnergy / (bandEnergy + bassEnergy * 0.25 + 1e-9)))

                            rawEnergy[f] = sqrt(meanPower) * centerWeight * tonalScore * (0.55 + 0.45 * formantRatio)
                            rawFlux[f] = bandFlux * (0.45 + 0.55 * centerWeight) * tonalScore
                            rawConfidence[f] = max(0.0, min(1.0, centerWeight * tonalScore * formantRatio))
                        }
                    }
                }
            }
        }

        let normEnergy = percentileNormalize(rawEnergy, percentile: 0.96)
        var smoothedEnergy = movingAverage(normEnergy, radius: 2)
        let normFlux = percentileNormalize(rawFlux, percentile: 0.96)
        let smoothedConf = movingAverage(rawConfidence, radius: 2)

        if let mask = vocalActivityMask, !mask.isEmpty {
            let fps = sampleRate / Double(hop)
            for f in smoothedEnergy.indices {
                let sec = Double(f) / fps
                let maskIdx = min(mask.count - 1, max(0, Int(sec * 2.0)))
                smoothedEnergy[f] = min(1.0, smoothedEnergy[f] * (0.62 + 0.72 * mask[maskIdx]))
            }
        }

        // Compute adaptive noise floor -> singing entry threshold via 15th/65th energy percentiles
        let sortedE = smoothedEnergy.sorted()
        let p15 = sortedE[min(sortedE.count - 1, max(0, Int(Double(sortedE.count - 1) * 0.15)))]
        let p65 = sortedE[min(sortedE.count - 1, max(0, Int(Double(sortedE.count - 1) * 0.65)))]
        let adaptiveThresh = min(Float(0.32), max(Float(0.11), p15 + (p65 - p15) * 0.24))

        let durationMs = Int64((Double(mid.count) / sampleRate) * 1000.0)
        return VocalEnvelope(
            frameRate: sampleRate / Double(hop),
            durationMs: durationMs,
            vocalEnergy: smoothedEnergy,
            onsetStrength: normFlux,
            vocalConfidence: smoothedConf,
            adaptiveThreshold: adaptiveThresh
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
