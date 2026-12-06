// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import AVFoundation
import XCTest
@testable import Auden

final class SleepTimerTests: XCTestCase {
    func testCalculateFadeVolume() {
        XCTAssertEqual(SleepTimerManager.calculateFadeVolume(remainingSeconds: 45), 1.0, accuracy: 0.0001)
        XCTAssertEqual(SleepTimerManager.calculateFadeVolume(remainingSeconds: 15), 0.5, accuracy: 0.0001)
        XCTAssertEqual(SleepTimerManager.calculateFadeVolume(remainingSeconds: 0), 0.0, accuracy: 0.0001)
    }

    func testSliderMinutesRoundTrip() {
        XCTAssertEqual(SleepTimerManager.minutes(atFraction: 0.0), 5)
        XCTAssertEqual(SleepTimerManager.minutes(atFraction: 1.0), 720)
        XCTAssertEqual(SleepTimerManager.fraction(ofMinutes: 5), 0.0, accuracy: 0.0001)
        XCTAssertEqual(SleepTimerManager.fraction(ofMinutes: 720), 1.0, accuracy: 0.0001)
    }

    @MainActor
    func testAudioOutputClassification() {
        let wired = AudioOutputMonitor.classify(portType: .headphones, portName: "EarPods")
        XCTAssertEqual(wired.name, "Auriculares con cable")
        XCTAssertTrue(wired.isExternal)

        let bt = AudioOutputMonitor.classify(portType: .bluetoothA2DP, portName: "AirPods Pro")
        XCTAssertEqual(bt.name, "AirPods Pro")
        XCTAssertEqual(bt.symbolName, "airpodspro")
    }
}
