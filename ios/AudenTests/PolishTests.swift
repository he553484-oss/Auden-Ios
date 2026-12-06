// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import UIKit
import XCTest
@testable import Auden

final class PolishTests: XCTestCase {
    private var appBundle: Bundle {
        Bundle(identifier: "dev.auden.ios") ?? Bundle.main
    }

    func testAppBundleInfoPlistLaunchScreenAndLiveContainerKeys() throws {
        let plistUrl = appBundle.bundleURL.appendingPathComponent("Info.plist")
        let plistData = try Data(contentsOf: plistUrl)
        let raw = try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)
        let info = try XCTUnwrap(raw as? [String: Any])

        let launch = try XCTUnwrap(info["UILaunchScreen"] as? [String: Any])
        XCTAssertEqual(launch["UIImageName"] as? String, "AudenLogo")
        XCTAssertEqual(launch["UIColorName"] as? String, "LaunchBackground")

        let bgModes = try XCTUnwrap(info["UIBackgroundModes"] as? [String])
        XCTAssertTrue(bgModes.contains("audio"))

        XCTAssertNotNil(info["NSAppleMusicUsageDescription"] as? String)
        XCTAssertEqual(info["UIFileSharingEnabled"] as? Bool, true)
        XCTAssertEqual(info["LSSupportsOpeningDocumentsInPlace"] as? Bool, true)

        XCTAssertNotNil(UIImage(named: "AudenLogo", in: appBundle, compatibleWith: nil))
        XCTAssertNotNil(UIColor(named: "LaunchBackground", in: appBundle, compatibleWith: nil))
    }

    func testBundledDjPronunciationsResourceExists() {
        let url = appBundle.url(forResource: "dj_pronunciations", withExtension: "tsv")
        XCTAssertNotNil(url)
    }

    func testNavigationTabsAreComplete() {
        XCTAssertEqual(AppTab.allCases, [.home, .explore, .library, .search])
        XCTAssertTrue(AppTab.allCases.allSatisfy { !$0.title.isEmpty && !$0.systemImage.isEmpty })
    }
}
