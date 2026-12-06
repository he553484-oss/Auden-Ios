// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import XCTest
@testable import Auden

final class TrackIdentifierTests: XCTestCase {
    func testYoutubeIdInNameExtractsValidIdsAndRejectsFalsePositives() {
        XCTAssertEqual(YoutubeIdInName.extract(from: "Rick Astley - Never Gonna Give You Up [dQw4w9WgXcQ].m4a"), "dQw4w9WgXcQ")
        XCTAssertEqual(YoutubeIdInName.extract(from: "track_v=dQw4w9WgXcQ.mp3"), "dQw4w9WgXcQ")
        XCTAssertNil(YoutubeIdInName.extract(from: "01 - [Bonus_Track].mp3"))
        XCTAssertNil(YoutubeIdInName.extract(from: "Audio [REC00010004].m4a"))
        XCTAssertNil(YoutubeIdInName.extract(from: "Clip [VID20240104].m4a"))
    }

    func testTrackMatcherScoresOfficialReleaseAndRejectsLiveMismatch() {
        let target = TrackMatcher.Target(title: "Midnight City", artist: "M83", durationSec: 243)
        let exact = Song(videoId: "a1", title: "Midnight City (Official Audio)", artist: "M83", durationText: "4:03")
        let live = Song(videoId: "a2", title: "Midnight City (Live)", artist: "M83", durationText: "4:05")
        let wrongArtist = Song(videoId: "a3", title: "Midnight City", artist: "Cover Band", durationText: "3:10")

        let picked = TrackMatcher.best(candidates: [live, wrongArtist, exact], target: target)
        XCTAssertEqual(picked?.videoId, "a1")
        XCTAssertNil(TrackMatcher.score(candidate: live, target: target))
        XCTAssertNil(TrackMatcher.score(candidate: wrongArtist, target: target))
    }
}
