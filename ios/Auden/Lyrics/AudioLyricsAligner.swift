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
    public let bassEnergy: [Float]
    public let trebleEnergy: [Float]
    public let beatTimesMs: [Int64]

    public init(
        frameRate: Double = 50.0,
        durationMs: Int64,
        vocalEnergy: [Float],
        onsetStrength: [Float],
        vocalConfidence: [Float] = [],
        adaptiveThreshold: Float = 0.16,
        bassEnergy: [Float] = [],
        trebleEnergy: [Float] = [],
        beatTimesMs: [Int64] = []
    ) {
        self.frameRate = frameRate
        self.durationMs = durationMs
        self.vocalEnergy = vocalEnergy
        self.onsetStrength = onsetStrength
        self.vocalConfidence = vocalConfidence
        self.adaptiveThreshold = adaptiveThreshold
        self.bassEnergy = bassEnergy
        self.trebleEnergy = trebleEnergy
        self.beatTimesMs = beatTimesMs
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

/// Studio-grade on-device DSP + Dynamic Programming audio lyrics aligner:
/// - Multi-band vDSP STFT (`40–180 Hz` bass, `300–3500 Hz` vocal w/ Mid/Side stereo center isolation & spectral flatness drum rejection, `3800–7600 Hz` treble)
/// - Syllabic 2–8 Hz temporal modulation boost + dual global/local normalization (preserves quiet acoustic verses alongside loud choruses)
/// - Comb-filter tempo/beat grid estimation (`beatTimesMs`) + optional Open-Unmix / Beat This ONNX neural fusion
/// - Multi-scale vocal phrase segmentation + skip-capable Stanza-to-Segment 2D DP (cleanly handles intros, guitar solos & repeated choruses in Genius lyrics)
/// - Line-start micro-refinement & global monotonic Viterbi word alignment with mid-line breath-pause trimming and energy-guided syllables
public actor AudioLyricsAligner {
    public static let shared = AudioLyricsAligner()

    private static let sampleRate = 16_000.0
    private static let fftSize = 512
    private static let fftLog2N = vDSP_Length(9)
    private static let hop = 320 // 50 fps (20ms/frame)
    private static let maxCachedEnvelopes = 24
    private static let maxStreamProbeBytes: Int64 = 24 * 1024 * 1024

    private var envelopeCache: [String: VocalEnvelope] = [:]
    private var cacheOrder: [String] = []

    public init() {}

    public func invalidateCache(for videoId: String) {
        envelopeCache.removeValue(forKey: videoId)
        cacheOrder.removeAll { $0 == videoId }
    }

    // MARK: - Async Entry Point

    public func align(
        result: LyricsResult,
        videoId: String,
        audioURL: URL?,
        stream: ResolvedStream? = nil,
        expectedDurationMs: Int64 = 0
    ) async -> LyricsResult? {
        guard !result.isNativeWordSynced else { return nil }

        let envelope: VocalEnvelope?
        if let cached = envelopeCache[videoId] {
            envelope = cached
            AudioReactivityMonitor.shared.setTrackEnvelope(videoId: videoId, envelope: cached)
        } else {
            var trackAnalysis = await AutomixAnalyzer.shared.cachedAnalysis(for: videoId)
            var computed: VocalEnvelope?

            if let audioURL {
                if trackAnalysis == nil {
                    let hasModels = await MainActor.run {
                        AutomixEngine.shared.modelURL(named: "vocals_umxhq_int8.onnx") != nil
                    }
                    if hasModels {
                        trackAnalysis = await AutomixAnalyzer.shared.analyzeIfNeeded(trackId: videoId, audioURL: audioURL)
                    }
                }
                let mask = trackAnalysis?.vocalActivity
                let beatSecs = trackAnalysis?.beats
                computed = await Task.detached(priority: .utility) {
                    Self.extractVocalEnvelope(from: audioURL, vocalActivityMask: mask, beatTimesSec: beatSecs)
                }.value
            } else if let stream, !stream.isHLS, stream.url.scheme?.hasPrefix("http") == true {
                computed = await Self.extractEnvelopeFromStream(
                    stream,
                    videoId: videoId,
                    expectedDurationMs: expectedDurationMs,
                    vocalActivityMask: trackAnalysis?.vocalActivity,
                    beatTimesSec: trackAnalysis?.beats
                )
            } else {
                computed = nil
            }

            if let computed {
                cacheEnvelope(computed, for: videoId)
                AudioReactivityMonitor.shared.setTrackEnvelope(videoId: videoId, envelope: computed)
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

    // MARK: - Full-Track Stanza-Aware Skip-Capable 2D DP Plain Aligner

    private struct StanzaBlock {
        let linePositions: Range<Int> // indices inside singableIndices
        let headerText: String?
        let tokenSet: Set<String>
        let totalWeight: Double
        var repeatedGroup: Int
    }

    private struct VocalSegment {
        let startMs: Int64
        let endMs: Int64
        let vocalMass: Double

        var durationMs: Int64 { max(1, endMs - startMs) }
    }

    /// Aligns plain/Genius lyrics across the ENTIRE track using:
    /// 1) Stanza parsing & chorus similarity grouping
    /// 2) Multi-scale vocal phrase segmentation (splits continuous 12s+ islands at phrase valleys)
    /// 3) Skip-capable 2D DP assigning stanzas across vocal segments (skips instrumental solos/intros/outros cleanly)
    /// 4) Monotonic line-level Viterbi DP inside each stanza anchored to vocal onsets & beats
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

        let weights = singableIndices.map { idx -> Double in
            let tokens = lines[idx].text.split(whereSeparator: \.isWhitespace).map(String.init)
            let syl = tokens.reduce(0) { $0 + LyricsTimingSynthesizer.syllableCount(of: $1) }
            let punctBonus: Double = tokens.last.flatMap {
                [",", ".", "!", "?", "…"].contains(String($0.suffix(1))) ? 0.45 : nil
            } ?? 0.0
            return Double(max(2, syl)) + 1.0 + punctBonus
        }

        let segments = segmentVocalPhrases(in: envelope)
        let totalSegMs = segments.reduce(Int64(0)) { $0 + $1.durationMs }

        // Sanity guard: if audio yielded too little vocal coverage (< 25% of song or too brief per line),
        // distribute smoothly across full song instead of bunching lines into a tiny window.
        let minActiveMs = max(Int64(singableIndices.count * 380), Int64(Double(envelope.durationMs) * 0.22))
        let usableSegments: [VocalSegment]
        if segments.isEmpty || totalSegMs < minActiveMs {
            let intro = min(Int64(8_000), Int64(Double(envelope.durationMs) * 0.08))
            let outro = min(Int64(8_000), Int64(Double(envelope.durationMs) * 0.07))
            let bodySpan = max(Int64(singableIndices.count * 500), envelope.durationMs - intro - outro)
            let chunkCount = max(1, min(6, singableIndices.count / 4))
            usableSegments = (0..<chunkCount).map { k in
                let a = intro + (Int64(k) * bodySpan) / Int64(chunkCount)
                let b = intro + (Int64(k + 1) * bodySpan) / Int64(chunkCount)
                return VocalSegment(startMs: a, endMs: max(a + 400, b - 180), vocalMass: Double(b - a) * 0.5)
            }
        } else {
            usableSegments = segments
        }

        let stanzas = extractStanzas(lines: lines, singableIndices: singableIndices, weights: weights)

        var assigned: [Int: (start: Int64, end: Int64)] = [:]
        if stanzas.count >= 2 && usableSegments.count >= stanzas.count {
            let ranges = dpAlignStanzasToSegments(
                stanzas: stanzas,
                segments: usableSegments,
                totalDurationMs: envelope.durationMs
            )
            for (sIdx, stanza) in stanzas.enumerated() {
                let segRange = ranges[sIdx]
                let winStart = usableSegments[segRange.lowerBound].startMs
                let winEnd = usableSegments[segRange.upperBound - 1].endMs
                let subSegments = Array(usableSegments[segRange])
                assignLinesAcrossWindow(
                    singableIndices: singableIndices,
                    lineRange: stanza.linePositions,
                    weights: weights,
                    windowStartMs: winStart,
                    windowEndMs: winEnd,
                    subSegments: subSegments,
                    envelope: envelope,
                    assigned: &assigned
                )
            }
        } else {
            // Single stanza or fewer segments than stanzas: align monotonically across merged active windows
            let winStart = usableSegments.first?.startMs ?? 0
            let winEnd = usableSegments.last?.endMs ?? envelope.durationMs
            assignLinesAcrossWindow(
                singableIndices: singableIndices,
                lineRange: 0..<singableIndices.count,
                weights: weights,
                windowStartMs: winStart,
                windowEndMs: winEnd,
                subSegments: usableSegments,
                envelope: envelope,
                assigned: &assigned
            )
        }

        // Guarantee monotonic strictly increasing starts and non-collapsed durations across ALL lines
        var lastStart: Int64 = -400
        for pos in singableIndices.indices {
            let idx = singableIndices[pos]
            if var cur = assigned[idx] {
                if cur.start < lastStart + 320 {
                    cur.start = lastStart + 320
                }
                if pos + 1 < singableIndices.count, let next = assigned[singableIndices[pos + 1]] {
                    cur.end = max(cur.start + 420, min(cur.end, next.start - 60))
                } else {
                    cur.end = max(cur.start + 450, min(envelope.durationMs, cur.end))
                }
                assigned[idx] = cur
                lastStart = cur.start
            }
        }

        var mapped: [LyricLine] = []
        mapped.reserveCapacity(singableIndices.count + stanzas.count)
        for idx in lines.indices {
            let line = lines[idx]
            if let t = assigned[idx] {
                let nextTime = singableIndices
                    .first { $0 > idx }
                    .flatMap { assigned[$0]?.start }
                let trimmedEnd = trimTrailingVocalSilence(
                    startMs: t.start,
                    explicitEndMs: t.end,
                    nextLineMs: nextTime,
                    text: line.text,
                    envelope: envelope
                )
                let refinedWords = alignWordsInWindow(
                    text: line.text,
                    startMs: t.start,
                    endMs: trimmedEnd,
                    envelope: envelope,
                    allowLeadingRefinement: true
                )
                mapped.append(
                    LyricLine(
                        id: idx,
                        timeMs: refinedWords.first?.startMs ?? t.start,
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
                        timeMs: max(0, nextT.start - 60),
                        text: line.text,
                        sungUntilMs: nextT.start,
                        alignment: line.alignment
                    )
                )
            }
        }
        return mapped
    }

    private nonisolated static func extractStanzas(
        lines: [LyricLine],
        singableIndices: [Int],
        weights: [Double]
    ) -> [StanzaBlock] {
        var blocks: [StanzaBlock] = []
        var curStart = 0

        func flush(end: Int, header: String?) {
            guard end > curStart else { return }
            let range = curStart..<end
            let wSum = weights[range].reduce(0, +)
            var tokSet = Set<String>()
            for p in range {
                let words = lines[singableIndices[p]].text
                    .lowercased()
                    .components(separatedBy: CharacterSet.alphanumerics.inverted)
                    .filter { $0.count >= 2 }
                tokSet.formUnion(words)
            }
            blocks.append(StanzaBlock(
                linePositions: range,
                headerText: header,
                tokenSet: tokSet,
                totalWeight: max(1.0, wSum),
                repeatedGroup: blocks.count
            ))
            curStart = end
        }

        var pendingHeader: String?
        if let firstIdx = singableIndices.first {
            for i in 0..<firstIdx where isGeniusSectionHeader(lines[i].text) {
                pendingHeader = lines[i].text
            }
        }

        for pos in 1..<singableIndices.count {
            let prevRaw = singableIndices[pos - 1]
            let currRaw = singableIndices[pos]
            if currRaw - prevRaw > 1 {
                var nextHeader: String?
                for mid in (prevRaw + 1)..<currRaw {
                    if isGeniusSectionHeader(lines[mid].text) {
                        nextHeader = lines[mid].text
                    }
                }
                flush(end: pos, header: pendingHeader)
                pendingHeader = nextHeader
            }
        }
        flush(end: singableIndices.count, header: pendingHeader)

        // Tag repeated choruses/refrains using Jaccard word similarity >= 0.70
        for i in blocks.indices {
            for j in 0..<i {
                let a = blocks[j].tokenSet
                let b = blocks[i].tokenSet
                guard !a.isEmpty, !b.isEmpty else { continue }
                let inter = Double(a.intersection(b).count)
                let uni = Double(a.union(b).count)
                if uni > 0 && (inter / uni) >= 0.70 {
                    blocks[i].repeatedGroup = blocks[j].repeatedGroup
                    break
                }
            }
        }
        return blocks
    }

    /// Detects hysteresis vocal islands and splits overly long (>11.5s) islands at deep breath/phrase valleys near beats.
    private nonisolated static func segmentVocalPhrases(in envelope: VocalEnvelope) -> [VocalSegment] {
        let rawIslands = detectVocalIslands(in: envelope)
        guard !rawIslands.isEmpty else { return [] }

        let minSplitDurMs: Int64 = 11_500
        let minSubPhraseMs: Int64 = 3_600
        var refined: [VocalSegment] = []

        func makeSegment(_ startMs: Int64, _ endMs: Int64) -> VocalSegment {
            let f0 = envelope.frameIndex(forMs: startMs)
            let f1 = max(f0, envelope.frameIndex(forMs: endMs))
            var mass = 0.0
            for f in f0...f1 {
                mass += Double(envelope.vocalEnergy[f])
            }
            return VocalSegment(startMs: startMs, endMs: endMs, vocalMass: mass / envelope.frameRate)
        }

        for island in rawIslands {
            let span = island.endMs - island.startMs
            guard span >= minSplitDurMs else {
                refined.append(makeSegment(island.startMs, island.endMs))
                continue
            }

            // Subdivide long continuous singing blocks at genuine local vocal-energy valleys
            var cuts: [Int64] = [island.startMs]
            var cursorMs = island.startMs + minSubPhraseMs
            while cursorMs <= island.endMs - minSubPhraseMs {
                let searchHi = min(island.endMs - minSubPhraseMs, cursorMs + 4_500)
                let fLo = envelope.frameIndex(forMs: cursorMs)
                let fHi = envelope.frameIndex(forMs: searchHi)
                guard fHi > fLo + 4 else { break }

                var bestValleyFrame = fLo
                var lowestEnergy: Float = .greatestFiniteMagnitude
                for f in fLo...fHi {
                    let e = envelope.vocalEnergy[f]
                    if e < lowestEnergy {
                        lowestEnergy = e
                        bestValleyFrame = f
                    }
                }
                let cutMs = envelope.ms(forFrame: bestValleyFrame)
                let localAvg = (0..<max(1, fHi - fLo)).reduce(Float(0)) { $0 + envelope.vocalEnergy[fLo + $1] } / Float(max(1, fHi - fLo))
                if lowestEnergy < min(localAvg * 0.72, envelope.adaptiveThreshold * 1.45) {
                    cuts.append(cutMs)
                    cursorMs = cutMs + minSubPhraseMs
                } else {
                    cursorMs += 4_000
                }
            }
            cuts.append(island.endMs)

            for idx in 0..<(cuts.count - 1) {
                let a = cuts[idx]
                let b = cuts[idx + 1]
                if b - a >= 1_200 {
                    refined.append(makeSegment(a, b))
                }
            }
        }
        return refined
    }

    /// Skip-capable 2D Dynamic Programming mapping G stanzas monotonically onto disjoint contiguous slices
    /// of S vocal segments (`dp[g][segEnd]` = best cost finishing stanza `g-1` right at `segments[segEnd-1]`).
    private nonisolated static func dpAlignStanzasToSegments(
        stanzas: [StanzaBlock],
        segments: [VocalSegment],
        totalDurationMs: Int64
    ) -> [Range<Int>] {
        let g = stanzas.count
        let s = segments.count
        guard g >= 2, s >= g else { return [0..<s] }

        var prefMass = [Double](repeating: 0, count: s + 1)
        var prefDur = [Double](repeating: 0, count: s + 1)
        for i in 0..<s {
            prefMass[i + 1] = prefMass[i] + segments[i].vocalMass
            prefDur[i + 1] = prefDur[i] + Double(segments[i].durationMs) / 1000.0
        }

        let totalW = max(1.0, stanzas.reduce(0.0) { $0 + $1.totalWeight })
        var prefStanzaW = [Double](repeating: 0, count: g + 1)
        for k in 0..<g { prefStanzaW[k + 1] = prefStanzaW[k] + stanzas[k].totalWeight }

        let totalActiveSec = max(1.0, prefDur[s])
        let globalRate = totalW / totalActiveSec
        let safeTotalMs = Double(max(1_000, totalDurationMs))

        let inf = 1e9
        var dp = Array(repeating: Array(repeating: inf, count: s + 1), count: g + 1)
        var backSegStart = Array(repeating: Array(repeating: 0, count: s + 1), count: g + 1)
        var backPrevEnd = Array(repeating: Array(repeating: 0, count: s + 1), count: g + 1)

        dp[0][0] = 0
        // Prefix skipping cost before first stanza (intro / instrumental opening)
        for startSeg in 0...(s - g) {
            let skippedMass = prefMass[startSeg]
            dp[0][startSeg] = skippedMass * 0.45
        }

        for stanzaIdx in 0..<g {
            let stanzaW = stanzas[stanzaIdx].totalWeight
            let targetMidFrac = (prefStanzaW[stanzaIdx] + 0.5 * stanzaW) / totalW
            let minSegEnd = stanzaIdx + 1
            let maxSegEnd = s - (g - 1 - stanzaIdx)
            guard minSegEnd <= maxSegEnd else { continue }

            for segEnd in minSegEnd...maxSegEnd {
                var bestCost = inf
                var bestStart = stanzaIdx
                var bestPrev = stanzaIdx

                let minStart = stanzaIdx
                let maxStart = segEnd - 1
                for segStart in minStart...maxStart {
                    let spanDurSec = max(0.4, prefDur[segEnd] - prefDur[segStart])
                    let rateRatio = (stanzaW / spanDurSec) / max(0.2, globalRate)
                    let logRatio = log(max(0.18, min(5.5, rateRatio)))
                    let rateCost = 2.6 * logRatio * logRatio

                    let winMidMs = 0.5 * Double(segments[segStart].startMs + segments[segEnd - 1].endMs)
                    let timeMidFrac = winMidMs / safeTotalMs
                    let posDriftCost = 3.0 * abs(timeMidFrac - targetMidFrac)

                    // Reward genuine instrumental breaks directly before this stanza starts
                    var gapBonus = 0.0
                    if segStart > 0 {
                        let gapBeforeMs = segments[segStart].startMs - segments[segStart - 1].endMs
                        if gapBeforeMs >= 1_200 {
                            gapBonus = -0.95
                        }
                    }

                    // Search skipped instrumental segments between prevEnd and segStart
                    let minPrevEnd = stanzaIdx
                    for prevEnd in minPrevEnd...segStart {
                        let prevDp = dp[stanzaIdx][prevEnd]
                        if prevDp >= inf * 0.5 { continue }

                        let skippedMass = prefMass[segStart] - prefMass[prevEnd]
                        // Low penalty for short quiet solos/intros; higher penalty for throwing away loud vocals
                        let skipCost = skippedMass * (stanzaIdx == 0 ? 0.55 : 0.85)
                        let candidate = prevDp + skipCost + rateCost + posDriftCost + gapBonus
                        if candidate < bestCost {
                            bestCost = candidate
                            bestStart = segStart
                            bestPrev = prevEnd
                        }
                    }
                }

                dp[stanzaIdx + 1][segEnd] = bestCost
                backSegStart[stanzaIdx + 1][segEnd] = bestStart
                backPrevEnd[stanzaIdx + 1][segEnd] = bestPrev
            }
        }

        // Choose final ending allowing instrumental outro after last stanza (light tail skip penalty)
        var bestFinalEnd = s
        var bestTotal = inf
        for endIdx in g...s {
            let tailMass = prefMass[s] - prefMass[endIdx]
            let total = dp[g][endIdx] + tailMass * 0.45
            if total < bestTotal {
                bestTotal = total
                bestFinalEnd = endIdx
            }
        }

        var result = Array(repeating: 0..<1, count: g)
        var curEnd = bestFinalEnd
        for stanzaIdx in stride(from: g - 1, through: 0, by: -1) {
            let sLo = backSegStart[stanzaIdx + 1][curEnd]
            let sHi = curEnd
            result[stanzaIdx] = sLo..<max(sLo + 1, sHi)
            curEnd = backPrevEnd[stanzaIdx + 1][curEnd]
        }
        return result
    }

    /// Monotonically places lines inside a stanza window, snapped toward true vocal onsets,
    /// pre-line breath dips, and beat grid anchors.
    private nonisolated static func assignLinesAcrossWindow(
        singableIndices: [Int],
        lineRange: Range<Int>,
        weights: [Double],
        windowStartMs: Int64,
        windowEndMs: Int64,
        subSegments: [VocalSegment],
        envelope: VocalEnvelope,
        assigned: inout [Int: (start: Int64, end: Int64)]
    ) {
        let lineCount = lineRange.count
        guard lineCount > 0 else { return }

        // Map cumulative weights across active sub-segments inside the stanza window
        let totalSubMs = max(Int64(lineCount * 380), subSegments.reduce(Int64(0)) { $0 + $1.durationMs })
        let totalW = max(1.0, weights[lineRange].reduce(0, +))

        func subMsToWallMs(_ targetActive: Double) -> Int64 {
            guard !subSegments.isEmpty else {
                let frac = min(1.0, max(0.0, targetActive / Double(totalSubMs)))
                return windowStartMs + Int64((frac * Double(max(400, windowEndMs - windowStartMs))).rounded())
            }
            var remaining = targetActive
            for seg in subSegments {
                let d = Double(seg.durationMs)
                if remaining <= d {
                    return seg.startMs + Int64(remaining.rounded())
                }
                remaining -= d
            }
            return subSegments.last?.endMs ?? windowEndMs
        }

        var expectedStarts = [Int64]()
        expectedStarts.reserveCapacity(lineCount)
        var cursorW = 0.0
        for pos in lineRange {
            let targetSub = (cursorW / totalW) * Double(totalSubMs)
            expectedStarts.append(subMsToWallMs(targetSub))
            cursorW += weights[pos]
        }

        let searchRadiusMs: Int64 = 520
        let minLineGapMs: Int64 = 380

        if lineCount == 1 {
            let lineIdx = singableIndices[lineRange.lowerBound]
            let s = snapToMusicalOnset(
                aroundMs: expectedStarts[0],
                searchWindowMs: searchRadiusMs,
                minMs: max(0, windowStartMs - 180),
                maxMs: min(envelope.durationMs - 450, windowStartMs + 600),
                envelope: envelope
            )
            assigned[lineIdx] = (s, max(s + 500, windowEndMs))
            return
        }

        // Line-level monotonic Viterbi across candidate onset frames (step = 3 frames = 60ms)
        let frameStep = 3
        var candidates = Array(repeating: [Int](), count: lineCount)
        for k in 0..<lineCount {
            let eMs = expectedStarts[k]
            let loBound = max(windowStartMs - 140, eMs - searchRadiusMs) + Int64(k == 0 ? 0 : 0)
            let hiBound = min(envelope.durationMs - Int64(lineCount - k) * minLineGapMs, eMs + searchRadiusMs)
            let loF = envelope.frameIndex(forMs: loBound)
            let hiF = envelope.frameIndex(forMs: max(loBound, hiBound))
            var list: [Int] = []
            if hiF > loF {
                var f = loF
                while f <= hiF {
                    list.append(f)
                    f += frameStep
                }
                if list.last != hiF { list.append(hiF) }
            } else {
                list.append(envelope.frameIndex(forMs: eMs))
            }
            candidates[k] = list
        }

        var unary = Array(repeating: [Double](), count: lineCount)
        for k in 0..<lineCount {
            let eMs = expectedStarts[k]
            unary[k] = candidates[k].map { f in
                let msF = envelope.ms(forFrame: f)
                let onset = Double(envelope.onsetStrength[f])
                let prev = envelope.vocalEnergy[max(0, f - 4)]
                let cur = envelope.vocalEnergy[f]
                let rise = max(0.0, Double(cur - prev))
                let beatBonus = nearestBeatBonus(atMs: msF, beatsMs: envelope.beatTimesMs)
                let distPenalty = 0.42 * (Double(abs(msF - eMs)) / Double(searchRadiusMs))
                return onset * 0.54 + rise * 0.28 + beatBonus * 0.18 - distPenalty
            }
        }

        let negInf = -1e9
        var dp = unary
        var back = candidates.map { Array(repeating: 0, count: $0.count) }
        for k in 1..<lineCount {
            let expectedSpan = max(Double(minLineGapMs), Double(expectedStarts[k] - expectedStarts[k - 1]))
            for cIdx in candidates[k].indices {
                let msCurr = envelope.ms(forFrame: candidates[k][cIdx])
                var best = negInf
                var bestP = 0
                for pIdx in candidates[k - 1].indices {
                    let prevScore = dp[k - 1][pIdx]
                    if prevScore <= negInf * 0.5 { continue }
                    let msPrev = envelope.ms(forFrame: candidates[k - 1][pIdx])
                    let diff = msCurr - msPrev
                    guard diff >= minLineGapMs else { continue }
                    let ratio = Double(diff) / expectedSpan
                    let cadencePenalty = 0.26 * (ratio - 1.0) * (ratio - 1.0)
                    let score = prevScore + unary[k][cIdx] - cadencePenalty
                    if score > best {
                        best = score
                        bestP = pIdx
                    }
                }
                dp[k][cIdx] = best
                back[k][cIdx] = bestP
            }
        }

        var snapped = expectedStarts
        if let bestLast = dp[lineCount - 1].indices.max(by: { dp[lineCount - 1][$0] < dp[lineCount - 1][$1] }),
           dp[lineCount - 1][bestLast] > negInf * 0.5 {
            var cur = bestLast
            for k in stride(from: lineCount - 1, through: 0, by: -1) {
                snapped[k] = envelope.ms(forFrame: candidates[k][cur])
                if k > 0 { cur = back[k][cur] }
            }
        }

        for k in 0..<lineCount {
            let pos = lineRange.lowerBound + k
            let lineIdx = singableIndices[pos]
            var startMs = snapped[k]
            if k > 0 {
                startMs = max(snapped[k - 1] + minLineGapMs, startMs)
                snapped[k] = startMs
            }
            let nextStart = (k + 1 < lineCount) ? max(startMs + 420, snapped[k + 1] - 70) : max(startMs + 500, windowEndMs)
            assigned[lineIdx] = (startMs, nextStart)
        }
    }

    // MARK: - Line-Start Micro-Refinement & Monotonic Viterbi DP Word Alignment

    /// Refines line-synced timestamps onto true vocal onsets (±240ms) and places every word
    /// with global monotonic Viterbi DP + mid-line breath-pause trimming + energy-guided syllables.
    public nonisolated static func alignLineWords(
        _ lines: [LyricLine],
        envelope: VocalEnvelope
    ) -> [LyricLine] {
        guard !lines.isEmpty, !envelope.vocalEnergy.isEmpty else {
            return lines.withSynthesizedWordTimings()
        }

        var result: [LyricLine] = []
        result.reserveCapacity(lines.count)
        var prevEndMs: Int64 = 0

        for idx in lines.indices {
            let line = lines[idx]
            guard line.timeMs > 0, !line.isGap, !isGeniusSectionHeader(line.text) else {
                result.append(line)
                continue
            }
            if !line.words.isEmpty && line.words.allSatisfy({ $0.endMs > $0.startMs }) {
                result.append(line)
                prevEndMs = max(prevEndMs, line.endMs)
                continue
            }

            let nextTimeMs = ((idx + 1)..<lines.count)
                .map { lines[$0] }
                .first { $0.timeMs > line.timeMs }?
                .timeMs

            // Micro-snap slightly early/late LRC line timestamp onto actual vocal entrance
            let maxLineStart = min(
                (nextTimeMs ?? (line.timeMs + 800)) - 380,
                line.timeMs + 240
            )
            let minLineStart = max(prevEndMs + 30, line.timeMs - 200)
            let refinedStartMs = maxLineStart > minLineStart
                ? snapToMusicalOnset(
                    aroundMs: line.timeMs,
                    searchWindowMs: 240,
                    minMs: minLineStart,
                    maxMs: maxLineStart,
                    envelope: envelope
                )
                : line.timeMs

            let trimmedEnd = trimTrailingVocalSilence(
                startMs: refinedStartMs,
                explicitEndMs: line.sungUntilMs,
                nextLineMs: nextTimeMs,
                text: line.text,
                envelope: envelope
            )
            let words = alignWordsInWindow(
                text: line.text,
                startMs: refinedStartMs,
                endMs: trimmedEnd,
                envelope: envelope
            )

            var bgLine = line.background
            if let bg = line.background, bg.words.isEmpty, !bg.text.isEmpty {
                let bgStart = max(refinedStartMs, words.last?.startMs ?? refinedStartMs)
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

            let finalEnd = words.last?.endMs ?? trimmedEnd
            prevEndMs = finalEnd

            result.append(
                LyricLine(
                    id: line.id,
                    timeMs: refinedStartMs,
                    text: line.text,
                    words: words,
                    sungUntilMs: finalEnd,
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
        envelope: VocalEnvelope,
        allowLeadingRefinement: Bool = false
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
            let s0 = allowLeadingRefinement
                ? snapToMusicalOnset(
                    aroundMs: baseline[0].startMs,
                    searchWindowMs: 140,
                    minMs: max(0, baseline[0].startMs - 80),
                    maxMs: max(baseline[0].startMs, windowEnd - 120),
                    envelope: envelope
                )
                : baseline[0].startMs
            let e0 = max(s0 + 80, windowEnd)
            let syls = buildEnergyGuidedSyllables(wordText: baseline[0].text, startMs: s0, endMs: e0, envelope: envelope)
            return [LyricWord(startMs: s0, endMs: e0, text: baseline[0].text, syllables: syls)]
        }

        let k = baseline.count
        let searchRadiusMs: Int64 = 460
        let minWordDurMs: Int64 = 75

        var candidates = Array(repeating: [Int](), count: k)
        if allowLeadingRefinement {
            let s0 = snapToMusicalOnset(
                aroundMs: baseline[0].startMs,
                searchWindowMs: 140,
                minMs: max(0, baseline[0].startMs - 80),
                maxMs: max(baseline[0].startMs, windowEnd - Int64(k) * minWordDurMs),
                envelope: envelope
            )
            candidates[0] = [envelope.frameIndex(forMs: s0)]
        } else {
            candidates[0] = [envelope.frameIndex(forMs: baseline[0].startMs)]
        }
        let anchor0Ms = envelope.ms(forFrame: candidates[0][0])

        for i in 1..<k {
            let expected = baseline[i].startMs
            let minMs = max(anchor0Ms + Int64(i) * minWordDurMs, expected - searchRadiusMs)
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

        let negInf = -1e9
        var dp = unary
        var back = candidates.map { Array(repeating: 0, count: $0.count) }

        for i in 1..<k {
            let expectedDurMs = max(80.0, Double(baseline[i].startMs - baseline[i - 1].startMs))
            for cIdx in candidates[i].indices {
                let fCurr = candidates[i][cIdx]
                let msCurr = envelope.ms(forFrame: fCurr)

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
                    var transition = -0.20 * ratioDev * ratioDev
                    if ratio < 0.40 || ratio > 2.40 {
                        transition -= 0.60 * abs(ratioDev)
                    }

                    // Bonus if a breath dip occurs right before fCurr
                    if fCurr >= fPrev + 3 && fCurr - 1 < envelope.vocalEnergy.count {
                        let preDip = min(envelope.vocalEnergy[fCurr - 1], envelope.vocalEnergy[max(0, fCurr - 2)])
                        if preDip < envelope.vocalEnergy[fCurr] * 0.72 {
                            transition += 0.18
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

        var snappedStarts = baseline.map(\.startMs)
        if allowLeadingRefinement { snappedStarts[0] = anchor0Ms }

        var bestFinalIdx = 0
        var bestFinalScore = negInf
        for cIdx in dp[k - 1].indices where dp[k - 1][cIdx] > bestFinalScore {
            bestFinalScore = dp[k - 1][cIdx]
            bestFinalIdx = cIdx
        }

        if bestFinalScore > negInf * 0.5 {
            var curIdx = bestFinalIdx
            for i in stride(from: k - 1, through: 1, by: -1) {
                snappedStarts[i] = envelope.ms(forFrame: candidates[i][curIdx])
                curIdx = back[i][curIdx]
            }
            for i in 1..<k {
                let floorMs = snappedStarts[i - 1] + minWordDurMs
                let ceilMs = windowEnd - Int64(k - i) * minWordDurMs
                snappedStarts[i] = min(max(snappedStarts[i], floorMs), max(floorMs, ceilMs))
            }
        }

        // Mid-line breath pause trim: if genuine vocal silence >= 140ms occurs before next word,
        // stop word[i] right at the end of vocal release instead of filling across silence.
        let sustainFloor = max(Float(0.10), envelope.adaptiveThreshold * 0.72)
        var out: [LyricWord] = []
        out.reserveCapacity(k)
        for i in baseline.indices {
            let wStart = snappedStarts[i]
            let rawEnd = (i + 1 < k)
                ? max(wStart + 70, snappedStarts[i + 1])
                : max(wStart + 80, windowEnd)

            var wEnd = rawEnd
            if i + 1 < k && (rawEnd - wStart) >= 240 {
                let fLo = envelope.frameIndex(forMs: wStart + 80)
                let fHi = envelope.frameIndex(forMs: max(wStart + 80, rawEnd - 40))
                if fHi >= fLo + 7 { // >= 140ms interval at 50fps
                    var lastActive = fHi
                    var quietRun = 0
                    for f in stride(from: fHi, through: fLo, by: -1) {
                        if envelope.vocalEnergy[f] < sustainFloor {
                            quietRun += 1
                        } else {
                            if quietRun >= 7 {
                                lastActive = min(fHi, f + 3) // +60ms release hangover
                            }
                            break
                        }
                    }
                    if quietRun >= 7 {
                        wEnd = max(wStart + 80, min(rawEnd, envelope.ms(forFrame: lastActive)))
                    }
                }
            }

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
            blendedWeights.append(0.55 * lingW + 0.45 * (acousticW * lingW * 2.2))
        }

        let normSum = max(0.001, blendedWeights.reduce(0, +))
        var cursor = Double(startMs)
        var adjusted: [LyricSyllable] = []
        adjusted.reserveCapacity(base.count)
        for idx in base.indices {
            let share = (blendedWeights[idx] / normSum) * totalDur
            let sMs = Int64(cursor.rounded())
            var eMs = (idx == base.count - 1) ? endMs : max(sMs + 22, Int64((cursor + share).rounded()))

            // Micro-snap internal syllable boundary toward nearby local vocal dip or onset
            if idx < base.count - 1 && (endMs - startMs) >= 340 {
                let targetMs = eMs
                let fLo = envelope.frameIndex(forMs: max(sMs + 24, targetMs - 45))
                let fHi = envelope.frameIndex(forMs: min(endMs - 24, targetMs + 45))
                if fHi > fLo {
                    var bestF = envelope.frameIndex(forMs: targetMs)
                    var bestScore: Float = -1
                    for f in fLo...fHi {
                        let valleyScore = f > 0 && f + 1 < envelope.vocalEnergy.count
                            ? max(Float(0), envelope.vocalEnergy[f + 1] - envelope.vocalEnergy[f - 1])
                            : 0
                        let s = envelope.onsetStrength[f] * 0.65 + valleyScore * 0.35
                        if s > bestScore {
                            bestScore = s
                            bestF = f
                        }
                    }
                    if bestScore > 0.22 {
                        eMs = max(sMs + 24, min(endMs - 24, envelope.ms(forFrame: bestF)))
                    }
                }
            }

            adjusted.append(
                LyricSyllable(
                    startMs: sMs,
                    endMs: eMs,
                    startChar: base[idx].startChar,
                    endChar: base[idx].endChar
                )
            )
            cursor = Double(eMs)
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
        let naturalMax = Int64(min(8_200, max(1_100, syllables * 340)))
        let ceiling: Int64
        if let explicitEndMs, explicitEndMs > startMs + 250 {
            ceiling = explicitEndMs
        } else if let nextLineMs, nextLineMs > startMs + 250 {
            ceiling = min(nextLineMs - 85, startMs + naturalMax)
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
        let mergeGapFrames = Int(0.75 * envelope.frameRate)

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

    private nonisolated static func nearestBeatBonus(atMs ms: Int64, beatsMs: [Int64]) -> Double {
        guard !beatsMs.isEmpty else { return 0.0 }
        var lo = 0
        var hi = beatsMs.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if beatsMs[mid] < ms { lo = mid + 1 } else { hi = mid }
        }
        var minDist = abs(beatsMs[lo] - ms)
        if lo > 0 { minDist = min(minDist, abs(beatsMs[lo - 1] - ms)) }
        guard minDist < 180 else { return 0.0 }
        return 1.0 - (Double(minDist) / 180.0)
    }

    private nonisolated static func snapToMusicalOnset(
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
            let msF = envelope.ms(forFrame: f)
            let beat = Float(nearestBeatBonus(atMs: msF, beatsMs: envelope.beatTimesMs))
            let distSec = abs(Double(msF - targetMs)) / max(1.0, Double(searchWindowMs))
            let score = (onset * 0.56 + energy * 0.22 + conf * 0.12 + beat * 0.10) * Float(1.0 - 0.35 * distSec)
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
        _ initialStream: ResolvedStream,
        videoId: String,
        expectedDurationMs: Int64,
        vocalActivityMask: [Float]?,
        beatTimesSec: [Double]?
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

            var stream = initialStream
            var totalBytes = stream.contentLength ?? StreamResolver.extractClen(from: stream.url) ?? 0
            var offset: Int64 = 0
            var didRefresh = false

            while offset < maxStreamProbeBytes {
                try Task.checkCancellation()
                let chunkSize = max(Int64(64 * 1024), StreamResolver.recommendedChunkBytes(for: stream.url))
                var endByte = min(maxStreamProbeBytes - 1, offset + chunkSize - 1)
                if totalBytes > 0 {
                    endByte = min(endByte, totalBytes - 1)
                }
                if totalBytes > 0 && offset >= totalBytes {
                    break
                }
                let requestedCount = Int(endByte - offset + 1)

                var req = URLRequest(url: stream.url)
                for (k, v) in stream.headers { req.setValue(v, forHTTPHeaderField: k) }
                req.setValue("bytes=\(offset)-\(endByte)", forHTTPHeaderField: "Range")

                let (data, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0

                if (code == 403 || code == 410), !didRefresh, !stream.videoId.isEmpty {
                    didRefresh = true
                    await StreamResolver.shared.markRefused(videoId: stream.videoId, clientName: stream.clientName)
                    if let refreshed = try? await StreamResolver.shared.resolve(
                        videoId: stream.videoId,
                        maxKbps: stream.kbps > 0 ? stream.kbps : Int.max,
                        requireM4a: true
                    ) {
                        stream = refreshed
                        totalBytes = refreshed.contentLength ?? StreamResolver.extractClen(from: refreshed.url) ?? totalBytes
                        continue
                    }
                }

                guard (code == 200 || code == 206), !data.isEmpty else { break }

                if totalBytes <= 0,
                   let cr = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range"),
                   let parsedTotal = StreamResolver.parseTotalFromContentRange(cr) {
                    totalBytes = parsedTotal
                }

                try handle.write(contentsOf: data)
                offset += Int64(data.count)
                if code == 200 { break }
                if totalBytes > 0 && offset >= totalBytes { break }
                if totalBytes <= 0 && data.count < requestedCount { break }
            }

            try handle.synchronize()
            _ = try? Mp4FragmentRemuxer.remuxFileInPlace(at: partURL)

            var extracted = await Task.detached(priority: .utility) {
                Self.extractVocalEnvelope(from: partURL, vocalActivityMask: vocalActivityMask, beatTimesSec: beatTimesSec)
            }.value

            if extracted == nil {
                try? await Mp4MediaTagger.exportToM4a(sourceURL: partURL, destinationURL: exportURL)
                extracted = await Task.detached(priority: .utility) {
                    Self.extractVocalEnvelope(from: exportURL, vocalActivityMask: vocalActivityMask, beatTimesSec: beatTimesSec)
                }.value
            }

            guard let env = extracted else { return nil }
            // Reject truncated partial audio envelopes (< 72% of song duration) so we never cram lyrics into a short snippet
            if expectedDurationMs >= 15_000,
               env.durationMs < Int64(Double(expectedDurationMs) * 0.72) {
                return nil
            }
            return env
        } catch {
            return nil
        }
    }

    // MARK: - Accelerate/vDSP Multi-Band Feature Extraction

    private nonisolated static func extractVocalEnvelope(
        from audioURL: URL,
        vocalActivityMask: [Float]?,
        beatTimesSec: [Double]?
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
            vocalActivityMask: vocalActivityMask,
            beatTimesSec: beatTimesSec
        )
    }

    /// Pure testable DSP kernel: extracts Mid/Side-weighted vocal energy, spectral-flatness drum rejection,
    /// bass/treble bands, 2–8 Hz syllabic modulation, dual global/local normalization, log flux onsets, and beat grid.
    public nonisolated static func computeEnvelopeFromPCM(
        mid: [Float],
        side: [Float]? = nil,
        vocalActivityMask: [Float]? = nil,
        beatTimesSec: [Double]? = nil
    ) -> VocalEnvelope? {
        guard mid.count > fftSize else { return nil }
        let frames = 1 + (mid.count - fftSize) / hop
        guard frames > 4 else { return nil }

        let halfN = fftSize / 2
        let bassLow = max(1, Int(floor(40.0 * Double(fftSize) / sampleRate)))
        let bassHigh = max(bassLow + 1, Int(ceil(180.0 * Double(fftSize) / sampleRate)))
        let lowBin = max(bassHigh + 1, Int(floor(300.0 * Double(fftSize) / sampleRate)))
        let highBin = min(halfN - 1, Int(ceil(3500.0 * Double(fftSize) / sampleRate)))
        let presLow = max(lowBin, Int(floor(750.0 * Double(fftSize) / sampleRate)))
        let presHigh = min(highBin, Int(ceil(2800.0 * Double(fftSize) / sampleRate)))
        let trebleLow = min(halfN - 1, highBin + 1)
        let trebleHigh = min(halfN - 1, Int(ceil(7600.0 * Double(fftSize) / sampleRate)))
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
        var rawBass = [Float](repeating: 0, count: frames)
        var rawTreble = [Float](repeating: 0, count: frames)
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
                            for k in bassLow...bassHigh {
                                let mag = hypot(midSplit.realp[k] * 0.5, midSplit.imagp[k] * 0.5)
                                bassEnergy += mag * mag
                            }
                            rawBass[f] = sqrt(bassEnergy / Float(max(1, bassHigh - bassLow + 1)))

                            var trebleEnergy: Float = 0
                            if trebleHigh >= trebleLow {
                                for k in trebleLow...trebleHigh {
                                    let mag = hypot(midSplit.realp[k] * 0.5, midSplit.imagp[k] * 0.5)
                                    trebleEnergy += mag * mag
                                }
                            }
                            rawTreble[f] = sqrt(trebleEnergy / Float(max(1, trebleHigh - trebleLow + 1)))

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

                            let meanPower = max(1e-12, bandEnergy / vocalBinCount)
                            let geomMean = expf(logPowerSum / vocalBinCount)
                            let flatness = min(1.0, max(0.0, geomMean / meanPower))
                            let tonalScore = max(0.18, min(1.0, 1.0 - flatness * 1.12))

                            let centerWeight: Float = hasStereoSide
                                ? max(0.18, min(1.0, (bandEnergy - 0.35 * sideBandEnergy) / (bandEnergy + sideBandEnergy + 1e-9)))
                                : 1.0

                            let formantRatio = max(0.28, min(1.0, presEnergy / (bandEnergy + bassEnergy * 0.25 + 1e-9)))

                            rawEnergy[f] = sqrt(meanPower) * centerWeight * tonalScore * (0.55 + 0.45 * formantRatio)
                            rawFlux[f] = bandFlux * (0.45 + 0.55 * centerWeight) * tonalScore
                            rawConfidence[f] = max(0.0, min(1.0, centerWeight * tonalScore * formantRatio))
                        }
                    }
                }
            }
        }

        // Dual Global P96 + Local Sliding-Window P90 normalization preserves quiet acoustic verses
        let globalNorm = percentileNormalize(rawEnergy, percentile: 0.96)
        let localNorm = dualLocalNormalize(rawEnergy, windowRadius: 350, globalNorm: globalNorm)
        var modulated = [Float](repeating: 0, count: frames)
        let fastEnv = movingAverage(localNorm, radius: 2)
        let slowEnv = movingAverage(localNorm, radius: 10)
        for f in 0..<frames {
            // Subtle 2–8 Hz syllabic fluctuation weighting lifts expressive singing above drone instruments
            let syllabicDiff = abs(fastEnv[f] - slowEnv[f])
            let modBoost = min(Float(1.22), 0.90 + syllabicDiff * 0.90)
            modulated[f] = min(1.0, fastEnv[f] * modBoost)
        }
        var smoothedEnergy = movingAverage(modulated, radius: 2)

        let normFlux = percentileNormalize(rawFlux, percentile: 0.96)
        let smoothedConf = movingAverage(rawConfidence, radius: 2)
        let normBass = movingAverage(percentileNormalize(rawBass, percentile: 0.95), radius: 2)
        let normTreble = movingAverage(percentileNormalize(rawTreble, percentile: 0.95), radius: 2)

        if let mask = vocalActivityMask, !mask.isEmpty {
            let fps = sampleRate / Double(hop)
            for f in smoothedEnergy.indices {
                let sec = Double(f) / fps
                let maskIdx = min(mask.count - 1, max(0, Int(sec * 2.0)))
                smoothedEnergy[f] = min(1.0, smoothedEnergy[f] * (0.62 + 0.72 * mask[maskIdx]))
            }
        }

        let sortedE = smoothedEnergy.sorted()
        let p15 = sortedE[min(sortedE.count - 1, max(0, Int(Double(sortedE.count - 1) * 0.15)))]
        let p65 = sortedE[min(sortedE.count - 1, max(0, Int(Double(sortedE.count - 1) * 0.65)))]
        let adaptiveThresh = min(Float(0.32), max(Float(0.11), p15 + (p65 - p15) * 0.24))

        let fps = sampleRate / Double(hop)
        let beatsMs: [Int64] = {
            if let beatTimesSec, !beatTimesSec.isEmpty {
                return beatTimesSec.map { Int64(($0 * 1000.0).rounded()) }.sorted()
            }
            return estimateBeatTimesMs(onsetStrength: normFlux, bassEnergy: normBass, frameRate: fps)
        }()

        let durationMs = Int64((Double(mid.count) / sampleRate) * 1000.0)
        return VocalEnvelope(
            frameRate: fps,
            durationMs: durationMs,
            vocalEnergy: smoothedEnergy,
            onsetStrength: normFlux,
            vocalConfidence: smoothedConf,
            adaptiveThreshold: adaptiveThresh,
            bassEnergy: normBass,
            trebleEnergy: normTreble,
            beatTimesMs: beatsMs
        )
    }

    private nonisolated static func dualLocalNormalize(
        _ raw: [Float],
        windowRadius: Int,
        globalNorm: [Float]
    ) -> [Float] {
        guard !raw.isEmpty else { return [] }
        let sortedGlobal = raw.sorted()
        let globalFloor = sortedGlobal[min(sortedGlobal.count - 1, max(0, Int(Double(sortedGlobal.count - 1) * 0.15)))]
        let globalScale = max(1e-5, sortedGlobal[min(sortedGlobal.count - 1, max(0, Int(Double(sortedGlobal.count - 1) * 0.96)))])
        let minLocalScale = max(globalFloor * 2.4, globalScale * 0.22)

        var out = [Float](repeating: 0, count: raw.count)
        let strideStep = 10
        for i in raw.indices {
            let lo = max(0, i - windowRadius)
            let hi = min(raw.count - 1, i + windowRadius)
            var localPeak: Float = minLocalScale
            var f = lo
            while f <= hi {
                if raw[f] > localPeak { localPeak = raw[f] }
                f += strideStep
            }
            let localScaled = min(1.0, max(0.0, raw[i] / max(1e-5, localPeak)))
            out[i] = 0.55 * globalNorm[i] + 0.45 * localScaled
        }
        return out
    }

    private nonisolated static func estimateBeatTimesMs(
        onsetStrength: [Float],
        bassEnergy: [Float],
        frameRate: Double
    ) -> [Int64] {
        let count = onsetStrength.count
        guard count > Int(frameRate * 4.0) else { return [] }

        var odf = [Float](repeating: 0, count: count)
        for f in 0..<count {
            let bassRise = f >= 2 && f < bassEnergy.count ? max(0, bassEnergy[f] - bassEnergy[f - 2]) : 0
            odf[f] = onsetStrength[f] * 0.55 + bassRise * 0.45
        }

        // Search 65–175 BPM autocorrelation lag
        let minLag = max(8, Int((60.0 / 175.0) * frameRate))
        let maxLag = min(count / 3, Int((60.0 / 65.0) * frameRate))
        guard maxLag > minLag else { return [] }

        var bestLag = max((minLag + maxLag) / 2, Int((60.0 / 115.0) * frameRate))
        var bestScore: Float = -1
        for lag in minLag...maxLag {
            var corr: Float = 0
            var n = 0
            for f in lag..<count {
                corr += odf[f] * odf[f - lag]
                n += 1
            }
            let avg = n > 0 ? corr / Float(n) : 0
            if avg > bestScore {
                bestScore = avg
                bestLag = lag
            }
        }

        // Find optimal phase alignment in [0..<bestLag]
        var bestPhase = 0
        var bestPhaseScore: Float = -1
        for phase in 0..<bestLag {
            var score: Float = 0
            var idx = phase
            while idx < count {
                score += odf[idx]
                idx += bestLag
            }
            if score > bestPhaseScore {
                bestPhaseScore = score
                bestPhase = phase
            }
        }

        var beats: [Int64] = []
        var f = bestPhase
        while f < count {
            beats.append(Int64((Double(f) / max(1.0, frameRate)) * 1000.0))
            f += bestLag
        }
        return beats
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
