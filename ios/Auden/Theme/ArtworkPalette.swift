// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import CoreGraphics
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Derived page colors extracted from album/playlist/artist artwork.
/// Ported from `sharedUi/.../ui/theme/ArtworkPalette.kt`.
public struct ArtworkPalette: Equatable, Sendable {
    public let background: Color
    public let wash: Color
    public let elevated: Color
    public let accent: Color
    public let onBackground: Color
    public let onBackgroundVariant: Color
    public let divider: Color

    public init(
        background: Color,
        wash: Color,
        elevated: Color,
        accent: Color,
        onBackground: Color,
        onBackgroundVariant: Color,
        divider: Color
    ) {
        self.background = background
        self.wash = wash
        self.elevated = elevated
        self.accent = accent
        self.onBackground = onBackground
        self.onBackgroundVariant = onBackgroundVariant
        self.divider = divider
    }

    public static func fallback(isDark: Bool, accent: Color) -> ArtworkPalette {
        let base = AppThemeColors.resolve(isDark: isDark)
        return ArtworkPalette(
            background: base.background,
            wash: base.background,
            elevated: base.surfaceVariant,
            accent: accent,
            onBackground: base.onBackground,
            onBackgroundVariant: base.onSurfaceVariant,
            divider: base.outline
        )
    }
}

public struct ArtworkKeyColors: Equatable, Sendable {
    public let background: RGBAColor
    public let accent: RGBAColor

    public init(background: RGBAColor, accent: RGBAColor) {
        self.background = background
        self.accent = accent
    }
}

public struct ArtworkSeed: Equatable, Sendable {
    public let dominant: RGBAColor
    public let vibrant: RGBAColor
    public let edge: RGBAColor
    public let topBandLuminance: Double
    public let meshColors: [RGBAColor]

    public init(
        dominant: RGBAColor,
        vibrant: RGBAColor,
        edge: RGBAColor,
        topBandLuminance: Double,
        meshColors: [RGBAColor] = []
    ) {
        self.dominant = dominant
        self.vibrant = vibrant
        self.edge = edge
        self.topBandLuminance = topBandLuminance
        self.meshColors = meshColors
    }

    public func toPalette(isDark: Bool) -> ArtworkPalette {
        if isDark {
            return ArtworkPalette(
                background: dominant.withHsl(
                    saturation: { ArtworkColorMath.adaptedArtworkSaturation($0, minimum: 0.24, maximum: 0.62) },
                    lightness: { _ in 0.15 }
                ).swiftUIColor,
                wash: edge.withHsl(
                    saturation: { ArtworkColorMath.adaptedArtworkSaturation($0, minimum: 0.20, maximum: 0.58) },
                    lightness: { min(max($0, 0.18), 0.26) }
                ).swiftUIColor,
                elevated: dominant.withHsl(
                    saturation: { ArtworkColorMath.adaptedArtworkSaturation($0, minimum: 0.22, maximum: 0.62) },
                    lightness: { _ in 0.23 }
                ).swiftUIColor,
                accent: vibrant.withHsl(
                    saturation: { ArtworkColorMath.adaptedArtworkSaturation($0, minimum: 0.55, maximum: 1.0) },
                    lightness: { min(max($0, 0.62), 0.78) }
                ).swiftUIColor,
                onBackground: .white,
                onBackgroundVariant: dominant.withHsl(
                    saturation: { ArtworkColorMath.adaptedArtworkSaturation($0, minimum: 0.22, maximum: 0.50) },
                    lightness: { _ in 0.80 }
                ).swiftUIColor,
                divider: Color.white.opacity(0.12)
            )
        } else {
            return ArtworkPalette(
                background: dominant.withHsl(
                    saturation: { ArtworkColorMath.adaptedArtworkSaturation($0, minimum: 0.14, maximum: 0.50) },
                    lightness: { _ in 0.91 }
                ).swiftUIColor,
                wash: edge.withHsl(
                    saturation: { ArtworkColorMath.adaptedArtworkSaturation($0, minimum: 0.12, maximum: 0.46) },
                    lightness: { min(max($0, 0.78), 0.90) }
                ).swiftUIColor,
                elevated: dominant.withHsl(
                    saturation: { ArtworkColorMath.adaptedArtworkSaturation($0, minimum: 0.14, maximum: 0.50) },
                    lightness: { _ in 0.83 }
                ).swiftUIColor,
                accent: vibrant.withHsl(
                    saturation: { ArtworkColorMath.adaptedArtworkSaturation($0, minimum: 0.55, maximum: 1.0) },
                    lightness: { min(max($0, 0.30), 0.44) }
                ).swiftUIColor,
                onBackground: .black,
                onBackgroundVariant: dominant.withHsl(
                    saturation: { ArtworkColorMath.adaptedArtworkSaturation($0, minimum: 0.22, maximum: 0.55) },
                    lightness: { _ in 0.34 }
                ).swiftUIColor,
                divider: Color.black.opacity(0.10)
            )
        }
    }

