// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import XCTest
@testable import Auden

final class MusicServicesTests: XCTestCase {
    func testJioSaavnUrlDecryptionAnd320KbpsSelection() {
        let sample96 = "https://aac.saavncdn.com/123/abc_96.mp4?expires=1700000000"
        let upgraded = JioSaavnService.selectBestSaavnStream(decryptedUrl: sample96, supports320: true)
        XCTAssertEqual(upgraded?.kbps, 320)
        XCTAssertEqual(upgraded?.url.absoluteString, "https://aac.saavncdn.com/123/abc_320.mp4?expires=1700000000")

        let capped = JioSaavnService.selectBestSaavnStream(decryptedUrl: sample96, supports320: false)
        XCTAssertEqual(capped?.kbps, 96)
        XCTAssertEqual(capped?.url.absoluteString, sample96)
    }

    func testAddonBaseUrlNormalization() {
        XCTAssertEqual(AddonClient.normalizeBase("https://music.example.com/addon/manifest.json/"), "https://music.example.com/addon")
        XCTAssertEqual(AddonClient.normalizeBase("https://music.example.com/"), "https://music.example.com")
    }

    func testDeezerLinkParsing() {
        let playlist = DeezerImporter.parse(input: "https://www.deezer.com/es/playlist/908622995")
        XCTAssertEqual(playlist?.type, "playlist")
        XCTAssertEqual(playlist?.id, "908622995")

        let album = DeezerImporter.parse(input: "https://deezer.com/album/302127")
        XCTAssertEqual(album?.type, "album")
        XCTAssertEqual(album?.id, "302127")

        XCTAssertNil(DeezerImporter.parse(input: "https://open.spotify.com/playlist/123"))
    }

    func testAppleArtistPhotosOgImageAndSizing() {
        let html = #"<head><meta property="og:image" content="https://is1-ssl.mzstatic.com/image/thumb/Features126/v4/aa/bb/cc/aabbcc.jpg/1200x630cw.png"></head>"#
        let extracted = AppleArtistPhotos.extractOgImage(from: html)
        XCTAssertEqual(extracted, "https://is1-ssl.mzstatic.com/image/thumb/Features126/v4/aa/bb/cc/aabbcc.jpg/1200x630cw.png")
        let sized = AppleArtistPhotos.sizedURL(extracted!, px: 512)
        XCTAssertTrue(sized.hasSuffix("/512x512bb.jpg"))
    }

    @MainActor
    func testMusicSourcesRegistryDefaultsAndToggle() {
        let suite = "dev.auden.sources.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let reg = MusicSourcesRegistry(defaults: defaults)
        XCTAssertTrue(reg.sources.contains(where: { $0.kind == .jiosaavn && !$0.enabled }))
        XCTAssertTrue(reg.sources.contains(where: { $0.kind == .youtube && $0.enabled }))

        reg.toggleEnabled(id: "jiosaavn")
        XCTAssertTrue(reg.sources.first(where: { $0.id == "jiosaavn" })?.enabled == true)
    }
}
