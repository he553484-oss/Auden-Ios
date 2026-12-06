// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import GRDB
import XCTest
@testable import Auden

final class DownloadTests: XCTestCase {

    // MARK: - Folder Layout & Templates

    func testDownloadLayoutTokensSanitizeAndCollisions() {
        let info = DownloadLayout.Info(
            title: "Song: Demo?",
            artist: "AC/DC",
            album: "Back/In Black",
            albumArtist: "AC/DC",
            year: 1980,
            track: 3,
            disc: 1,
            videoId: "abc123def45"
        )
        let path = DownloadLayout.relativeName(template: DownloadLayout.defaultTemplate, info: info, extension: "m4a")
        XCTAssertEqual(path, "AC DC/Back In Black/03 - Song Demo.m4a")

        let noTrack = DownloadLayout.Info(title: "Single", artist: "Artist", videoId: "id1")
        let flat = DownloadLayout.relativeName(template: "{artist}/{track} - {title}", info: noTrack, extension: "m4a")
        XCTAssertEqual(flat, "Artist/Single.m4a")

        XCTAssertFalse(DownloadLayout.isValid(template: "/etc/passwd/{title}"))
        XCTAssertFalse(DownloadLayout.isValid(template: "../{title}"))
        XCTAssertTrue(DownloadLayout.isValid(template: "{album}/{title}"))

        let existing = Set(["Artist/Single.m4a", "Artist/Single (1).m4a"])
        let next = DownloadLayout.nextAvailableRelativePath("Artist/Single.m4a") { existing.contains($0) }
        XCTAssertEqual(next, "Artist/Single (2).m4a")
    }

    // MARK: - MP4 Tagging & stco Offset Patching

    func testMp4MediaTaggerRoundtripAndStcoPatch() {
        // Minimal valid MP4: ftyp(16) + moov(stbl/stco pointing to mdat payload) + mdat
        let ftyp = makeBox("ftyp", Data("M4A ".utf8) + Data([0, 0, 0, 0]))
        let stcoInitial = Data([0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0]) // placeholder 1 entry
        let stcoHeaderLen = 8
        let mdat = makeBox("mdat", Data([0xAA, 0xBB, 0xCC, 0xDD]))

        // Build moov skeleton first to calculate exact mdat offset
        let placeholderStbl = makeBox("stbl", makeBox("stco", stcoInitial))
        let placeholderMinf = makeBox("minf", placeholderStbl)
        let placeholderMdia = makeBox("mdia", placeholderMinf)
        let placeholderTrak = makeBox("trak", placeholderMdia)
        let placeholderMoov = makeBox("moov", placeholderTrak)

        let originalMdatDataOffset = UInt32(ftyp.count + placeholderMoov.count + 8)
        let stcoOffsetBytes = Data([
            0, 0, 0, 0, // version/flags
            0, 0, 0, 1, // entry count
            UInt8((originalMdatDataOffset >> 24) & 0xFF),
            UInt8((originalMdatDataOffset >> 16) & 0xFF),
            UInt8((originalMdatDataOffset >> 8) & 0xFF),
            UInt8(originalMdatDataOffset & 0xFF)
        ])
        let stco = makeBox("stco", stcoOffsetBytes)
        let moov = makeBox("moov", makeBox("trak", makeBox("mdia", makeBox("minf", makeBox("stbl", stco)))))
        _ = stcoHeaderLen

        var original = Data()
        original.append(ftyp)
        original.append(moov)
        original.append(mdat)

        let enhanced = "[00:01.00]<00:01.00>Hola <00:01.50>mundo<00:02.00>"
        let plain = "[00:01.00]Hola mundo"
        let tagged = Mp4MediaTagger.tag(
            data: original,
            title: "Mi Cancion",
            artist: "Artista",
            album: "Disco 1",
            plainLyrics: plain,
            wordLyrics: enhanced,
            coverData: Data([0xFF, 0xD8, 0xFF, 0xE0]),
            coverIsPng: false,
            extras: TagExtras(albumArtist: "Album Artist", track: 4, trackTotal: 10, disc: 1, year: 2024, comment: "https://music.youtube.com/watch?v=test")
        )

        XCTAssertGreaterThan(tagged.count, original.count)
        let delta = UInt32(tagged.count - original.count)

        // EmbeddedLyricsReader should recover the enhanced A2 field directly from bytes
        XCTAssertEqual(EmbeddedLyricsReader.fromBytes(tagged), enhanced)

        // Verify stco chunk offset was bumped by delta
        let stcoMarker = Data("stco".utf8)
        let stcoRange = tagged.range(of: stcoMarker)!
        let entryStart = stcoRange.upperBound + 8 // version/flags(4) + count(4)
        let patchedOffset = (UInt32(tagged[entryStart]) << 24) |
            (UInt32(tagged[entryStart + 1]) << 16) |
            (UInt32(tagged[entryStart + 2]) << 8) |
            UInt32(tagged[entryStart + 3])
        XCTAssertEqual(patchedOffset, originalMdatDataOffset + delta)
    }

    // MARK: - Persistent Download Queue & DB

    func testPersistentDownloadQueueAndRecordRoundtrip() throws {
        let db = try AudenDb.inMemory()
        let song = Song(videoId: "vid-dl-1", title: "Track", artist: "Artist")
        let songJson = String(data: try JSONEncoder().encode(song), encoding: .utf8)!

        try db.dbQueue.write { conn in
            let queueRec = DownloadQueueRecord(
                videoId: song.videoId,
                songJson: songJson,
                fromCollection: "Album X",
                albumArtist: "Album Artist",
                trackNumber: 2,
                year: 2025
            )
            try queueRec.save(conn)
        }

        let fetched = try db.dbQueue.read { conn in
            try DownloadQueueRecord.fetchOne(conn, key: song.videoId)
        }
        XCTAssertEqual(fetched?.trackNumber, 2)
        XCTAssertEqual(fetched?.attempt, 0)

        try db.dbQueue.write { conn in
            let doneRec = DownloadedTrackRecord(
                videoId: song.videoId,
                relativePath: "Album Artist/Album X/02 - Track.m4a",
                lyricsRelativePath: "Album Artist/Album X/02 - Track.lrc",
                coverRelativePath: "Album Artist/Album X/cover.jpg",
                albumArtist: "Album Artist",
                trackNumber: 2,
                year: 2025,
                sourceUrl: "https://music.youtube.com/watch?v=vid-dl-1",
                format: "m4a",
                bytes: 4096,
                songJson: songJson
            )
            try doneRec.save(conn)
            _ = try DownloadQueueRecord.deleteOne(conn, key: song.videoId)
        }

        let saved = try db.dbQueue.read { conn in
            try DownloadedTrackRecord.fetchOne(conn, key: song.videoId)
        }
        XCTAssertEqual(saved?.coverRelativePath, "Album Artist/Album X/cover.jpg")
        XCTAssertNil(try db.dbQueue.read { try DownloadQueueRecord.fetchOne($0, key: song.videoId) })
    }

    private func makeBox(_ type: String, _ payload: Data) -> Data {
        let size = UInt32(8 + payload.count)
        var d = Data([
            UInt8((size >> 24) & 0xFF),
            UInt8((size >> 16) & 0xFF),
            UInt8((size >> 8) & 0xFF),
            UInt8(size & 0xFF)
        ])
        d.append(Data(type.utf8))
        d.append(payload)
        return d
    }
}