    /// Returns 6 sculpted cloud colors (deep anchor, shadow folds, warm ridges)
    /// tuned 1:1 for Apple Music's lyrics backdrop (`IMG_1502`) while keeping text legible.
    public func appleMusicCloudColors(isDark: Bool) -> [Color] {
        let anchors: [RGBAColor] = meshColors.isEmpty
            ? [dominant, vibrant, edge, dominant, vibrant]
            : meshColors
        let padded = (0..<5).map { idx in anchors[idx % anchors.count] }

        func tuned(_ source: RGBAColor, minL: Double, maxL: Double, satFloor: Double, satCeil: Double) -> Color {
            source.withHsl(
                saturation: { ArtworkColorMath.adaptedArtworkSaturation($0 * 1.10, minimum: satFloor, maximum: satCeil) },
                lightness: { min(max($0, minL), maxL) }
            ).swiftUIColor
        }

        if isDark {
            let deepAnchor = tuned(dominant, minL: 0.07, maxL: 0.13, satFloor: 0.24, satCeil: 0.72)
            let c0 = tuned(padded[0], minL: 0.15, maxL: 0.26, satFloor: 0.32, satCeil: 0.84)
            let c1 = tuned(padded[1], minL: 0.22, maxL: 0.36, satFloor: 0.34, satCeil: 0.88)
            let c2 = tuned(padded[2], minL: 0.12, maxL: 0.22, satFloor: 0.28, satCeil: 0.78)
            let c3 = tuned(padded[3], minL: 0.18, maxL: 0.30, satFloor: 0.30, satCeil: 0.84)
            let highlight = tuned(padded[4], minL: 0.30, maxL: 0.46, satFloor: 0.36, satCeil: 0.90)
            return [deepAnchor, c0, c1, c2, c3, highlight]
        } else {
            let lightAnchor = tuned(dominant, minL: 0.84, maxL: 0.92, satFloor: 0.18, satCeil: 0.52)
            let c0 = tuned(padded[0], minL: 0.64, maxL: 0.78, satFloor: 0.30, satCeil: 0.70)
            let c1 = tuned(padded[1], minL: 0.60, maxL: 0.74, satFloor: 0.34, satCeil: 0.76)
            let c2 = tuned(padded[2], minL: 0.70, maxL: 0.86, satFloor: 0.26, satCeil: 0.66)
            let c3 = tuned(padded[3], minL: 0.66, maxL: 0.82, satFloor: 0.28, satCeil: 0.70)
            let highlight = tuned(padded[4], minL: 0.54, maxL: 0.68, satFloor: 0.38, satCeil: 0.82)
            return [lightAnchor, c0, c1, c2, c3, highlight]
        }
    }

