// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

// MARK: - LRC & Enhanced (A2) LRC Parser

public enum LrcParser {
    private static let stampRegex = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})[.:](\d{2,3})]"#)
    private static let wordStampRegex = try! NSRegularExpression(pattern: #"<(\d{1,3}):(\d{2})[.:](\d{2,3})>"#)
    private static let idTagRegex = try! NSRegularExpression(pattern: #"^\[[A-Za-z#]+:[^\]]*]$"#)

    public static func isIdHeaderTag(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return idTagRegex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) != nil
    }

    public static func parse(_ lrc: String) -> [LyricLine] {
        var parsed: [LyricLine] = []
        lrc.enumerateLines { rawLine, _ in
            let line = rawLine
            let nsLine = line as NSString
            var stamps: [(range: NSRange, ms: Int64)] = []
            var searchStart = 0

            while searchStart < nsLine.length {
                let searchRange = NSRange(location: searchStart, length: nsLine.length - searchStart)
                guard let match = stampRegex.firstMatch(in: line, range: searchRange) else { break }
                if let prev = stamps.last {
                    let betweenRange = NSRange(location: prev.range.location + prev.range.length, length: match.range.location - (prev.range.location + prev.range.length))
                    let between = nsLine.substring(with: betweenRange)
                    if !between.trimmingCharacters(in: .whitespaces).isEmpty { break }
                } else {
                    let leading = nsLine.substring(to: match.range.location)
                    if !leading.trimmingCharacters(in: .whitespaces).isEmpty { break }
                }
                let mins = Int64(nsLine.substring(with: match.range(at: 1))) ?? 0
                let secs = Int64(nsLine.substring(with: match.range(at: 2))) ?? 0
                let fracStr = nsLine.substring(with: match.range(at: 3))
                let fracVal = Int64(fracStr) ?? 0
                let fracMs = fracStr.count == 3 ? fracVal : fracVal * 10
                stamps.append((match.range, mins * 60_000 + secs * 1_000 + fracMs))
                searchStart = match.range.location + match.range.length
            }

            guard let lastStamp = stamps.last else { return }
            let rawBody = nsLine.substring(from: lastStamp.range.location + lastStamp.range.length)
            let alignment: LyricAlignment
            let body: String
            if rawBody.hasPrefix(LyricsSerializer.alignmentMarker) {
                alignment = .end
                body = String(rawBody.dropFirst(LyricsSerializer.alignmentMarker.count))
            } else {
                alignment = .start
                body = rawBody
            }

            let plainText = wordStampRegex.stringByReplacingMatches(
                in: body,
                range: NSRange(body.startIndex..., in: body),
                withTemplate: ""
            ).trimmingCharacters(in: .whitespacesAndNewlines)

            let words = parseWordRuns(body)
            for s in stamps {
                parsed.append(
                    LyricLine(
                        timeMs: s.ms,
                        text: plainText,
                        words: words,
                        alignment: alignment
                    )
                )
            }
        }

        let sorted = parsed.sorted { $0.timeMs < $1.timeMs }
        var kept: [LyricLine] = []
        for (idx, line) in sorted.enumerated() {
            if !line.isGap {
                kept.append(line)
                continue
            }
            if idx + 1 >= sorted.count {
                kept.append(line) // trailing closing stamp
            } else if sorted[idx + 1].timeMs - line.timeMs >= 4_000 {
                kept.append(line)
            }
        }

        if let first = kept.first, !first.isGap, first.timeMs >= 4_000 {
            kept.insert(LyricLine(timeMs: 0, text: ""), at: 0)
        }
        return kept.indexedIds()
    }

    private static func parseWordRuns(_ body: String) -> [LyricWord] {
        let nsBody = body as NSString
        let matches = wordStampRegex.matches(in: body, range: NSRange(location: 0, length: nsBody.length))
        guard !matches.isEmpty else { return [] }

        var rawRuns: [(startMs: Int64, text: String)] = []
        for (idx, match) in matches.enumerated() {
            let startMs = msOf(match: match, in: nsBody)
            let textStart = match.range.location + match.range.length
            let textEnd = idx + 1 < matches.count ? matches[idx + 1].range.location : nsBody.length
            let slice = nsBody.substring(with: NSRange(location: textStart, length: max(0, textEnd - textStart)))
            rawRuns.append((startMs, slice))
        }

        let timedRuns = rawRuns.enumerated().map { idx, entry -> TimedRun in
            let nextStart = idx + 1 < rawRuns.count ? rawRuns[idx + 1].startMs : entry.startMs
            return TimedRun(startMs: entry.startMs, endMs: nextStart, raw: entry.text)
        }
        return wordsFromRuns(timedRuns)
    }

    private static func msOf(match: NSTextCheckingResult, in nsString: NSString) -> Int64 {
        let mins = Int64(nsString.substring(with: match.range(at: 1))) ?? 0
        let secs = Int64(nsString.substring(with: match.range(at: 2))) ?? 0
        let fracStr = nsString.substring(with: match.range(at: 3))
        let fracVal = Int64(fracStr) ?? 0
        let fracMs = fracStr.count == 3 ? fracVal : fracVal * 10
        return mins * 60_000 + secs * 1_000 + fracMs
    }
}

