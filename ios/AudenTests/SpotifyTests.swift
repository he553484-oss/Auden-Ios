// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import XCTest
@testable import Auden

final class SpotifyTests: XCTestCase {
    func testPlaylistLinkExtractionAndEmbedParsing() throws {
        XCTAssertEqual(SpotifyClient.extractPlaylistId(from: "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=abc"), "37i9dQZF1DXcBWIGoYBM5M")
        XCTAssertEqual(SpotifyClient.extractPlaylistId(from: "spotify:playlist:37i9dQZF1DX0XUsuxWHRQd"), "37i9dQZF1DX0XUsuxWHRQd")

        let html = """
        <html><head></head><body><script id="__NEXT_DATA__" type="application/json">
        {"props":{"pageProps":{"state":{"data":{"entity":{"name":"Indie Vibes","subtitle":"Alex","coverArt":{"sources":[{"url":"https://img/cover.jpg","width":640}]},"trackList":[{"title":"Midnight City","subtitle":"M83","uri":"spotify:track:12345","duration":243000}]}}}}}}
        </script></body></html>
        """
        let (playlist, tracks) = try SpotifyClient.parseEmbedHtml(html, playlistId: "pl123")
        XCTAssertEqual(playlist.name, "Indie Vibes")
        XCTAssertEqual(playlist.owner, "Alex")
        XCTAssertEqual(tracks.count, 1)
        XCTAssertEqual(tracks[0].id, "12345")
        XCTAssertEqual(tracks[0].title, "Midnight City")
        XCTAssertEqual(tracks[0].artist, "M83")
    }

    @MainActor
    func testRememberedAndManualMatchesPersistInGrdb() {
        let store = SpotifyMatchesStore.shared
        let track = SpotifyTrackItem(id: "sp_test_track_1", title: "Creep", artist: "Radiohead")
        let candidate = Song(videoId: "yt_creep_1", title: "Creep", artist: "Radiohead", durationText: "3:58")
        store.overrideMatch(spotifyTrack: track, with: candidate)
        let loaded = store.rememberedMatch(spotifyId: "sp_test_track_1")
        XCTAssertEqual(loaded?.videoId, "yt_creep_1")
        XCTAssertEqual(loaded?.title, "Creep")
    }
}
