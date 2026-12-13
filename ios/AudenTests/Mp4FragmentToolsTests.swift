// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import XCTest
@testable import Auden

final class Mp4FragmentToolsTests: XCTestCase {
    func testSidxParserExtractsSegmentsForV0AndV1() throws {
        // Synthetic ftyp + moov + sidx (v0) + 2 moof/mdat pairs
        let fMP4 = SyntheticDashBuilder.buildFragmentedM4a(
            sampleCounts: [3, 2],
            sampleDuration: 1024,
            timescale: 44_100,
            useSidxV1: false
        )
        XCTAssertTrue(Mp4BoxInspector.isFragmented(fMP4))

        let sidx = try XCTUnwrap(Mp4SidxParser.parse(data: fMP4))
        XCTAssertEqual(sidx.timescale, 44_100)
        XCTAssertEqual(sidx.segments.count, 2)
        XCTAssertEqual(sidx.segments[0].subsegmentDuration, 3072)
        XCTAssertEqual(sidx.segments[1].subsegmentDuration, 2048)
        XCTAssertEqual(sidx.segments[0].byteOffset, Int64(sidx.sidxEndOffset))
        XCTAssertEqual(sidx.segments[1].byteOffset, sidx.segments[0].byteOffset + sidx.segments[0].byteSize)

        let expectedTotalSec = Double(5 * 1024) / 44_100.0
        XCTAssertEqual(sidx.totalDurationSeconds, expectedTotalSec, accuracy: 0.0001)

        // Check v1 sidx layout too
        let fMP4v1 = SyntheticDashBuilder.buildFragmentedM4a(
            sampleCounts: [4],
            sampleDuration: 1024,
            timescale: 48_000,
            useSidxV1: true
        )
        let sidxV1 = try XCTUnwrap(Mp4SidxParser.parse(data: fMP4v1))
        XCTAssertEqual(sidxV1.timescale, 48_000)
        XCTAssertEqual(sidxV1.segments.count, 1)
        XCTAssertEqual(sidxV1.segments[0].subsegmentDuration, 4096)
    }

    func testInitSanitizerZeroesDurationsAndNeutralizesMehdAndEdts() throws {
        let fMP4 = SyntheticDashBuilder.buildFragmentedM4a(
            sampleCounts: [2, 2],
            sampleDuration: 1024,
            timescale: 44_100,
            fakeMoovDuration: 9_999_999
        )
        let sanitized = try XCTUnwrap(Mp4InitSanitizer.extractAndSanitizeInitSegment(from: fMP4))
        let top = Mp4BoxInspector.parseBoxes(in: sanitized)
        XCTAssertEqual(top.map(\.type), ["ftyp", "moov"])

        let moov = try XCTUnwrap(top.first(where: { $0.type == "moov" }))
        let moovChildren = Mp4BoxInspector.parseBoxes(in: sanitized, range: moov.contentOffset..<moov.end)

        let mvhd = try XCTUnwrap(moovChildren.first(where: { $0.type == "mvhd" }))
        XCTAssertEqual(readBE32(sanitized, mvhd.contentOffset + 16), 0)

        let mvex = try XCTUnwrap(moovChildren.first(where: { $0.type == "mvex" }))
        let mvexChildren = Mp4BoxInspector.parseBoxes(in: sanitized, range: mvex.contentOffset..<mvex.end)
        XCTAssertFalse(mvexChildren.contains(where: { $0.type == "mehd" }))
        XCTAssertTrue(mvexChildren.contains(where: { $0.type == "free" }))
        XCTAssertTrue(mvexChildren.contains(where: { $0.type == "trex" }))

        let trak = try XCTUnwrap(moovChildren.first(where: { $0.type == "trak" }))
        let trakChildren = Mp4BoxInspector.parseBoxes(in: sanitized, range: trak.contentOffset..<trak.end)
        XCTAssertFalse(trakChildren.contains(where: { $0.type == "edts" }))
        XCTAssertTrue(trakChildren.contains(where: { $0.type == "free" }))

        let tkhd = try XCTUnwrap(trakChildren.first(where: { $0.type == "tkhd" }))
        XCTAssertEqual(readBE32(sanitized, tkhd.contentOffset + 20), 0)

        let mdia = try XCTUnwrap(trakChildren.first(where: { $0.type == "mdia" }))
        let mdiaChildren = Mp4BoxInspector.parseBoxes(in: sanitized, range: mdia.contentOffset..<mdia.end)
        let mdhd = try XCTUnwrap(mdiaChildren.first(where: { $0.type == "mdhd" }))
        XCTAssertEqual(readBE32(sanitized, mdhd.contentOffset + 16), 0)
    }

