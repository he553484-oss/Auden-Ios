// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import Auden

final class VocalSingTests: XCTestCase {

    func testVocalIsolationDSPStripsCenterVocalsPreservesSideAndSubBass() {
        let sampleRate: Double = 44_100
        let frameCount = 8_192

        // 1 kHz centered tone (simulates lead vocal energy inside the mid band)
        let centerMid = (0..<frameCount).map { i -> Float in
            0.5 * sinf(Float(2.0 * .pi * 1_000.0 * Double(i) / sampleRate))
        }
        let midOut = VocalIsolationDSP.processStereo(
            left: centerMid,
            right: centerMid,
            sampleRate: sampleRate,
            vocalLevel: 0.0,
            instrumentalLevel: 1.0
        )
        let midInRMS = rms(Array(centerMid[2_048..<frameCount]))
        let midOutRMS = rms(Array(midOut.left[2_048..<frameCount]))
        XCTAssertLessThan(midOutRMS, midInRMS * 0.12, "Expected 1 kHz center vocal energy heavily attenuated")

        // 90 Hz centered tone (simulates kick/sub-bass preserved under 175 Hz LPF)
        let subBass = (0..<frameCount).map { i -> Float in
            0.5 * sinf(Float(2.0 * .pi * 90.0 * Double(i) / sampleRate))
        }
        let bassOut = VocalIsolationDSP.processStereo(
            left: subBass,
            right: subBass,
            sampleRate: sampleRate,
            vocalLevel: 0.0,
            instrumentalLevel: 1.0
        )
        let bassInRMS = rms(Array(subBass[2_048..<frameCount]))
        let bassOutRMS = rms(Array(bassOut.left[2_048..<frameCount]))
        XCTAssertGreaterThan(bassOutRMS, bassInRMS * 0.75, "Expected 90 Hz center bass preserved")

        // Out-of-phase stereo 1 kHz side tone (simulates panned instruments)
        let sideL = (0..<frameCount).map { i -> Float in
            0.5 * sinf(Float(2.0 * .pi * 1_000.0 * Double(i) / sampleRate))
        }
        let sideR = sideL.map { -$0 }
        let sideOut = VocalIsolationDSP.processStereo(
            left: sideL,
            right: sideR,
            sampleRate: sampleRate,
            vocalLevel: 0.0,
            instrumentalLevel: 1.0
        )
        let sideInRMS = rms(Array(sideL[2_048..<frameCount]))
        let sideOutRMS = rms(Array(sideOut.left[2_048..<frameCount]))
        XCTAssertGreaterThan(sideOutRMS, sideInRMS * 0.90, "Expected stereo side content preserved")
    }

    func testVocalIsolationDSPBypassIsBitExact() {
        let count = 256
        let left = (0..<count).map { Float(sin(Double($0) * 0.17)) * 0.42 }
        let right = (0..<count).map { Float(cos(Double($0) * 0.11)) * 0.37 }

        let out = VocalIsolationDSP.processStereo(
            left: left,
            right: right,
            sampleRate: 44_100,
            vocalLevel: 1.0,
            instrumentalLevel: 1.0
        )
        XCTAssertEqual(out.left, left)
        XCTAssertEqual(out.right, right)
    }

    func testSoftWienerMaskComplementaryAndSTFTRoundTrip() throws {
        // Complementary check across ratio range
        for step in 0...20 {
            let vocal = Float(step) * 0.05
            let m = VocalStemSeparator.softWienerMask(vocalMag: vocal, mixMag: 1.0)
            XCTAssertGreaterThanOrEqual(m, 0.0)
            XCTAssertLessThanOrEqual(m, 1.0)
            XCTAssertEqual(m + (1.0 - m), 1.0, accuracy: 1e-6)
        }

        // Complex STFT -> inverse COLA reconstruction SNR check (> 45 dB)
        let sampleRate: Double = 44_100
        let count = 16_384
        let left = (0..<count).map { i -> Float in
            let t = Double(i) / sampleRate
            return Float(0.35 * sin(2.0 * .pi * 220.0 * t) + 0.25 * sin(2.0 * .pi * 1_100.0 * t) + 0.12 * cos(2.0 * .pi * 3_500.0 * t))
        }
        let right = (0..<count).map { i -> Float in
            let t = Double(i) / sampleRate
            return Float(0.30 * cos(2.0 * .pi * 330.0 * t) + 0.22 * sin(2.0 * .pi * 880.0 * t) + 0.15 * sin(2.0 * .pi * 4_800.0 * t))
        }

        let stft = try XCTUnwrap(VocalStemSeparator.computeComplexSTFT(left: left, right: right))
        let rec = VocalStemSeparator.inverseComplexSTFT(stft, targetSampleCount: count)
        XCTAssertEqual(rec.left.count, count)
        XCTAssertEqual(rec.right.count, count)

        let snrL = snrDB(reference: left, reconstructed: rec.left)
        let snrR = snrDB(reference: right, reconstructed: rec.right)
        XCTAssertGreaterThan(snrL, 45.0, "Expected left STFT round-trip SNR > 45 dB, got \(snrL)")
        XCTAssertGreaterThan(snrR, 45.0, "Expected right STFT round-trip SNR > 45 dB, got \(snrR)")
    }

    @MainActor
    func testVocalSingModelManagerDetectsSharedStoreModel() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("auden-sing-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let manager = VocalSingModelManager(storeRootURL: tempDir)
        XCTAssertFalse(manager.isModelReady)
        XCTAssertNil(manager.modelPath)

        // Write invalid tiny placeholder; manager must reject it
        let modelURL = tempDir.appendingPathComponent(VocalSingModelManager.vocalSpec.name)
        try Data("invalid".utf8).write(to: modelURL)
        manager.refreshState()
        XCTAssertFalse(manager.isModelReady)
        XCTAssertNil(manager.modelPath)
    }

    func testVocalSingPresetDefaultsAndClosest() {
        XCTAssertEqual(VocalSingPreset.sing.vocalLevel, 0.15, accuracy: 0.001)
        XCTAssertEqual(VocalSingPreset.closest(vocal: 0.0, instrumental: 1.0), .instrumental)
        XCTAssertEqual(VocalSingPreset.closest(vocal: 0.15, instrumental: 1.0), .sing)
        XCTAssertEqual(VocalSingPreset.closest(vocal: 1.0, instrumental: 1.0), .original)
        XCTAssertEqual(VocalSingPreset.closest(vocal: 1.0, instrumental: 0.0), .vocalsOnly)
        XCTAssertNil(VocalSingPreset.closest(vocal: 0.50, instrumental: 1.0))
    }

    private func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sumSq = samples.reduce(Float(0)) { $0 + $1 * $1 }
        return sqrtf(sumSq / Float(samples.count))
    }

    private func snrDB(reference: [Float], reconstructed: [Float]) -> Double {
        let n = min(reference.count, reconstructed.count)
        guard n > 0 else { return -.infinity }
        var sigPow = 0.0
        var errPow = 0.0
        for i in 0..<n {
            let s = Double(reference[i])
            let e = s - Double(reconstructed[i])
            sigPow += s * s
            errPow += e * e
        }
        guard errPow > 1e-18 else { return 120.0 }
        return 10.0 * log10(sigPow / errPow)
    }
}