    /// Velvety muted upper/lower tones for full-bleed player controls surface (`IMG_1501`).
    public func playerMatteColors(isDark: Bool) -> (upper: Color, lower: Color) {
        if isDark {
            let upper = edge.withHsl(
                saturation: { ArtworkColorMath.adaptedArtworkSaturation($0 * 0.82, minimum: 0.18, maximum: 0.46) },
                lightness: { min(max($0, 0.22), 0.28) }
            ).swiftUIColor
            let lower = dominant.withHsl(
                saturation: { ArtworkColorMath.adaptedArtworkSaturation($0 * 0.76, minimum: 0.16, maximum: 0.42) },
                lightness: { min(max($0, 0.15), 0.21) }
            ).swiftUIColor
            return (upper, lower)
        } else {
            let upper = edge.withHsl(
                saturation: { ArtworkColorMath.adaptedArtworkSaturation($0 * 0.72, minimum: 0.12, maximum: 0.38) },
                lightness: { min(max($0, 0.78), 0.86) }
            ).swiftUIColor
            let lower = dominant.withHsl(
                saturation: { ArtworkColorMath.adaptedArtworkSaturation($0 * 0.68, minimum: 0.10, maximum: 0.34) },
                lightness: { min(max($0, 0.72), 0.80) }
            ).swiftUIColor
            return (upper, lower)
        }
    }
}

public enum ArtworkColorMath {
    private static let chromaticSaturationThreshold: Double = 0.12
    private static let edgeBandRatio: Double = 0.18
    private static let topBandRatio: Double = 0.10
    private static let minScrimAlpha: Double = 0.16
    private static let maxScrimAlpha: Double = 0.65

    /// Preserves neutral gray covers instead of inventing chromatic hues from quantization noise.
    public static func adaptedArtworkSaturation(_ source: Double, minimum: Double, maximum: Double) -> Double {
        let s = min(max(source, 0), 1)
        if s < chromaticSaturationThreshold {
            return s
        }
        return min(max(s, minimum), maximum)
    }

    public static func topBandScrimAlpha(artworkLuminance: Double?) -> Double {
        let luminance = min(max(artworkLuminance ?? 0, 0), 1)
        return minScrimAlpha + (maxScrimAlpha - minScrimAlpha) * luminance
    }

