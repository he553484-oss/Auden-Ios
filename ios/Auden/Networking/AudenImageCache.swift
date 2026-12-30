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
        cache.countLimit = 360
        cache.totalCostLimit = 96 * 1024 * 1024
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
        cfg.httpMaximumConnectionsPerHost = 12
        cfg.timeoutIntervalForRequest = 10
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()

    private let loader = InFlightLoader()
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var memoryWarningObserver: NSObjectProtocol?

    private init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.clearMemoryCache()
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    public func clearMemoryCache() {
        memoryCache.removeAllObjects()
    }

    public func prewarm(url: URL, targetPx: Int) {
        if cachedImage(for: url, targetPx: targetPx) != nil {
            return
        }
        Task.detached(priority: .utility) { [self] in
            _ = await self.image(for: url, targetPx: targetPx)
        }
    }

    public func prewarm(urls: [URL], targetPx: Int, maxConcurrency: Int = 4) {
        let missing = urls.filter { cachedImage(for: $0, targetPx: targetPx) == nil }
        guard !missing.isEmpty else { return }
        let limit = max(1, maxConcurrency)
        Task.detached(priority: .utility) { [self] in
            await withTaskGroup(of: Void.self) { group in
                var iterator = missing.makeIterator()
                for _ in 0..<min(limit, missing.count) {
                    guard let url = iterator.next() else { break }
                    group.addTask {
                        _ = await self.image(for: url, targetPx: targetPx)
                    }
                }
                while await group.next() != nil {
                    guard !Task.isCancelled, let nextURL = iterator.next() else { continue }
                    group.addTask {
                        _ = await self.image(for: nextURL, targetPx: targetPx)
                    }
                }
            }
        }
    }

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

    /// Pre-computes Apple Music's painterly sculpted fluid backdrop (160x160, sculpted dark/warm folds + 36px Gaussian diffusion)
    /// preserving organic diagonal ribbons from the artwork instead of washing out colors (`IMG_1502`).
    public static func makeAppleMusicBackdrop(from image: UIImage) -> UIImage {
        let size = CGSize(width: 160, height: 160)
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
            controls.setValue(1.36, forKey: kCIInputSaturationKey)
            controls.setValue(1.18, forKey: kCIInputContrastKey)
            controls.setValue(-0.04, forKey: kCIInputBrightnessKey)
            boosted = controls.outputImage ?? ciInput
        } else {
            boosted = ciInput
        }
        let clamped = boosted.clampedToExtent()
        guard let blur = CIFilter(name: "CIGaussianBlur") else { return small }
        blur.setValue(clamped, forKey: kCIInputImageKey)
        blur.setValue(36.0, forKey: kCIInputRadiusKey)
        guard let output = blur.outputImage,
              let cgOut = ciContext.createCGImage(output, from: CGRect(origin: .zero, size: size)) else {
            return small
        }
        return UIImage(cgImage: cgOut)
    }

    /// Optical mid-radius blur (`14px`) for progressive edge-feathering under full-bleed player & album heroes (`IMG_1500`/`IMG_1501`).
    public static func makePlayerSoftBlur(from image: UIImage) -> UIImage {
        let size = CGSize(width: 160, height: 160)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cgInput = small.cgImage else { return small }
        let ciInput = CIImage(cgImage: cgInput)
        let toned: CIImage
        if let controls = CIFilter(name: "CIColorControls") {
            controls.setValue(ciInput, forKey: kCIInputImageKey)
            controls.setValue(1.12, forKey: kCIInputSaturationKey)
            controls.setValue(1.04, forKey: kCIInputContrastKey)
            controls.setValue(-0.02, forKey: kCIInputBrightnessKey)
            toned = controls.outputImage ?? ciInput
        } else {
            toned = ciInput
        }
        let clamped = toned.clampedToExtent()
        guard let blur = CIFilter(name: "CIGaussianBlur") else { return small }
        blur.setValue(clamped, forKey: kCIInputImageKey)
        blur.setValue(14.0, forKey: kCIInputRadiusKey)
        guard let output = blur.outputImage,
              let cgOut = ciContext.createCGImage(output, from: CGRect(origin: .zero, size: size)) else {
            return small
        }
        return UIImage(cgImage: cgOut)
    }

    /// Shallow depth-of-field optical mid-blur (256x256, radius 11) matching `photo-2.jpg`'s soft edge transitions.
    public static func makeOpticalMidBlur(from image: UIImage) -> UIImage {
        let size = CGSize(width: 256, height: 256)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cgInput = small.cgImage else { return small }
        let ciInput = CIImage(cgImage: cgInput)
        let toned: CIImage
        if let controls = CIFilter(name: "CIColorControls") {
            controls.setValue(ciInput, forKey: kCIInputImageKey)
            controls.setValue(1.14, forKey: kCIInputSaturationKey)
            controls.setValue(1.05, forKey: kCIInputContrastKey)
            controls.setValue(-0.01, forKey: kCIInputBrightnessKey)
            toned = controls.outputImage ?? ciInput
        } else {
            toned = ciInput
        }
        let clamped = toned.clampedToExtent()
        guard let blur = CIFilter(name: "CIGaussianBlur") else { return small }
        blur.setValue(clamped, forKey: kCIInputImageKey)
        blur.setValue(11.0, forKey: kCIInputRadiusKey)
        guard let output = blur.outputImage,
              let cgOut = ciContext.createCGImage(output, from: CGRect(origin: .zero, size: size)) else {
            return small
        }
        return UIImage(cgImage: cgOut)
    }

    /// Tall seamless mirror-reflected deep optical blur (256x384, radius 32) so lower artwork tones flow naturally down (`photo-2.jpg`).
    public static func makeOpticalDeepBlur(from image: UIImage) -> UIImage {
        let baseW: CGFloat = 256
        let baseH: CGFloat = 256
        let extH: CGFloat = 128
        let fullSize = CGSize(width: baseW, height: baseH + extH)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let tall = UIGraphicsImageRenderer(size: fullSize, format: format).image { ctx in
            let cg = ctx.cgContext
            image.draw(in: CGRect(x: 0, y: 0, width: baseW, height: baseH))
            cg.saveGState()
            cg.translateBy(x: 0, y: baseH + baseH)
            cg.scaleBy(x: 1, y: -1)
            image.draw(in: CGRect(x: 0, y: 0, width: baseW, height: baseH))
            cg.restoreGState()
        }
        guard let cgInput = tall.cgImage else { return tall }
        let ciInput = CIImage(cgImage: cgInput)
        let toned: CIImage
        if let controls = CIFilter(name: "CIColorControls") {
            controls.setValue(ciInput, forKey: kCIInputImageKey)
            controls.setValue(1.18, forKey: kCIInputSaturationKey)
            controls.setValue(1.08, forKey: kCIInputContrastKey)
            controls.setValue(-0.05, forKey: kCIInputBrightnessKey)
            toned = controls.outputImage ?? ciInput
        } else {
            toned = ciInput
        }
        let clamped = toned.clampedToExtent()
        guard let blur = CIFilter(name: "CIGaussianBlur") else { return tall }
        blur.setValue(clamped, forKey: kCIInputImageKey)
        blur.setValue(32.0, forKey: kCIInputRadiusKey)
        guard let output = blur.outputImage,
              let cgOut = ciContext.createCGImage(output, from: CGRect(origin: .zero, size: fullSize)) else {
            return tall
        }
        return UIImage(cgImage: cgOut)
    }

    /// Deterministic subtle micro-grain texture preventing 8-bit OLED gradient banding on fluid backdrops.
    public static let antiBandingGrainImage: UIImage = {
        let side = 96
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        var state: UInt64 = 0x5EED_CAFE_BABE_1234
        for y in 0..<side {
            for x in 0..<side {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let v = UInt8(116 + Int((state >> 56) % 25))
                let idx = (y * side + x) * 4
                pixels[idx] = v
                pixels[idx + 1] = v
                pixels[idx + 2] = v
                pixels[idx + 3] = 255
            }
        }
        let data = Data(pixels)
        if let provider = CGDataProvider(data: data as CFData),
           let cg = CGImage(
            width: side,
            height: side,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
           ) {
            return UIImage(cgImage: cg)
        }
        return UIImage()
    }()
}
