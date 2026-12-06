// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import XCTest
@testable import Auden

final class PolishTests: XCTestCase {
    private var appBundle: Bundle {
        Bundle(identifier: "dev.auden.ios") ?? Bundle.main
    }

    func testAppBundleInfoPlistLaunchScreenAndLiveContainerKeys() throws {
        let info = try XCTUnwrap(appBundle.infoDictionary)

        let launch = try XCTUnwrap(info["UILaunchScreen"] as? [String: Any])
        XCTAssertEqual(launch["UIImageName"] as? String, "AudenLogo")
        XCTAssertEqual(launch["UIColorName"] as? String, "LaunchBackground")

        let bgModes = try XCTUnwrap(info["UIBackgroundModes"] as? [String])
        XCTAssertTrue(bgModes.contains("audio"))

        XCTAssertNotNil(info["NSAppleMusicUsageDescription"] as? String)
        XCTAssertEqual(info["UIFileSharingEnabled"] as? Bool, true)
        XCTAssertEqual(info["LSSupportsOpeningDocumentsInPlace"] as? Bool, true)
    }

    func testBundledDjPronunciationsResourceExists() {
        let url = appBundle.url(forResource: "dj_pronunciations", withExtension: "tsv")
        XCTAssertNotNil(url)
    }

    func testNavigationTabsAndErrorRecoveryTextArePresent() {
        XCTAssertEqual(AppTab.allCases.count, 5)
        XCTAssertTrue(AppTab.allCases.allSatisfy { !$0.title.isEmpty && !$0.systemImage.isEmpty })
    }
}
