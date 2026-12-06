// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import XCTest
@testable import Auden

@MainActor
final class AppRouterTests: XCTestCase {
    func testPushPopAndReselectTabToRoot() {
        let router = AppRouter()
        XCTAssertEqual(router.selectedTab, .home)
        XCTAssertTrue(router.currentStack.isEmpty)

        router.push(.settings)
        router.push(.settings) // duplicate top push ignored
        XCTAssertEqual(router.currentStack.count, 1)

        router.push(.settingsSection(.appearance))
        XCTAssertEqual(router.visibleRoute, .settingsSection(.appearance))
        XCTAssertEqual(router.currentStack.count, 2)

        XCTAssertTrue(router.pop())
        XCTAssertEqual(router.visibleRoute, .settings)

        // Switching tab keeps home stack intact
        router.selectTab(.library)
        XCTAssertEqual(router.selectedTab, .library)
        XCTAssertTrue(router.currentStack.isEmpty)

        router.selectTab(.home)
        XCTAssertEqual(router.visibleRoute, .settings)

        // Re-tapping active tab pops back to root
        router.selectTab(.home)
        XCTAssertTrue(router.currentStack.isEmpty)
        XCTAssertFalse(router.pop())
    }

    func testThemeSettingsPersistence() {
        let suiteName = "dev.auden.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = ThemeSettings(defaults: defaults)
        settings.mode = .dark
        settings.accent = .red
        settings.dynamicArtworkTheme = false
        settings.reduceAnimation = true

        let reloaded = ThemeSettings(defaults: defaults)
        XCTAssertEqual(reloaded.mode, .dark)
        XCTAssertEqual(reloaded.accent, .red)
        XCTAssertFalse(reloaded.dynamicArtworkTheme)
        XCTAssertTrue(reloaded.reduceAnimation)
    }
}
