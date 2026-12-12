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

    public var isWordSynced: Bool { lines.contains { $0.isWordSynced } }
    public var isSynced: Bool { lines.contains { $0.timeMs > 0 } }

    public init(
        source: LyricsSource,
        lines: [LyricLine],
        artifact: LyricsArtifact? = nil,
        isNativeWordSynced: Bool? = nil,
        isAutoEstimated: Bool = false
    ) {
        self.source = source
        self.lines = lines
        self.artifact = artifact
        self.isNativeWordSynced = isNativeWordSynced ?? lines.contains { $0.isWordSynced }
        self.isAutoEstimated = isAutoEstimated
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

        let introMs = Swift.min(Int64(14_000), Swift.max(Int64(3_500), Int64(Double(trackDurationMs) * 0.05)))
        let outroMs = Swift.min(Int64(15_000), Swift.max(Int64(4_000), Int64(Double(trackDurationMs) * 0.06)))
        let usableMs = Swift.max(Int64(singableIndices.count * 800), trackDurationMs - introMs - outroMs)

        // Compute weight per singable line (syllables + stanza break pause if preceded by section/empty line)
        var lineWeights: [Int: Double] = [:]
        var totalWeight = 0.0
        for (pos, idx) in singableIndices.enumerated() {
            let line = self[idx]
            let tokens = line.text.split(whereSeparator: \.isWhitespace).map(String.init)
            let syllables = tokens.reduce(0) { $0 + Self.syllableCount(of: $1) }
            let hadBreakBefore = pos > 0 && (idx - 1 > singableIndices[pos - 1])
            let breakBonus = hadBreakBefore ? 2.4 : 0.0
            let w = Double(Swift.max(3, syllables)) + 1.5 + breakBonus
            lineWeights[idx] = w
            totalWeight += w
        }
        totalWeight = Swift.max(1.0, totalWeight)

        var assignedTimes: [Int: (start: Int64, end: Int64)] = [:]
        var cursor = Double(introMs)
        for idx in singableIndices {
            let w = lineWeights[idx] ?? 4.0
            let span = (w / totalWeight) * Double(usableMs)
            let start = Int64(cursor.rounded())
            let end = Swift.max(start + 600, Int64((cursor + span * 0.88).rounded()))
            assignedTimes[idx] = (start, end)
            cursor += span
        }

        // Map all lines, placing section headers just before their next singable line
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

    private static func syllableCount(of word: String) -> Int {
        let vowelScalars: Set<UnicodeScalar> = Set("aeiouáéíóúüAEIOUÁÉÍÓÚÜyY".unicodeScalars)
        var count = 0
        var inVowelGroup = false
        for scalar in word.unicodeScalars {
            let isVowel = vowelScalars.contains(scalar)
            if isVowel && !inVowelGroup {
                count += 1
            }
            inVowelGroup = isVowel
        }
        return Swift.max(1, count)
    }

    private static func synthesizeWords(
        text: String,
        startMs: Int64,
        sungUntilMs: Int64?,
        nextLineTimeMs: Int64?
    ) -> [LyricWord] {
        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return [] }

        let totalSyllables = tokens.reduce(0) { $0 + syllableCount(of: $1) }
        let naturalMax = Int64(Swift.min(7_500, Swift.max(1_050, totalSyllables * 300)))
        let rawEnd: Int64
        if let explicitEnd = sungUntilMs, explicitEnd > startMs + 220 {
            rawEnd = explicitEnd
        } else if let nextMs = nextLineTimeMs, nextMs > startMs + 220 {
            rawEnd = Swift.min(nextMs - 140, startMs + naturalMax)
        } else {
            rawEnd = startMs + naturalMax
        }
        let attackMs: Int64 = tokens.count > 1 ? 25 : 0
        let effectiveStart = startMs + attackMs
        let totalSpan = Swift.max(Int64(tokens.count * 100), rawEnd - effectiveStart)

        let weights: [Double] = tokens.enumerated().map { idx, token in
            let syl = Double(syllableCount(of: token))
            let charFactor = Double(token.count) * 0.35
            let punctBonus: Double
            if let last = token.last {
                switch last {
                case ",", ";", ":": punctBonus = 0.85
                case ".", "!", "?", "…": punctBonus = 1.15
                default: punctBonus = 0
                }
            } else {
                punctBonus = 0
            }
            // Final word of a vocal phrase is naturally held slightly longer
            let phraseEndFactor = (idx == tokens.count - 1 && tokens.count > 1) ? 1.32 : 1.0
            return Swift.max(1.2, (syl + charFactor + punctBonus) * phraseEndFactor)
        }
        let totalWeight = Swift.max(1.0, weights.reduce(0, +))

        var cursor = Double(effectiveStart)
        var result: [LyricWord] = []
        result.reserveCapacity(tokens.count)

        for (i, token) in tokens.enumerated() {
            let share = (weights[i] / totalWeight) * Double(totalSpan)
            let wStart = Int64(cursor.rounded())
            let wEnd = (i == tokens.count - 1)
                ? effectiveStart + totalSpan
                : Swift.max(wStart + 70, Int64((cursor + share).rounded()))
            result.append(LyricWord(startMs: wStart, endMs: wEnd, text: token))
            cursor += share
        }
        return result
    }

    func indexedIds() -> [LyricLine] {
        enumerated().map { idx, line in line.withId(idx) }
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
