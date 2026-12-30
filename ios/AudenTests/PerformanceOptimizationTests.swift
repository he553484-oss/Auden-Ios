// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation
import GRDB
import XCTest
@testable import Auden

final class PerformanceOptimizationTests: XCTestCase {
    func testStreamResolverPrioritizedAttemptsPromotesStickyClient() {
        let attempts: [(profile: PlayerClientProfile, anonymous: Bool)] = [
            (.visionOS, true),
            (.androidVR, true),
            (.ios, true),
            (.iosRecent, true)
        ]

        let iosKey = StreamResolver.attemptKey(profile: .ios, anonymous: true)
        let promoted = StreamResolver.prioritizedAttempts(attempts, preferredKey: iosKey)
        XCTAssertEqual(promoted.map { StreamResolver.attemptKey(profile: $0.profile, anonymous: $0.anonymous) }, [
            StreamResolver.attemptKey(profile: .ios, anonymous: true),
            StreamResolver.attemptKey(profile: .visionOS, anonymous: true),
            StreamResolver.attemptKey(profile: .androidVR, anonymous: true),
            StreamResolver.attemptKey(profile: .iosRecent, anonymous: true)
        ])

        let untouchedNil = StreamResolver.prioritizedAttempts(attempts, preferredKey: nil)
        XCTAssertEqual(untouchedNil.map { $0.profile.clientName }, attempts.map { $0.profile.clientName })

        let untouchedMissing = StreamResolver.prioritizedAttempts(attempts, preferredKey: "UNKNOWN:1.0:anon")
        XCTAssertEqual(untouchedMissing.map { $0.profile.clientVersion }, attempts.map { $0.profile.clientVersion })
    }

    @MainActor
    func testLyricFocusDriverWindowGateMatchesFullScanWithHighSkipRate() {
        let bgLine = LyricLine(
            id: 99,
            timeMs: 4_500,
            text: "(yeah)",
            words: [LyricWord(startMs: 4_500, endMs: 6_200, text: "(yeah)")],
            sungUntilMs: 6_200
        )
        let lines: [LyricLine] = [
            LyricLine(id: 0, timeMs: 0, text: ""),
            LyricLine(
                id: 1,
                timeMs: 1_000,
                text: "First line holds",
                words: [LyricWord(startMs: 1_000, endMs: 5_200, text: "First line holds")],
                sungUntilMs: 5_200
            ),
            LyricLine(
                id: 2,
                timeMs: 3_000,
                text: "Overlap duet",
                words: [LyricWord(startMs: 3_000, endMs: 7_000, text: "Overlap duet")],
                sungUntilMs: 7_000,
                background: bgLine,
                alignment: .end
            ),
            LyricLine(id: 3, timeMs: 7_200, text: ""),
            LyricLine(
                id: 4,
                timeMs: 9_500,
                text: "After gap",
                words: [LyricWord(startMs: 9_500, endMs: 12_000, text: "After gap")],
                sungUntilMs: 12_000
            ),
            LyricLine(
                id: 5,
                timeMs: 14_000,
                text: "Closing line",
                words: [LyricWord(startMs: 14_000, endMs: 18_500, text: "Closing line")],
                sungUntilMs: 18_500
            )
        ]

        let boundaries = LyricFocusDriver.buildEventBoundaries(for: lines)
        XCTAssertFalse(boundaries.isEmpty)
        XCTAssertEqual(boundaries, boundaries.sorted())
        XCTAssertEqual(boundaries.count, Set(boundaries).count)

        var windowLower = Int64.min
        var windowUpper = Int64.min
        var cachedActive: [Int] = []
        var cachedScroll: Int?
        var evaluations = 0
        var totalSamples = 0

        for posMs in stride(from: Int64(0), through: Int64(20_000), by: 25) {
            totalSamples += 1
            if !(posMs >= windowLower && posMs < windowUpper) {
                evaluations += 1
                cachedActive = LyricFocusDriver.activeLyricRows(in: lines, at: posMs)
                cachedScroll = LyricFocusDriver.activeLyricRows(in: lines, at: posMs + 380).first ?? cachedActive.first
                let w = LyricFocusDriver.enclosingWindow(in: boundaries, for: posMs)
                windowLower = w.lower
                windowUpper = w.upper
            }

            let expectedActive = LyricFocusDriver.activeLyricRows(in: lines, at: posMs)
            let expectedScroll = LyricFocusDriver.activeLyricRows(in: lines, at: posMs + 380).first ?? expectedActive.first
            XCTAssertEqual(cachedActive, expectedActive, "active mismatch at \(posMs)ms")
            XCTAssertEqual(cachedScroll, expectedScroll, "scroll mismatch at \(posMs)ms")
        }

        let skipRate = Double(totalSamples - evaluations) / Double(totalSamples)
        XCTAssertGreaterThan(skipRate, 0.95, "Expected >95% skip rate, got \(skipRate)")
    }

