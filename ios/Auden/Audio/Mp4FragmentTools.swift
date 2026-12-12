// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public struct Mp4Box: Equatable, Sendable {
    public let offset: Int
    public let headerLength: Int
    public let size: Int
    public let type: String

    public var contentOffset: Int { offset + headerLength }
    public var end: Int { offset + size }
    public var contentSize: Int { max(0, size - headerLength) }
}

public struct Mp4SidxSegment: Equatable, Sendable {
    public let index: Int
    public let byteOffset: Int64
    public let byteSize: Int64
    public let durationSeconds: Double
    public let subsegmentDuration: UInt32
}

public struct Mp4Sidx: Equatable, Sendable {
    public let timescale: UInt32
    public let earliestPresentationTime: UInt64
    public let firstOffset: UInt64
    public let sidxEndOffset: Int
    public let segments: [Mp4SidxSegment]

    public var totalDurationSeconds: Double {
        segments.reduce(0) { $0 + $1.durationSeconds }
    }
}

public enum Mp4RemuxError: LocalizedError, Sendable {
    case missingMoov
    case missingAudioTrack
    case missingSampleDescription
    case noAudioSamplesFound

    public var errorDescription: String? {
        switch self {
        case .missingMoov: return "El contenedor MP4 no contiene átomo moov."
        case .missingAudioTrack: return "El contenedor MP4 no contiene pista de audio."
        case .missingSampleDescription: return "Falta descripción stsd de audio AAC."
        case .noAudioSamplesFound: return "No se encontraron muestras de audio en moof/mdat."
        }
    }
}

/// Pure-Swift ISO BMFF (MP4 / fMP4 DASH) box parser and fragmentation detector.
public enum Mp4BoxInspector {
    public static func parseBoxes(in data: Data, range: Range<Int>? = nil) -> [Mp4Box] {
        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return [] }
            let total = raw.count
            let start = max(0, range?.lowerBound ?? 0)
            let end = min(total, range?.upperBound ?? total)
            return parseBoxes(base, start: start, end: end)
        }
    }

    public static func isFragmented(_ data: Data) -> Bool {
        let top = parseBoxes(in: data)
        if top.contains(where: { $0.type == "moof" || $0.type == "sidx" }) {
            return true
        }
        if let moov = top.first(where: { $0.type == "moov" }) {
            let children = parseBoxes(in: data, range: moov.contentOffset..<moov.end)
            if children.contains(where: { $0.type == "mvex" }) {
                return true
            }
        }
        return false
    }

    public static func isFragmented(fileURL: URL) -> Bool {
        let ext = fileURL.pathExtension.lowercased()
        guard ext == "m4a" || ext == "mp4" || ext == "m4b" || ext == "part" else { return false }
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return false }
        defer { try? handle.close() }
        let probe = (try? handle.read(upToCount: 131_072)) ?? Data()
        return isFragmented(probe)
    }

    static func parseBoxes(_ base: UnsafePointer<UInt8>, start: Int, end: Int) -> [Mp4Box] {
        var out: [Mp4Box] = []
        var pos = start
        while pos + 8 <= end {
            let size32 = readU32(base, pos)
            let type = fourCC(base, pos + 4)
            var headerLen = 8
            let boxSize: Int
            if size32 == 1 {
                guard pos + 16 <= end else { break }
                let ext = readU64(base, pos + 8)
                guard ext >= 16, ext <= UInt64(end - pos) else { break }
                boxSize = Int(ext)
                headerLen = 16
            } else if size32 == 0 {
                boxSize = end - pos
            } else {
                boxSize = Int(size32)
            }
            guard boxSize >= headerLen, pos + boxSize <= end else { break }
            out.append(Mp4Box(offset: pos, headerLength: headerLen, size: boxSize, type: type))
            pos += boxSize
        }
        return out
    }
}

