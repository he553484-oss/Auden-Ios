// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import XCTest
@testable import Auden

final class AudenGlassTests: XCTestCase {
    func testMetricsMatchAndroidSources() {
        XCTAssertEqual(AudenMetrics.navGutter, 19)
        XCTAssertEqual(AudenMetrics.navLift, 6)
        XCTAssertEqual(AudenMetrics.pillInset, 4)
        XCTAssertEqual(AudenMetrics.tabIconSize, 28)
        XCTAssertEqual(AudenMetrics.glassPressGrow, 1.14, accuracy: 0.0001)
        XCTAssertEqual(AudenMetrics.miniArtCorner, 8)
        XCTAssertEqual(AudenMetrics.miniGlyphSlot, 40)
        // GlassSpring stiffness 320 -> period 2π/√320 ≈ 0.351 s
        XCTAssertEqual(AudenMetrics.glassSpringResponse, 0.3512, accuracy: 0.001)
    }

    func testTypographyTrackingFollowsThemeKt() {
        XCTAssertEqual(AppTextStyle.displayLarge.tracking(.appleMusic), -0.5)
        XCTAssertEqual(AppTextStyle.titleMedium.tracking(.appleMusic), 0.05, accuracy: 0.0001)
        XCTAssertEqual(AppTextStyle.bodyMedium.tracking(.appleMusic), 0.3, accuracy: 0.0001)
        XCTAssertEqual(AppTextStyle.displayLarge.tracking(.legacy), -0.8)
        XCTAssertEqual(AppTextStyle.bodyLarge.tracking(.legacy), 0)
    }

    func testNativeGlassFlagFollowsRuntime() {
        if #available(iOS 26, *) {
            XCTAssertTrue(AudenGlassSupport.isNative)
            XCTAssertEqual(AudenLayout.bottomScrollPadding, 24)
        } else {
            XCTAssertFalse(AudenGlassSupport.isNative)
            XCTAssertEqual(AudenLayout.bottomScrollPadding, 150)
        }
    }
}
