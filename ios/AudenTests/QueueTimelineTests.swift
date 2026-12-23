// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import AVFoundation
import UIKit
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

    func testClampedSeekTargetStaysSafelyBeforeEOF() {
        XCTAssertEqual(AudioPlayerEngine.clampedSeekTarget(-10, duration: 180), 0)
        let edgeSeek = AudioPlayerEngine.clampedSeekTarget(180, duration: 180)
        XCTAssertLessThan(edgeSeek, 180)
        XCTAssertEqual(edgeSeek, 179.85, accuracy: 0.001)
        XCTAssertEqual(AudioPlayerEngine.clampedSeekTarget(42.5, duration: 180), 42.5, accuracy: 0.001)
        XCTAssertEqual(AudioPlayerEngine.clampedSeekTarget(0.5, duration: 0.25), 0.25, accuracy: 0.001)
    }

    func testShouldHandleDeckCompletionRejectsStaleTokensAndPostSeekCallbacks() {
        XCTAssertFalse(AudioPlayerEngine.shouldHandleDeckCompletion(
            capturedGeneration: 1,
            currentGeneration: 1,
            capturedToken: 4,
            currentToken: 5,
            timeSinceSeek: 2.0
        ))
        XCTAssertFalse(AudioPlayerEngine.shouldHandleDeckCompletion(
            capturedGeneration: 1,
            currentGeneration: 2,
            capturedToken: 5,
            currentToken: 5,
            timeSinceSeek: 2.0
        ))
        XCTAssertFalse(AudioPlayerEngine.shouldHandleDeckCompletion(
            capturedGeneration: 2,
            currentGeneration: 2,
            capturedToken: 5,
            currentToken: 5,
            timeSinceSeek: 0.08
        ))
        XCTAssertTrue(AudioPlayerEngine.shouldHandleDeckCompletion(
            capturedGeneration: 2,
            currentGeneration: 2,
            capturedToken: 5,
            currentToken: 5,
            timeSinceSeek: 1.5
        ))
    }

    func testShouldIgnoreSpuriousEndAfterSeek() {
        XCTAssertTrue(AudioPlayerEngine.shouldIgnoreSpuriousEndAfterSeek(
            currentTime: 54.0,
            duration: 180.0,
            timeSinceSeek: 0.12
        ))
        XCTAssertFalse(AudioPlayerEngine.shouldIgnoreSpuriousEndAfterSeek(
            currentTime: 179.6,
            duration: 180.0,
            timeSinceSeek: 0.12
        ))
        XCTAssertFalse(AudioPlayerEngine.shouldIgnoreSpuriousEndAfterSeek(
            currentTime: 54.0,
            duration: 180.0,
            timeSinceSeek: 1.4
        ))
    }

    func testAudioReactivityMonitorAnalyzePCMFramesAndEnvelopeSampling() {
        let sr = 44_100.0
        let count = 1024
        var bassWave = [Float](repeating: 0, count: count)
        var trebleWave = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let t = Double(i) / sr
            bassWave[i] = Float(0.8 * sin(2.0 * Double.pi * 65.0 * t))
            trebleWave[i] = Float(0.8 * sin(2.0 * Double.pi * 5_500.0 * t))
        }

        var l1: Float = 0
        var m1: Float = 0
        let bassBands = bassWave.withUnsafeBufferPointer { buf in
            AudioReactivityMonitor.analyzePCMFrames(buf.baseAddress!, count: count, sampleRate: sr, lowState: &l1, midState: &m1)
        }
        var l2: Float = 0
        var m2: Float = 0
        let trebleBands = trebleWave.withUnsafeBufferPointer { buf in
            AudioReactivityMonitor.analyzePCMFrames(buf.baseAddress!, count: count, sampleRate: sr, lowState: &l2, midState: &m2)
        }

        XCTAssertGreaterThan(bassBands.bass, trebleBands.bass * 3.0)
        XCTAssertGreaterThan(trebleBands.treble, bassBands.treble * 3.0)

        let monitor = AudioReactivityMonitor()
        let env = VocalEnvelope(
            frameRate: 50.0,
            durationMs: 10_000,
            vocalEnergy: [Float](repeating: 0.72, count: 500),
            onsetStrength: [Float](repeating: 0.45, count: 500),
            bassEnergy: [Float](repeating: 0.85, count: 500),
            trebleEnergy: [Float](repeating: 0.55, count: 500),
            beatTimesMs: [1_000, 1_500, 2_000]
        )
        monitor.setTrackEnvelope(videoId: "vid-react", envelope: env)

        let offSnap = monitor.sample(videoId: "vid-react", atSeconds: 1.05, isPlaying: true, enabled: false, nowUptime: 100.0)
        XCTAssertEqual(offSnap, .idle)

        let pausedSnap = monitor.sample(videoId: "vid-react", atSeconds: 1.05, isPlaying: false, enabled: true, nowUptime: 100.0)
        XCTAssertEqual(pausedSnap, .idle)

        let activeSnap = monitor.sample(videoId: "vid-react", atSeconds: 1.04, isPlaying: true, enabled: true, nowUptime: 100.0)
        XCTAssertGreaterThan(activeSnap.bass, 0.75)
        XCTAssertGreaterThan(activeSnap.beatPulse, 0.50)
    }

    func testLockScreenCenterCroppedImageAspectRatiosAndTrim() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let wide16x9 = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 180), format: format).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
            UIColor.systemPink.setFill()
            ctx.fill(CGRect(x: 70, y: 0, width: 180, height: 180))
        }

        let portrait = LockScreenArtworkService.centerCroppedImage(
            wide16x9,
            aspectWidth: 3,
            aspectHeight: 4,
            targetSize: CGSize(width: 300, height: 400),
            trimYouTubeBars: true
        )
        let portraitCG = try XCTUnwrap(portrait.cgImage)
        XCTAssertEqual(portraitCG.width, 300)
        XCTAssertEqual(portraitCG.height, 400)

        let square = LockScreenArtworkService.centerCroppedImage(
            wide16x9,
            aspectWidth: 1,
            aspectHeight: 1,
            targetSize: CGSize(width: 240, height: 240),
            trimYouTubeBars: true
        )
        let squareCG = try XCTUnwrap(square.cgImage)
        XCTAssertEqual(squareCG.width, 240)
        XCTAssertEqual(squareCG.height, 240)
    }

    func testLockScreenSeamlessLoopingVideoExport() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let sample = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 176), format: format).image { ctx in
            UIColor.systemIndigo.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 128, height: 176))
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: 24, y: 40, width: 80, height: 96))
        }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("auden_lockscreen_test_\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let generatedURL = try await LockScreenArtworkService.generateSeamlessLoopingVideo(
            from: sample,
            outputURL: outputURL,
            width: 128,
            height: 176,
            durationSeconds: 0.5,
            fps: 12
        )
        XCTAssertEqual(generatedURL, outputURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.path))

        let asset = AVURLAsset(url: outputURL)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(tracks.count, 1)
        if let track = tracks.first {
            let naturalSize = try await track.load(.naturalSize)
            XCTAssertEqual(Int(naturalSize.width.rounded()), 128)
            XCTAssertEqual(Int(naturalSize.height.rounded()), 176)
        }
    }

    func testPlaybackSessionSnapshotRoundTripAndClamping() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("auden_session_test_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = AudioPlayerEngine.sessionFileURL(in: tempDir)
        let songs = (0..<240).map { song("s\($0)") }
        let now = Date()
        let trimmed = try XCTUnwrap(
            AudioPlayerEngine.trimmedSnapshot(
                timeline: songs,
                currentIndex: 180,
                positionSeconds: 47.5,
                savedAt: now,
                limit: 200
            )
        )
        XCTAssertEqual(trimmed.timeline.count, 200)
        XCTAssertEqual(trimmed.timeline[trimmed.currentIndex].videoId, "s180")
        XCTAssertEqual(trimmed.positionSeconds, 47.5, accuracy: 0.01)

        try AudioPlayerEngine.writeSessionSnapshot(trimmed, to: fileURL)
        let loaded = try XCTUnwrap(AudioPlayerEngine.loadSessionSnapshot(from: fileURL, now: now))
        XCTAssertEqual(loaded.timeline.count, 200)
        XCTAssertEqual(loaded.timeline[loaded.currentIndex].videoId, "s180")
        XCTAssertEqual(loaded.positionSeconds, 47.5, accuracy: 0.01)

        let expired = AudioPlayerEngine.loadSessionSnapshot(
            from: fileURL,
            maxAge: 60,
            now: now.addingTimeInterval(120)
        )
        XCTAssertNil(expired)
    }

    func testPrefetchedStreamReuseCheck() {
        let now = Date()
        XCTAssertTrue(
            AudioPlayerEngine.shouldReusePrefetchedStream(
                prefetchedVideoId: "abc",
                targetVideoId: "abc",
                expiresAt: now.addingTimeInterval(300),
                now: now
            )
        )
        XCTAssertFalse(
            AudioPlayerEngine.shouldReusePrefetchedStream(
                prefetchedVideoId: "abc",
                targetVideoId: "xyz",
                expiresAt: now.addingTimeInterval(300),
                now: now
            )
        )
        XCTAssertFalse(
            AudioPlayerEngine.shouldReusePrefetchedStream(
                prefetchedVideoId: "abc",
                targetVideoId: "abc",
                expiresAt: now.addingTimeInterval(10),
                now: now
            )
        )
    }

    @MainActor
    func testFavoriteArtistsStorePersistenceAndToggle() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("auden_fav_artists_\(UUID().uuidString)", isDirectory: true)
        let fileURL = dir.appendingPathComponent("favorite_artists.json")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = FavoriteArtistsStore(fileURL: fileURL)
        XCTAssertFalse(store.contains("UC_TEST_1"))

        let added = store.toggle(browseId: "UC_TEST_1", name: "Artista Uno", thumbnailUrl: "https://example.com/a.jpg")
        XCTAssertTrue(added)
        XCTAssertTrue(store.contains("UC_TEST_1"))

        let reloaded = FavoriteArtistsStore(fileURL: fileURL)
        XCTAssertTrue(reloaded.contains("UC_TEST_1"))
        XCTAssertEqual(reloaded.artists.first?.name, "Artista Uno")

        let removed = reloaded.toggle(browseId: "UC_TEST_1", name: "Artista Uno", thumbnailUrl: nil)
        XCTAssertFalse(removed)
        XCTAssertFalse(reloaded.contains("UC_TEST_1"))

        let reloadedAfterRemove = FavoriteArtistsStore(fileURL: fileURL)
        XCTAssertFalse(reloadedAfterRemove.contains("UC_TEST_1"))
    }

    func testStreamResolverMuxedVideoRanking() {
        let candidates: [(itag: Int?, height: Int, kbps: Int, mime: String)] = [
            (itag: 247, height: 720, kbps: 1200, mime: "video/webm; codecs=\"vp9\""),
            (itag: 18, height: 360, kbps: 600, mime: "video/mp4; codecs=\"avc1.42001E, mp4a.40.2\""),
            (itag: 313, height: 2160, kbps: 8000, mime: "video/mp4; codecs=\"avc1.640028\""),
            (itag: 22, height: 720, kbps: 2000, mime: "video/mp4; codecs=\"avc1.64001F, mp4a.40.2\"")
        ]
        let ranked = StreamResolver.rankMuxedVideoCandidates(candidates, preferredMaxHeight: 1080)
        XCTAssertEqual(ranked.first, 3) // 720p MP4 avc1 within 1080p cap beats 360p, 4K, and webm
        XCTAssertEqual(ranked.last, 0)  // webm ranked last behind MP4 candidates
    }

    @MainActor
    func testSweptLyricMeasuredSizeInvariantAcrossFocus() {
        let words = [
            LyricWord(startMs: 0, endMs: 400, text: "Hola"),
            LyricWord(startMs: 400, endMs: 900, text: "mundo"),
            LyricWord(startMs: 900, endMs: 1400, text: "probando"),
            LyricWord(startMs: 1400, endMs: 1900, text: "saltos")
        ]
        let line = LyricLine(
            id: 1,
            timeMs: 0,
            text: "Hola mundo probando saltos",
            words: words
        )
        let view = SweptLyricUIView(frame: CGRect(x: 0, y: 0, width: 320, height: 80))
        view.configure(
            line: line,
            player: nil,
            textColor: .white,
            accentGlow: .white,
            textAlignment: .left,
            fontSize: 28,
            offsetMs: 0,
            isActive: true,
            isPast: false,
            isPlaying: false,
            pausedPositionMs: 200,
            reduceMotion: false,
            isNearFocus: true
        )
        let activeSize = view.measuredSize(forTotalWidth: 320)

        view.configure(
            line: line,
            player: nil,
            textColor: .white,
            accentGlow: .white,
            textAlignment: .left,
            fontSize: 28,
            offsetMs: 0,
            isActive: false,
            isPast: false,
            isPlaying: false,
            pausedPositionMs: 200,
            reduceMotion: false,
            isNearFocus: false
        )
        let farSize = view.measuredSize(forTotalWidth: 320)

        XCTAssertEqual(activeSize.width, farSize.width, accuracy: 0.5)
        XCTAssertEqual(activeSize.height, farSize.height, accuracy: 0.5)
    }
}