public enum EnhancedLrcParser {
    private static let lineRegex = try! NSRegularExpression(pattern: #"^\[(\d{1,3}):(\d{2})[.:](\d{2,3})](.*)$"#)
    private static let wordRegex = try! NSRegularExpression(pattern: #"<(\d{1,3}):(\d{2})[.:](\d{2,3})>([^<]*)"#)
    private static let hexEntityRegex = try! NSRegularExpression(pattern: #"&#x([0-9a-fA-F]+);"#)
    private static let decEntityRegex = try! NSRegularExpression(pattern: #"&#(\d+);"#)
    private static let tailMs: Int64 = 500

    private struct Row {
        let timeMs: Int64
        let words: [(startMs: Int64, rawText: String)]
        let plain: String
    }

    public static func parse(_ lrc: String) -> [LyricLine] {
        var rows: [Row] = []
        lrc.enumerateLines { rawLine, _ in
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let nsTrimmed = trimmed as NSString
            guard let lineMatch = lineRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: nsTrimmed.length)) else { return }

            let lineTime = stampMs(
                nsTrimmed.substring(with: lineMatch.range(at: 1)),
                nsTrimmed.substring(with: lineMatch.range(at: 2)),
                nsTrimmed.substring(with: lineMatch.range(at: 3))
            )
            let rest = nsTrimmed.substring(with: lineMatch.range(at: 4))
            let nsRest = rest as NSString
            let wordMatches = wordRegex.matches(in: rest, range: NSRange(location: 0, length: nsRest.length))
            let words: [(Int64, String)] = wordMatches.map { m in
                let ms = stampMs(
                    nsRest.substring(with: m.range(at: 1)),
                    nsRest.substring(with: m.range(at: 2)),
                    nsRest.substring(with: m.range(at: 3))
                )
                let txt = decodeEntities(nsRest.substring(with: m.range(at: 4)))
                return (ms, txt)
            }
            rows.append(Row(timeMs: lineTime, words: words, plain: rest.trimmingCharacters(in: .whitespacesAndNewlines)))
        }

        let sorted = rows.sorted { $0.timeMs < $1.timeMs }
        guard sorted.contains(where: { !$0.words.isEmpty }) else { return [] }

        var lines: [LyricLine] = []
        for (idx, row) in sorted.enumerated() {
            if row.words.isEmpty {
                let text = decodeEntities(row.plain)
                if !text.isEmpty {
                    lines.append(LyricLine(timeMs: row.timeMs, text: text))
                }
                continue
            }
            let lineEnd = idx + 1 < sorted.count ? sorted[idx + 1].timeMs : (row.words.last!.startMs + tailMs)
            let runs = row.words.enumerated().map { i, item -> TimedRun in
                let end = i + 1 < row.words.count ? row.words[i + 1].startMs : lineEnd
                return TimedRun(startMs: item.startMs, endMs: end, raw: item.rawText)
            }
            let words = wordsFromRuns(runs)
            guard !words.isEmpty else { continue }
            lines.append(
                LyricLine(
                    timeMs: min(row.timeMs, words[0].startMs),
                    text: words.map(\.text).joined(separator: " "),
                    words: words
                )
            )
        }
        return lines.withInstrumentalGaps().indexedIds()
    }

    public static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = replaceEntities(in: text, regex: hexEntityRegex, radix: 16)
        out = replaceEntities(in: out, regex: decEntityRegex, radix: 10)
        return out
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func replaceEntities(in text: String, regex: NSRegularExpression, radix: Int) -> String {
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var result = ""
        var cursor = 0
        for m in matches {
            result += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            let digits = ns.substring(with: m.range(at: 1))
            if let code = UInt32(digits, radix: radix), let scalar = UnicodeScalar(code) {
                result.append(Character(scalar))
            } else {
                result += ns.substring(with: m.range)
            }
            cursor = m.range.location + m.range.length
        }
        result += ns.substring(from: cursor)
        return result
    }

    private static func stampMs(_ minsStr: String, _ secsStr: String, _ fracStr: String) -> Int64 {
        let mins = Int64(minsStr) ?? 0
        let secs = Int64(secsStr) ?? 0
        let frac = Int64(fracStr) ?? 0
        let fracMs = fracStr.count == 3 ? frac : frac * 10
        return mins * 60_000 + secs * 1_000 + fracMs
    }
}

// MARK: - Apple Music TTML Parser

public enum TtmlParser {
    public static func parse(_ ttml: String) -> [LyricLine] {
        guard let data = ttml.data(using: .utf8) else { return [] }
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false
        let delegate = TtmlXMLDelegate()
        parser.delegate = delegate
        guard parser.parse() else { return [] }

        let sung = delegate.paragraphs.sorted { $0.line.timeMs < $1.line.timeMs }
        let alignments = computeLineAlignments(singers: sung.map(\.agent), types: delegate.agentTypes)
        let mapped = sung.enumerated().map { idx, item in
            item.line.withAlignment(alignments[idx])
        }
        return mapped.withInstrumentalGaps().indexedIds()
    }

    public static func parseTime(_ value: String?) -> Int64? {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.hasSuffix("ms") {
            return Double(raw.dropLast(2)).map { Int64($0) }
        }
        let stripped = raw.hasSuffix("s") ? String(raw.dropLast()) : raw
        let parts = stripped.split(separator: ":").map(String.init)
        let seconds: Double?
        switch parts.count {
        case 1:
            seconds = Double(parts[0])
        case 2:
            if let m = Double(parts[0]), let s = Double(parts[1]) {
                seconds = m * 60 + s
            } else {
                seconds = nil
            }
        case 3:
            if let h = Double(parts[0]), let m = Double(parts[1]), let s = Double(parts[2]) {
                seconds = h * 3600 + m * 60 + s
            } else {
                seconds = nil
            }
        default:
            seconds = nil
        }
        return seconds.map { Int64($0 * 1000) }
    }
}

private final class TtmlXMLDelegate: NSObject, XMLParserDelegate {
    private static let skippedRoles: Set<String> = ["x-translation", "x-roman"]
    private static let backgroundRole = "x-bg"

    private final class ElementNode {
        let name: String
        let attributes: [String: String]
        var children: [ElementNode] = []
        var textSegments: [(childIndex: Int, text: String)] = []
        var orderedNodes: [NodeItem] = []

        enum NodeItem {
            case element(ElementNode)
            case text(String)
        }

        init(name: String, attributes: [String: String]) {
            self.name = name
            self.attributes = attributes
        }

        func qualified(_ key: String) -> String {
            if let exact = attributes[key], !exact.isEmpty { return exact }
            let local = key.split(separator: ":").last.map(String.init) ?? key
            for (k, v) in attributes where k == local || k.hasSuffix(":\(local)") {
                if !v.isEmpty { return v }
            }
            return ""
        }

        var fullText: String {
            var out = ""
            for item in orderedNodes {
                switch item {
                case .text(let t): out += t
                case .element(let e): out += e.fullText
                }
            }
            return out
        }

        var hasTimedChild: Bool {
            for item in orderedNodes {
                if case .element(let child) = item {
                    if !(child.attributes["begin"] ?? "").isEmpty || child.hasTimedChild {
                        return true
                    }
                }
            }
            return false
        }
    }

    private enum Piece {
        case text(String)
        case timed(text: String, startMs: Int64, endMs: Int64)
    }

    var agentTypes: [String: String] = [:]
    var paragraphs: [(line: LyricLine, agent: String?)] = []

    private var activeParagraph: ElementNode?
    private var stack: [ElementNode] = []

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if local == "agent" {
            let node = ElementNode(name: elementName, attributes: attributeDict)
            let id = node.qualified("xml:id")
            let type = attributeDict["type"] ?? ""
            if !id.isEmpty && !type.isEmpty {
                agentTypes[id] = type
            }
            return
        }

        let node = ElementNode(name: elementName, attributes: attributeDict)
        if local == "p" && activeParagraph == nil {
            activeParagraph = node
            stack = [node]
        } else if let parent = stack.last {
            parent.orderedNodes.append(.element(node))
            stack.append(node)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard let top = stack.last else { return }
        top.orderedNodes.append(.text(string))
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        guard !stack.isEmpty else { return }
        let popped = stack.removeLast()
        if popped === activeParagraph {
            if let built = buildLine(from: popped) {
                let agent = popped.qualified("ttm:agent")
                paragraphs.append((built, agent.isEmpty ? nil : agent))
            }
            activeParagraph = nil
        }
    }

    private func buildLine(from paragraph: ElementNode) -> LyricLine? {
        var pieces: [Piece] = []
        var backingPieces: [Piece] = []
        collect(node: paragraph, inBackground: false, out: &pieces, backing: &backingPieces)

        let words = mergeIntoWords(pieces)
        let backingWords = mergeIntoWords(backingPieces)
        let backing: LyricLine? = backingWords.isEmpty ? nil : LyricLine(
            timeMs: backingWords[0].startMs,
            text: backingWords.map(\.text).joined(separator: " "),
            words: backingWords
        )

        if words.isEmpty {
            let text = paragraph.fullText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, let begin = TtmlParser.parseTime(paragraph.attributes["begin"]) else { return nil }
            let end = TtmlParser.parseTime(paragraph.attributes["end"]).flatMap { $0 > begin ? $0 : nil }
            return LyricLine(timeMs: begin, text: text, sungUntilMs: end)
        }

        let begin = TtmlParser.parseTime(paragraph.attributes["begin"]) ?? words[0].startMs
        return LyricLine(
            timeMs: min(begin, words[0].startMs),
            text: words.map(\.text).joined(separator: " "),
            words: words,
            background: backing
        )
    }

    private func collect(node: ElementNode, inBackground: Bool, out: inout [Piece], backing: inout [Piece]) {
        for item in node.orderedNodes {
            switch item {
            case .text(let t):
                guard !t.isEmpty else { continue }
                if inBackground {
                    backing.append(.text(t))
                } else {
                    out.append(.text(t))
                }
            case .element(let child):
                let role = child.qualified("ttm:role")
                if Self.skippedRoles.contains(role) { continue }
                let nextBg = inBackground || (role == Self.backgroundRole)
                if let begin = TtmlParser.parseTime(child.attributes["begin"]),
                   let end = TtmlParser.parseTime(child.attributes["end"]),
                   !child.hasTimedChild {
                    let piece = Piece.timed(text: child.fullText, startMs: begin, endMs: end)
                    if nextBg {
                        backing.append(piece)
                    } else {
                        out.append(piece)
                    }
                } else {
                    collect(node: child, inBackground: nextBg, out: &out, backing: &backing)
                }
            }
        }
    }

    private func mergeIntoWords(_ pieces: [Piece]) -> [LyricWord] {
        var words: [LyricWord] = []
        var current = ""
        var syllables: [LyricSyllable] = []
        var start: Int64 = 0
        var end: Int64 = 0
        var timed = false

        func flush() {
            let text = current.trimmingCharacters(in: .whitespacesAndNewlines)
            current = ""
            if !text.isEmpty && timed {
                words.append(
                    LyricWord(
                        startMs: start,
                        endMs: end,
                        text: text,
                        syllables: LyricSyllable.normalized(syllables, length: text.count)
                    )
                )
            }
            syllables.removeAll(keepingCapacity: true)
            timed = false
        }

        for piece in pieces {
            switch piece {
            case .text(let text):
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    flush()
                } else if timed {
                    current += text
                }
            case .timed(let text, let s, let e):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                if text.first?.isWhitespace == true { flush() }
                if current.isEmpty { start = s }
                let from = current.count
                current += trimmed
                syllables.append(LyricSyllable(startMs: s, endMs: e, startChar: from, endChar: current.count))
                end = e
                timed = true
                if text.last?.isWhitespace == true { flush() }
            }
        }
        flush()
        return words
    }
}

// MARK: - Karaoke LRC (QQ QRC / NetEase YRC) & Unwrapper

public enum KaraokeLrcParser {
    private static let lineRegex = try! NSRegularExpression(pattern: #"^\[(\d{1,8}),(\d{1,8})](.*)$"#)
    private static let prefixWordRegex = try! NSRegularExpression(pattern: #"\((\d{1,8}),(\d{1,8})(?:,\d{1,8})?\)([^()]*)"#)
    private static let suffixWordRegex = try! NSRegularExpression(pattern: #"([^()]*)\((\d{1,8}),(\d{1,8})(?:,\d{1,8})?\)"#)
    private static let wordTimeRegex = try! NSRegularExpression(pattern: #"\(\d{1,8},\d{1,8}(?:,\d{1,8})?\)"#)
    private static let lyricContentRegex = try! NSRegularExpression(pattern: #"LyricContent\s*=\s*\"([^\"]*)\""#, options: .caseInsensitive)

    public static func looksLike(_ raw: String) -> Bool {
        let content = extractLyricContent(raw)
        var matched = false
        content.enumerateLines { line, stop in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let ns = trimmed as NSString
            guard let lineMatch = lineRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) else { return }
            let body = ns.substring(with: lineMatch.range(at: 3))
            let nsBody = body as NSString
            let range = NSRange(location: 0, length: nsBody.length)
            if prefixWordRegex.firstMatch(in: body, range: range) != nil ||
                suffixWordRegex.firstMatch(in: body, range: range) != nil {
                matched = true
                stop = true
            }
        }
        return matched
    }

    public static func parse(_ raw: String) -> [LyricLine] {
        let content = extractLyricContent(raw)
        var rows: [LyricLine] = []
        content.enumerateLines { source, _ in
            let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
            let ns = trimmed as NSString
            guard let match = lineRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) else { return }
            let lineStart = Int64(ns.substring(with: match.range(at: 1))) ?? 0
            let lineDur = Int64(ns.substring(with: match.range(at: 2))) ?? 0
            let body = ns.substring(with: match.range(at: 3))
            let nsBody = body as NSString
            let bodyRange = NSRange(location: 0, length: nsBody.length)

            let prefixRuns = prefixWordRegex.matches(in: body, range: bodyRange).map { m -> TimedRun in
                let start = Int64(nsBody.substring(with: m.range(at: 1))) ?? lineStart
                let dur = Int64(nsBody.substring(with: m.range(at: 2))) ?? 0
                let text = nsBody.substring(with: m.range(at: 3))
                return TimedRun(startMs: start, endMs: start + max(0, dur), raw: text)
            }
            let suffixRuns = suffixWordRegex.matches(in: body, range: bodyRange).map { m -> TimedRun in
                let text = nsBody.substring(with: m.range(at: 1))
                let start = Int64(nsBody.substring(with: m.range(at: 2))) ?? lineStart
                let dur = Int64(nsBody.substring(with: m.range(at: 3))) ?? 0
                return TimedRun(startMs: start, endMs: start + max(0, dur), raw: text)
            }
            let words = !prefixRuns.isEmpty ? wordsFromRuns(prefixRuns) : wordsFromRuns(suffixRuns)
            if !words.isEmpty {
                rows.append(
                    LyricLine(
                        timeMs: min(lineStart, words[0].startMs),
                        text: words.map(\.text).joined(separator: " "),
                        words: words
                    )
                )
            } else {
                let fallback = wordTimeRegex.stringByReplacingMatches(in: body, range: bodyRange, withTemplate: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !fallback.isEmpty {
                    rows.append(LyricLine(timeMs: lineStart, text: fallback, sungUntilMs: lineDur > 0 ? lineStart + lineDur : nil))
                }
            }
        }
        return rows.sorted { $0.timeMs < $1.timeMs }.withInstrumentalGaps().indexedIds()
    }

    private static func extractLyricContent(_ raw: String) -> String {
        let ns = raw as NSString
        if let m = lyricContentRegex.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) {
            return ns.substring(with: m.range(at: 1))
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&apos;", with: "'")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&amp;", with: "&")
        }
        return raw
    }
}

public enum ProviderLyricsParser {
    private static let contentKeys = [
        "ttml", "ttmlContent", "lyrics", "lrc", "content", "text",
        "plainLyrics", "syncedLyrics", "line", "lines", "lyric",
        "data", "result", "response"
    ]

    public static func parse(_ raw: String) -> [LyricLine]? {
        guard let unwrapped = unwrap(raw) else { return nil }
        let content = unescapeTtml(unwrapped)
        let lines: [LyricLine]
        let lower = content.lowercased()
        if lower.contains("<tt ") || lower.contains("<tt>") || lower.contains("http://www.w3.org/ns/ttml") {
            lines = TtmlParser.parse(content)
        } else if KaraokeLrcParser.looksLike(content) {
            lines = KaraokeLrcParser.parse(content)
        } else if content.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") {
            lines = []
        } else {
            let enh = EnhancedLrcParser.parse(content)
            if !enh.isEmpty {
                lines = enh
            } else {
                let lrc = LrcParser.parse(content)
                lines = !lrc.isEmpty ? lrc : parsePlain(content)
            }
        }
        return lines.contains(where: { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }) ? lines.indexedIds() : nil
    }

    private static func parsePlain(_ content: String) -> [LyricLine] {
        let lower = content.lowercased()
        if lower.contains("lyrics not found") || lower.contains("lyric not found") || lower.contains("lyrics unavailable") {
            return []
        }
        var out: [LyricLine] = []
        content.enumerateLines { line, _ in
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty && !LrcParser.isIdHeaderTag(t) {
                out.append(LyricLine(timeMs: 0, text: t))
            }
        }
        return out
    }

    private static func unwrap(_ raw: String) -> String? {
        var value = raw.replacingOccurrences(of: "\u{FEFF}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("```") {
            var lines = value.components(separatedBy: .newlines)
            if !lines.isEmpty { lines.removeFirst() }
            if lines.last?.trimmingCharacters(in: .whitespaces) == "```" { lines.removeLast() }
            value = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !value.isEmpty else { return nil }
        if let data = value.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) {
            return extract(json)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        }
        return value
    }

    private static func extract(_ element: Any) -> String? {
        if let str = element as? String {
            let t = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if (t.hasPrefix("{") || t.hasPrefix("[")),
               let data = t.data(using: .utf8),
               let nested = try? JSONSerialization.jsonObject(with: data),
               nested is [String: Any] || nested is [Any] {
                return extract(nested)
            }
            return t
        }
        if let arr = element as? [Any] {
            let joined = arr.compactMap { extract($0) }.joined(separator: "\n")
            return joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : joined
        }
        if let dict = element as? [String: Any] {
            if (dict["isError"] as? Bool) == true || (dict["ok"] as? Bool) == false {
                return nil
            }
            if let err = dict["error"], !(err is NSNull) {
                if let b = err as? Bool, b { return nil }
                if let s = err as? String, !s.isEmpty { return nil }
            }
            for key in contentKeys {
                if let val = dict[key], let extracted = extract(val) {
                    return extracted
                }
            }
            if let meta = dict["metadata"] as? [String: Any], let extracted = extract(meta) {
                return extracted
            }
            if let words = dict["words"], let extracted = extract(words) {
                return extracted
            }
        }
        return nil
    }

    private static func unescapeTtml(_ value: String) -> String {
        guard value.range(of: "&lt;tt", options: .caseInsensitive) != nil else { return value }
        return value
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
