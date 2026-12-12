// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).
// Word-synced lyrics model & timing math adapted from BitChord / am-lyrics (GPL-3.0).

import Foundation

// MARK: - Sources & Formats

public enum LyricsSource: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case lrcRed = "LRC_RED"
    case biniLyrics = "BINI_LYRICS"
    case betterLyrics = "BETTER_LYRICS"
    case betterLyricsPortato = "BETTER_LYRICS_PORTATO"
    case lyricsPlus = "LYRICS_PLUS"
    case simpMusic = "SIMP_MUSIC"
    case unison = "UNISON"
    case youtubeTranscript = "YOUTUBE_TRANSCRIPT"
    case youtubeMusic = "YOUTUBE_MUSIC"
    case megalobiz = "MEGALOBIZ"
    case kugou = "KUGOU"
    case lrclib = "LRCLIB"
    case genius = "GENIUS"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .lrcRed: return "lrc.red"
        case .biniLyrics: return "BiniLyrics"
        case .betterLyrics: return "BetterLyrics"
        case .betterLyricsPortato: return "BetterLyrics Portato"
        case .lyricsPlus: return "LyricsPlus"
        case .simpMusic: return "SimpMusic"
        case .unison: return "Unison"
        case .youtubeTranscript: return "YouTube Captions"
        case .youtubeMusic: return "YouTube Music"
        case .megalobiz: return "Megalobiz"
        case .kugou: return "KuGou"
        case .lrclib: return "LRCLIB"
        case .genius: return "Genius"
        }
    }

    public var detail: String {
        switch self {
        case .lrcRed: return "Tiempos Apple por grabación (ISRC), sílaba a sílaba"
        case .biniLyrics: return "Mismo catálogo Apple, coincidencia exacta por grabación"
        case .betterLyrics: return "Tiempos Apple Music, palabra por palabra"
        case .betterLyricsPortato: return "Tiempos karaoke QQ Music vía BetterLyrics"
        case .lyricsPlus: return "Sílaba a sílaba (agrega Apple, QQ y Musixmatch)"
        case .simpMusic: return "Asociado al vídeo exacto (Enhanced LRC)"
        case .unison: return "Letras aportadas por la comunidad (TTML / LRC)"
        case .youtubeTranscript: return "Subtítulos sincronizados del vídeo exacto"
        case .youtubeMusic: return "Letras de la pestaña Letras de YouTube Music"
        case .megalobiz: return "LRC comunitario línea por línea"
        case .kugou: return "Catálogo amplio multiidioma línea por línea"
        case .lrclib: return "LRC línea por línea rápido y siempre disponible"
        case .genius: return "Texto completo sin tiempos, catálogo masivo"
        }
    }

    public var wordSynced: Bool {
        switch self {
        case .lrcRed, .biniLyrics, .betterLyrics, .betterLyricsPortato, .lyricsPlus, .simpMusic, .unison:
            return true
        case .youtubeTranscript, .youtubeMusic, .megalobiz, .kugou, .lrclib, .genius:
            return false
        }
    }

    /// Sources hidden from the default automatic race (can still be enabled manually).
    public var defaultEnabled: Bool {
        switch self {
        case .simpMusic:
            return false // upstream geoblocked in several regions by default
        default:
            return true
        }
    }

    public static var offered: [LyricsSource] { allCases }

    public static func ordered(_ saved: [LyricsSource]) -> [LyricsSource] {
        var result: [LyricsSource] = []
        var seen = Set<LyricsSource>()
        for s in saved where !seen.contains(s) {
            result.append(s)
            seen.insert(s)
        }
        for (idx, source) in offered.enumerated() {
            if seen.contains(source) { continue }
            let insertAt: Int = offered[0..<idx].reversed().compactMap { result.firstIndex(of: $0) }.first.map { $0 + 1 } ?? 0
            result.insert(source, at: insertAt)
            seen.insert(source)
        }
        return result
    }
}

public enum LyricsArtifactFormat: String, Codable, Sendable {
    case lrc = "LRC"
    case enhancedLrc = "ENHANCED_LRC"
    case ttml = "TTML"

    public var fileExtension: String {
        switch self {
        case .lrc, .enhancedLrc: return "lrc"
        case .ttml: return "ttml"
        }
    }
}

public struct LyricsArtifact: Equatable, Sendable {
    public let source: LyricsSource
    public let format: LyricsArtifactFormat
    public let content: String
    public let lines: [LyricLine]

    public var isWordSynced: Bool { lines.contains { $0.isWordSynced } }

    public init(source: LyricsSource, format: LyricsArtifactFormat, content: String, lines: [LyricLine]) {
        self.source = source
        self.format = format
        self.content = content
        self.lines = lines
    }
}

public struct LyricsResult: Equatable, Sendable {
    public let source: LyricsSource
    public let lines: [LyricLine]
    public let artifact: LyricsArtifact?
    public let isNativeWordSynced: Bool
    public let isAutoEstimated: Bool
    public let isAudioAligned: Bool

    public var isWordSynced: Bool { lines.contains { $0.isWordSynced } }
    public var isSynced: Bool { lines.contains { $0.timeMs > 0 } }

    public init(
        source: LyricsSource,
        lines: [LyricLine],
        artifact: LyricsArtifact? = nil,
        isNativeWordSynced: Bool? = nil,
        isAutoEstimated: Bool = false,
        isAudioAligned: Bool = false
    ) {
        self.source = source
        self.lines = lines
        self.artifact = artifact
        self.isNativeWordSynced = isNativeWordSynced ?? lines.contains { $0.isWordSynced }
        self.isAutoEstimated = isAutoEstimated
        self.isAudioAligned = isAudioAligned
    }
}

public enum LyricsProviderState: String, Equatable, Sendable {
    case notFetched
    case fetching
    case found
    case notFound
}

// MARK: - Core Lyric Timing Models

public enum LyricAlignment: String, Codable, Equatable, Sendable {
    case start
    case end
}

public struct LyricSyllable: Equatable, Hashable, Sendable {
    public let startMs: Int64
    public let endMs: Int64
    public let startChar: Int
    public let endChar: Int

    public init(startMs: Int64, endMs: Int64, startChar: Int, endChar: Int) {
        self.startMs = startMs
        self.endMs = endMs
        self.startChar = startChar
        self.endChar = endChar
    }

