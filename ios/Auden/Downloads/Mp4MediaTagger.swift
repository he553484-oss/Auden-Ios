// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import AVFoundation
import Foundation

public struct TagExtras: Equatable, Sendable {
    public let albumArtist: String?
    public let track: Int?
    public let trackTotal: Int?
    public let disc: Int?
    public let year: Int?
    public let comment: String?

    public init(
        albumArtist: String? = nil,
        track: Int? = nil,
        trackTotal: Int? = nil,
        disc: Int? = nil,
        year: Int? = nil,
        comment: String? = nil
    ) {
        self.albumArtist = albumArtist
        self.track = track
        self.trackTotal = trackTotal
        self.disc = disc
        self.year = year
        self.comment = comment
    }
}

/// Native iOS MP4/M4A box tagger & `AVAssetExportSession` remux fallback (replacing Android FFmpeg).
/// Embeds standard iTunes atoms (`©nam`, `©ART`, `©alb`, `aART`, `trkn`, `disk`, `©day`, `©cmt`, `©lyr`, `covr`)
/// plus Auden's freeform `BITCHORD_LYRICS` atom for word-level offline lyrics, updating `stco`/`co64` offsets.
public enum Mp4MediaTagger {
    private static let meanOwner = "com.music.bitchord"
    private static let containers: Set<String> = ["moov", "trak", "mdia", "minf", "stbl"]

    private struct BoxRef {
        let offset: Int
        let headerLen: Int
        let size: Int
        let rawSize32: UInt32
        let type: String

        var contentOffset: Int { offset + headerLen }
        var end: Int { offset + size }
    }

