// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import XCTest
@testable import Auden

final class EqualizerEngineTests: XCTestCase {
    func testPresetMatchingAndCustomFallback() {
        XCTAssertEqual(EqualizerPreset.matching(bandsDb: EqualizerPreset.rock.bandsDb), .rock)
        XCTAssertEqual(EqualizerPreset.matching(bandsDb: EqualizerPreset.flat.bandsDb), .flat)
        XCTAssertEqual(EqualizerPreset.matching(bandsDb: [1, 2, 3, 4, 5, 6, 7]), .custom)
    }

    func testManualCurveClampsAndComputesHalfPreamp() {
        let curve = EqCurve.manual(bandsDb: [20, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(curve.gainsDb[0], EqLayout.manualRangeDb)
        XCTAssertLessThan(curve.preampDb, 0)
        XCTAssertGreaterThan(curve.preampDb, -10)
    }

    func testPeakLimiterClampsOverFullScaleAndReleases() {
        let limiter = PeakLimiter()
        limiter.configure(sampleRate: 48_000)
        let clamped = limiter.gainFor(peak: 2.0)
        XCTAssertEqual(clamped, PeakLimiter.ceiling / 2.0, accuracy: 0.001)
        let released = limiter.gainFor(peak: 0.5)
        XCTAssertGreaterThan(released, clamped)
    }
}