/// Parses ISO BMFF `sidx` (Segment Index) boxes (versions 0 and 1) into byte-range segments.
public enum Mp4SidxParser {
    public static func parse(data: Data, baseOffset: Int64 = 0) -> Mp4Sidx? {
        let boxes = Mp4BoxInspector.parseBoxes(in: data)
        guard let sidx = boxes.first(where: { $0.type == "sidx" }) else { return nil }
        return data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            var cursor = sidx.contentOffset
            guard cursor + 12 <= sidx.end else { return nil }

            let version = base[cursor]
            cursor += 4 // version + flags
            cursor += 4 // reference_ID
            let timescale = readU32(base, cursor)
            cursor += 4
            guard timescale > 0 else { return nil }

            let ept: UInt64
            let firstOffset: UInt64
            if version == 0 {
                guard cursor + 8 <= sidx.end else { return nil }
                ept = UInt64(readU32(base, cursor))
                firstOffset = UInt64(readU32(base, cursor + 4))
                cursor += 8
            } else if version == 1 {
                guard cursor + 16 <= sidx.end else { return nil }
                ept = readU64(base, cursor)
                firstOffset = readU64(base, cursor + 8)
                cursor += 16
            } else {
                return nil
            }

            guard cursor + 4 <= sidx.end else { return nil }
            cursor += 2 // reserved
            let refCount = Int(readU16(base, cursor))
            cursor += 2
            guard refCount > 0, cursor + refCount * 12 <= sidx.end else { return nil }

            var segments: [Mp4SidxSegment] = []
            segments.reserveCapacity(refCount)
            var byteCursor = baseOffset + Int64(sidx.end) + Int64(firstOffset)

            for _ in 0..<refCount {
                let refTypeAndSize = readU32(base, cursor)
                let refType = (refTypeAndSize >> 31) & 0x1
                let refSize = Int64(refTypeAndSize & 0x7FFF_FFFF)
                let subDuration = readU32(base, cursor + 4)
                cursor += 12

                if refType == 0 && refSize > 0 {
                    let durSec = Double(subDuration) / Double(timescale)
                    segments.append(Mp4SidxSegment(
                        index: segments.count,
                        byteOffset: byteCursor,
                        byteSize: refSize,
                        durationSeconds: durSec,
                        subsegmentDuration: subDuration
                    ))
                }
                byteCursor += refSize
            }

            guard !segments.isEmpty else { return nil }
            return Mp4Sidx(
                timescale: timescale,
                earliestPresentationTime: ept,
                firstOffset: firstOffset,
                sidxEndOffset: sidx.end,
                segments: segments
            )
        }
    }
}

/// Sanitizes fMP4 init segments (`ftyp` + `moov`) for Apple HLS per RFC 8216bis §3.1:
/// zeroing `mvhd`/`tkhd`/`mdhd` durations and neutralizing `mehd` / `edts` boxes so AVPlayer
/// computes exact 1.0x media duration from `sidx`/segments without stacking phantom header time.
public enum Mp4InitSanitizer {
    public static func extractAndSanitizeInitSegment(from data: Data) -> Data? {
        let boxes = Mp4BoxInspector.parseBoxes(in: data)
        guard let ftyp = boxes.first(where: { $0.type == "ftyp" }),
              let moov = boxes.first(where: { $0.type == "moov" }),
              ftyp.end <= data.count,
              moov.end <= data.count else {
            return nil
        }

        var out = [UInt8]()
        out.reserveCapacity(ftyp.size + moov.size)
        out.append(contentsOf: data[ftyp.offset..<ftyp.end])
        let moovBase = out.count
        out.append(contentsOf: data[moov.offset..<moov.end])

        let sanitizedMoov = Mp4Box(
            offset: moovBase,
            headerLength: moov.headerLength,
            size: moov.size,
            type: "moov"
        )

        out.withUnsafeMutableBufferPointer { buf in
            guard let ptr = buf.baseAddress else { return }
            let moovChildren = Mp4BoxInspector.parseBoxes(ptr, start: sanitizedMoov.contentOffset, end: sanitizedMoov.end)
            for child in moovChildren {
                switch child.type {
                case "mvhd":
                    zeroDurationFullBox(ptr, box: child, v0Offset: 16, v1Offset: 24)
                case "mvex":
                    let mvexChildren = Mp4BoxInspector.parseBoxes(ptr, start: child.contentOffset, end: child.end)
                    for mChild in mvexChildren where mChild.type == "mehd" {
                        neutralizeBoxToFree(ptr, box: mChild)
                    }
                case "trak":
                    let trakChildren = Mp4BoxInspector.parseBoxes(ptr, start: child.contentOffset, end: child.end)
                    for tChild in trakChildren {
                        switch tChild.type {
                        case "tkhd":
                            zeroDurationFullBox(ptr, box: tChild, v0Offset: 20, v1Offset: 28)
                        case "edts":
                            neutralizeBoxToFree(ptr, box: tChild)
                        case "mdia":
                            let mdiaChildren = Mp4BoxInspector.parseBoxes(ptr, start: tChild.contentOffset, end: tChild.end)
                            for dChild in mdiaChildren where dChild.type == "mdhd" {
                                zeroDurationFullBox(ptr, box: dChild, v0Offset: 16, v1Offset: 24)
                            }
                        default:
                            break
                        }
                    }
                default:
                    break
                }
            }
        }

        return Data(out)
    }