    public static func normalized(_ parts: [LyricSyllable], length: Int) -> [LyricSyllable] {
        let usable = parts
            .filter { $0.endChar > $0.startChar && $0.startChar < length }
            .sorted { $0.startChar < $1.startChar }
        guard usable.count >= 2 else { return [] }
        return usable.enumerated().map { index, part in
            let nextStart = index + 1 < usable.count ? usable[index + 1].startChar : length
            return LyricSyllable(
                startMs: part.startMs,
                endMs: max(part.startMs, part.endMs),
                startChar: index == 0 ? 0 : part.startChar,
                endChar: nextStart
            )
        }
    }
}

public struct LyricWord: Equatable, Hashable, Sendable {
    public let startMs: Int64
    public let endMs: Int64
    public let text: String
    public let syllables: [LyricSyllable]

    public init(startMs: Int64, endMs: Int64, text: String, syllables: [LyricSyllable] = []) {
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.syllables = syllables
    }

    public func charsSungAt(_ positionMs: Int64) -> Float {
        if positionMs <= startMs { return 0 }
        if positionMs >= endMs { return Float(text.count) }
        if syllables.isEmpty {
            let span = max(Int64(1), endMs - startMs)
            return Float(positionMs - startMs) / Float(span) * Float(text.count)
        }
        for syllable in syllables {
            if positionMs < syllable.startMs { return Float(syllable.startChar) }
            if positionMs < syllable.endMs {
                let span = max(Int64(1), syllable.endMs - syllable.startMs)
                let through = Float(positionMs - syllable.startMs) / Float(span)
                return Float(syllable.startChar) + through * Float(syllable.endChar - syllable.startChar)
            }
        }
        return Float(text.count)
    }

    public var liftHeight: Float {
        let held = Float(max(0, endMs - startMs))
        let quickMs: Float = 150
        let heldMs: Float = 900
        let floor: Float = 0.25
        let through = min(max((held - quickMs) / (heldMs - quickMs), 0), 1)
        return floor + (1 - floor) * smoothStep(through)
    }

    /// Whether this held word qualifies for letter-by-letter bloom & swell animation (Auden `canGrow()`).
    public var canGrow: Bool {
        GrowingWord.shouldGrowWord(self)
    }
}

public struct CharGrowth: Equatable, Sendable {
    public var scale: Float = 1.0
    public var shift: Float = 0.0
    public var rise: Float = 0.0
    public var bloom: Float = 0.0

    public init(scale: Float = 1.0, shift: Float = 0.0, rise: Float = 0.0, bloom: Float = 0.0) {
        self.scale = scale
        self.shift = shift
        self.rise = rise
        self.bloom = bloom
    }
}

/// Ported from Auden `LyricLine.kt`: held-note per-letter swell, spread, lift, and glow curve.
public struct GrowingWord: Equatable, Sendable {
    public let index: Int
    public let startMs: Int64
    public let endMs: Int64
    public let restsAtMs: Int64
    public let charCount: Int

    private let scalePeak: [Float]
    private let shiftPeak: [Float]
    private let risePeak: [Float]
    private let bloomPeak: [Float]

    private static let maxChars = 7
    private static let minSoloMs: Int64 = 1_100
    private static let minShortMs: Int64 = 1_360
    private static let shortStepMs: Int64 = 140
    private static let minFourMs: Int64 = 1_050
    private static let minLongMs: Int64 = 900
    private static let msPerChar: Int64 = 200

    private static let decayLongChars = 5
    private static let decayQuickMs: Float = 1_200
    private static let decayQuickFloorMs: Float = 800
    private static let decayLong: Float = 0.4
    private static let decayQuick: Float = 0.3
    private static let decayQuickTiny: Float = 0.1
    private static let decayMax: Float = 0.7

    private static let stagger: Float = 0.09
    private static let spanFactor: Float = 1.5
    private static let phaseIn: Float = 0.25
    private static let phaseHold: Float = 0.30
    private static let phaseOut: Float = 0.75
    private static let restLift: Float = 1.0

    private static let rampMinMs: Float = 400
    private static let rampMaxMs: Float = 3_000
    private static let baseShort: Float = 0.05
    private static let baseLong: Float = 0.04
    private static let scaleRange: Float = 0.08
    private static let scaleCeiling: Float = 0.10
    private static let scaleTrim: Float = 0.98
    private static let shiftEm: Float = 25.0 / 34.0

    private static let bloomFloor: Float = 0.35
    private static let bloomRange: Float = 0.45
    private static let bloomPaceMs: Float = 1_500
    private static let bloomPaceMax: Float = 1.1
    private static let bloomShort: Float = 0.85
    private static let bloomLong: Float = 1.1
    private static let liftPaceMs: Float = 2_000
    private static let liftFloor: Float = 0.3

    public static func shouldGrowWord(_ word: LyricWord) -> Bool {
        let len = word.text.count
        guard len > 0, len <= maxChars else { return false }
        if word.text.contains("-") { return false }
        for scalar in word.text.unicodeScalars {
            let v = scalar.value
            let isBlock = (0x4E00...0x9FFF).contains(v) || (0x3040...0x30FF).contains(v) || (0xAC00...0xD7AF).contains(v)
            let isJoined = (0x0590...0x08FF).contains(v)
            if isBlock || isJoined { return false }
        }
        let held = word.endMs - word.startMs
        switch len {
        case 1: return held >= minSoloMs
        case 2...3: return held >= minShortMs + Int64(len - 2) * shortStepMs
        case 4: return held >= minFourMs
        default: return held >= minLongMs && held >= Int64(len) * msPerChar
        }
    }

