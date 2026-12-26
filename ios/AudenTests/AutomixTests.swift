// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import XCTest
@testable import Auden

final class AutomixTests: XCTestCase {
    func testAutomixUpstreamManifestSpecs() {
        let manifest = AutomixManifest.upstream
        XCTAssertEqual(manifest.repo, "Yahel0506/Auden")
        XCTAssertEqual(manifest.tag, "automix-engine-1")
        XCTAssertEqual(manifest.models.count, 2)

        let beat = manifest.models[0]
        XCTAssertEqual(beat.name, "beat_this_final0_q8.onnx")
        XCTAssertEqual(beat.size, 23_138_816)
        XCTAssertEqual(
            beat.sha256,
            "7801f9c1adfd5ff193f37ececa3320bf1fda1ddee2bf7de341cea4c25ffd0acd"
        )
        XCTAssertEqual(
            beat.url.absoluteString,
            "https://github.com/Yahel0506/Auden/releases/download/automix-engine-1/beat_this_final0_q8.onnx"
        )

        let vocals = manifest.models[1]
        XCTAssertEqual(vocals.name, "vocals_umxhq_int8.onnx")
        XCTAssertEqual(vocals.size, 9_054_206)
        XCTAssertEqual(
            vocals.sha256,
            "a2be987b55a29bc149d3a6ae99b08175d81f85ee292a8ea21f96c3a473bc94cb"
        )
        XCTAssertEqual(manifest.totalSize, 23_138_816 + 9_054_206)
    }

    func testAutomixEngineVerifyFileSHA256() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AudenAutomixTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("sample.bin")
        try Data("abc".utf8).write(to: fileURL)