    private static func zeroDurationFullBox(
        _ ptr: UnsafeMutablePointer<UInt8>,
        box: Mp4Box,
        v0Offset: Int,
        v1Offset: Int
    ) {
        let c = box.contentOffset
        guard c + 4 <= box.end else { return }
        let version = ptr[c]
        if version == 0 {
            let start = c + v0Offset
            guard start + 4 <= box.end else { return }
            for i in start..<(start + 4) { ptr[i] = 0 }
        } else if version == 1 {
            let start = c + v1Offset
            guard start + 8 <= box.end else { return }
            for i in start..<(start + 8) { ptr[i] = 0 }
        }
    }

    private static func neutralizeBoxToFree(_ ptr: UnsafeMutablePointer<UInt8>, box: Mp4Box) {
        guard box.offset + 8 <= box.end else { return }
        // Keep exact box size, rewrite FourCC type to "free" and zero content
        let ascii: [UInt8] = [0x66, 0x72, 0x65, 0x65] // "free"
        for i in 0..<4 { ptr[box.offset + 4 + i] = ascii[i] }
        for i in box.contentOffset..<box.end { ptr[i] = 0 }
    }
}

/// Lossless pure-Swift DASH fMP4 (`moof`/`mdat`) -> standard non-fragmented `.m4a` transmuxer.
/// Produces exact 1.0x duration containers natively readable by `AVAudioFile`, `AVPlayer`,
/// Apple Files app, QuickTime, and `Mp4MediaTagger` without re-encoding AAC samples.
public enum Mp4FragmentRemuxer {
    public static func remuxToStandardM4a(_ data: Data) throws -> Data {
        if !Mp4BoxInspector.isFragmented(data) {
            return data
        }

        let topBoxes = Mp4BoxInspector.parseBoxes(in: data)
        guard let moov = topBoxes.first(where: { $0.type == "moov" }) else {
            throw Mp4RemuxError.missingMoov
        }

        return try data.withUnsafeBytes { raw -> Data in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else {
                throw Mp4RemuxError.missingMoov
            }

            let moovChildren = Mp4BoxInspector.parseBoxes(base, start: moov.contentOffset, end: moov.end)
            let traks = moovChildren.filter { $0.type == "trak" }
            guard !traks.isEmpty else {
                throw Mp4RemuxError.missingAudioTrack
            }

            // Pick audio track ("soun" handler, fallback first track)
            var chosenTrackID: UInt32 = 1
            var trackTimescale: UInt32 = 44_100
            var trackLanguage: UInt16 = 0x55C4 // "und"
            var hdlrBoxData: Data?
            var stsdBoxData: Data?

            for trak in traks {
                let tChildren = Mp4BoxInspector.parseBoxes(base, start: trak.contentOffset, end: trak.end)
                var candidateID: UInt32 = 1
                if let tkhd = tChildren.first(where: { $0.type == "tkhd" }), tkhd.contentOffset + 20 <= tkhd.end {
                    let ver = base[tkhd.contentOffset]
                    candidateID = readU32(base, tkhd.contentOffset + (ver == 1 ? 20 : 12))
                }
                guard let mdia = tChildren.first(where: { $0.type == "mdia" }) else { continue }
                let mChildren = Mp4BoxInspector.parseBoxes(base, start: mdia.contentOffset, end: mdia.end)
                let hdlr = mChildren.first(where: { $0.type == "hdlr" })
                let handlerType = hdlr.flatMap { h -> String? in
                    guard h.contentOffset + 12 <= h.end else { return nil }
                    return fourCC(base, h.contentOffset + 8)
                }
                let isSound = (handlerType == "soun") || (traks.count == 1)
                guard isSound else { continue }

                chosenTrackID = candidateID
                if let mdhd = mChildren.first(where: { $0.type == "mdhd" }), mdhd.contentOffset + 24 <= mdhd.end {
                    let ver = base[mdhd.contentOffset]
                    let tsOff = mdhd.contentOffset + (ver == 1 ? 20 : 12)
                    let langOff = mdhd.contentOffset + (ver == 1 ? 32 : 20)
                    let parsedTS = readU32(base, tsOff)
                    if parsedTS > 0 { trackTimescale = parsedTS }
                    if langOff + 2 <= mdhd.end {
                        trackLanguage = readU16(base, langOff)
                    }
                }
                if let hdlr {
                    hdlrBoxData = Data(bytes: base + hdlr.offset, count: hdlr.size)
                }
                if let minf = mChildren.first(where: { $0.type == "minf" }) {
                    let minfChildren = Mp4BoxInspector.parseBoxes(base, start: minf.contentOffset, end: minf.end)
                    if let stbl = minfChildren.first(where: { $0.type == "stbl" }) {
                        let stblChildren = Mp4BoxInspector.parseBoxes(base, start: stbl.contentOffset, end: stbl.end)
                        if let stsd = stblChildren.first(where: { $0.type == "stsd" }) {
                            stsdBoxData = Data(bytes: base + stsd.offset, count: stsd.size)
                        }
                    }
                }
                if stsdBoxData != nil { break }
            }

            guard let stsdBoxData else {
                throw Mp4RemuxError.missingSampleDescription
            }

            // Read mvex/trex defaults for chosenTrackID
            var trexDefaultDuration: UInt32 = 1024
            var trexDefaultSize: UInt32 = 0
            if let mvex = moovChildren.first(where: { $0.type == "mvex" }) {
                for trex in Mp4BoxInspector.parseBoxes(base, start: mvex.contentOffset, end: mvex.end) where trex.type == "trex" {
                    let c = trex.contentOffset
                    if c + 24 <= trex.end {
                        let tid = readU32(base, c + 4)
                        if tid == chosenTrackID {
                            let dDur = readU32(base, c + 12)
                            let dSize = readU32(base, c + 16)
                            if dDur > 0 { trexDefaultDuration = dDur }
                            if dSize > 0 { trexDefaultSize = dSize }
                            break
                        }
                    }
                }
            }

            // Collect AAC samples & raw mdat bytes across all top-level moof + mdat pairs
            var sampleDurations: [UInt32] = []
            var sampleSizes: [UInt32] = []
            var mdatPayload = Data()
            mdatPayload.reserveCapacity(data.count)

            var idx = 0
            while idx < topBoxes.count {
                let box = topBoxes[idx]
                guard box.type == "moof" else {
                    idx += 1
                    continue
                }

                let nextMdat: Mp4Box? = (idx + 1 < topBoxes.count && topBoxes[idx + 1].type == "mdat")
                    ? topBoxes[idx + 1]
                    : nil

                let moofChildren = Mp4BoxInspector.parseBoxes(base, start: box.contentOffset, end: box.end)
                let trafs = moofChildren.filter { $0.type == "traf" }

                for traf in trafs {
                    let tBoxes = Mp4BoxInspector.parseBoxes(base, start: traf.contentOffset, end: traf.end)
                    guard let tfhd = tBoxes.first(where: { $0.type == "tfhd" }),
                          tfhd.contentOffset + 8 <= tfhd.end else { continue }

                    let tfFlags = readU32(base, tfhd.contentOffset) & 0x00FF_FFFF
                    let tfTrackID = readU32(base, tfhd.contentOffset + 4)
                    if trafs.count > 1 && tfTrackID != chosenTrackID { continue }

                    var p = tfhd.contentOffset + 8
                    var explicitBaseOffset: Int?
                    if tfFlags & 0x000001 != 0, p + 8 <= tfhd.end {
                        explicitBaseOffset = Int(readU64(base, p))
                        p += 8
                    }
                    if tfFlags & 0x000002 != 0 { p += 4 } // sample-description-index
                    var tfDefaultDuration = trexDefaultDuration
                    if tfFlags & 0x000008 != 0, p + 4 <= tfhd.end {
                        let d = readU32(base, p)
                        if d > 0 { tfDefaultDuration = d }
                        p += 4
                    }
                    var tfDefaultSize = trexDefaultSize
                    if tfFlags & 0x000010 != 0, p + 4 <= tfhd.end {
                        let s = readU32(base, p)
                        if s > 0 { tfDefaultSize = s }
                        p += 4
                    }
                    // Remaining optional default-sample-flags ignored cleanly

                    let effectiveBase = explicitBaseOffset ?? box.offset
                    var fallbackCursor = nextMdat?.contentOffset ?? box.end

                    for trun in tBoxes where trun.type == "trun" {
                        guard trun.contentOffset + 8 <= trun.end else { continue }
                        let trFlags = readU32(base, trun.contentOffset) & 0x00FF_FFFF
                        let count = Int(readU32(base, trun.contentOffset + 4))
                        var tp = trun.contentOffset + 8

                        var dataCursor: Int
                        if trFlags & 0x000001 != 0, tp + 4 <= trun.end {
                            let relOffset = Int(Int32(bitPattern: readU32(base, tp)))
                            dataCursor = effectiveBase + relOffset
                            tp += 4
                        } else {
                            dataCursor = fallbackCursor
                        }
                        if trFlags & 0x000004 != 0 { tp += 4 } // first-sample-flags

                        // Validate start position inside `data`; fallback to adjacent mdat start if needed
                        if let nextMdat,
                           (dataCursor < nextMdat.contentOffset || dataCursor >= nextMdat.end) {
                            dataCursor = nextMdat.contentOffset
                        }

                        sampleDurations.reserveCapacity(sampleDurations.count + count)
                        sampleSizes.reserveCapacity(sampleSizes.count + count)

                        for _ in 0..<count {
                            var dur = tfDefaultDuration
                            var sz = tfDefaultSize

                            if trFlags & 0x000100 != 0, tp + 4 <= trun.end {
                                dur = readU32(base, tp)
                                tp += 4
                            }
                            if trFlags & 0x000200 != 0, tp + 4 <= trun.end {
                                sz = readU32(base, tp)
                                tp += 4
                            }
                            if trFlags & 0x000400 != 0 { tp += 4 } // sample-flags
                            if trFlags & 0x000800 != 0 { tp += 4 } // sample-composition-time-offset

                            let byteLen = Int(sz)
                            guard byteLen > 0, dataCursor >= 0, dataCursor + byteLen <= raw.count else {
                                break
                            }
                            mdatPayload.append(base + dataCursor, count: byteLen)
                            sampleDurations.append(dur)
                            sampleSizes.append(sz)
                            dataCursor += byteLen
                        }
                        fallbackCursor = dataCursor
                    }
                }

                idx += (nextMdat != nil) ? 2 : 1
            }

            guard !sampleSizes.isEmpty, !mdatPayload.isEmpty else {
                throw Mp4RemuxError.noAudioSamplesFound
            }

            return buildStandardM4a(
                timescale: trackTimescale,
                language: trackLanguage,
                hdlrBox: hdlrBoxData ?? makeSoundHdlrBox(),
                stsdBox: stsdBoxData,
                sampleDurations: sampleDurations,
                sampleSizes: sampleSizes,
                mdatPayload: mdatPayload
            )
        }
    }