    func testRemuxerProducesValidNonFragmentedM4aWithExactDurationAndSurvivesTagger() throws {
        // Simulates YouTube itag 140 bug where moov claims wrong duration (or stacks with moof)
        let fMP4 = SyntheticDashBuilder.buildFragmentedM4a(
            sampleCounts: [3, 4],
            sampleDuration: 1024,
            timescale: 44_100,
            fakeMoovDuration: 14_336 // 2x fake header duration
        )

        let remuxed = try Mp4FragmentRemuxer.remuxToStandardM4a(fMP4)
        XCTAssertFalse(Mp4BoxInspector.isFragmented(remuxed))

        let top = Mp4BoxInspector.parseBoxes(in: remuxed)
        XCTAssertEqual(top.map(\.type), ["ftyp", "moov", "mdat"])

        let moov = try XCTUnwrap(top.first(where: { $0.type == "moov" }))
        let mdat = try XCTUnwrap(top.first(where: { $0.type == "mdat" }))
        let moovChildren = Mp4BoxInspector.parseBoxes(in: remuxed, range: moov.contentOffset..<moov.end)
        XCTAssertFalse(moovChildren.contains(where: { $0.type == "mvex" }))

        // Exact 1.0x duration = 7 samples * 1024 = 7168 (not 14336!)
        let mvhd = try XCTUnwrap(moovChildren.first(where: { $0.type == "mvhd" }))
        XCTAssertEqual(readBE32(remuxed, mvhd.contentOffset + 12), 44_100)
        XCTAssertEqual(readBE32(remuxed, mvhd.contentOffset + 16), 7_168)

        let trak = try XCTUnwrap(moovChildren.first(where: { $0.type == "trak" }))
        let trakChildren = Mp4BoxInspector.parseBoxes(in: remuxed, range: trak.contentOffset..<trak.end)
        let mdia = try XCTUnwrap(trakChildren.first(where: { $0.type == "mdia" }))
        let minf = try XCTUnwrap(Mp4BoxInspector.parseBoxes(in: remuxed, range: mdia.contentOffset..<mdia.end).first(where: { $0.type == "minf" }))
        let stbl = try XCTUnwrap(Mp4BoxInspector.parseBoxes(in: remuxed, range: minf.contentOffset..<minf.end).first(where: { $0.type == "stbl" }))
        let stblChildren = Mp4BoxInspector.parseBoxes(in: remuxed, range: stbl.contentOffset..<stbl.end)

        let stsz = try XCTUnwrap(stblChildren.first(where: { $0.type == "stsz" }))
        XCTAssertEqual(readBE32(remuxed, stsz.contentOffset + 8), 7)

        let stco = try XCTUnwrap(stblChildren.first(where: { $0.type == "stco" }))
        XCTAssertEqual(readBE32(remuxed, stco.contentOffset + 4), 1) // 1 chunk (< 64 samples)
        XCTAssertEqual(Int(readBE32(remuxed, stco.contentOffset + 8)), mdat.contentOffset)

        // Verify downstream iTunes metadata tagging still works cleanly after remux
        let tagged = Mp4MediaTagger.tag(
            data: remuxed,
            title: "Santurce",
            artist: "Nsqk",
            album: "ATP",
            plainLyrics: "[00:01.00]Hola",
            extras: TagExtras(albumArtist: "Nsqk", track: 1, year: 2024)
        )
        XCTAssertGreaterThan(tagged.count, remuxed.count)
        let taggedBoxes = Mp4BoxInspector.parseBoxes(in: tagged)
        let taggedMdat = try XCTUnwrap(taggedBoxes.first(where: { $0.type == "mdat" }))
        let taggedMoov = try XCTUnwrap(taggedBoxes.first(where: { $0.type == "moov" }))
        XCTAssertEqual(taggedMoov.end, taggedMdat.offset)
    }