    public static func relativeLuminance(r: UInt8, g: UInt8, b: UInt8) -> Double {
        func linear(_ channel: UInt8) -> Double {
            let srgb = Double(channel) / 255.0
            return srgb <= 0.04045 ? srgb / 12.92 : pow((srgb + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// Extracts an `ArtworkSeed` from a `CGImage` by downsampling into an RGBA buffer.
    public static func extractSeed(from cgImage: CGImage) -> ArtworkSeed? {
        let sampleSize = 64
        let width = min(sampleSize, max(1, cgImage.width))
        let height = min(sampleSize, max(1, cgImage.height))
        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: height * bytesPerRow)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Quantize RGB into 5 bits per channel (32x32x32 buckets) to build palette swatches.
        struct Bucket {
            var count: Int = 0
            var rSum: Int = 0
            var gSum: Int = 0
            var bSum: Int = 0
        }

        var buckets: [Int: Bucket] = [:]
        buckets.reserveCapacity(128)
        var quadBuckets: [[Int: Bucket]] = Array(repeating: [:], count: 4)

        let topBandRows = max(1, Int(Double(height) * topBandRatio))
        let edgeBandRows = max(1, Int(Double(height) * edgeBandRatio))
        let edgeStartRow = max(0, height - edgeBandRows)
        let midX = max(1, width / 2)
        let midY = max(1, height / 2)

        var topLuminanceSum: Double = 0
        var topPixelCount = 0
        var edgeRSum = 0
        var edgeGSum = 0
        var edgeBSum = 0
        var edgePixelCount = 0

        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let a = buffer[offset + 3]
                if a == 0 { continue }

                // Unpremultiply if needed
                let r: UInt8
                let g: UInt8
                let b: UInt8
                if a < 255 {
                    let scale = 255.0 / Double(a)
                    r = UInt8(min(255, Int(Double(buffer[offset]) * scale)))
                    g = UInt8(min(255, Int(Double(buffer[offset + 1]) * scale)))
                    b = UInt8(min(255, Int(Double(buffer[offset + 2]) * scale)))
                } else {
                    r = buffer[offset]
                    g = buffer[offset + 1]
                    b = buffer[offset + 2]
                }

                let key = ((Int(r) >> 3) << 10) | ((Int(g) >> 3) << 5) | (Int(b) >> 3)

                let qIdx = (y >= midY ? 2 : 0) + (x >= midX ? 1 : 0)
                var qb = quadBuckets[qIdx][key] ?? Bucket()
                qb.count += 1
                qb.rSum += Int(r)
                qb.gSum += Int(g)
                qb.bSum += Int(b)
                quadBuckets[qIdx][key] = qb

                if y < topBandRows {
                    topLuminanceSum += relativeLuminance(r: r, g: g, b: b)
                    topPixelCount += 1
                }
                if y >= edgeStartRow {
                    edgeRSum += Int(r)
                    edgeGSum += Int(g)
                    edgeBSum += Int(b)
                    edgePixelCount += 1
                }

                var bucket = buckets[key] ?? Bucket()
                bucket.count += 1
                bucket.rSum += Int(r)
                bucket.gSum += Int(g)
                bucket.bSum += Int(b)
                buckets[key] = bucket
            }
        }

        guard !buckets.isEmpty else { return nil }

        let swatches = buckets.values
            .sorted { $0.count > $1.count }
            .prefix(24)
            .map { bucket -> (color: RGBAColor, count: Int) in
                let c = RGBAColor(
                    r: Double(bucket.rSum) / Double(bucket.count) / 255.0,
                    g: Double(bucket.gSum) / Double(bucket.count) / 255.0,
                    b: Double(bucket.bSum) / Double(bucket.count) / 255.0
                )
                return (c, bucket.count)
            }

        guard let dominant = swatches.first?.color else { return nil }

        // Accent candidates filter near-black and near-white unless none pass.
        let filtered = swatches.filter { entry in
            let hsl = entry.color.toHSL()
            return hsl.l > 0.08 && hsl.l < 0.92
        }
        let accentCandidates = filtered.isEmpty ? Array(swatches) : filtered

        let vibrant = accentCandidates.max { lhs, rhs in
            let lScore = lhs.color.toHSL().s * sqrt(Double(lhs.count))
            let rScore = rhs.color.toHSL().s * sqrt(Double(rhs.count))
            return lScore < rScore
        }?.color ?? dominant

        // Pick a contrasting secondary vibrant swatch for Apple Music multi-color depth
        let vHue = vibrant.toHSL().h
        let secondaryVibrant = accentCandidates.max { lhs, rhs in
            let lHsl = lhs.color.toHSL()
            let rHsl = rhs.color.toHSL()
            let lHueDist = min(abs(lHsl.h - vHue), 1.0 - abs(lHsl.h - vHue))
            let rHueDist = min(abs(rHsl.h - vHue), 1.0 - abs(rHsl.h - vHue))
            let lScore = lHsl.s * (0.4 + 1.6 * lHueDist) * sqrt(Double(lhs.count))
            let rScore = rHsl.s * (0.4 + 1.6 * rHueDist) * sqrt(Double(rhs.count))
            return lScore < rScore
        }?.color ?? vibrant

        let edge: RGBAColor
        if edgePixelCount > 0 {
            edge = RGBAColor(
                r: Double(edgeRSum) / Double(edgePixelCount) / 255.0,
                g: Double(edgeGSum) / Double(edgePixelCount) / 255.0,
                b: Double(edgeBSum) / Double(edgePixelCount) / 255.0
            )
        } else {
            edge = dominant
        }

        // Saturation-weighted representative swatch per quadrant so distinct cover hues aren't dulled by pixel averaging.
        let quadrants: [RGBAColor] = (0..<4).map { q in
            let qList = quadBuckets[q].values.sorted { $0.count > $1.count }.prefix(12)
            let qSwatches = qList.map { bucket -> (color: RGBAColor, count: Int) in
                let c = RGBAColor(
                    r: Double(bucket.rSum) / Double(bucket.count) / 255.0,
                    g: Double(bucket.gSum) / Double(bucket.count) / 255.0,
                    b: Double(bucket.bSum) / Double(bucket.count) / 255.0
                )
                return (c, bucket.count)
            }
            let nonExtreme = qSwatches.filter {
                let l = $0.color.toHSL().l
                return l > 0.08 && l < 0.92
            }
            let pool = nonExtreme.isEmpty ? Array(qSwatches) : nonExtreme
            return pool.max { lhs, rhs in
                let ls = (0.25 + lhs.color.toHSL().s * 1.45) * sqrt(Double(lhs.count))
                let rs = (0.25 + rhs.color.toHSL().s * 1.45) * sqrt(Double(rhs.count))
                return ls < rs
            }?.color ?? (q.isMultiple(of: 2) ? dominant : vibrant)
        }
        let meshColors = [quadrants[0], vibrant, quadrants[3], secondaryVibrant, edge]

        let topLuminance = topPixelCount > 0 ? topLuminanceSum / Double(topPixelCount) : 0
        return ArtworkSeed(
            dominant: dominant,
            vibrant: vibrant,
            edge: edge,
            topBandLuminance: topLuminance,
            meshColors: meshColors
        )
    }

    public static func seed(from keyColors: ArtworkKeyColors) -> ArtworkSeed {
        let r = UInt8(min(255, max(0, Int(keyColors.background.r * 255))))
        let g = UInt8(min(255, max(0, Int(keyColors.background.g * 255))))
        let b = UInt8(min(255, max(0, Int(keyColors.background.b * 255))))
        return ArtworkSeed(
            dominant: keyColors.background,
            vibrant: keyColors.accent,
            edge: keyColors.background,
            topBandLuminance: relativeLuminance(r: r, g: g, b: b),
            meshColors: [keyColors.background, keyColors.accent, keyColors.background, keyColors.accent, keyColors.background]
        )
    }
}

public extension RGBAColor {
    func toHSL() -> (h: Double, s: Double, l: Double) {
        let maxC = max(r, g, b)
        let minC = min(r, g, b)
        let l = (maxC + minC) / 2.0
        let d = maxC - minC

        guard d > 1e-6 else {
            return (0, 0, l)
        }

        let s = l > 0.5 ? d / (2.0 - maxC - minC) : d / (maxC + minC)
        var h: Double
        if maxC == r {
            h = (g - b) / d + (g < b ? 6.0 : 0.0)
        } else if maxC == g {
            h = (b - r) / d + 2.0
        } else {
            h = (r - g) / d + 4.0
        }
        h /= 6.0
        return (h, s, l)
    }