    public init?(index: Int = 0, word: LyricWord) {
        guard Self.shouldGrowWord(word) else { return nil }
        self.index = index
        self.startMs = word.startMs
        self.endMs = word.endMs
        let chars = word.text.count
        self.charCount = chars

        let held = Float(max(Int64(1), word.endMs - word.startMs))
        let rawEarned = min(max((held - Self.rampMinMs) / (Self.rampMaxMs - Self.rampMinMs), 0), 1)
        let earned = rawEarned * rawEarned * rawEarned

        var decay: Float = 0
        if chars > Self.decayLongChars {
            decay += min(Float(chars - Self.decayLongChars) / 5.0, 1.0) * Self.decayLong
        }
        if held < Self.decayQuickMs {
            let short = max(Float(0), 1.0 - (held - Self.decayQuickFloorMs) / 400.0)
            decay += short * (chars > 3 ? Self.decayQuick : Self.decayQuickTiny)
        }
        decay = min(decay, Self.decayMax)

        let bloomPace = min(Self.bloomPaceMax, held / Self.bloomPaceMs)
        let bloomSpread: Float = chars <= 3 ? Self.bloomShort : (chars >= 6 ? Self.bloomLong : 1.0)
        let base = chars <= 3 ? Self.baseShort : Self.baseLong
        let liftPace = min(max(held / Self.liftPaceMs, Self.liftFloor), 1.0)

        var sP = [Float](repeating: 1, count: chars)
        var xP = [Float](repeating: 0, count: chars)
        var rP = [Float](repeating: 0, count: chars)
        var bP = [Float](repeating: 0, count: chars)

        for i in 0..<chars {
            let place: Float = chars > 1 ? Float(i) / Float(chars - 1) : 0
            let reach = earned * (1.0 - place * decay)
            let scale = 1.0 + base + reach * Self.scaleRange
            sP[i] = scale * Self.scaleTrim
            bP[i] = (Self.bloomFloor + reach * Self.bloomRange) * bloomPace * bloomSpread
            rP[i] = ((scale - 1.0) / Self.scaleCeiling) * liftPace
            let center = (Float(i) + 0.5) / Float(chars)
            xP[i] = (center - 0.5) * 2.0 * (scale - 1.0) * Self.shiftEm * Self.scaleTrim
        }

        self.scalePeak = sP
        self.shiftPeak = xP
        self.risePeak = rP
        self.bloomPeak = bP

        let last = Float(max(0, chars - 1)) * Self.stagger + Self.spanFactor
        self.restsAtMs = word.startMs + Int64(held * last)
    }

    public func sample(charIndex: Int, positionMs: Int64) -> CharGrowth {
        guard charIndex >= 0 && charIndex < charCount else { return CharGrowth() }
        let span = Float(max(Int64(1), endMs - startMs))
        let elapsed = Float(positionMs - startMs) - Float(charIndex) * span * Self.stagger
        let phase = min(max(elapsed / (span * Self.spanFactor), 0), 1)
        let peakScale = scalePeak[charIndex]

        if phase < Self.phaseIn {
            let t = smoothStep(phase / Self.phaseIn)
            return CharGrowth(
                scale: 1.0 + (peakScale - 1.0) * t,
                shift: shiftPeak[charIndex] * t,
                rise: risePeak[charIndex] * t,
                bloom: bloomPeak[charIndex] * t
            )
        } else if phase < Self.phaseHold {
            return CharGrowth(
                scale: peakScale,
                shift: shiftPeak[charIndex],
                rise: risePeak[charIndex],
                bloom: bloomPeak[charIndex]
            )
        } else if phase < Self.phaseOut {
            let t = smoothStep((phase - Self.phaseHold) / (Self.phaseOut - Self.phaseHold))
            return CharGrowth(
                scale: peakScale + (1.0 - peakScale) * t,
                shift: shiftPeak[charIndex] * (1.0 - t),
                rise: risePeak[charIndex] + (Self.restLift - risePeak[charIndex]) * t,
                bloom: bloomPeak[charIndex] * (1.0 - t)
            )
        } else {
            return CharGrowth(scale: 1.0, shift: 0.0, rise: Self.restLift, bloom: 0.0)
        }
    }

    public static func computeCharGrowth(word: LyricWord, charIndex: Int, currentTimeMs: Int64) -> CharGrowth {
        guard let growing = GrowingWord(word: word) else { return CharGrowth() }
        return growing.sample(charIndex: charIndex, positionMs: currentTimeMs)
    }
}

public final class LyricLineBox: @unchecked Sendable {
    // Wrapper avoids recursive value type for `background: LyricLine?`
    public let line: LyricLine
    public init(_ line: LyricLine) { self.line = line }
}

public struct LyricLine: Equatable, Identifiable, Sendable {
    public let id: Int
    public let timeMs: Int64
    public let text: String
    public let words: [LyricWord]
    public let sungUntilMs: Int64?
    private let backgroundBox: LyricLineBox?
    public let alignment: LyricAlignment

    public var background: LyricLine? { backgroundBox?.line }

    public var isGap: Bool { text.isEmpty }
    public var isWordSynced: Bool { !words.isEmpty }
    public var hasKnownEnd: Bool { !words.isEmpty || sungUntilMs != nil }

    public var endMs: Int64 {
        let lead = words.last?.endMs ?? sungUntilMs ?? timeMs
        return max(lead, background?.endMs ?? lead)
    }

    public var animatesFromMs: Int64 {
        min(timeMs, words.first?.startMs ?? timeMs)
    }

    public var animatesUntilMs: Int64 {
        let settled = words.last.map { $0.endMs + Int64(riseMs) } ?? endMs
        return max(endMs, settled)
    }

    public init(
        id: Int = 0,
        timeMs: Int64,
        text: String,
        words: [LyricWord] = [],
        sungUntilMs: Int64? = nil,
        background: LyricLine? = nil,
        alignment: LyricAlignment = .start
    ) {
        self.id = id
        self.timeMs = timeMs
        self.text = text
        self.words = words
        self.sungUntilMs = sungUntilMs
        self.backgroundBox = background.map { LyricLineBox($0) }
        self.alignment = alignment
    }

    public static func == (lhs: LyricLine, rhs: LyricLine) -> Bool {
        lhs.timeMs == rhs.timeMs &&
            lhs.text == rhs.text &&
            lhs.words == rhs.words &&
            lhs.sungUntilMs == rhs.sungUntilMs &&
            lhs.background == rhs.background &&
            lhs.alignment == rhs.alignment
    }

    public func withId(_ newId: Int) -> LyricLine {
        LyricLine(
            id: newId,
            timeMs: timeMs,
            text: text,
            words: words,
            sungUntilMs: sungUntilMs,
            background: background,
            alignment: alignment
        )
    }

    public func withAlignment(_ newAlignment: LyricAlignment) -> LyricLine {
        LyricLine(
            id: id,
            timeMs: timeMs,
            text: text,
            words: words,
            sungUntilMs: sungUntilMs,
            background: background,
            alignment: newAlignment
        )
    }

    public func withBackground(_ newBackground: LyricLine?, leadText: String? = nil, leadWords: [LyricWord]? = nil) -> LyricLine {
        LyricLine(
            id: id,
            timeMs: timeMs,
            text: leadText ?? text,
            words: leadWords ?? words,
            sungUntilMs: sungUntilMs,
            background: newBackground,
            alignment: alignment
        )
    }

