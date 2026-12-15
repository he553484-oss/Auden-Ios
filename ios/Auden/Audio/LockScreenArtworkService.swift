// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import AVFoundation
import CoreImage
import CoreVideo
import Foundation
import MediaPlayer
import os
import UIKit

private struct SendableLockArtworkImage: @unchecked Sendable {
    let image: UIImage
}

/// Manages full-screen Lock Screen artwork on iOS 26+ via `MPMediaItemAnimatedArtwork` (`3:4` and `1:1`)
/// backed by Apple Music motion loops when available or seamless local H.264 cover loops, plus sharp
/// bar-free artwork preparation for all iOS versions.
public final class LockScreenArtworkService: @unchecked Sendable {
    public static let shared = LockScreenArtworkService()

    private struct State {
        var enabledPreference: Bool = true
        var activeArtworkIDs: Set<String> = []
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private static let maxCachedFiles = 16

    private static var cacheDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("AudenLockScreenArt", isDirectory: true)
    }

    public init() {
        try? FileManager.default.createDirectory(at: Self.cacheDirectory, withIntermediateDirectories: true)
    }

    public var isEnabled: Bool {
        lock.withLock { $0.enabledPreference }
    }

    public func setEnabledPreference(_ enabled: Bool) {
        lock.withLock { $0.enabledPreference = enabled }
    }

    /// Crops `image` into an aspect-fill frame of `(aspectWidth : aspectHeight)` at `targetSize`.
    /// When `trimYouTubeBars` is true (or image is ~16:9), strips horizontal YouTube letterboxing first.
    public nonisolated static func centerCroppedImage(
        _ image: UIImage,
        aspectWidth: CGFloat,
        aspectHeight: CGFloat,
        targetSize: CGSize,
        trimYouTubeBars: Bool = false
    ) -> UIImage {
        guard targetSize.width > 0, targetSize.height > 0,
              aspectWidth > 0, aspectHeight > 0 else {
            return image
        }

        var working = image
        if let cg = image.cgImage {
            let w = CGFloat(cg.width)
            let h = CGFloat(cg.height)
            let ratio = w / max(1, h)
            let looksLandscapeLetterboxed = ratio > 1.35 && abs(ratio - (16.0 / 9.0)) < 0.28
            if (trimYouTubeBars && ratio > 1.18) || looksLandscapeLetterboxed {
                let side = min(w, h)
                let cropRect = CGRect(
                    x: ((w - side) * 0.5).rounded(),
                    y: ((h - side) * 0.5).rounded(),
                    width: side,
                    height: side
                )
                if let cropped = cg.cropping(to: cropRect) {
                    working = UIImage(cgImage: cropped, scale: 1.0, orientation: image.imageOrientation)
                }
            }
        }

        // First crop to requested aspect ratio cleanly if source differs
        let srcSize = working.size
        let srcRatio = srcSize.width / max(1, srcSize.height)
        let desiredRatio = aspectWidth / aspectHeight

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderSize = CGSize(width: max(64, targetSize.width.rounded()), height: max(64, targetSize.height.rounded()))

        return UIGraphicsImageRenderer(size: renderSize, format: format).image { _ in
            UIColor.black.setFill()
            UIRectFill(CGRect(origin: .zero, size: renderSize))

            let drawRect: CGRect
            if srcRatio > desiredRatio {
                // Source is wider than target: fill height and overflow width symmetrically
                let scaledW = renderSize.height * srcRatio
                drawRect = CGRect(
                    x: (renderSize.width - scaledW) * 0.5,
                    y: 0,
                    width: scaledW,
                    height: renderSize.height
                )
            } else {
                // Source is taller than target: fill width and overflow height symmetrically
                let scaledH = renderSize.width / max(0.01, srcRatio)
                drawRect = CGRect(
                    x: 0,
                    y: (renderSize.height - scaledH) * 0.5,
                    width: renderSize.width,
                    height: scaledH
                )
            }
            working.draw(in: drawRect)
        }
    }