    func testLocalDashHlsProxyPlaylistAndByteRangeParsing() {
        let fMP4 = SyntheticDashBuilder.buildFragmentedM4a(sampleCounts: [2, 2], sampleDuration: 44_100, timescale: 44_100)
        let sidx = Mp4SidxParser.parse(data: fMP4)!
        let m3u8 = LocalDashHlsProxy.buildVodPlaylist(sessionId: "abc123", sidx: sidx)

        XCTAssertTrue(m3u8.contains("#EXT-X-VERSION:7"))
        XCTAssertTrue(m3u8.contains("#EXT-X-PLAYLIST-TYPE:VOD"))
        XCTAssertTrue(m3u8.contains("#EXT-X-MAP:URI=\"/s/abc123/init.mp4\""))
        XCTAssertTrue(m3u8.contains("/s/abc123/seg/0.m4s"))
        XCTAssertTrue(m3u8.contains("/s/abc123/seg/1.m4s"))
        XCTAssertTrue(m3u8.contains("#EXT-X-ENDLIST"))

        XCTAssertEqual(LocalDashHlsProxy.parseByteRange("bytes=0-9", totalLength: 100)?.0, 0)
        XCTAssertEqual(LocalDashHlsProxy.parseByteRange("bytes=0-9", totalLength: 100)?.1, 9)
        XCTAssertEqual(LocalDashHlsProxy.parseByteRange("bytes=50-", totalLength: 100)?.0, 50)
        XCTAssertEqual(LocalDashHlsProxy.parseByteRange("bytes=-10", totalLength: 100)?.0, 90)
    }

    private func readBE32(_ data: Data, _ offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24)
            | (UInt32(data[offset + 1]) << 16)
            | (UInt32(data[offset + 2]) << 8)
            | UInt32(data[offset + 3])
    }
}

// MARK: - Synthetic DASH Fixture Generator