    @discardableResult
    public static func remuxFileInPlace(at fileURL: URL) throws -> Bool {
        guard Mp4BoxInspector.isFragmented(fileURL: fileURL) else { return false }
        let original = try Data(contentsOf: fileURL)
        let remuxed = try remuxToStandardM4a(original)
        guard !remuxed.isEmpty else { return false }
        try remuxed.write(to: fileURL, options: .atomic)
        return true
    }

    // MARK: - Standard Non-Fragmented M4A Builder

    private static func buildStandardM4a(
        timescale: UInt32,
        language: UInt16,
        hdlrBox: Data,
        stsdBox: Data,
        sampleDurations: [UInt32],
        sampleSizes: [UInt32],
        mdatPayload: Data
    ) -> Data {
        let totalDuration = sampleDurations.reduce(UInt64(0)) { $0 + UInt64($1) }
        let use64BitDuration = totalDuration > UInt64(UInt32.max)

        let ftyp = makeFtypBox()

        // Group into compact chunks (~64 AAC frames ≈ 1.3s per chunk)
        let chunkWidth = 64
        var chunkRelOffsets: [UInt32] = []
        var chunkSampleCounts: [UInt32] = []
        var relOffset: UInt64 = 0
        var i = 0
        while i < sampleSizes.count {
            let end = min(i + chunkWidth, sampleSizes.count)
            chunkRelOffsets.append(UInt32(min(relOffset, UInt64(UInt32.max))))
            chunkSampleCounts.append(UInt32(end - i))
            for k in i..<end {
                relOffset += UInt64(sampleSizes[k])
            }
            i = end
        }

        let stts = makeSttsBox(sampleDurations: sampleDurations)
        let stsc = makeStscBox(chunkSampleCounts: chunkSampleCounts)
        let stsz = makeStszBox(sampleSizes: sampleSizes)
        let stcoPlaceholder = makeStcoBox(chunkOffsets: [UInt32](repeating: 0, count: chunkRelOffsets.count))
        let stbl = wrapContainer(type: "stbl", children: [stsdBox, stts, stsc, stsz, stcoPlaceholder])

        let smhd = makeSmhdBox()
        let dinf = makeDinfBox()
        let minf = wrapContainer(type: "minf", children: [smhd, dinf, stbl])

        let mdhd = makeMdhdBox(timescale: timescale, duration: totalDuration, language: language, version1: use64BitDuration)
        let mdia = wrapContainer(type: "mdia", children: [mdhd, hdlrBox, minf])

        let tkhd = makeTkhdBox(trackId: 1, duration: totalDuration, version1: use64BitDuration)
        let trak = wrapContainer(type: "trak", children: [tkhd, mdia])

        let mvhd = makeMvhdBox(timescale: timescale, duration: totalDuration, nextTrackId: 2, version1: use64BitDuration)
        var moov = wrapContainer(type: "moov", children: [mvhd, trak])

        // Compute exact byte offset where mdat payload begins: ftyp + moov + 8-byte mdat header
        let mdatHeaderLen = (mdatPayload.count + 8 > Int(UInt32.max)) ? 16 : 8
        let mdatDataStart = UInt64(ftyp.count + moov.count + mdatHeaderLen)

        let actualStcoOffsets = chunkRelOffsets.map { UInt32(min(mdatDataStart + UInt64($0), UInt64(UInt32.max))) }
        let patchedStco = makeStcoBox(chunkOffsets: actualStcoOffsets)
        let stcoRangeStart = moov.count - stcoPlaceholder.count
        moov.replaceSubrange(stcoRangeStart..<moov.count, with: patchedStco)

        var out = Data()
        out.reserveCapacity(ftyp.count + moov.count + mdatHeaderLen + mdatPayload.count)
        out.append(ftyp)
        out.append(moov)
        if mdatHeaderLen == 16 {
            appendU32(&out, 1)
            out.append(contentsOf: "mdat".utf8)
            appendU64(&out, UInt64(mdatPayload.count + 16))
        } else {
            appendU32(&out, UInt32(mdatPayload.count + 8))
            out.append(contentsOf: "mdat".utf8)
        }
        out.append(mdatPayload)
        return out
    }