    init(h: Double, s: Double, l: Double, a: Double = 1.0) {
        let sClamped = min(max(s, 0), 1)
        let lClamped = min(max(l, 0), 1)
        if sClamped <= 1e-6 {
            self.init(r: lClamped, g: lClamped, b: lClamped, a: a)
            return
        }

        func hueToRGB(_ p: Double, _ q: Double, _ tInput: Double) -> Double {
            var t = tInput
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6.0 { return p + (q - p) * 6.0 * t }
            if t < 1.0 / 2.0 { return q }
            if t < 2.0 / 3.0 { return p + (q - p) * (2.0 / 3.0 - t) * 6.0 }
            return p
        }

        let q = lClamped < 0.5 ? lClamped * (1.0 + sClamped) : lClamped + sClamped - lClamped * sClamped
        let p = 2.0 * lClamped - q
        let hNorm = h - floor(h)
        self.init(
            r: hueToRGB(p, q, hNorm + 1.0 / 3.0),
            g: hueToRGB(p, q, hNorm),
            b: hueToRGB(p, q, hNorm - 1.0 / 3.0),
            a: a
        )
    }

    func withHsl(
        saturation: (Double) -> Double = { $0 },
        lightness: (Double) -> Double = { $0 }
    ) -> RGBAColor {
        let hsl = toHSL()
        return RGBAColor(
            h: hsl.h,
            s: saturation(hsl.s),
            l: lightness(hsl.l),
            a: a
        )
    }
}

public final class ArtworkSeedCache: @unchecked Sendable {
    public static let shared = ArtworkSeedCache()

    private let cache = NSCache<NSString, SeedBox>()

    private final class SeedBox: NSObject {
        let seed: ArtworkSeed
        init(seed: ArtworkSeed) { self.seed = seed }
    }

    public init(countLimit: Int = 256) {
        cache.countLimit = countLimit
    }

    public func seed(for key: String) -> ArtworkSeed? {
        cache.object(forKey: key as NSString)?.seed
    }

    public func store(_ seed: ArtworkSeed, for key: String) {
        cache.setObject(SeedBox(seed: seed), forKey: key as NSString)
    }
}
