// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import UIKit
import XCTest
@testable import Auden

@MainActor
final class PolishTests: XCTestCase {
    private var appBundle: Bundle {
        Bundle(for: ThemeSettings.self)
    }

    func testCompiledLaunchAssetsAndPronunciationDictionaryExist() {
        XCTAssertNotNil(UIImage(named: "AudenLogo", in: appBundle, compatibleWith: nil))
        XCTAssertNotNil(UIColor(named: "LaunchBackground", in: appBundle, compatibleWith: nil))
        XCTAssertNotNil(appBundle.url(forResource: "dj_pronunciations", withExtension: "tsv"))
    }

    func testAudioSessionAndLiveContainerBundleMetadataPresent() {
        let modes = appBundle.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        XCTAssertEqual(modes?.contains("audio"), true)
        XCTAssertEqual(appBundle.object(forInfoDictionaryKey: "UIFileSharingEnabled") as? Bool, true)
    }

    func testNavigationTabsAndThemeModesAreComplete() {
        XCTAssertEqual(AppTab.allCases, [.home, .explore, .library, .search])
        XCTAssertTrue(AppTab.allCases.allSatisfy { !$0.title.isEmpty && !$0.systemImage.isEmpty })

        let suiteName = "dev.auden.polish.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let theme = ThemeSettings(defaults: defaults)
        theme.mode = .light
        XCTAssertFalse(theme.isDark(systemScheme: .dark))
        theme.mode = .dark
        XCTAssertTrue(theme.isDark(systemScheme: .light))
    }
}