    private static func makeFtypBox() -> Data {
        var payload = Data()
        payload.append(contentsOf: "M4A ".utf8)
        appendU32(&payload, 0)
        payload.append(contentsOf: "M4A ".utf8)
        payload.append(contentsOf: "mp42".utf8)
        payload.append(contentsOf: "isom".utf8)
        return wrapBox(type: "ftyp", payload: payload)
    }

    private static func makeMvhdBox(timescale: UInt32, duration: UInt64, nextTrackId: UInt32, version1: Bool) -> Data {
        var p = Data()
        p.append(version1 ? 1 : 0)
        p.append(contentsOf: [0, 0, 0])
        if version1 {
            appendU64(&p, 0)
            appendU64(&p, 0)
            appendU32(&p, timescale)
            appendU64(&p, duration)
        } else {
            appendU32(&p, 0)
            appendU32(&p, 0)
            appendU32(&p, timescale)
            appendU32(&p, UInt32(duration))
        }
        appendU32(&p, 0x0001_0000) // preferred rate = 1.0
        appendU16(&p, 0x0100)      // preferred volume = 1.0
        p.append(contentsOf: [UInt8](repeating: 0, count: 10))
        appendIdentityMatrix(&p)
        p.append(contentsOf: [UInt8](repeating: 0, count: 24))
        appendU32(&p, nextTrackId)
        return wrapBox(type: "mvhd", payload: p)
    }

