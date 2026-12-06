// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import XCTest
@testable import Auden

final class AppAccentTests: XCTestCase {
    func testFromKeyDefaultsToBlue() {
        XCTAssertEqual(AccentChoice.fromKey(nil), .blue)
        XCTAssertEqual(AccentChoice.fromKey("unknown"), .blue)
        XCTAssertEqual(AccentChoice.fromKey("red"), .red)
        XCTAssertEqual(AccentChoice.fromKey("violet"), .violet)
    }

    func testAllTenAccentsExist() {
        XCTAssertEqual(AccentChoice.allCases.count, 10)
    }

    func testWhiteAccentFlipsToBlackInLightTheme() {
        XCTAssertEqual(AccentChoice.white.shown(isLightTheme: true), .black)
        XCTAssertEqual(AccentChoice.white.shown(isLightTheme: false), AccentChoice.white.color)
        XCTAssertEqual(AccentChoice.white.navColor(isLightTheme: true), .black)
    }

    func testRGBABlendingBounds() {
        let blue = RGBAColor(rgb: AccentChoice.blue.navHexRGB)
        let darkBlended = blue.blended(with: .black, fraction: 0.12)
        XCTAssertLessThan(darkBlended.b, blue.b)
        let lightBlended = blue.blended(with: .white, fraction: 0.09)
        XCTAssertGreaterThan(lightBlended.r, blue.r)
    }
}