    /// Attempts to read sibling `cover.jpg` or embedded metadata artwork for a local/downloaded audio file.
    public nonisolated static func loadLocalArtwork(
        for song: Song,
        downloadedURL: URL?
    ) async -> UIImage? {
        var candidates: [URL] = []
        if let downloadedURL {
            candidates.append(downloadedURL)
        }
        if let uri = song.localUri, let url = URL(string: uri), url.isFileURL {
            candidates.append(url)
        }

        for audioURL in candidates {
            let dir = audioURL.deletingLastPathComponent()
            for name in ["cover.jpg", "cover.png", "folder.jpg"] {
                let sidecar = dir.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: sidecar.path),
                   let data = try? Data(contentsOf: sidecar),
                   let img = UIImage(data: data) {
                    return img
                }
            }

            if FileManager.default.fileExists(atPath: audioURL.path) {
                let asset = AVURLAsset(url: audioURL)
                if let metadata = try? await asset.load(.commonMetadata) {
                    let artworkItems = AVMetadataItem.metadataItems(
                        from: metadata,
                        filteredByIdentifier: .commonIdentifierArtwork
                    )
                    for item in artworkItems {
                        if let data = try? await item.load(.dataValue),
                           let img = UIImage(data: data) {
                            return img
                        }
                    }
                }
            }
        }
        return nil
    }

    /// Renders a seamless looping H.264 `.mp4` clip from a cover image so iOS 26 Lock Screen displays
    /// edge-to-edge animated 3:4 full-bleed artwork even when no upstream motion loop exists.
    public nonisolated static func generateSeamlessLoopingVideo(
        from image: UIImage,
        outputURL: URL,
        width: Int = 540,
        height: Int = 720,
        durationSeconds: Double = 4.0,
        fps: Int = 24
    ) async throws -> URL {
        let wrapped = SendableLockArtworkImage(image: image)
        return try await Task.detached(priority: .utility) {
            let safeW = max(128, width - (width % 2))
            let safeH = max(128, height - (height % 2))
            let overscanW = CGFloat(safeW) * 1.08
            let overscanH = CGFloat(safeH) * 1.08

            let prepped = Self.centerCroppedImage(
                wrapped.image,
                aspectWidth: CGFloat(safeW),
                aspectHeight: CGFloat(safeH),
                targetSize: CGSize(width: overscanW, height: overscanH),
                trimYouTubeBars: true
            )
            guard let preppedCG = prepped.cgImage else {
                throw NSError(domain: "LockScreenArtworkService", code: -1, userInfo: [NSLocalizedDescriptionKey: "Missing CGImage"])
            }
            let baseCI = CIImage(cgImage: preppedCG)

            let fm = FileManager.default
            try? fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let tmpURL = outputURL.deletingLastPathComponent()
                .appendingPathComponent("tmp-\(UUID().uuidString).mp4")
            try? fm.removeItem(at: tmpURL)

            let writer = try AVAssetWriter(outputURL: tmpURL, fileType: .mp4)
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: safeW,
                AVVideoHeightKey: safeH,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 1_350_000,
                    AVVideoExpectedSourceFrameRateKey: fps,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
                ]
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = false

            let poolAttrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                kCVPixelBufferWidthKey as String: safeW,
                kCVPixelBufferHeightKey as String: safeH,
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
            ]
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: poolAttrs
            )

            guard writer.canAdd(input) else {
                throw NSError(domain: "LockScreenArtworkService", code: -2, userInfo: [NSLocalizedDescriptionKey: "Cannot attach AVAssetWriterInput"])
            }
            writer.add(input)

            guard writer.startWriting() else {
                throw writer.error ?? NSError(domain: "LockScreenArtworkService", code: -3)
            }
            writer.startSession(atSourceTime: .zero)

            let totalFrames = max(2, Int((durationSeconds * Double(fps)).rounded()))
            let outputRect = CGRect(x: 0, y: 0, width: safeW, height: safeH)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let srcExtent = baseCI.extent

            for frameIdx in 0..<totalFrames {
                while !input.isReadyForMoreMediaData {
                    if writer.status == .failed || writer.status == .cancelled {
                        break
                    }
                    try await Task.sleep(nanoseconds: 5_000_000)
                }
                if writer.status == .failed || writer.status == .cancelled {
                    break
                }

                var pixelBuffer: CVPixelBuffer?
                if let pool = adaptor.pixelBufferPool {
                    CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer)
                }
                if pixelBuffer == nil {
                    var manual: CVPixelBuffer?
                    CVPixelBufferCreate(
                        kCFAllocatorDefault,
                        safeW,
                        safeH,
                        kCVPixelFormatType_32BGRA,
                        poolAttrs as CFDictionary,
                        &manual
                    )
                    pixelBuffer = manual
                }
                guard let pb = pixelBuffer else { continue }

                let p = Double(frameIdx) / Double(totalFrames)
                let zoom = CGFloat(1.0 + 0.024 * (0.5 - 0.5 * cos(2.0 * .pi * p)))
                let driftY = CGFloat(sin(2.0 * .pi * p) * 3.0)
                let scaleX = (CGFloat(safeW) / max(1, srcExtent.width)) * 1.04 * zoom
                let scaleY = (CGFloat(safeH) / max(1, srcExtent.height)) * 1.04 * zoom

                let scaledW = srcExtent.width * scaleX
                let scaledH = srcExtent.height * scaleY
                let tx = (CGFloat(safeW) - scaledW) * 0.5
                let ty = (CGFloat(safeH) - scaledH) * 0.5 + driftY

                let transformed = baseCI
                    .clampedToExtent()
                    .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY).translatedBy(x: tx / scaleX, y: ty / scaleY))
                    .cropped(to: outputRect)

                Self.ciContext.render(transformed, to: pb, bounds: outputRect, colorSpace: colorSpace)
                let pts = CMTime(value: CMTimeValue(frameIdx), timescale: CMTimeScale(fps))
                adaptor.append(pb, withPresentationTime: pts)
            }

            input.markAsFinished()
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                writer.finishWriting {
                    cont.resume()
                }
            }

            if writer.status != .completed {
                try? fm.removeItem(at: tmpURL)
                throw writer.error ?? NSError(domain: "LockScreenArtworkService", code: -4)
            }

            try? fm.removeItem(at: outputURL)
            try fm.moveItem(at: tmpURL, to: outputURL)
            return outputURL
        }.value
    }

    @available(iOS 26.0, *)
    public func buildAnimatedArtworkEntries(
        for song: Song,
        coverImage: UIImage,
        artworkKey: String
    ) -> [String: Any] {
        guard isEnabled else {
            lock.withLock { $0.activeArtworkIDs.removeAll() }
            return [:]
        }

        let supported = Set(MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys)
        let wants3x4 = supported.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork)
        let wants1x1 = supported.contains(MPNowPlayingInfoProperty1x1AnimatedArtwork)
        guard wants3x4 || wants1x1 else { return [:] }

        let baseKey = "\(song.albumId ?? song.videoId)|\(artworkKey)"
        let safeHash = Self.stableHexHash(baseKey)
        let id3x4 = "\(safeHash)#3x4"
        let id1x1 = "\(safeHash)#1x1"

        lock.withLock { state in
            state.activeArtworkIDs = Set([id3x4, id1x1])
        }

        let songTitle = song.title
        let songArtist = song.artist
        let songAlbum = song.albumName
        let isLocal = song.videoId.hasPrefix("local:")
        let wrappedImage = SendableLockArtworkImage(image: coverImage)

        var entries: [String: Any] = [:]

        if wants3x4 {
            let preview3x4 = SendableLockArtworkImage(
                image: Self.centerCroppedImage(
                    coverImage,
                    aspectWidth: 3,
                    aspectHeight: 4,
                    targetSize: CGSize(width: 900, height: 1200),
                    trimYouTubeBars: true
                )
            )
            let anim3x4 = MPMediaItemAnimatedArtwork(
                artworkID: id3x4,
                previewImageRequestHandler: { requestedSize in
                    let w = min(1200, max(540, requestedSize.width > 0 ? requestedSize.width : 900))
                    let h = (w * 4.0 / 3.0).rounded()
                    return Self.centerCroppedImage(
                        preview3x4.image,
                        aspectWidth: 3,
                        aspectHeight: 4,
                        targetSize: CGSize(width: w, height: h),
                        trimYouTubeBars: false
                    )
                },
                videoAssetFileURLRequestHandler: { [weak self] _ in
                    guard let self else { return nil }
                    return await self.resolveVideoAssetURL(
                        cacheStem: "\(safeHash)_3x4",
                        aspectWidth: 3,
                        aspectHeight: 4,
                        videoWidth: 540,
                        videoHeight: 720,
                        preferPortrait: true,
                        coverImage: wrappedImage.image,
                        title: songTitle,
                        artist: songArtist,
                        album: songAlbum,
                        allowNetworkCanvas: !isLocal
                    )
                }
            )
            entries[MPNowPlayingInfoProperty3x4AnimatedArtwork] = anim3x4
        }

        if wants1x1 {
            let preview1x1 = SendableLockArtworkImage(
                image: Self.centerCroppedImage(
                    coverImage,
                    aspectWidth: 1,
                    aspectHeight: 1,
                    targetSize: CGSize(width: 1000, height: 1000),
                    trimYouTubeBars: true
                )
            )
            let anim1x1 = MPMediaItemAnimatedArtwork(
                artworkID: id1x1,
                previewImageRequestHandler: { requestedSize in
                    let side = min(1200, max(540, requestedSize.width > 0 ? requestedSize.width : 1000))
                    return Self.centerCroppedImage(
                        preview1x1.image,
                        aspectWidth: 1,
                        aspectHeight: 1,
                        targetSize: CGSize(width: side, height: side),
                        trimYouTubeBars: false
                    )
                },
                videoAssetFileURLRequestHandler: { [weak self] _ in
                    guard let self else { return nil }
                    return await self.resolveVideoAssetURL(
                        cacheStem: "\(safeHash)_1x1",
                        aspectWidth: 1,
                        aspectHeight: 1,
                        videoWidth: 640,
                        videoHeight: 640,
                        preferPortrait: false,
                        coverImage: wrappedImage.image,
                        title: songTitle,
                        artist: songArtist,
                        album: songAlbum,
                        allowNetworkCanvas: !isLocal
                    )
                }
            )
            entries[MPNowPlayingInfoProperty1x1AnimatedArtwork] = anim1x1
        }

        return entries
    }

    private func resolveVideoAssetURL(
        cacheStem: String,
        aspectWidth: CGFloat,
        aspectHeight: CGFloat,
        videoWidth: Int,
        videoHeight: Int,
        preferPortrait: Bool,
        coverImage: UIImage,
        title: String,
        artist: String,
        album: String?,
        allowNetworkCanvas: Bool
    ) async -> URL? {
        let destURL = Self.cacheDirectory.appendingPathComponent("\(cacheStem).mp4")
        let fm = FileManager.default
        if fm.fileExists(atPath: destURL.path),
           let attrs = try? fm.attributesOfItem(atPath: destURL.path),
           let size = attrs[.size] as? Int64,
           size > 8_000 {
            return destURL
        }

        if allowNetworkCanvas,
           let canvas = await AppleMusicCanvas.shared.search(title: title, artist: artist, album: album) {
            let candidates = preferPortrait
                ? [canvas.portraitUrl, canvas.url, canvas.fallbackUrl].compactMap { $0 }
                : [canvas.url, canvas.portraitUrl, canvas.fallbackUrl].compactMap { $0 }
            for rawUrl in candidates {
                guard let remoteURL = URL(string: rawUrl) else { continue }
                if remoteURL.pathExtension.lowercased() == "mp4" {
                    if let downloaded = await downloadMP4(from: remoteURL, to: destURL) {
                        pruneCacheIfNeeded()
                        return downloaded
                    }
                } else if await exportShortCanvasClip(from: remoteURL, to: destURL) != nil {
                    pruneCacheIfNeeded()
                    return destURL
                }
            }
        }

        if let generated = try? await Self.generateSeamlessLoopingVideo(
            from: coverImage,
            outputURL: destURL,
            width: videoWidth,
            height: videoHeight,
            durationSeconds: 4.0,
            fps: 24
        ) {
            pruneCacheIfNeeded()
            return generated
        }
        return nil
    }

    private func downloadMP4(from remoteURL: URL, to destURL: URL) async -> URL? {
        do {
            let (tmp, resp) = try await URLSession.shared.download(from: remoteURL)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                try? FileManager.default.removeItem(at: tmp)
                return nil
            }
            try? FileManager.default.createDirectory(at: Self.cacheDirectory, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: destURL)
            try FileManager.default.moveItem(at: tmp, to: destURL)
            return destURL
        } catch {
            return nil
        }
    }

    private func exportShortCanvasClip(from remoteURL: URL, to destURL: URL) async -> URL? {
        let asset = AVURLAsset(url: remoteURL)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1280x720)
            ?? AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            return nil
        }
        let tmp = Self.cacheDirectory.appendingPathComponent("exp-\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: tmp)
        exporter.outputURL = tmp
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = false
        exporter.timeRange = CMTimeRange(
            start: .zero,
            duration: CMTime(seconds: 10.0, preferredTimescale: 600)
        )

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            exporter.exportAsynchronously {
                cont.resume()
            }
        }
        guard exporter.status == .completed else {
            try? FileManager.default.removeItem(at: tmp)
            return nil
        }
        try? FileManager.default.removeItem(at: destURL)
        do {
            try FileManager.default.moveItem(at: tmp, to: destURL)
            return destURL
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            return nil
        }
    }

    private func pruneCacheIfNeeded() {
        let fm = FileManager.default
        let activePrefixes: [String] = lock.withLock { state in
            state.activeArtworkIDs.map { $0.replacingOccurrences(of: "#", with: "_") }
        }
        guard let files = try? fm.contentsOfDirectory(
            at: Self.cacheDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ), files.count > Self.maxCachedFiles else { return }

        let sorted = files.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da < db
        }

        var remaining = files.count
        for file in sorted where remaining > Self.maxCachedFiles {
            let name = file.deletingPathExtension().lastPathComponent
            if activePrefixes.contains(name) { continue }
            try? fm.removeItem(at: file)
            remaining -= 1
        }
    }

    private nonisolated static func stableHexHash(_ input: String) -> String {
        var h1: UInt64 = 0xCBF2_9CE4_8422_2325
        var h2: UInt64 = 0x9E37_79B9_7F4A_7C15
        for byte in input.utf8 {
            h1 ^= UInt64(byte)
            h1 &*= 0x100_0000_01B3
            h2 ^= UInt64(byte) &+ (h2 << 6) &+ (h2 >> 2)
        }
        return String(format: "%016llx%016llx", h1, h2)
    }
}