    private static func makeTkhdBox(trackId: UInt32, duration: UInt64, version1: Bool) -> Data {
        var p = Data()
        p.append(version1 ? 1 : 0)
        p.append(contentsOf: [0, 0, 0x07]) // enabled | in_movie | in_preview
        if version1 {
            appendU64(&p, 0)
            appendU64(&p, 0)
            appendU32(&p, trackId)
            appendU32(&p, 0)
            appendU64(&p, duration)
        } else {
            appendU32(&p, 0)
            appendU32(&p, 0)
            appendU32(&p, trackId)
            appendU32(&p, 0)
            appendU32(&p, UInt32(duration))
        }
        appendU32(&p, 0)
        appendU32(&p, 0)
        appendU16(&p, 0)      // layer
        appendU16(&p, 0)      // alternate group
        appendU16(&p, 0x0100) // volume = 1.0 (audio)
        appendU16(&p, 0)
        appendIdentityMatrix(&p)
        appendU32(&p, 0) // width
        appendU32(&p, 0) // height
        return wrapBox(type: "tkhd", payload: p)
    }

    private static func makeMdhdBox(timescale: UInt32, duration: UInt64, language: UInt16, version1: Bool) -> Data {
        var p = Data()
        p.append(version1 ? 1 : 0)
        p.append(contentsOf: [0, 0, 0])
        if version1 {
            appendU64(&p, 0)
            appendU64(&p, 0)
            appendU32(&p, timescale)
            appendU64(&p, duration)
        } else {
            appendU32(&p, 0)
            appendU32(&p, 0)
            appendU32(&p, timescale)
            appendU32(&p, UInt32(duration))
        }
        appendU16(&p, language)
        appendU16(&p, 0)
        return wrapBox(type: "mdhd", payload: p)
    }

