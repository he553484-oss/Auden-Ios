// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import XCTest
@testable import Auden

@MainActor
final class AudenDbTests: XCTestCase {
    func testIncrementalReconcileAddUpdateDetachDelete() throws {
        let db = try AudenDb.inMemory()

        // 1. Add two local files
        let firstScan = [
            LibraryIndexer.ScannedLocalFile(localUri: "file:///a.m4a", path: "/a.m4a", title: "Song A", artist: "Artist 1", genre: "Rock", folder: "Music", sizeBytes: 1000, modifiedAt: 10),
            LibraryIndexer.ScannedLocalFile(localUri: "file:///b.m4a", path: "/b.m4a", title: "Song B", artist: "Artist 2", genre: "Jazz", folder: "Music", sizeBytes: 2000, modifiedAt: 20)
        ]
        let diff1 = try LibraryIndexer.reconcile(scanned: firstScan, in: db)
        XCTAssertEqual(diff1.added, 2)
        XCTAssertEqual(diff1.changed, 0)
        XCTAssertEqual(diff1.removed, 0)
        XCTAssertEqual(try db.allLocalTracks().count, 2)

        // 2. Re-scan unchanged -> 0 changes
        let diff2 = try LibraryIndexer.reconcile(scanned: firstScan, in: db)
        XCTAssertEqual(diff2.added, 0)
        XCTAssertEqual(diff2.changed, 0)
        XCTAssertEqual(diff2.removed, 0)

        // 3. Modify Song A and delete Song B
        let secondScan = [
            LibraryIndexer.ScannedLocalFile(localUri: "file:///a.m4a", path: "/a.m4a", title: "Song A (Remaster)", artist: "Artist 1", genre: "Rock", folder: "Music", sizeBytes: 1200, modifiedAt: 15)
        ]
        let diff3 = try LibraryIndexer.reconcile(scanned: secondScan, in: db)
        XCTAssertEqual(diff3.added, 0)
        XCTAssertEqual(diff3.changed, 1)
        XCTAssertEqual(diff3.removed, 1)
        let remaining = try db.allLocalTracks()
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining.first?.title, "Song A (Remaster)")
    }

    func testLocalPlaylistCreateAddReorderDelete() throws {
        let db = try AudenDb.inMemory()
        let store = LocalPlaylistsStore(db: db)

        let s1 = Song(videoId: "v1", title: "One", artist: "A", thumbnailUrl: "https://ex.com/1.jpg")
        let s2 = Song(videoId: "v2", title: "Two", artist: "B", thumbnailUrl: "https://ex.com/2.jpg")
        let s3 = Song(videoId: "v3", title: "Three", artist: "C", thumbnailUrl: "https://ex.com/3.jpg")

        let pl = try store.create(title: "Mi Mix", songs: [s1, s2, s3])
        XCTAssertEqual(pl.songs.map(\.videoId), ["v1", "v2", "v3"])
        XCTAssertEqual(LocalPlaylistsStore.mosaicSources(for: pl).count, 3)

        // Move item at index 2 ("v3") to index 0
        try store.moveSongs(in: pl.id, from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(store.playlist(id: pl.id)?.songs.map(\.videoId), ["v3", "v1", "v2"])

        try store.removeSong(at: 1, from: pl.id)
        XCTAssertEqual(store.playlist(id: pl.id)?.songs.map(\.videoId), ["v3", "v2"])

        try store.delete(playlistId: pl.id)
        XCTAssertNil(store.playlist(id: pl.id))
    }
}
