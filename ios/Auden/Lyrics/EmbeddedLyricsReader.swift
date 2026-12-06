// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

/// Reads lyrics from local sidecars (`.ttml`, `.lrc`) and embedded audio container tags
/// (MP4/M4A `©lyr`/`BITCHORD_LYRICS`, MP3 ID3v2 `USLT`/`ULT`, FLAC VorbisComment, Matroska/WebM).
public enum EmbeddedLyricsReader {
    public static let maxTagBytes = 8 * 1024 * 1024

    public static func read(fileURL: URL) -> LyricsArtifact? {
        if let sidecar = readSidecar(for: fileURL) {
            return sidecar
        }
        guard let bytes = readHeadBytes(fileURL: fileURL, maxBytes: maxTagBytes),
              let raw = fromBytes(bytes),
              let lines = lines(from: raw)?.withBackgroundVocals().indexedIds() else {
            return nil
        }
        let format: LyricsArtifactFormat = lines.contains(where: { $0.isWordSynced }) ? .enhancedLrc : .lrc
        return LyricsArtifact(source: .lrclib, format: format, content: raw, lines: lines)
    }

    public static func readSidecar(for fileURL: URL) -> LyricsArtifact? {
        let dir = fileURL.deletingLastPathComponent()
        let stem = fileURL.deletingPathExtension().lastPathComponent
        var candidates: [URL] = [
            dir.appendingPathComponent("\(stem).ttml"),
            dir.appendingPathComponent("\(stem).TTML"),
            dir.appendingPathComponent("\(stem).lrc"),
            dir.appendingPathComponent("\(stem).LRC")
        ]
        if fileURL.pathExtension.lowercased() == "m3u8" {
            candidates.insert(dir.appendingPathComponent("lyrics.lrc"), at: 0)
            candidates.insert(dir.appendingPathComponent("lyrics.ttml"), at: 0)
        }

        for candidate in candidates {
            guard FileManager.default.fileExists(atPath: candidate.path),
                  let attrs = try? FileManager.default.attributesOfItem(atPath: candidate.path),
                  let size = attrs[.size] as? NSNumber,
                  size.intValue > 0 && size.intValue <= maxTagBytes,
                  let content = try? String(contentsOf: candidate, encoding: .utf8),
                  !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                continue
            }
            if candidate.pathExtension.lowercased() == "ttml" {
                let parsed = TtmlParser.parse(content).withBackgroundVocals().indexedIds()
                if !parsed.isEmpty {
                    return LyricsArtifact(source: .betterLyrics, format: .ttml, content: content, lines: parsed)
                }
            } else if let parsed = lines(from: content)?.withBackgroundVocals().indexedIds() {
                let isEnhanced = parsed.contains(where: { $0.isWordSynced })
                return LyricsArtifact(
                    source: isEnhanced ? .betterLyrics : .lrclib,
                    format: isEnhanced ? .enhancedLrc : .lrc,
                    content: content,
                    lines: parsed
                )
            }
        }
        return nil
    }

    public static func lines(from raw: String) -> [LyricLine]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().contains("<tt") {
            let ttml = TtmlParser.parse(trimmed)
            if !ttml.isEmpty { return ttml }
        }
        let enh = EnhancedLrcParser.parse(trimmed)
        if enh.contains(where: { !$0.text.isEmpty }) {
            return enh
        }
        let synced = LrcParser.parse(trimmed)
        if synced.contains(where: { !$0.text.isEmpty }) {
            return synced
        }
        var plain: [LyricLine] = []
        trimmed.enumerateLines { line, _ in
            let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty && !LrcParser.isIdHeaderTag(clean) {
                plain.append(LyricLine(timeMs: 0, text: clean))
            }
        }
        return plain.isEmpty ? nil : plain.indexedIds()
    }

    public static func isSynced(_ lines: [LyricLine]) -> Bool {
        lines.contains { $0.timeMs > 0 }
    }

    public static func fromBytes(_ data: Data) -> String? {
        let bytes = [UInt8](data)
        let found: String?
        if bytes.starts(with: flacMagic) {
            found = parseFlac(bytes)
        } else if bytes.starts(with: matroskaMagic) {
            found = parseMatroska(bytes)
        } else if isMp4(bytes) {
            found = parseMp4(bytes)
        } else if bytes.starts(with: id3Magic) {
            found = parseId3(bytes)
        } else {
            found = nil
        }
        guard let trimmed = found, !trimmed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return trimmed
    }

    // MARK: - Container Parsers

    private static let flacMagic = Array("fLaC".utf8)
    private static let id3Magic = Array("ID3".utf8)
    private static let matroskaMagic: [UInt8] = [0x1A, 0x45, 0xDF, 0xA3]
    private static let dataAtom = Array("data".utf8)
    private static let lyrAtom: [UInt8] = [0xA9, 0x6C, 0x79, 0x72] // ©lyr
    private static let wordLyricsBytes = Array(LyricsSerializer.wordLyricsField.utf8)
    private static let idTagName: [UInt8] = [0x45, 0xA3]
    private static let idTagString: [UInt8] = [0x44, 0x87]

    private static func readHeadBytes(fileURL: URL, maxBytes: Int) -> Data? {
        let accessed = fileURL.startAccessingSecurityScopedResource()
        defer { if accessed { fileURL.stopAccessingSecurityScopedResource() } }
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: maxBytes)
    }

    private static func isMp4(_ b: [UInt8]) -> Bool {
        b.count > 12 && b[4] == 0x66 && b[5] == 0x74 && b[6] == 0x79 && b[7] == 0x70 // ftyp
    }

    private static func parseMp4(_ bytes: [UInt8]) -> String? {
        guard let moov = topLevelBox(bytes, type: "moov") else { return nil }
        return ilstText(bytes, from: moov.lowerBound, end: moov.upperBound, freeform: true)
            ?? ilstText(bytes, from: moov.lowerBound, end: moov.upperBound, freeform: false)
    }

    private static func topLevelBox(_ bytes: [UInt8], type: String) -> Range<Int>? {
        var pos = 0
        let target = Array(type.utf8)
        while pos + 8 <= bytes.count {
            let declared = readU32(bytes, offset: pos)
            var headerLen = 8
            var size = UInt64(declared)
            if declared == 1 {
                if pos + 16 > bytes.count { return nil }
                size = readU64(bytes, offset: pos + 8)
                headerLen = 16
            } else if declared == 0 {
                size = UInt64(bytes.count - pos)
            }
            guard size >= UInt64(headerLen), size <= UInt64(Int.max) else { return nil }
            let end = min(bytes.count, pos + Int(size))
            if bytes[pos + 4] == target[0],
               bytes[pos + 5] == target[1],
               bytes[pos + 6] == target[2],
               bytes[pos + 7] == target[3] {
                return pos..<end
            }
            pos += Int(size)
        }
        return nil
    }

    private static func ilstText(_ bytes: [UInt8], from: Int, end: Int, freeform: Bool) -> String? {
        let marker = freeform ? wordLyricsBytes : lyrAtom
        var at = from
        while let found = indexOf(marker, in: bytes, from: at, until: end) {
            guard let dataPos = indexOf(dataAtom, in: bytes, from: found, until: end) else { return nil }
            if let value = dataText(bytes, dataAt: dataPos, end: end) {
                return value
            }
            at = found + marker.count
        }
        return nil
    }

    private static func dataText(_ bytes: [UInt8], dataAt: Int, end: Int) -> String? {
        let start = dataAt - 4
        guard start >= 0, dataAt + 12 <= end else { return nil }
        let size = Int(readU32(bytes, offset: start))
        guard size > 16, start + size <= end else { return nil }
        guard readU32(bytes, offset: dataAt + 4) == 1 else { return nil } // UTF-8
        return String(bytes: bytes[(dataAt + 12)..<(start + size)], encoding: .utf8)
    }

    private static func parseFlac(_ bytes: [UInt8]) -> String? {
        var pos = flacMagic.count
        while pos + 4 <= bytes.count {
            let flags = bytes[pos]
            let length = (Int(bytes[pos + 1]) << 16) | (Int(bytes[pos + 2]) << 8) | Int(bytes[pos + 3])
            let start = pos + 4
            guard start + length <= bytes.count else { return nil }
            if (flags & 0x7F) == 4 {
                return vorbisComment(bytes, start: start, end: start + length)
            }
            if (flags & 0x80) != 0 { return nil }
            pos = start + length
        }
        return nil
    }

    private static func vorbisComment(_ bytes: [UInt8], start: Int, end: Int) -> String? {
        var pos = start
        func u32LE() -> Int? {
            guard pos + 4 <= end else { return nil }
            let v = Int(bytes[pos]) | (Int(bytes[pos + 1]) << 8) | (Int(bytes[pos + 2]) << 16) | (Int(bytes[pos + 3]) << 24)
            pos += 4
            return v
        }
        guard let vendor = u32LE(), vendor >= 0 else { return nil }
        pos += vendor
        guard let count = u32LE(), count >= 0 else { return nil }
        var plain: String?
        for _ in 0..<min(count, 4096) {
            guard let len = u32LE(), len >= 0, pos + len <= end else { return plain }
            let entry = String(bytes: bytes[pos..<(pos + len)], encoding: .utf8) ?? ""
            pos += len
            if let eq = entry.firstIndex(of: "=") {
                let name = String(entry[..<eq]).uppercased()
                let value = String(entry[entry.index(after: eq)...])
                if name == LyricsSerializer.wordLyricsField && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return value
                }
                if name == "LYRICS" && plain == nil && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    plain = value
                }
            }
        }
        return plain
    }

    private static func parseMatroska(_ bytes: [UInt8]) -> String? {
        var plain: String?
        for name in [LyricsSerializer.wordLyricsField, "LYRICS"] {
            let needle = Array(name.utf8)
            var from = 0
            while let at = indexOf(needle, in: bytes, from: from, until: bytes.count) {
                from = at + needle.count
                guard at >= 3,
                      bytes[at - 3] == idTagName[0],
                      bytes[at - 2] == idTagName[1],
                      Int(bytes[at - 1] & 0x7F) == needle.count,
                      let strPos = indexOf(idTagString, in: bytes, from: from, until: bytes.count),
                      let vint = readVint(bytes, offset: strPos + 2) else { continue }
                let valueAt = strPos + 2 + vint.width
                guard vint.value > 0, vint.value <= Int64(bytes.count - valueAt) else { continue }
                let value = String(bytes: bytes[valueAt..<(valueAt + Int(vint.value))], encoding: .utf8)
                guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                if name == LyricsSerializer.wordLyricsField { return value }
                if plain == nil { plain = value }
            }
        }
        return plain
    }

    private static func parseId3(_ head: [UInt8]) -> String? {
        guard head.count >= 10 else { return nil }
        let major = Int(head[3])
        guard (2...4).contains(major) else { return nil }
        let flags = head[5]
        let tagEnd = min(head.count, 10 + syncsafe(head, offset: 6))
        guard tagEnd > 10 else { return nil }
        let bytes: [UInt8]
        if (flags & 0x80) != 0 && major < 4 {
            bytes = deUnsync(Array(head[10..<tagEnd]))
        } else {
            bytes = Array(head[10..<tagEnd])
        }

        var at = 0
        if (flags & 0x40) != 0 && major >= 3 && bytes.count >= 4 {
            at += (major == 4) ? syncsafe(bytes, offset: 0) : Int(readU32(bytes, offset: 0)) + 4
        }
        let idLength = (major == 2) ? 3 : 4
        let headerLength = (major == 2) ? 6 : 10
        let wanted = (major == 2) ? "ULT" : "USLT"

        while at >= 0 && at <= bytes.count - headerLength {
            if bytes[at] == 0 { break }
            let id = String(bytes: bytes[at..<(at + idLength)], encoding: .isoLatin1) ?? ""
            let size: Int
            if major == 2 {
                size = (Int(bytes[at + 3]) << 16) | (Int(bytes[at + 4]) << 8) | Int(bytes[at + 5])
            } else if major == 4 {
                size = syncsafe(bytes, offset: at + 4)
            } else {
                size = Int(readU32(bytes, offset: at + 4))
            }
            let body = at + headerLength
            guard size > 0, body + size <= bytes.count else { break }
            if id == wanted, let text = usltText(bytes, from: body, until: body + size) {
                return text
            }
            at = body + size
        }
        return nil
    }

    private static func usltText(_ bytes: [UInt8], from: Int, until: Int) -> String? {
        guard until - from >= 5 else { return nil }
        let encoding: String.Encoding
        let wide: Bool
        switch bytes[from] {
        case 0: encoding = .isoLatin1; wide = false
        case 1: encoding = .utf16; wide = true
        case 2: encoding = .utf16BigEndian; wide = true
        case 3: encoding = .utf8; wide = false
        default: return nil
        }
        var at = from + 4
        while at < until {
            if !wide && bytes[at] == 0 { at += 1; break }
            if wide && at + 1 < until && bytes[at] == 0 && bytes[at + 1] == 0 { at += 2; break }
            at += wide ? 2 : 1
        }
        guard at < until else { return nil }
        let decoded = String(bytes: bytes[at..<until], encoding: encoding)?
            .trimmingCharacters(in: CharacterSet(charactersIn: "\u{0}"))
        guard let decoded, !decoded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return decoded
    }

    private static func syncsafe(_ b: [UInt8], offset: Int) -> Int {
        (Int(b[offset] & 0x7F) << 21) |
            (Int(b[offset + 1] & 0x7F) << 14) |
            (Int(b[offset + 2] & 0x7F) << 7) |
            Int(b[offset + 3] & 0x7F)
    }

    private static func deUnsync(_ b: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(b.count)
        var i = 0
        while i < b.count {
            out.append(b[i])
            if b[i] == 0xFF && i + 1 < b.count && b[i + 1] == 0x00 {
                i += 2
            } else {
                i += 1
            }
        }
        return out
    }

    private static func readU32(_ b: [UInt8], offset: Int) -> UInt32 {
        (UInt32(b[offset]) << 24) |
            (UInt32(b[offset + 1]) << 16) |
            (UInt32(b[offset + 2]) << 8) |
            UInt32(b[offset + 3])
    }

    private static func readU64(_ b: [UInt8], offset: Int) -> UInt64 {
        var v: UInt64 = 0
        for i in 0..<8 {
            v = (v << 8) | UInt64(b[offset + i])
        }
        return v
    }

    private static func readVint(_ bytes: [UInt8], offset: Int) -> (value: Int64, width: Int)? {
        guard offset < bytes.count else { return nil }
        let first = bytes[offset]
        guard first != 0 else { return nil }
        var width = 1
        var mask: UInt8 = 0x80
        while (first & mask) == 0 {
            mask >>= 1
            width += 1
        }
        guard offset + width <= bytes.count else { return nil }
        var value = Int64(first & ~mask)
        for i in 1..<width {
            value = (value << 8) | Int64(bytes[offset + i])
        }
        return (value, width)
    }

    private static func indexOf(_ needle: [UInt8], in bytes: [UInt8], from: Int, until: Int) -> Int? {
        guard !needle.isEmpty else { return nil }
        let limit = min(until, bytes.count) - needle.count
        var i = max(0, from)
        while i <= limit {
            var matched = true
            for j in 0..<needle.count {
                if bytes[i + j] != needle[j] {
                    matched = false
                    break
                }
            }
            if matched { return i }
            i += 1
        }
        return nil
    }
}