    public func revealedChars(at positionMs: Int64) -> Float {
        if words.isEmpty {
            return positionMs >= timeMs ? Float(text.count) : 0
        }
        var offset = text.startIndex
        var charOffset = 0
        for (idx, word) in words.enumerated() {
            let foundRange = text.range(of: word.text, range: offset..<text.endIndex)
            let wordStartIndex = foundRange?.lowerBound ?? offset
            let startCount = text.distance(from: text.startIndex, to: wordStartIndex)
            let endIndex = foundRange?.upperBound ?? text.index(wordStartIndex, offsetBy: min(word.text.count, text.distance(from: wordStartIndex, to: text.endIndex)))
            let endCount = text.distance(from: text.startIndex, to: endIndex)

            if positionMs < word.startMs { return Float(startCount) }
            if positionMs < word.endMs { return Float(startCount) + word.charsSungAt(positionMs) }

            if idx + 1 < words.count {
                let nextWord = words[idx + 1]
                if positionMs < nextWord.startMs {
                    let nextRange = text.range(of: nextWord.text, range: endIndex..<text.endIndex)
                    let gapCount = nextRange.map { text.distance(from: text.startIndex, to: $0.lowerBound) } ?? endCount
                    let pause = max(Int64(1), nextWord.startMs - word.endMs)
                    let through = Float(positionMs - word.endMs) / Float(pause)
                    return Float(endCount) + through * Float(max(0, gapCount - endCount))
                }
            }
            offset = endIndex
            charOffset = endCount
        }
        _ = charOffset
        return Float(text.count)
    }

    public func wordLift(index: Int, positionMs: Int64) -> Float {
        guard index >= 0 && index < words.count else { return 0 }
        let word = words[index]
        let wordRiseMs = min(max(Float(word.endMs - word.startMs), 250), riseMs)
        let rising = min(max(Float(positionMs - word.startMs) / wordRiseMs, 0), 1)
        let falling = min(max(1 - Float(positionMs - word.endMs) / riseMs, 0), 1)
        return word.liftHeight * smoothStep(min(rising, falling))
    }

    public func wordProgress(index: Int, positionMs: Int64) -> Float {
        guard index >= 0 && index < words.count else { return 0 }
        let word = words[index]
        if word.text.isEmpty { return 0 }
        return min(max(word.charsSungAt(positionMs) / Float(word.text.count), 0), 1)
    }

    public func wordUTF16Ranges() -> [NSRange] {
        guard !words.isEmpty else { return [] }
        var offset = text.startIndex
        var ranges: [NSRange] = []
        ranges.reserveCapacity(words.count)
        for word in words {
            let foundRange = text.range(of: word.text, range: offset..<text.endIndex)
            let wordStartIndex = foundRange?.lowerBound ?? offset
            let endIndex: String.Index
            if let foundRange {
                endIndex = foundRange.upperBound
            } else {
                let remaining = text.distance(from: wordStartIndex, to: text.endIndex)
                endIndex = text.index(wordStartIndex, offsetBy: Swift.min(word.text.count, remaining))
            }
            ranges.append(NSRange(wordStartIndex..<endIndex, in: text))
            offset = endIndex
        }
        return ranges
    }

    public func revealedUTF16Position(at positionMs: Int64, wordRanges: [NSRange]) -> Double {
        let totalUTF16 = Double(text.utf16.count)
        if words.isEmpty {
            return positionMs >= timeMs ? totalUTF16 : 0
        }
        let ranges = wordRanges.count == words.count ? wordRanges : wordUTF16Ranges()
        for (idx, word) in words.enumerated() {
            let range = ranges[idx]
            let startU16 = Double(range.location)
            let lenU16 = Double(range.length)
            let endU16 = startU16 + lenU16

            if positionMs < word.startMs {
                return startU16
            }
            if positionMs < word.endMs {
                if word.text.isEmpty { return startU16 }
                let charRatio = Double(word.charsSungAt(positionMs)) / Double(word.text.count)
                let clamped = Swift.min(Swift.max(charRatio, 0), 1)
                return startU16 + clamped * lenU16
            }
            if idx + 1 < words.count {
                let nextWord = words[idx + 1]
                if positionMs < nextWord.startMs {
                    let nextStartU16 = Double(ranges[idx + 1].location)
                    let pause = Swift.max(Int64(1), nextWord.startMs - word.endMs)
                    let through = Swift.min(Swift.max(Double(positionMs - word.endMs) / Double(pause), 0), 1)
                    return endU16 + through * Swift.max(0, nextStartU16 - endU16)
                }
            }
        }
        return totalUTF16
    }
}

private let riseMs: Float = 700
private let minGapMs: Int64 = 4_000

private func smoothStep(_ t: Float) -> Float {
    t * t * (3 - 2 * t)
}

// MARK: - Section Headers, Syllable Gluing, Gaps & Alignments

public func isGeniusSectionHeader(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.hasPrefix("[") && trimmed.hasSuffix("]") && (3...60).contains(trimmed.count)
}

struct TimedRun {
    let startMs: Int64
    let endMs: Int64
    let raw: String
}

func wordsFromRuns(_ runs: [TimedRun], spacingIsExplicit: Bool = false) -> [LyricWord] {
    let glue = spacingIsExplicit || runs.contains { run in run.raw.contains(where: { $0.isWhitespace }) }
    var words: [LyricWord] = []
    var current = ""
    var parts: [LyricSyllable] = []
    var start: Int64 = 0
    var end: Int64 = 0

    func flush() {
        if !current.isEmpty {
            words.append(
                LyricWord(
                    startMs: start,
                    endMs: max(start, end),
                    text: current,
                    syllables: LyricSyllable.normalized(parts, length: current.count)
                )
            )
        }
        current = ""
        parts.removeAll(keepingCapacity: true)
    }

    for run in runs {
        let content = run.raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if content.isEmpty {
            flush()
            continue
        }
        let startsWithSpace = run.raw.first?.isWhitespace ?? false
        let endsWithSpace = run.raw.last?.isWhitespace ?? false
        let lastIsUnspaced = current.unicodeScalars.last?.isUnspacedScript ?? false
        let firstIsUnspaced = content.unicodeScalars.first?.isUnspacedScript ?? false

        let joins = glue && !current.isEmpty && !startsWithSpace && !lastIsUnspaced && !firstIsUnspaced
        if !joins { flush() }
        if current.isEmpty {
            start = run.startMs
            end = run.startMs
        }
        let fromCount = current.count
        current += content
        let runEnd = max(run.startMs, run.endMs)
        parts.append(LyricSyllable(startMs: run.startMs, endMs: runEnd, startChar: fromCount, endChar: current.count))
        end = max(end, runEnd)
        if !glue || endsWithSpace { flush() }
    }
    flush()
    return words
}

