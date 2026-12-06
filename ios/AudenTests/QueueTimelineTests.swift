// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import XCTest
@testable import Auden

final class QueueTimelineTests: XCTestCase {
    private func song(_ id: String, tier: QueueTier = .context) -> Song {
        Song(videoId: id, title: "Title \(id)", artist: "Artist", queueTier: tier)
    }

    func testBuildContextQueuePreservesUpcomingUserQueue() {
        let current = [
            song("old0", tier: .context),
            song("user1", tier: .userQueue),
            song("old1", tier: .context)
        ]
        let newContext = [song("c0"), song("c1"), song("c2")]
        let result = QueueTimeline.buildContextQueue(
            currentTimeline: current,
            currentIndex: 0,
            newContextSongs: newContext,
            selectedIndex: 1,
            contextSource: QueueSource(title: "Album", type: .browse)
        )
        XCTAssertEqual(result.startIndex, 1)
        XCTAssertEqual(result.timeline.map(\.videoId), ["c0", "c1", "user1", "c2"])
        XCTAssertEqual(result.timeline[2].queueTier, .userQueue)
    }

    func testFindUserQueueInsertionIndex() {
        let timeline = [
            song("cur", tier: .context),
            song("u1", tier: .userQueue),
            song("c1", tier: .context)
        ]
        XCTAssertEqual(QueueTimeline.findUserQueueInsertionIndex(timeline: timeline, currentIndex: 0, isNext: true), 1)
        XCTAssertEqual(QueueTimeline.findUserQueueInsertionIndex(timeline: timeline, currentIndex: 0, isNext: false), 2)
    }

    func testJumpIntoAutoplayPromotesToContext() {
        let timeline = [
            song("c0", tier: .context),
            song("u1", tier: .userQueue),
            song("a1", tier: .autoplay),
            song("a2", tier: .autoplay)
        ]
        let rebuilt = QueueTimeline.buildJumpQueue(currentTimeline: timeline, currentIndex: 0, targetIndex: 2)
        XCTAssertEqual(rebuilt?.map(\.videoId), ["a1", "u1", "a2"])
        XCTAssertEqual(rebuilt?.first?.queueTier, .context)
    }
}