    private static func makeSoundHdlrBox() -> Data {
        var p = Data([0, 0, 0, 0])
        appendU32(&p, 0)
        p.append(contentsOf: "soun".utf8)
        p.append(contentsOf: [UInt8](repeating: 0, count: 12))
        p.append(contentsOf: "SoundHandler\0".utf8)
        return wrapBox(type: "hdlr", payload: p)
    }

    private static func makeSmhdBox() -> Data {
        var p = Data([0, 0, 0, 0])
        appendU16(&p, 0)
        appendU16(&p, 0)
        return wrapBox(type: "smhd", payload: p)
    }

    private static func makeDinfBox() -> Data {
        let urlBox = wrapBox(type: "url ", payload: Data([0, 0, 0, 1]))
        var drefPayload = Data([0, 0, 0, 0])
        appendU32(&drefPayload, 1)
        drefPayload.append(urlBox)
        let dref = wrapBox(type: "dref", payload: drefPayload)
        return wrapContainer(type: "dinf", children: [dref])
    }

    private static func makeSttsBox(sampleDurations: [UInt32]) -> Data {
        var runs: [(count: UInt32, duration: UInt32)] = []
        for dur in sampleDurations {
            if let last = runs.last, last.duration == dur {
                runs[runs.count - 1].count += 1
            } else {
                runs.append((1, dur))
            }
        }
        var p = Data([0, 0, 0, 0])
        appendU32(&p, UInt32(runs.count))
        for run in runs {
            appendU32(&p, run.count)
            appendU32(&p, run.duration)
        }
        return wrapBox(type: "stts", payload: p)
    }

