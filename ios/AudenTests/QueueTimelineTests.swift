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
}
