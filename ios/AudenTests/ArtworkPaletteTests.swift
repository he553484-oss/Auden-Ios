// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import CoreGraphics
import UIKit
import XCTest
@testable import Auden

final class ArtworkPaletteTests: XCTestCase {
    func testNeutralSaturationIsPreservedBelowThreshold() {
        XCTAssertEqual(ArtworkColorMath.adaptedArtworkSaturation(0.05, minimum: 0.20, maximum: 0.62), 0.05, accuracy: 0.0001)
        XCTAssertEqual(ArtworkColorMath.adaptedArtworkSaturation(0.15, minimum: 0.20, maximum: 0.62), 0.20, accuracy: 0.0001)
        XCTAssertEqual(ArtworkColorMath.adaptedArtworkSaturation(0.95, minimum: 0.20, maximum: 0.62), 0.62, accuracy: 0.0001)
    }

    func testTopBandScrimAlphaBounds() {
        XCTAssertEqual(ArtworkColorMath.topBandScrimAlpha(artworkLuminance: 0.0), 0.16, accuracy: 0.0001)
        XCTAssertEqual(ArtworkColorMath.topBandScrimAlpha(artworkLuminance: 1.0), 0.65, accuracy: 0.0001)
        XCTAssertEqual(ArtworkColorMath.topBandScrimAlpha(artworkLuminance: 2.0), 0.65, accuracy: 0.0001)
    }

    func testExtractSeedFromVibrantRedImage() throws {
        let cgImage = try makeSolidCGImage(r: 230, g: 30, b: 60)
        let seed = ArtworkColorMath.extractSeed(from: cgImage)
        XCTAssertNotNil(seed)
        XCTAssertGreaterThan(seed!.dominant.r, 0.8)
        XCTAssertLessThan(seed!.dominant.g, 0.25)

        let darkPalette = seed!.toPalette(isDark: true)
        let lightPalette = seed!.toPalette(isDark: false)
        XCTAssertEqual(darkPalette.onBackground, .white)
        XCTAssertEqual(lightPalette.onBackground, .black)
        XCTAssertNotEqual(darkPalette.background, lightPalette.background)
    }

    func testExtractSeedFromGrayscaleImageKeepsNeutralSaturation() throws {
        let cgImage = try makeSolidCGImage(r: 120, g: 120, b: 120)
        let seed = ArtworkColorMath.extractSeed(from: cgImage)
        XCTAssertNotNil(seed)
        let hsl = seed!.dominant.toHSL()
        XCTAssertLessThan(hsl.s, 0.05)
    }