private enum SyntheticDashBuilder {
    static func buildFragmentedM4a(
        sampleCounts: [Int],
        sampleDuration: UInt32,
        timescale: UInt32,
        fakeMoovDuration: UInt32 = 441_000,
        useSidxV1: Bool = false
    ) -> Data {
        let ftyp = box("ftyp", concat([
            Data("dash".utf8), u32(0), Data("iso6mp41".utf8)
        ]))
        let mvhd = box("mvhd", concat([
            Data([0, 0, 0, 0]),
            u32(0), u32(0), u32(timescale), u32(fakeMoovDuration),
            u32(0x0001_0000), u16(0x0100), Data(repeating: 0, count: 10),
            identityMatrix(), Data(repeating: 0, count: 24), u32(2)
        ]))

        let tkhd = box("tkhd", concat([
            Data([0, 0, 0, 7]),
            u32(0), u32(0), u32(1), u32(0), u32(fakeMoovDuration),
            u32(0), u32(0), u16(0), u16(0), u16(0x0100), u16(0),
            identityMatrix(), u32(0), u32(0)
        ]))
        let edts = box("edts", box("elst", concat([
            Data([0, 0, 0, 0]), u32(1), u32(fakeMoovDuration), u32(0), u16(1), u16(0)
        ])))

        let mdhd = box("mdhd", concat([
            Data([0, 0, 0, 0]), u32(0), u32(0), u32(timescale), u32(fakeMoovDuration), u16(0x55C4), u16(0)
        ]))
        let hdlr = box("hdlr", concat([
            Data([0, 0, 0, 0]), u32(0), Data("soun".utf8), Data(repeating: 0, count: 12), Data("Audio\0".utf8)
        ]))
        let stsdEntry = box("mp4a", concat([
            Data(repeating: 0, count: 6), u16(1), Data(repeating: 0, count: 8),
            u16(2), u16(16), u16(0), u16(0), u32(timescale << 16)
        ]))
        let stsd = box("stsd", concat([Data([0, 0, 0, 0]), u32(1), stsdEntry]))
        let stts = box("stts", concat([Data([0, 0, 0, 0]), u32(0)]))
        let stsc = box("stsc", concat([Data([0, 0, 0, 0]), u32(0)]))
        let stsz = box("stsz", concat([Data([0, 0, 0, 0]), u32(0), u32(0)]))
        let stco = box("stco", concat([Data([0, 0, 0, 0]), u32(0)]))
        let stbl = box("stbl", concat([stsd, stts, stsc, stsz, stco]))
        let smhd = box("smhd", concat([Data([0, 0, 0, 0]), u16(0), u16(0)]))
        let dref = box("dref", concat([Data([0, 0, 0, 0]), u32(1), box("url ", Data([0, 0, 0, 1]))]))
        let dinf = box("dinf", dref)
        let minf = box("minf", concat([smhd, dinf, stbl]))
        let mdia = box("mdia", concat([mdhd, hdlr, minf]))
        let trak = box("trak", concat([tkhd, edts, mdia]))

        let mehd = box("mehd", concat([Data([0, 0, 0, 0]), u32(fakeMoovDuration)]))
        let trex = box("trex", concat([
            Data([0, 0, 0, 0]), u32(1), u32(1), u32(sampleDuration), u32(16), u32(0)
        ]))
        let mvex = box("mvex", concat([mehd, trex]))
        let moov = box("moov", concat([mvhd, trak, mvex]))

        var fragmentDatas: [(moofMdat: Data, subDuration: UInt32)] = []
        var sampleSeed: UInt8 = 10
        for count in sampleCounts {
            var sampleSizes: [UInt32] = []
            var payload = Data()
            for idx in 0..<count {
                let len = 12 + idx * 3
                sampleSizes.append(UInt32(len))
                payload.append(contentsOf: [UInt8](repeating: sampleSeed, count: len))
                sampleSeed &+= 1
            }

            let mfhd = box("mfhd", concat([Data([0, 0, 0, 0]), u32(1)]))
            let tfhd = box("tfhd", concat([Data([0, 0x02, 0x00, 0x00]), u32(1)])) // default-base-is-moof

            // Compute exact dataOffset once trun + moof sizes are known:
            // trun size = 8(hdr) + 4(ver/flags) + 4(count) + 4(dataOffset) + count * 8(dur+size)
            let trunSize = 8 + 12 + count * 8
            let trafSize = 8 + tfhd.count + trunSize
            let moofSize = 8 + mfhd.count + trafSize
            let dataOffset = moofSize + 8 // mdat header starts right after moof

            var trunBody = Data([0, 0x00, 0x03, 0x01]) // data-offset | sample-duration | sample-size
            trunBody.append(u32(UInt32(count)))
            trunBody.append(u32(UInt32(dataOffset)))
            for sz in sampleSizes {
                trunBody.append(u32(sampleDuration))
                trunBody.append(u32(sz))
            }
            let trun = box("trun", trunBody)
            let traf = box("traf", concat([tfhd, trun]))
            let moof = box("moof", concat([mfhd, traf]))
            let mdat = box("mdat", payload)
            fragmentDatas.append((concat([moof, mdat]), UInt32(count) * sampleDuration))
        }

        var sidxPayload = concat([Data([useSidxV1 ? 1 : 0, 0, 0, 0]), u32(1), u32(timescale)])
        if useSidxV1 {
            sidxPayload.append(u64(0))
            sidxPayload.append(u64(0))
        } else {
            sidxPayload.append(u32(0))
            sidxPayload.append(u32(0))
        }
        sidxPayload.append(u16(0))
        sidxPayload.append(u16(UInt16(fragmentDatas.count)))
        for frag in fragmentDatas {
            sidxPayload.append(u32(UInt32(frag.moofMdat.count) & 0x7FFF_FFFF))
            sidxPayload.append(u32(frag.subDuration))
            sidxPayload.append(u32(0x9000_0000))
        }
        let sidx = box("sidx", sidxPayload)

        var out = concat([ftyp, moov, sidx])
        for frag in fragmentDatas { out.append(frag.moofMdat) }
        return out
    }

    private static func concat(_ parts: [Data]) -> Data {
        var d = Data()
        for p in parts { d.append(p) }
        return d
    }

    private static func box(_ type: String, _ payload: Data) -> Data {
        concat([u32(UInt32(8 + payload.count)), Data(type.utf8.prefix(4)), payload])
    }

    private static func u16(_ v: UInt16) -> Data {
        Data([UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)])
    }

    private static func u32(_ v: UInt32) -> Data {
        Data([UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)])
    }

    private static func u64(_ v: UInt64) -> Data {
        concat([u32(UInt32((v >> 32) & 0xFFFF_FFFF)), u32(UInt32(v & 0xFFFF_FFFF))])
    }

    private static func identityMatrix() -> Data {
        let vals: [UInt32] = [0x0001_0000, 0, 0, 0, 0x0001_0000, 0, 0, 0, 0x4000_0000]
        return concat(vals.map(u32))
    }
}
