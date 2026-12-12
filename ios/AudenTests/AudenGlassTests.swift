// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI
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
        XCTAssertEqual(AudenMetrics.lyricSettle, 0.4)
    }

    func testTypographyTrackingAndDynamicTypeScaleFollowThemeKt() {
        XCTAssertEqual(AppTextStyle.displayLarge.pointSize, 34)
        XCTAssertEqual(AppTextStyle.titleLarge.pointSize, 20)
        XCTAssertEqual(AppTextStyle.labelSmall.pointSize, 11)
        XCTAssertEqual(AppTextStyle.dynamicScale(for: .large), 1.0)
        XCTAssertGreaterThan(AppTextStyle.dynamicScale(for: .accessibility2), 1.0)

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

    func testIPhone15ProAdaptiveLayoutMetrics() {
        // iPhone 15 Pro: 393 x 852 pt (Dynamic Island 59pt + Home Indicator 34pt -> usableHeight 759pt)
        XCTAssertEqual(AudenDeviceLayout.playerHorizontalPadding(for: 393), 26)
        let coverSide15Pro = AudenDeviceLayout.playerCoverSide(width: 393, usableHeight: 759)
        XCTAssertTrue((330...344).contains(coverSide15Pro), "Unexpected cover side on 15 Pro: \(coverSide15Pro)")

        let fullBleed15Pro = AudenDeviceLayout.fullBleedHeroHeight(width: 393, totalHeight: 852)
        XCTAssertTrue((460...550).contains(fullBleed15Pro), "Unexpected fullBleed height: \(fullBleed15Pro)")

        let browseHero15Pro = AudenDeviceLayout.detailHeroHeight(width: 393, isArtist: false)
        XCTAssertTrue((400...440).contains(browseHero15Pro), "Unexpected browse hero height: \(browseHero15Pro)")

        let artistHero15Pro = AudenDeviceLayout.detailHeroHeight(width: 393, isArtist: true)
        XCTAssertTrue((380...430).contains(artistHero15Pro), "Unexpected artist hero height: \(artistHero15Pro)")

        let featured15Pro = AudenDeviceLayout.featuredCardSize(for: 393)
        XCTAssertTrue((248...264).contains(featured15Pro.width), "Unexpected featured card width: \(featured15Pro.width)")
        XCTAssertTrue((324...346).contains(featured15Pro.height), "Unexpected featured card height: \(featured15Pro.height)")

        let standard15Pro = AudenDeviceLayout.standardCardSide(for: 393)
        XCTAssertTrue((152...166).contains(standard15Pro), "Unexpected standard card side: \(standard15Pro)")

        // Compact iPhone: 375 x 667 pt (usableHeight 647pt)
        XCTAssertEqual(AudenDeviceLayout.playerHorizontalPadding(for: 375), 20)
        let coverSideCompact = AudenDeviceLayout.playerCoverSide(width: 375, usableHeight: 647)
        XCTAssertLessThanOrEqual(coverSideCompact, 335)
        XCTAssertGreaterThanOrEqual(coverSideCompact, 210)
    }

    @MainActor
    func testSafeAreaInsetsFallbackAndAnimationStyles() {
        let iPhone15ProInsets = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
        let resolved = AudenDeviceLayout.realSafeAreaInsets(fallback: iPhone15ProInsets)
        XCTAssertEqual(resolved.top, 59)
        XCTAssertEqual(resolved.bottom, 34)

        let style = AudenIconBounceButtonStyle(pressedScale: 0.86)
        XCTAssertEqual(style.pressedScale, 0.86, accuracy: 0.0001)
    }
}