private extension UnicodeScalar {
    var isUnspacedScript: Bool {
        let v = value
        return (0x3400...0x9FFF).contains(v) ||
            (0x3040...0x30FF).contains(v) ||
            (0x3000...0x303F).contains(v) ||
            (0xFF00...0xFFEF).contains(v) ||
            (0x0E00...0x0E7F).contains(v)
    }
}

public extension Array where Element == LyricLine {
    func withInstrumentalGaps() -> [LyricLine] {
        guard !isEmpty else { return self }
        var out: [LyricLine] = []
        out.reserveCapacity(count + 4)
        if let first = first, first.timeMs >= minGapMs && !first.isGap {
            out.append(LyricLine(timeMs: 0, text: ""))
        }
        for (idx, line) in enumerated() {
            out.append(line)
            guard idx + 1 < count else { continue }
            let next = self[idx + 1]
            guard line.hasKnownEnd else { continue }
            let silence = next.timeMs - line.endMs
            if silence >= minGapMs && line.endMs > line.timeMs {
                out.append(LyricLine(timeMs: line.endMs, text: ""))
            }
        }
        return out
    }

    func withBackgroundVocals() -> [LyricLine] {
        map { $0.splitTrailingBracket() }
    }

    /// Synthesizes phonetic word-by-word timings for line-synced lyrics (LRCLIB, KuGou, YouTube Music, etc.)
    /// when no native word timestamps exist, so every synced track animates word-by-word smoothly.
    func withSynthesizedWordTimings() -> [LyricLine] {
        guard contains(where: { $0.timeMs > 0 }) else { return self }
        var out: [LyricLine] = []
        out.reserveCapacity(count)

        for idx in indices {
            let line = self[idx]
            guard line.timeMs > 0,
                  !line.isGap,
                  line.words.isEmpty,
                  !isGeniusSectionHeader(line.text) else {
                out.append(line)
                continue
            }

            let nextTimeMs = ((idx + 1)..<count)
                .map { self[$0] }
                .first { $0.timeMs > line.timeMs }?
                .timeMs

            let words = Self.synthesizeWords(
                text: line.text,
                startMs: line.timeMs,
                sungUntilMs: line.sungUntilMs,
                nextLineTimeMs: nextTimeMs
            )

            var updatedBg = line.background
            if let bg = line.background, bg.words.isEmpty, !bg.text.isEmpty {
                let bgStart = Swift.max(line.timeMs, (words.last?.startMs ?? line.timeMs))
                let bgWords = Self.synthesizeWords(
                    text: bg.text,
                    startMs: bgStart,
                    sungUntilMs: bg.sungUntilMs,
                    nextLineTimeMs: nextTimeMs
                )
                if !bgWords.isEmpty {
                    updatedBg = LyricLine(
                        id: bg.id,
                        timeMs: bg.timeMs,
                        text: bg.text,
                        words: bgWords,
                        sungUntilMs: bg.sungUntilMs,
                        background: nil,
                        alignment: bg.alignment
                    )
                }
            }

            out.append(
                LyricLine(
                    id: line.id,
                    timeMs: line.timeMs,
                    text: line.text,
                    words: words,
                    sungUntilMs: line.sungUntilMs,
                    background: updatedBg,
                    alignment: line.alignment
                )
            )
        }
        return out
    }

    /// Estimates line + word timings when a lyrics provider returns plain untimed text (e.g., Genius / YT plain).
    func withEstimatedLineAndWordTimings(trackDurationMs: Int64) -> [LyricLine] {
        guard !contains(where: { $0.timeMs > 0 }),
              trackDurationMs >= 15_000,
              count >= 2 else {
            return self
        }

        let singableIndices = indices.filter { idx in
            let t = self[idx].text.trimmingCharacters(in: .whitespacesAndNewlines)
            return !t.isEmpty && !isGeniusSectionHeader(t)
        }
        guard !singableIndices.isEmpty else { return self }

        let introMs = Swift.min(Int64(14_000), Swift.max(Int64(3_500), Int64(Double(trackDurationMs) * 0.08)))
        let outroMs = Swift.min(Int64(12_000), Swift.max(Int64(4_000), Int64(Double(trackDurationMs) * 0.07)))
        let totalWindowMs = Swift.max(Int64(singableIndices.count * 900), trackDurationMs - introMs - outroMs)

        // Reserve inter-stanza pauses (~2.2s per section/blank gap, capped to keep singing budget healthy)
        var breakAfterPositions = Set<Int>()
        for pos in 1..<singableIndices.count {
            if singableIndices[pos] - singableIndices[pos - 1] > 1 {
                breakAfterPositions.insert(pos - 1)
            }
        }
        let rawStanzaPauseBudget = Int64(breakAfterPositions.count) * 2_200
        let stanzaPauseBudget = Swift.min(rawStanzaPauseBudget, totalWindowMs / 4)
        let perBreakPauseMs = breakAfterPositions.isEmpty ? Int64(0) : (stanzaPauseBudget / Int64(breakAfterPositions.count))
        let usableMs = Swift.max(Int64(singableIndices.count * 700), totalWindowMs - perBreakPauseMs * Int64(breakAfterPositions.count))

        var lineWeights: [Int: Double] = [:]
        var totalWeight = 0.0
        for idx in singableIndices {
            let line = self[idx]
            let tokens = line.text.split(whereSeparator: \.isWhitespace).map(String.init)
            let syllables = tokens.reduce(0) { $0 + LyricsTimingSynthesizer.syllableCount(of: $1) }
            let trailingChar = line.text.trimmingCharacters(in: .whitespacesAndNewlines).last
            let punctWeight: Double = (trailingChar == "." || trailingChar == "?" || trailingChar == "!") ? 1.4 : (trailingChar == "," ? 0.6 : 0.0)
            let w = Double(Swift.max(3, syllables)) * 1.15 + punctWeight + 1.2
            lineWeights[idx] = w
            totalWeight += w
        }
        totalWeight = Swift.max(1.0, totalWeight)

        var assignedTimes: [Int: (start: Int64, end: Int64)] = [:]
        var cursor = Double(introMs)
        for (pos, idx) in singableIndices.enumerated() {
            let w = lineWeights[idx] ?? 4.0
            let span = (w / totalWeight) * Double(usableMs)
            let start = Int64(cursor.rounded())
            let end = Swift.max(start + 600, Int64((cursor + span * 0.90).rounded()))
            assignedTimes[idx] = (start, end)
            cursor += span
            if breakAfterPositions.contains(pos) {
                cursor += Double(perBreakPauseMs)
            }
        }

        // Map all lines, placing section headers cleanly before their stanza's first singable line
        var mapped: [LyricLine] = []
        mapped.reserveCapacity(count)
        for idx in indices {
            let line = self[idx]
            if let timing = assignedTimes[idx] {
                mapped.append(
                    LyricLine(
                        id: line.id,
                        timeMs: timing.start,
                        text: line.text,
                        sungUntilMs: timing.end,
                        alignment: line.alignment
                    )
                )
            } else if isGeniusSectionHeader(line.text),
                      let nextSingable = singableIndices.first(where: { $0 > idx }),
                      let nextTiming = assignedTimes[nextSingable] {
                mapped.append(
                    LyricLine(
                        id: line.id,
                        timeMs: Swift.max(0, nextTiming.start - 50),
                        text: line.text,
                        sungUntilMs: nextTiming.start,
                        alignment: line.alignment
                    )
                )
            }
        }
        return mapped.withSynthesizedWordTimings().indexedIds()
    }