        let expectedAbcSha256 = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        XCTAssertTrue(AutomixEngine.verifyFileSHA256(at: fileURL, expected: expectedAbcSha256))
        XCTAssertFalse(AutomixEngine.verifyFileSHA256(at: fileURL, expected: String(repeating: "0", count: 64)))
    }

    func testAutomixAnalyzerMelSpectrogramAndTempoEstimation() throws {
        // Generate 2 seconds of 440 Hz tone at 22,050 Hz
        let count = 44_100
        var pcm = [Float](repeating: 0, count: count)
        for i in 0..<count {
            pcm[i] = sinf(2.0 * .pi * 440.0 * Float(i) / 22_050.0) * 0.5
        }
        let mel = try XCTUnwrap(AutomixAnalyzer.computeMelSpectrogram(mono22k: pcm))
        XCTAssertEqual(mel.mels, 128)
        XCTAssertGreaterThan(mel.frames, 80)
        XCTAssertEqual(mel.values.count, mel.frames * 128)
        XCTAssertTrue(mel.values.allSatisfy { $0.isFinite })

        // Synthetic 120 BPM impulses at 50 fps (every 25 frames = 0.5s)
        var logits = [Float](repeating: -2.0, count: 500)
        for frame in stride(from: 25, to: 490, by: 25) {
            logits[frame - 1] = 2.5
            logits[frame] = 5.0
            logits[frame + 1] = 2.5
        }
        let peakFrames = AutomixAnalyzer.pickPeaks(logits: logits, window: 7)
        let beatSeconds = peakFrames.map { $0 / 50.0 }
        let estimatedBpm = AutomixAnalyzer.tempoFromBeats(beatSeconds)
        XCTAssertTrue((116.0...124.0).contains(estimatedBpm), "Expected ~120 BPM, got \(estimatedBpm)")
    }

    func testAutomixPlanTransitionClampsTempoRatioAndProducesBeatAlignedPlan() {
        let outBeats = stride(from: 0.5, through: 179.5, by: 0.5).map { $0 } // 120 BPM
        let outDownbeats = stride(from: 0.5, through: 178.5, by: 2.0).map { $0 }
        let outVocals = [Float](repeating: 0.05, count: 360)

        let incBeats = stride(from: 0.48, through: 179.5, by: 60.0 / 125.0).map { $0 } // 125 BPM (~+4.17%)
        let incDownbeats = stride(from: 0.48, through: 178.0, by: (60.0 / 125.0) * 4.0).map { $0 }
        let incVocals = [Float](repeating: 0.05, count: 360)

        let outgoing = TrackAnalysis(
            trackId: "out-1",
            durationSec: 180.0,
            bpm: 120.0,
            beats: outBeats,
            downbeats: outDownbeats,
            vocalActivity: outVocals,
            tailSafeStartSec: 158.0,
            headSafeEndSec: 10.0,
            analyzedWithONNX: true
        )
        let incoming = TrackAnalysis(
            trackId: "inc-1",
            durationSec: 180.0,
            bpm: 125.0,
            beats: incBeats,
            downbeats: incDownbeats,
            vocalActivity: incVocals,
            tailSafeStartSec: 158.0,
            headSafeEndSec: 10.0,
            analyzedWithONNX: true
        )

        let plan = AutomixAnalyzer.planTransition(
            outgoing: outgoing,
            incoming: incoming,
            outgoingDuration: 180.0,
            maxOverlapSeconds: 8.0
        )

        XCTAssertTrue(plan.beatAligned)
        XCTAssertTrue((3.0...8.0).contains(plan.overlapDurationSec))
        XCTAssertTrue((0.94...1.06).contains(plan.outgoingTempoRatio))
        XCTAssertGreaterThan(plan.fadeStartSec, 150.0)
        XCTAssertLessThan(plan.fadeStartSec, 180.0)
    }

    @MainActor
    func testAutomixVisualStateHandoff() {
        let player = AudioPlayerEngine.shared
        let outSong = Song(
            videoId: "mix-out",
            title: "Track One",
            artist: "Artist A",
            thumbnailUrl: nil,
            durationText: "3:00",
            albumName: nil
        )
        let inSong = Song(
            videoId: "mix-in",
            title: "Track Two",
            artist: "Artist B",
            thumbnailUrl: nil,
            durationText: "3:20",
            albumName: nil
        )
        var state = AutomixVisualState(
            outgoingSong: outSong,
            incomingSong: inSong,
            beatAligned: true,
            tempoRatio: 1.03,
            overlapSeconds: 6.0,
            outgoingBpm: 120.0,
            incomingBpm: 124.0,
            didHandoff: false
        )
        player.setAutomixVisualStateForTesting(state, progress: 0.25)
        XCTAssertTrue(player.isAutomixBlending)
        XCTAssertEqual(player.activeAutomixState?.didHandoff, false)
        XCTAssertEqual(player.automixProgressSubject.value, 0.25, accuracy: 0.001)

        state.didHandoff = true
        player.setAutomixVisualStateForTesting(state, progress: 0.72)
        XCTAssertTrue(player.isAutomixBlending)
        XCTAssertEqual(player.activeAutomixState?.didHandoff, true)
        XCTAssertEqual(player.automixProgressSubject.value, 0.72, accuracy: 0.001)

        player.setAutomixVisualStateForTesting(nil, progress: 0.0)
        XCTAssertFalse(player.isAutomixBlending)
        XCTAssertNil(player.activeAutomixState)
        XCTAssertEqual(player.automixProgressSubject.value, 0.0, accuracy: 0.001)
    }

    func testFastResumableDownloaderByteRangesAndSegmentAssembly() throws {
        // Exact non-overlapping byte coverage for uneven file sizes
        let ranges = FastResumableDownloader.byteRanges(totalSize: 23_138_816, segments: 4)
        XCTAssertEqual(ranges.count, 4)
        XCTAssertEqual(ranges.first?.start, 0)
        XCTAssertEqual(ranges.last?.end, 23_138_815)
        for i in 1..<ranges.count {
            XCTAssertEqual(ranges[i].start, ranges[i - 1].end + 1)
        }
        let covered = ranges.reduce(Int64(0)) { $0 + ($1.end - $1.start + 1) }
        XCTAssertEqual(covered, 23_138_816)

        // Uneven tiny size edge case
        let oddRanges = FastResumableDownloader.byteRanges(totalSize: 10, segments: 4)
        XCTAssertEqual(oddRanges.count, 4)
        XCTAssertEqual(oddRanges.reduce(Int64(0)) { $0 + ($1.end - $1.start + 1) }, 10)

        // Offline segment assembly + SHA-256 validation
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AudenFastDL-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let payload = Data("abcdefghijklmnopqrstuvwxyz0123456789".utf8)
        let partRanges = FastResumableDownloader.byteRanges(totalSize: Int64(payload.count), segments: 4)
        var segURLs: [URL] = []
        for (idx, r) in partRanges.enumerated() {
            let segURL = dir.appendingPathComponent("model.part.seg\(idx)")
            let slice = payload[Int(r.start)...Int(r.end)]
            try Data(slice).write(to: segURL)
            segURLs.append(segURL)
        }

        let partURL = dir.appendingPathComponent("model.part")
        // Verify SHA-256 mismatch is rejected and cleans up
        XCTAssertThrowsError(
            try FastResumableDownloader.assembleSegments(
                segURLs,
                into: partURL,
                expectedSize: Int64(payload.count),
                expectedSHA256: String(repeating: "f", count: 64)
            )
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: partURL.path))

        // Rewrite segments and test exact payload assembly with real SHA-256
        for (idx, r) in partRanges.enumerated() {
            let slice = payload[Int(r.start)...Int(r.end)]
            try Data(slice).write(to: segURLs[idx])
        }
        let referenceURL = dir.appendingPathComponent("ref.bin")
        try payload.write(to: referenceURL)
        // Expected SHA-256 of "abcdefghijklmnopqrstuvwxyz0123456789"
        let expectedHash = "011fc2994e39d251141540f87a69092b3f22a86767f7283de7eeedb3897bedf6"
        try XCTUnwrap(AutomixEngine.verifyFileSHA256(at: referenceURL, expected: expectedHash) ? true : nil)
        try FastResumableDownloader.assembleSegments(
            segURLs,
            into: partURL,
            expectedSize: Int64(payload.count),
            expectedSHA256: expectedHash
        )
        XCTAssertEqual(try Data(contentsOf: partURL), payload)
    }
}
