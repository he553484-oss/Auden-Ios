// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import CoreImage
import ImageIO
import UIKit

/// Memory + disk image cache with background downsampling and CoreImage pre-blurring for 120fps scrolling & backdrops.
public final class AudenImageCache: @unchecked Sendable {
    public static let shared = AudenImageCache()

    private actor InFlightLoader {
        private var tasks: [String: Task<UIImage?, Never>] = [:]

        func run(key: String, work: @escaping @Sendable () async -> UIImage?) async -> UIImage? {
            if let existing = tasks[key] {
                return await existing.value
            }
            let task = Task<UIImage?, Never> {
                await work()
            }
            tasks[key] = task
            let value = await task.value
            tasks[key] = nil
            return value
        }
    }

    private let memoryCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 300
        cache.totalCostLimit = 80 * 1024 * 1024
        return cache
    }()

    private let urlSession: URLSession = {
        let diskCache = URLCache(
            memoryCapacity: 32 * 1024 * 1024,
            diskCapacity: 120 * 1024 * 1024,
            diskPath: "AudenImageCache"
        )
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = diskCache
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.timeoutIntervalForRequest = 12
        return URLSession(configuration: cfg)
    }()

    private let loader = InFlightLoader()
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    private init() {}

    public func cacheKey(for url: URL, targetPx: Int) -> String {
        "\(url.absoluteString)|\(targetPx)"
    }

    public func cachedImage(for url: URL, targetPx: Int) -> UIImage? {
        memoryCache.object(forKey: cacheKey(for: url, targetPx: targetPx) as NSString)
    }

    public func image(for url: URL, targetPx: Int) async -> UIImage? {
        let key = cacheKey(for: url, targetPx: targetPx)
        if let hit = memoryCache.object(forKey: key as NSString) {
            return hit
        }

        let maxPixelSize = Swift.max(64, targetPx * 2)
        return await loader.run(key: key) { [self] in
            if let hit = memoryCache.object(forKey: key as NSString) {
                return hit
            }
            var req = URLRequest(url: url)
            req.cachePolicy = .returnCacheDataElseLoad
            guard let (data, _) = try? await urlSession.data(for: req),
                  let decoded = Self.downsample(data: data, maxPixelSize: maxPixelSize) else {
                return nil
            }
            let cost = decoded.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
            memoryCache.setObject(decoded, forKey: key as NSString, cost: cost)
            return decoded
        }
    }

    public static func downsample(data: Data, maxPixelSize: Int) -> UIImage? {
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOpts as CFDictionary) else {
            return UIImage(data: data)
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) {
            return UIImage(cgImage: cg)
        }
        return UIImage(data: data)
    }

    /// Pre-computes a 112x112 Gaussian-blurred backdrop once per artwork change so SwiftUI never runs live `.blur()`.
    public static func makeBlurredBackdrop(from image: UIImage) -> UIImage {
        let size = CGSize(width: 112, height: 112)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cgInput = small.cgImage else { return small }
        let ciInput = CIImage(cgImage: cgInput)
        let clamped = ciInput.clampedToExtent()
        guard let blur = CIFilter(name: "CIGaussianBlur") else { return small }
        blur.setValue(clamped, forKey: kCIInputImageKey)
        blur.setValue(26.0, forKey: kCIInputRadiusKey)
        guard let output = blur.outputImage,
              let cgOut = ciContext.createCGImage(output, from: CGRect(origin: .zero, size: size)) else {
            return small
        }
        return UIImage(cgImage: cgOut)
    }

    /// Pre-computes Apple Music's creamy luminous color-field backdrop (boosted vibrance + wide Gaussian diffusion).
    public static func makeAppleMusicBackdrop(from image: UIImage) -> UIImage {
        let size = CGSize(width: 96, height: 96)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cgInput = small.cgImage else { return small }
        let ciInput = CIImage(cgImage: cgInput)
        let boosted: CIImage
        if let controls = CIFilter(name: "CIColorControls") {
            controls.setValue(ciInput, forKey: kCIInputImageKey)
            controls.setValue(1.58, forKey: kCIInputSaturationKey)
            controls.setValue(1.10, forKey: kCIInputContrastKey)
            controls.setValue(-0.04, forKey: kCIInputBrightnessKey)
            boosted = controls.outputImage ?? ciInput
        } else {
            boosted = ciInput
        }
        let clamped = boosted.clampedToExtent()
        guard let blur = CIFilter(name: "CIGaussianBlur") else { return small }
        blur.setValue(clamped, forKey: kCIInputImageKey)
        blur.setValue(38.0, forKey: kCIInputRadiusKey)
        guard let output = blur.outputImage,
              let cgOut = ciContext.createCGImage(output, from: CGRect(origin: .zero, size: size)) else {
            return small
        }
        return UIImage(cgImage: cgOut)
    }
}
