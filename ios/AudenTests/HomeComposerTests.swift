// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import XCTest
@testable import Auden

final class HomeComposerTests: XCTestCase {
    private func makeRemote(_ count: Int) -> [HomeShelf] {
        (0..<count).map { i in
            HomeShelf(
                title: "Remote \(i)",
                items: [ShelfItem(title: "R\(i)", subtitle: "Artist", thumbnailUrl: nil, videoId: "v\(i)", browseId: nil)]
            )
        }
    }

    private func makeLocal(_ count: Int) -> [LocalShelf] {
        (0..<count).map { i in
            LocalShelf(
                kind: .recentlyAdded,
                title: "Local \(i)",
                items: [ShelfItem(title: "L\(i)", subtitle: "Local", thumbnailUrl: nil, videoId: nil, browseId: nil, localUri: "file:///a\(i).m4a")]
            )
        }
    }

    func testOfflineShowsLocalOnly() {
        let composed = HomeComposer.compose(
            remote: makeRemote(3),
            local: makeLocal(2),
            settings: HomeSettings(localWeight: 0),
            online: false
        )
        XCTAssertEqual(composed.map(\.title), ["Local 0", "Local 1"])
    }

    func testWeightZeroAndHundred() {
        let remoteOnly = HomeComposer.compose(
            remote: makeRemote(2),
            local: makeLocal(2),
            settings: HomeSettings(localWeight: 0),
            online: true
        )
        XCTAssertEqual(remoteOnly.map(\.title), ["Remote 0", "Remote 1"])

        let localFirst = HomeComposer.compose(
            remote: makeRemote(2),
            local: makeLocal(2),
            settings: HomeSettings(localWeight: 100),
            online: true
        )
        XCTAssertEqual(localFirst.map(\.title), ["Local 0", "Local 1", "Remote 0", "Remote 1"])
    }

    func testBalancedWeightLeadsWithRemote() {
        let balanced = HomeComposer.compose(
            remote: makeRemote(3),
            local: makeLocal(2),
            settings: HomeSettings(localWeight: 45),
            online: true
        )
        XCTAssertEqual(balanced.first?.title, "Remote 0")
        XCTAssertEqual(balanced.count, 5)
    }
}