    private static func makeStscBox(chunkSampleCounts: [UInt32]) -> Data {
        var entries: [(firstChunk: UInt32, count: UInt32)] = []
        var prevCount: UInt32?
        for (idx, count) in chunkSampleCounts.enumerated() where count != prevCount {
            entries.append((UInt32(idx + 1), count))
            prevCount = count
        }
        var p = Data([0, 0, 0, 0])
        appendU32(&p, UInt32(entries.count))
        for e in entries {
            appendU32(&p, e.firstChunk)
            appendU32(&p, e.count)
            appendU32(&p, 1) // sample_description_index
        }
        return wrapBox(type: "stsc", payload: p)
    }

    private static func makeStszBox(sampleSizes: [UInt32]) -> Data {
        var p = Data([0, 0, 0, 0])
        let first = sampleSizes.first ?? 0
        let uniform = first > 0 && sampleSizes.allSatisfy { $0 == first }
        if uniform {
            appendU32(&p, first)
            appendU32(&p, UInt32(sampleSizes.count))
        } else {
            appendU32(&p, 0)
            appendU32(&p, UInt32(sampleSizes.count))
            p.reserveCapacity(12 + sampleSizes.count * 4)
            for sz in sampleSizes { appendU32(&p, sz) }
        }
        return wrapBox(type: "stsz", payload: p)
    }

    private static func makeStcoBox(chunkOffsets: [UInt32]) -> Data {
        var p = Data([0, 0, 0, 0])
        appendU32(&p, UInt32(chunkOffsets.count))
        p.reserveCapacity(8 + chunkOffsets.count * 4)
        for off in chunkOffsets { appendU32(&p, off) }
        return wrapBox(type: "stco", payload: p)
    }

    private static func wrapBox(type: String, payload: Data) -> Data {
        var d = Data()
        d.reserveCapacity(8 + payload.count)
        appendU32(&d, UInt32(8 + payload.count))
        d.append(contentsOf: type.utf8.prefix(4))
        d.append(payload)
        return d
    }

    private static func wrapContainer(type: String, children: [Data]) -> Data {
        let total = 8 + children.reduce(0) { $0 + $1.count }
        var d = Data()
        d.reserveCapacity(total)
        appendU32(&d, UInt32(total))
        d.append(contentsOf: type.utf8.prefix(4))
        for child in children { d.append(child) }
        return d
    }

    private static func appendIdentityMatrix(_ d: inout Data) {
        let vals: [UInt32] = [0x0001_0000, 0, 0, 0, 0x0001_0000, 0, 0, 0, 0x4000_0000]
        for v in vals { appendU32(&d, v) }
    }
}

// MARK: - Big-Endian Primitive Helpers

private func readU16(_ base: UnsafePointer<UInt8>, _ offset: Int) -> UInt16 {
    (UInt16(base[offset]) << 8) | UInt16(base[offset + 1])
}

private func readU32(_ base: UnsafePointer<UInt8>, _ offset: Int) -> UInt32 {
    (UInt32(base[offset]) << 24)
        | (UInt32(base[offset + 1]) << 16)
        | (UInt32(base[offset + 2]) << 8)
        | UInt32(base[offset + 3])
}

private func readU64(_ base: UnsafePointer<UInt8>, _ offset: Int) -> UInt64 {
    (UInt64(readU32(base, offset)) << 32) | UInt64(readU32(base, offset + 4))
}

private func fourCC(_ base: UnsafePointer<UInt8>, _ offset: Int) -> String {
    let bytes = [base[offset], base[offset + 1], base[offset + 2], base[offset + 3]]
    return String(bytes: bytes, encoding: .isoLatin1) ?? "????"
}

private func appendU16(_ data: inout Data, _ v: UInt16) {
    data.append(UInt8((v >> 8) & 0xFF))
    data.append(UInt8(v & 0xFF))
}

private func appendU32(_ data: inout Data, _ v: UInt32) {
    data.append(UInt8((v >> 24) & 0xFF))
    data.append(UInt8((v >> 16) & 0xFF))
    data.append(UInt8((v >> 8) & 0xFF))
    data.append(UInt8(v & 0xFF))
}

private func appendU64(_ data: inout Data, _ v: UInt64) {
    appendU32(&data, UInt32((v >> 32) & 0xFFFF_FFFF))
    appendU32(&data, UInt32(v & 0xFFFF_FFFF))
}