    private static func synthesizeWords(
        text: String,
        startMs: Int64,
        sungUntilMs: Int64?,
        nextLineTimeMs: Int64?
    ) -> [LyricWord] {
        LyricsTimingSynthesizer.synthesizeWords(
            text: text,
            startMs: startMs,
            sungUntilMs: sungUntilMs,
            nextLineTimeMs: nextLineTimeMs
        )
    }

    func indexedIds() -> [LyricLine] {
        enumerated().map { idx, line in line.withId(idx) }
    }
}

/// Multilingual (Spanish + English + Latin scripts) syllabifier and prosodic word-timing synthesizer.
public enum LyricsTimingSynthesizer {
    private static let unstressedWords: Set<String> = [
        "el", "la", "los", "las", "de", "del", "en", "y", "a", "que", "se", "me", "te",
        "lo", "le", "un", "una", "por", "con", "su", "mi", "tu", "no", "al", "o",
        "the", "an", "of", "to", "in", "is", "and", "it", "my", "you", "for", "on", "at"
    ]

    private static let strongVowels: Set<Character> = ["a", "e", "o", "á", "é", "ó"]
    private static let weakVowels: Set<Character> = ["i", "u", "ü"]
    private static let accentedVowels: Set<Character> = ["á", "é", "í", "ó", "ú"]
    private static let accentedWeak: Set<Character> = ["í", "ú"]
    private static let allVowels: Set<Character> = ["a", "e", "i", "o", "u", "á", "é", "í", "ó", "ú", "ü"]
    private static let inseparableClusters: Set<String> = [
        "bl", "br", "cl", "cr", "dr", "fl", "fr", "gl", "gr", "pl", "pr", "tr",
        "ch", "ll", "rr", "qu", "gu", "sh", "th", "ph"
    ]
    private static let spanishDiacritics: Set<Character> = ["á", "é", "í", "ó", "ú", "ñ", "ü"]

    public static func syllableCount(of word: String) -> Int {
        splitIntoSyllables(word).count
    }

    /// Splits a word into phonetic syllables handling Spanish diphthongs/hiatuses/clusters and English silent -e.
    public static func splitIntoSyllables(_ rawWord: String) -> [String] {
        let trimmed = rawWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let chars = Array(trimmed)
        let lower = Array(trimmed.lowercased())
        let n = lower.count

        // Find letter span (ignore leading/trailing punctuation when computing vowel nuclei)
        let firstLetter = lower.firstIndex(where: \.isLetter)
        let lastLetter = lower.lastIndex(where: \.isLetter)
        guard let lo = firstLetter, let hi = lastLetter, lo <= hi else {
            return [trimmed]
        }

        let hasSpanishDiacritic = lower.contains { spanishDiacritics.contains($0) }

        // Group adjacent vowels into nuclei using Spanish diphthong vs hiatus rules
        var nuclei: [(start: Int, end: Int)] = []
        var i = lo
        while i <= hi {
            if allVowels.contains(lower[i]) || (lower[i] == "y" && (i + 1 > hi || !allVowels.contains(lower[i + 1]))) {
                let start = i
                var end = i
                while end + 1 <= hi && allVowels.contains(lower[end + 1]) {
                    if !hasSpanishDiacritic,
                       end + 2 <= hi,
                       lower[end] == "e", lower[end + 1] == "a", lower[end + 2] == "u" {
                        end += 2
                        continue
                    }
                    let prev = lower[end]
                    let next = lower[end + 1]
                    let bothStrong = strongVowels.contains(prev) && strongVowels.contains(next)
                    let hiatusAccent = accentedWeak.contains(prev) || accentedWeak.contains(next)
                    if bothStrong || hiatusAccent {
                        break // hiatus breaks into separate syllable
                    }
                    end += 1
                }
                nuclei.append((start, end))
                i = end + 1
            } else {
                i += 1
            }
        }

        // English trailing silent -e heuristic (avoid mutating Spanish -te/-de/-che/-e when diacritics present)
        if !hasSpanishDiacritic,
           nuclei.count >= 2,
           let lastNuc = nuclei.last,
           lastNuc.start == lastNuc.end,
           lastNuc.start == hi,
           lower[hi] == "e",
           hi >= lo + 2 {
            let prev = lower[hi - 1]
            let englishSilentConsonants: Set<Character> = ["b", "c", "f", "g", "k", "m", "p", "v", "w", "x", "z"]
            if englishSilentConsonants.contains(prev) || ((prev == "t" || prev == "d") && (hi - lo) <= 5 && allVowels.contains(lower[hi - 2])) {
                nuclei.removeLast()
            }
        }

        guard nuclei.count > 1 else {
            return [trimmed]
        }

        var splitOffsets: [Int] = [0]
        for idx in 0..<(nuclei.count - 1) {
            let prevEnd = nuclei[idx].end
            let nextStart = nuclei[idx + 1].start
            let clusterLen = nextStart - prevEnd - 1

            let cut: Int
            if clusterLen <= 0 {
                cut = nextStart
            } else if clusterLen == 1 {
                cut = nextStart - 1
            } else if clusterLen == 2 {
                let pair = String([lower[prevEnd + 1], lower[prevEnd + 2]])
                cut = inseparableClusters.contains(pair) ? (prevEnd + 1) : (prevEnd + 2)
            } else {
                let tailPair = String([lower[nextStart - 2], lower[nextStart - 1]])
                cut = inseparableClusters.contains(tailPair) ? (nextStart - 2) : (nextStart - 1)
            }
            if cut > (splitOffsets.last ?? 0) && cut < n {
                splitOffsets.append(cut)
            }
        }
        splitOffsets.append(n)

        var out: [String] = []
        out.reserveCapacity(splitOffsets.count - 1)
        for k in 0..<(splitOffsets.count - 1) {
            out.append(String(chars[splitOffsets[k]..<splitOffsets[k + 1]]))
        }
        return out.isEmpty ? [trimmed] : out
    }