    private func makeSolidCGImage(r: UInt8, g: UInt8, b: UInt8) throws -> CGImage {
        let width = 32
        let height = 32
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            bytes[i] = r
            bytes[i + 1] = g
            bytes[i + 2] = b
            bytes[i + 3] = 255
        }
        let data = Data(bytes)
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        return try XCTUnwrap(
            CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
            )
        )
    }

    func testExtractSeedPopulatesMeshColorsAndAppleMusicClouds() throws {
        let width = 32
        let height = 32
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let idx = (y * width + x) * 4
                if y < height / 2 {
                    bytes[idx] = 240; bytes[idx + 1] = 48; bytes[idx + 2] = 90; bytes[idx + 3] = 255
                } else {
                    bytes[idx] = 28; bytes[idx + 1] = 175; bytes[idx + 2] = 235; bytes[idx + 3] = 255
                }
            }
        }
        let data = Data(bytes)
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let image = try XCTUnwrap(CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))
        let seed = try XCTUnwrap(ArtworkColorMath.extractSeed(from: image))
        XCTAssertEqual(seed.meshColors.count, 5)
        XCTAssertEqual(seed.appleMusicCloudColors(isDark: true).count, 6)
        XCTAssertEqual(seed.appleMusicCloudColors(isDark: false).count, 6)
        XCTAssertEqual(PlayerBackdropStyle.allCases, [.appleMusic, .blurredArtwork, .classic])
        XCTAssertEqual(PlayerBackdropStyle.appleMusic.displayName, "Apple Music")
        XCTAssertEqual(PlayerBackdropStyle.blurredArtwork.displayName, "Portada")
        XCTAssertEqual(PlayerBackdropStyle.classic.displayName, "Clásico")
    }

    @MainActor
    func testThemeSettingsReactiveBackdropPreferencePersistence() throws {
        let suiteName = "auden.test.reactive.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = ThemeSettings(defaults: defaults)
        XCTAssertTrue(settings.reactiveBackdrop)

        settings.reactiveBackdrop = false
        let reloaded = ThemeSettings(defaults: defaults)
        XCTAssertFalse(reloaded.reactiveBackdrop)

        reloaded.reactiveBackdrop = true
        XCTAssertTrue(ThemeSettings(defaults: defaults).reactiveBackdrop)
    }

    @MainActor
    func testThemeSettingsLockScreenFullArtworkPersistence() throws {
        let suiteName = "auden.test.lockscreen.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = ThemeSettings(defaults: defaults)
        XCTAssertTrue(settings.lockScreenFullArtwork)

        settings.lockScreenFullArtwork = false
        let reloaded = ThemeSettings(defaults: defaults)
        XCTAssertFalse(reloaded.lockScreenFullArtwork)

        reloaded.lockScreenFullArtwork = true
        XCTAssertTrue(ThemeSettings(defaults: defaults).lockScreenFullArtwork)
    }

    func testPlayerMatteColorsAndSoftBlurOutput() throws {
        let cgImage = try makeSolidCGImage(r: 210, g: 55, b: 140)
        let seed = try XCTUnwrap(ArtworkColorMath.extractSeed(from: cgImage))
        let darkMatte = seed.playerMatteColors(isDark: true)
        let lightMatte = seed.playerMatteColors(isDark: false)
        XCTAssertNotEqual(String(describing: darkMatte.upper), String(describing: lightMatte.lower))

        let soft = AudenImageCache.makePlayerSoftBlur(from: UIImage(cgImage: cgImage))
        XCTAssertNotNil(soft.cgImage)
        XCTAssertGreaterThan(soft.size.width, 0)
        XCTAssertGreaterThan(soft.size.height, 0)

        let opticalMid = AudenImageCache.makeOpticalMidBlur(from: UIImage(cgImage: cgImage))
        XCTAssertNotNil(opticalMid.cgImage)
        XCTAssertEqual(opticalMid.size.width, 256)
        XCTAssertEqual(opticalMid.size.height, 256)

        let opticalDeep = AudenImageCache.makeOpticalDeepBlur(from: UIImage(cgImage: cgImage))
        XCTAssertNotNil(opticalDeep.cgImage)
        XCTAssertEqual(opticalDeep.size.width, 256)
        XCTAssertGreaterThan(opticalDeep.size.height, opticalDeep.size.width)
    }

    @MainActor
    func testArtworkControllerPrewarmAndMemoryWarning() async throws {
        let controller = ArtworkController()
        controller.load(source: .generatedPreset(.midnightCobalt))
        XCTAssertNotNil(controller.image)

        AudenImageCache.shared.clearMemoryCache()
        controller.clearCachedBackdrops()
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        await Task.yield()

        XCTAssertNotNil(controller.image)
    }

    @MainActor
    func testBlurredArtworkBackdropAndLyricsPreferencePersistence() throws {
        let suiteName = "auden.test.blurredbackdrop.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = ThemeSettings(defaults: defaults)
        XCTAssertEqual(settings.playerBackdropStyle, .appleMusic)
        XCTAssertFalse(settings.blurredArtworkInLyrics)
        XCTAssertEqual(settings.effectiveBackdropStyle(forLyrics: false), .appleMusic)
        XCTAssertEqual(settings.effectiveBackdropStyle(forLyrics: true), .appleMusic)

        settings.playerBackdropStyle = .blurredArtwork
        XCTAssertEqual(settings.effectiveBackdropStyle(forLyrics: false), .blurredArtwork)
        XCTAssertEqual(settings.effectiveBackdropStyle(forLyrics: true), .appleMusic)

        settings.blurredArtworkInLyrics = true
        XCTAssertEqual(settings.effectiveBackdropStyle(forLyrics: true), .blurredArtwork)

        let reloaded = ThemeSettings(defaults: defaults)
        XCTAssertEqual(reloaded.playerBackdropStyle, .blurredArtwork)
        XCTAssertTrue(reloaded.blurredArtworkInLyrics)

        reloaded.playerBackdropStyle = .classic
        XCTAssertEqual(reloaded.effectiveBackdropStyle(forLyrics: false), .classic)
        XCTAssertEqual(reloaded.effectiveBackdropStyle(forLyrics: true), .blurredArtwork)
    }
}