    func testHomeSnapshotRoundTripAndInvalidHandling() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("auden-home-snap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("AudenHomeSnapshot.json")
        XCTAssertNil(HomeFeedViewModel.loadSnapshot(from: fileURL))

        let shelves = [
            HomeShelf(
                title: "Escuchados recientemente",
                items: [
                    ShelfItem(
                        title: "Track 1",
                        subtitle: "Artist A",
                        thumbnailUrl: "https://example.com/1.jpg",
                        videoId: "vid1",
                        browseId: nil
                    )
                ]
            ),
            HomeShelf(
                title: "Álbumes recomendados",
                items: [
                    ShelfItem(
                        title: "Album X",
                        subtitle: "Artist B",
                        thumbnailUrl: "https://example.com/x.jpg",
                        videoId: nil,
                        browseId: "MPREb_test"
                    )
                ],
                subtitle: "Para ti"
            )
        ]

        HomeFeedViewModel.saveSnapshot(shelves, to: fileURL)
        let loaded = try XCTUnwrap(HomeFeedViewModel.loadSnapshot(from: fileURL))
        XCTAssertEqual(loaded, shelves)

        try Data("not-valid-json".utf8).write(to: fileURL, options: .atomic)
        XCTAssertNil(HomeFeedViewModel.loadSnapshot(from: fileURL))
    }

    func testAudenDbWALPragmaAndPerfIndicesMigration() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("auden-db-perf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbPath = dir.appendingPathComponent("auden.sqlite").path
        let fileDb = try AudenDb(path: dbPath)
        let expectedIndices: Set<String> = [
            "idx_track_added_at",
            "idx_track_origin_added",
            "idx_track_genre",
            "idx_track_folder",
            "idx_play_event_track",
            "idx_download_queue_status",
            "idx_downloaded_track_at"
        ]

        try fileDb.dbQueue.read { db in
            let journal = try String.fetchOne(db, sql: "PRAGMA journal_mode")?.lowercased()
            XCTAssertEqual(journal, "wal")
            let found = Set(try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type='index'"))
            XCTAssertTrue(expectedIndices.isSubset(of: found), "Missing indices: \(expectedIndices.subtracting(found))")
        }

        let memDb = try AudenDb.inMemory()
        try memDb.dbQueue.read { db in
            let found = Set(try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type='index'"))
            XCTAssertTrue(expectedIndices.isSubset(of: found))
        }
    }

    func testYtMusicRepositoryTtlCacheExpirationAndEviction() {
        var cache = YtMusicRepository.TtlCache<String>(ttl: 60, maxEntries: 2)
        let t0 = Date(timeIntervalSince1970: 1_000)

        cache.set("one", for: "k1", now: t0)
        XCTAssertEqual(cache.get("k1", now: t0.addingTimeInterval(30)), "one")
        XCTAssertNil(cache.get("k1", now: t0.addingTimeInterval(61)))

        cache.set("two", for: "k2", now: t0.addingTimeInterval(10))
        cache.set("three", for: "k3", now: t0.addingTimeInterval(20))
        XCTAssertNil(cache.get("k1", now: t0.addingTimeInterval(25)))
        XCTAssertEqual(cache.get("k2", now: t0.addingTimeInterval(25)), "two")
        XCTAssertEqual(cache.get("k3", now: t0.addingTimeInterval(25)), "three")

        cache.removeAll()
        XCTAssertNil(cache.get("k2", now: t0.addingTimeInterval(25)))
        XCTAssertNil(cache.get("k3", now: t0.addingTimeInterval(25)))
    }
}
