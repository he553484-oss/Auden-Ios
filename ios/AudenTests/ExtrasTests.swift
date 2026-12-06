// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import XCTest
@testable import Auden

@MainActor
final class ExtrasTests: XCTestCase {
    private func sampleSongs() -> [Song] {
        [
            Song(videoId: "dQw4w9WgXcQ", title: "Never Gonna Give You Up", artist: "Rick Astley", durationText: "3:33", albumName: "Whenever You Need Somebody"),
            Song(videoId: "3JWTaaS7LdU", title: "I Will Always Love You", artist: "Whitney Houston", durationText: "4:31", albumName: "The Bodyguard")
        ]
    }

    func testM3u8XspfAndAudenJsonRoundtrip() throws {
        let songs = sampleSongs()

        let m3u = PlaylistTransferIO.exportM3U8(title: "Mi Mix", songs: songs)
        let parsedM3u = PlaylistTransferIO.parseM3U8(m3u)
        XCTAssertEqual(parsedM3u.title, "Mi Mix")
        XCTAssertEqual(parsedM3u.songs.count, 2)
        XCTAssertEqual(parsedM3u.songs[0].videoId, "dQw4w9WgXcQ")

        let xspf = PlaylistTransferIO.exportXSPF(title: "Mi XSPF & Rock", songs: songs)
        let parsedXspf = try PlaylistTransferIO.parseXSPF(data: Data(xspf.utf8))
        XCTAssertEqual(parsedXspf.title, "Mi XSPF & Rock")
        XCTAssertEqual(parsedXspf.songs.count, 2)
        XCTAssertEqual(parsedXspf.songs[1].artist, "Whitney Houston")

        let json = try PlaylistTransferIO.exportAudenJSON(title: "Auden Mix", songs: songs)
        let parsedJson = PlaylistTransferIO.parseAudenJSON(data: json)
        XCTAssertEqual(parsedJson?.title, "Auden Mix")
        XCTAssertEqual(parsedJson?.songs.count, 2)
    }

    @MainActor
    func testBackupExportAndRestore() throws {
        let data = try LibraryBackupManager.exportBackup()
        let summary = try LibraryBackupManager.restoreBackup(data: data)
        XCTAssertGreaterThanOrEqual(summary.tracks, 0)
    }

    func testLastFmApiSigAndListenBrainzPayload() throws {
        let sig = ScrobblingService.apiSignature(
            params: ["api_key": "k1", "method": "track.scrobble", "artist[0]": "Muse", "format": "json"],
            secret: "sec"
        )
        XCTAssertEqual(sig.count, 32)

        let payload = try XCTUnwrap(ScrobblingService.listenBrainzPayload(
            artist: "Daft Punk", track: "One More Time", album: "Discovery", durationMs: 320_000, listenedAt: 1700000000
        ))
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: payload) as? [String: Any])
        XCTAssertEqual(obj["listen_type"] as? String, "single")
    }

    func testListenTogetherClockAndUrlNormalization() {
        XCTAssertEqual(ListenTogetherClient.normalizeServerUrl("https://auden.example.com/"), "https://auden.example.com")
        XCTAssertNil(ListenTogetherClient.normalizeServerUrl("ftp://bad.host"))

        let clock = PartyClockOffset()
        clock.recordSample(sentClientMs: 1000, serverMs: 5050, receivedClientMs: 1100)
        XCTAssertTrue(clock.isSynced)
        XCTAssertEqual(clock.roundTripMs, 100)
        XCTAssertEqual(clock.serverNowMs(clientNowMs: 2000), 6000)
    }
}