    public static func tag(
        data: Data,
        title: String,
        artist: String,
        album: String?,
        plainLyrics: String?,
        wordLyrics: String? = nil,
        coverData: Data? = nil,
        coverIsPng: Bool = false,
        extras: TagExtras? = nil
    ) -> Data {
        var items: [Data] = []
        if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(textItem(fourCC: "\u{00A9}nam", text: title))
        }
        if !artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(textItem(fourCC: "\u{00A9}ART", text: artist))
        }
        if let album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(textItem(fourCC: "\u{00A9}alb", text: album))
        }
        if let extras {
            if let aa = extras.albumArtist, !aa.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                items.append(textItem(fourCC: "aART", text: aa))
            }
            if let track = extras.track, track > 0 {
                items.append(positionItem(fourCC: "trkn", number: track, total: extras.trackTotal))
            }
            if let disc = extras.disc, disc > 0 {
                items.append(positionItem(fourCC: "disk", number: disc, total: nil))
            }
            if let year = extras.year {
                items.append(textItem(fourCC: "\u{00A9}day", text: "\(year)"))
            }
            if let comment = extras.comment, !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                items.append(textItem(fourCC: "\u{00A9}cmt", text: comment))
            }
        }
        if let plainLyrics, !plainLyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(textItem(fourCC: "\u{00A9}lyr", text: plainLyrics))
        }
        if let wordLyrics, !wordLyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(freeformItem(name: LyricsSerializer.wordLyricsField, text: wordLyrics))
        }
        if let coverData, !coverData.isEmpty {
            items.append(coverItem(image: coverData, isPng: coverIsPng))
        }
        guard !items.isEmpty else { return data }

        let bytes = [UInt8](data)
        guard let moov = parseBoxes(bytes, start: 0, end: bytes.count).first(where: { $0.type == "moov" }) else {
            return data
        }
        let udta = udtaAtom(meta: metaAtom(ilst: ilstAtom(items: items)))
        return insert(bytes: bytes, moov: moov, udta: [UInt8](udta)) ?? data
    }

    public static func tagFile(
        at fileURL: URL,
        title: String,
        artist: String,
        album: String?,
        plainLyrics: String?,
        wordLyrics: String? = nil,
        coverData: Data? = nil,
        coverIsPng: Bool = false,
        extras: TagExtras? = nil
    ) -> Bool {
        let ext = fileURL.pathExtension.lowercased()
        guard ext == "m4a" || ext == "mp4" else { return false }
        guard let original = try? Data(contentsOf: fileURL) else { return false }
        let updated = tag(
            data: original,
            title: title,
            artist: artist,
            album: album,
            plainLyrics: plainLyrics,
            wordLyrics: wordLyrics,
            coverData: coverData,
            coverIsPng: coverIsPng,
            extras: extras
        )
        guard updated.count != original.count else { return false }
        do {
            try updated.write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Native Apple `AVAssetExportSession` remuxing to `.m4a` (`AVAssetExportPresetAppleM4A`).
    /// Note: Without FFmpeg, codecs unsupported natively by AVFoundation (e.g. raw Opus/WebM on legacy streams)
    /// are rejected here and downloaded streams should resolve native M4A/AAC tracks directly.
    public static func exportToM4a(sourceURL: URL, destinationURL: URL) async throws {
        let asset = AVURLAsset(url: sourceURL)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw NSError(domain: "AudenDownload", code: -10, userInfo: [NSLocalizedDescriptionKey: "AVAssetExportSession no disponible para M4A"])
        }
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try? FileManager.default.removeItem(at: destinationURL)
        }
        session.outputURL = destinationURL
        session.outputFileType = .m4a
        session.shouldOptimizeForNetworkUse = true

        await withCheckedContinuation { continuation in
            session.exportAsynchronously {
                continuation.resume()
            }
        }
        if let error = session.error {
            throw error
        }
        guard session.status == .completed else {
            throw NSError(domain: "AudenDownload", code: -11, userInfo: [NSLocalizedDescriptionKey: "Exportación M4A incompleta (\(session.status.rawValue))"])
        }
    }

    // MARK: - Box Construction & Offset Patching

    private static func insert(bytes: [UInt8], moov: BoxRef, udta: [UInt8]) -> Data? {
        let insertAt = moov.end
        let delta = udta.count
        guard insertAt <= bytes.count else { return nil }

        var prefix = Array(bytes[0..<insertAt])
        if moov.rawSize32 != 0 {
            if moov.headerLen == 16 {
                writeU64(&prefix, offset: moov.offset + 8, value: UInt64(moov.size + delta))
            } else {
                writeU32(&prefix, offset: moov.offset, value: UInt32(moov.size + delta))
            }
        }

        var offsetBoxes: [BoxRef] = []
        collectOffsetBoxes(bytes, box: moov, out: &offsetBoxes)
        for box in offsetBoxes {
            if box.type == "stco" {
                patchStco(&prefix, box: box, insertAt: insertAt, delta: delta)
            } else if box.type == "co64" {
                patchCo64(&prefix, box: box, insertAt: insertAt, delta: delta)
            }
        }

        let suffix = bytes[insertAt..<bytes.count]
        var out = Data()
        out.reserveCapacity(prefix.count + udta.count + suffix.count)
        out.append(contentsOf: prefix)
        out.append(contentsOf: udta)
        out.append(contentsOf: suffix)
        return out
    }

    private static func collectOffsetBoxes(_ bytes: [UInt8], box: BoxRef, out: inout [BoxRef]) {
        if box.type == "stco" || box.type == "co64" {
            out.append(box)
            return
        }
        if containers.contains(box.type) {
            for child in parseBoxes(bytes, start: box.contentOffset, end: box.end) {
                collectOffsetBoxes(bytes, box: child, out: &out)
            }
        }
    }

    private static func patchStco(_ bytes: inout [UInt8], box: BoxRef, insertAt: Int, delta: Int) {
        let base = box.contentOffset + 4
        guard base + 4 <= bytes.count else { return }
        let count = Int(readU32(bytes, offset: base))
        var p = base + 4
        for _ in 0..<count {
            guard p + 4 <= bytes.count else { break }
            let off = Int(readU32(bytes, offset: p))
            if off >= insertAt {
                writeU32(&bytes, offset: p, value: UInt32(off + delta))
            }
            p += 4
        }
    }

    private static func patchCo64(_ bytes: inout [UInt8], box: BoxRef, insertAt: Int, delta: Int) {
        let base = box.contentOffset + 4
        guard base + 4 <= bytes.count else { return }
        let count = Int(readU32(bytes, offset: base))
        var p = base + 4
        for _ in 0..<count {
            guard p + 8 <= bytes.count else { break }
            let off = readU64(bytes, offset: p)
            if off >= UInt64(insertAt) {
                writeU64(&bytes, offset: p, value: off + UInt64(delta))
            }
            p += 8
        }
    }

    private static func parseBoxes(_ bytes: [UInt8], start: Int, end: Int) -> [BoxRef] {
        var out: [BoxRef] = []
        var pos = start
        while pos + 8 <= end {
            let size32 = readU32(bytes, offset: pos)
            let type = String(bytes: bytes[(pos + 4)..<(pos + 8)], encoding: .isoLatin1) ?? ""
            var headerLen = 8
            var size = UInt64(size32)
            if size32 == 1 {
                guard pos + 16 <= end else { break }
                size = readU64(bytes, offset: pos + 8)
                headerLen = 16
            } else if size32 == 0 {
                size = UInt64(end - pos)
            }
            guard size >= UInt64(headerLen),
                  size <= UInt64(Int.max),
                  pos + Int(size) <= end else { break }
            out.append(BoxRef(offset: pos, headerLen: headerLen, size: Int(size), rawSize32: size32, type: type))
            pos += Int(size)
        }
        return out
    }

    private static func box(type: String, payload: Data) -> Data {
        var bytes = [UInt8](repeating: 0, count: 8 + payload.count)
        writeU32(&bytes, offset: 0, value: UInt32(8 + payload.count))
        let typeBytes = Array(type.data(using: .isoLatin1) ?? Data(type.utf8))
        for i in 0..<min(4, typeBytes.count) {
            bytes[4 + i] = typeBytes[i]
        }
        var out = Data(bytes.prefix(8))
        out.append(payload)
        return out
    }

    private static func dataAtom(typeIndicator: UInt32, payload: Data) -> Data {
        var header = [UInt8](repeating: 0, count: 8)
        writeU32(&header, offset: 0, value: typeIndicator)
        var body = Data(header)
        body.append(payload)
        return box(type: "data", payload: body)
    }

    private static func positionItem(fourCC: String, number: Int, total: Int?) -> Data {
        var payload = [UInt8](repeating: 0, count: 8)
        payload[2] = UInt8((number >> 8) & 0xFF)
        payload[3] = UInt8(number & 0xFF)
        let t = total ?? 0
        payload[4] = UInt8((t >> 8) & 0xFF)
        payload[5] = UInt8(t & 0xFF)
        return box(type: fourCC, payload: dataAtom(typeIndicator: 0, payload: Data(payload)))
    }

    private static func textItem(fourCC: String, text: String) -> Data {
        box(type: fourCC, payload: dataAtom(typeIndicator: 1, payload: Data(text.utf8)))
    }

    private static func coverItem(image: Data, isPng: Bool) -> Data {
        box(type: "covr", payload: dataAtom(typeIndicator: isPng ? 14 : 13, payload: image))
    }

    private static func freeformItem(name: String, text: String) -> Data {
        var meanPayload = Data(repeating: 0, count: 4)
        meanPayload.append(Data(meanOwner.utf8))
        let mean = box(type: "mean", payload: meanPayload)

        var labelPayload = Data(repeating: 0, count: 4)
        labelPayload.append(Data(name.utf8))
        let label = box(type: "name", payload: labelPayload)

        var body = Data()
        body.append(mean)
        body.append(label)
        body.append(dataAtom(typeIndicator: 1, payload: Data(text.utf8)))
        return box(type: "----", payload: body)
    }

    private static func hdlrAtom() -> Data {
        var body = [UInt8](repeating: 0, count: 25)
        let mdir = Array("mdir".utf8)
        for i in 0..<4 { body[8 + i] = mdir[i] }
        return box(type: "hdlr", payload: Data(body))
    }

    private static func ilstAtom(items: [Data]) -> Data {
        var payload = Data()
        for item in items { payload.append(item) }
        return box(type: "ilst", payload: payload)
    }

    private static func metaAtom(ilst: Data) -> Data {
        var payload = Data(repeating: 0, count: 4)
        payload.append(hdlrAtom())
        payload.append(ilst)
        return box(type: "meta", payload: payload)
    }

    private static func udtaAtom(meta: Data) -> Data {
        box(type: "udta", payload: meta)
    }

    private static func readU32(_ b: [UInt8], offset: Int) -> UInt32 {
        (UInt32(b[offset]) << 24) |
            (UInt32(b[offset + 1]) << 16) |
            (UInt32(b[offset + 2]) << 8) |
            UInt32(b[offset + 3])
    }

    private static func readU64(_ b: [UInt8], offset: Int) -> UInt64 {
        var v: UInt64 = 0
        for i in 0..<8 { v = (v << 8) | UInt64(b[offset + i]) }
        return v
    }

    private static func writeU32(_ b: inout [UInt8], offset: Int, value: UInt32) {
        b[offset] = UInt8((value >> 24) & 0xFF)
        b[offset + 1] = UInt8((value >> 16) & 0xFF)
        b[offset + 2] = UInt8((value >> 8) & 0xFF)
        b[offset + 3] = UInt8(value & 0xFF)
    }

    private static func writeU64(_ b: inout [UInt8], offset: Int, value: UInt64) {
        for i in 0..<8 { b[offset + i] = UInt8((value >> (8 * (7 - i))) & 0xFF) }
    }
}