    public static func synthesizeWords(
        text: String,
        startMs: Int64,
        sungUntilMs: Int64?,
        nextLineTimeMs: Int64?
    ) -> [LyricWord] {
        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return [] }

        let totalSyllables = tokens.reduce(0) { $0 + syllableCount(of: $1) }
        let naturalMax = Int64(min(7_500, max(1_050, totalSyllables * 300)))
        let rawEnd: Int64
        if let explicitEnd = sungUntilMs, explicitEnd > startMs + 220 {
            rawEnd = explicitEnd
        } else if let nextMs = nextLineTimeMs, nextMs > startMs + 220 {
            rawEnd = min(nextMs - 140, startMs + naturalMax)
        } else {
            rawEnd = startMs + naturalMax
        }
        let attackMs: Int64 = tokens.count > 1 ? 25 : 0
        let effectiveStart = startMs + attackMs
        let rawTotalSpan = max(Int64(tokens.count * 100), rawEnd - effectiveStart)

        // Subtract micro-pauses after trailing commas / sentence punctuation when budget permits
        var totalPauseMs: Int64 = 0
        var wordPauses = [Int64](repeating: 0, count: tokens.count)
        for i in 0..<(tokens.count - 1) {
            let pause = punctuationPauseMs(after: tokens[i])
            wordPauses[i] = pause
            totalPauseMs += pause
        }
        let pauseScale = totalPauseMs > 0 ? min(1.0, Double(rawTotalSpan / 4) / Double(totalPauseMs)) : 0.0
        for i in wordPauses.indices {
            wordPauses[i] = Int64((Double(wordPauses[i]) * pauseScale).rounded())
        }
        let effectivePauseSum = wordPauses.reduce(Int64(0), +)
        let activeVocalSpan = max(Int64(tokens.count * 80), rawTotalSpan - effectivePauseSum)

        let tokenSyllables = tokens.map { splitIntoSyllables($0) }
        let weights: [Double] = tokens.enumerated().map { idx, token in
            let syllables = tokenSyllables[idx]
            let baseSyl = Double(max(1, syllables.count))
            let clean = token.lowercased().trimmingCharacters(in: .punctuationCharacters)
            let isClitic = unstressedWords.contains(clean) && idx < tokens.count - 1
            let cliticFactor: Double = isClitic ? 0.72 : 1.0
            let hasAccent = clean.contains { accentedVowels.contains($0) }
            let accentFactor: Double = hasAccent ? 1.22 : 1.0
            let elongatedBonus: Double = hasElongatedVowels(clean) ? 1.35 : 1.0
            let phraseEndFactor: Double = (idx == tokens.count - 1 && tokens.count > 1) ? 1.28 : 1.0
            let charFactor = Double(token.count) * 0.25
            return max(0.85, (baseSyl + charFactor) * cliticFactor * accentFactor * elongatedBonus * phraseEndFactor)
        }
        let totalWeight = max(1.0, weights.reduce(0, +))

        var cursor = Double(effectiveStart)
        var result: [LyricWord] = []
        result.reserveCapacity(tokens.count)

        for (i, token) in tokens.enumerated() {
            let share = (weights[i] / totalWeight) * Double(activeVocalSpan)
            let wStart = Int64(cursor.rounded())
            let wEnd = (i == tokens.count - 1)
                ? effectiveStart + rawTotalSpan
                : max(wStart + 70, Int64((cursor + share).rounded()))
            let syls = buildWordSyllables(wordText: token, startMs: wStart, endMs: wEnd, splitParts: tokenSyllables[i])
            result.append(LyricWord(startMs: wStart, endMs: wEnd, text: token, syllables: syls))
            cursor = Double(wEnd) + Double(wordPauses[i])
        }
        return result
    }

    public static func buildWordSyllables(
        wordText: String,
        startMs: Int64,
        endMs: Int64,
        splitParts: [String]? = nil
    ) -> [LyricSyllable] {
        guard !wordText.isEmpty, endMs > startMs else { return [] }
        let parts = splitParts ?? splitIntoSyllables(wordText)
        guard !parts.isEmpty else { return [] }
        if parts.count == 1 {
            return [LyricSyllable(startMs: startMs, endMs: endMs, startChar: 0, endChar: wordText.count)]
        }
        let span = Double(endMs - startMs)
        let weights = parts.map { part -> Double in
            let lower = part.lowercased()
            let tonicBoost = lower.contains { accentedVowels.contains($0) } ? 1.35 : 1.0
            return Double(max(1, part.count)) * tonicBoost
        }
        let totalW = max(1.0, weights.reduce(0, +))

        var curMs = Double(startMs)
        var curChar = 0
        var out: [LyricSyllable] = []
        out.reserveCapacity(parts.count)
        for (idx, part) in parts.enumerated() {
            let sMs = Int64(curMs.rounded())
            let share = (weights[idx] / totalW) * span
            let eMs = (idx == parts.count - 1) ? endMs : max(sMs + 20, Int64((curMs + share).rounded()))
            let nextChar = (idx == parts.count - 1) ? wordText.count : (curChar + part.count)
            out.append(LyricSyllable(startMs: sMs, endMs: eMs, startChar: curChar, endChar: nextChar))
            curMs += share
            curChar = nextChar
        }
        return LyricSyllable.normalized(out, length: wordText.count)
    }

    private static func punctuationPauseMs(after token: String) -> Int64 {
        guard let last = token.last else { return 0 }
        switch last {
        case ",", ";", ":": return 110
        case ".", "!", "?", "…": return 220
        default: return 0
        }
    }

    private static func hasElongatedVowels(_ word: String) -> Bool {
        var streak = 0
        var prev: Character?
        for ch in word {
            if allVowels.contains(ch), ch == prev {
                streak += 1
                if streak >= 2 { return true }
            } else {
                streak = 1
                prev = ch
            }
        }
        return false
    }
}

private extension LyricLine {
    func splitTrailingBracket() -> LyricLine {
        if background != nil || isGap { return self }
        guard let open = bracketStartIndex(in: text) else { return self }
        let lead = String(text[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
        let backing = String(text[open...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if lead.isEmpty || !backing.contains(where: { $0.isLetter || $0.isNumber }) {
            return self
        }
        if words.isEmpty {
            return withBackground(
                LyricLine(timeMs: timeMs, text: backing, sungUntilMs: sungUntilMs),
                leadText: lead
            )
        }
        let openCharOffset = text.distance(from: text.startIndex, to: open)
        guard let split = words.indexOfFirstStarting(at: openCharOffset), split > 0 else {
            return self
        }
        let backingWords = Array(words[split...])
        return withBackground(
            LyricLine(timeMs: backingWords[0].startMs, text: backing, words: backingWords),
            leadText: lead,
            leadWords: Array(words[..<split])
        )
    }
}

private extension Array where Element == LyricWord {
    func indexOfFirstStarting(at offset: Int) -> Int? {
        var at = 0
        for (idx, word) in enumerated() {
            if at == offset { return idx }
            if at > offset { return nil }
            at += word.text.count + 1
        }
        return nil
    }
}

private func bracketStartIndex(in text: String) -> String.Index? {
    guard text.hasSuffix(")") else { return nil }
    var depth = 0
    var idx = text.endIndex
    while idx > text.startIndex {
        idx = text.index(before: idx)
        let ch = text[idx]
        if ch == ")" {
            depth += 1
        } else if ch == "(" {
            depth -= 1
            if depth == 0 {
                return idx > text.startIndex ? idx : nil
            }
        }
    }
    return nil
}

func computeLineAlignments(singers: [String?], types: [String: String]) -> [LyricAlignment] {
    var left = true
    var lastVoice: String?
    var rightward = 0
    var placed = 0

    let sides: [LyricAlignment] = singers.map { singer in
        guard let singer, !singer.isEmpty else { return .start }
        let type = types[singer] ?? (singer == "v1000" ? "group" : (singer == "v2000" ? "other" : "person"))
        placed += 1
        if type == "group" { return .start }

        if lastVoice == nil {
            left = (type != "other")
        } else if singer != lastVoice {
            left.toggle()
        }
        lastVoice = singer
        if !left { rightward += 1 }
        return left ? .start : .end
    }

    if placed == 0 || Float(rightward) / Float(placed) < 0.85 {
        return sides
    }
    return sides.map { $0 == .start ? .end : .start }
}

// MARK: - Search Query Cleaning

public extension String {
    func forLyricsSearch() -> String {
        var name = self
        for pattern in Self.lyricsCreditPatterns {
            name = pattern.stringByReplacingMatches(in: name, range: NSRange(name.startIndex..., in: name), withTemplate: " ")
        }
        let collapsed = name.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ",-–—"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.isEmpty ? self.trimmingCharacters(in: .whitespacesAndNewlines) : collapsed
    }

    func artistForLyricsSearch() -> String {
        let stripped = hasSuffix(" - Topic") ? String(dropLast(" - Topic".count)) : self
        let trimmed = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? self.trimmingCharacters(in: .whitespacesAndNewlines) : trimmed
    }

    private static let lyricsCreditPatterns: [NSRegularExpression] = [
        try! NSRegularExpression(pattern: #"\s*[(\[]\s*(feat|ft|featuring|with)\b[^)\]]*[)\]]"#, options: .caseInsensitive),
        try! NSRegularExpression(pattern: #"\s+(feat|ft|featuring)\.?\s+.*$"#, options: .caseInsensitive),
        try! NSRegularExpression(pattern: #"\s*[(\[]\s*(official\s*)?(music\s*)?(video|audio|visuali[sz]er|lyrics?\s*video|lyrics?|m/?v|hd|hq|4k|full\s*song)\s*[)\]]"#, options: .caseInsensitive),
        try! NSRegularExpression(pattern: #"\s*[(\[]\s*official\s*[)\]]"#, options: .caseInsensitive)
    ]
}

// MARK: - Serializer

public enum LyricsSerializer {
    public static let maxLyricsChars = 64_000
    public static let wordLyricsField = "BITCHORD_LYRICS"
    public static let alignmentMarker = "<R>"

    public static func fromLines(source: LyricsSource, lines: [LyricLine]) -> LyricsArtifact? {
        guard lines.contains(where: { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
        let wordSynced = lines.contains { $0.isWordSynced }
        let content = toLrc(lines, wordSynced: wordSynced)
        guard content.count <= maxLyricsChars else { return nil }
        return LyricsArtifact(
            source: source,
            format: wordSynced ? .enhancedLrc : .lrc,
            content: content,
            lines: lines
        )
    }

    public static func toLrc(_ lines: [LyricLine], wordSynced: Bool? = nil) -> String {
        guard !lines.isEmpty else { return "" }
        let useWords = wordSynced ?? lines.contains { $0.isWordSynced }
        if !useWords && lines.allSatisfy({ $0.timeMs <= 0 }) {
            return lines.map { flattenedText($0) }.joined(separator: "\n")
        }
        return lines.sorted { $0.timeMs < $1.timeMs }.map { line in
            let prefix = stamp(line.timeMs)
            if !useWords || !line.isWordSynced {
                return prefix + flattenedText(line)
            }
            var body = ""
            if line.alignment == .end {
                body += alignmentMarker
            }
            let combinedWords: [LyricWord] = {
                if let bg = line.background, !bg.words.isEmpty {
                    return line.words + bg.words
                }
                return line.words
            }()
            var lastStamp: Int64 = 0
            for (idx, word) in combinedWords.enumerated() {
                if idx > 0 { body += " " }
                let s = max(lastStamp, word.startMs)
                lastStamp = s
                body += "<\(stampInner(s))>\(word.text)"
            }
            if let lastWord = combinedWords.last {
                let end = max(lastStamp, lastWord.endMs)
                body += "<\(stampInner(end))>"
            }
            return prefix + body
        }.joined(separator: "\n")
    }

    public static func toEnhancedLrc(_ lines: [LyricLine]) -> String {
        guard !lines.isEmpty else { return "" }
        guard lines.contains(where: { $0.isWordSynced || $0.background?.isWordSynced == true }) else { return "" }
        return toLrc(lines, wordSynced: true)
    }

    public static func plainText(_ lines: [LyricLine]) -> String {
        lines.map { flattenedText($0) }.joined(separator: "\n")
    }

    public static func stamp(_ timeMs: Int64) -> String {
        "[\(stampInner(timeMs))]"
    }

    private static func flattenedText(_ line: LyricLine) -> String {
        if let bg = line.background {
            return "\(line.text) \(bg.text)".trimmingCharacters(in: .whitespaces)
        }
        return line.text
    }

    private static func stampInner(_ timeMs: Int64) -> String {
        let total = max(Int64(0), timeMs)
        let mins = total / 60_000
        let secs = (total % 60_000) / 1_000
        let centis = (total % 1_000) / 10
        return String(format: "%02lld:%02lld.%02lld", mins, secs, centis)
    }
}
