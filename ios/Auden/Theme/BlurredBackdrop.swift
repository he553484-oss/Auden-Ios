// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI
import UIKit

/// Represents artwork displayed as a cover and sampled for full-bleed blurred backdrop + palette.
public enum ArtworkSource: Equatable, Hashable, Sendable {
    case none
    case remote(URL)
    case asset(String)
    case generatedPreset(ArtworkPresetSample)
}

/// Built-in cover presets so Phase 1 can demonstrate and verify cover-driven theming immediately.
public enum ArtworkPresetSample: String, CaseIterable, Identifiable, Hashable, Sendable {
    case midnightCobalt
    case crimsonVelvet
    case emeraldDusk
    case monoSilver

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .midnightCobalt: return "Cobalto Nocturno"
        case .crimsonVelvet: return "Carmesí"
        case .emeraldDusk: return "Esmeralda"
        case .monoSilver: return "Monocromo"
        }
    }

    public var artist: String {
        switch self {
        case .midnightCobalt: return "Vista previa · Portada Azul"
        case .crimsonVelvet: return "Vista previa · Portada Roja"
        case .emeraldDusk: return "Vista previa · Portada Verde"
        case .monoSilver: return "Vista previa · Neutro"
        }
    }

    public var gradientColors: [Color] {
        switch self {
        case .midnightCobalt:
            return [Color(rgb: 0x0A3D91), Color(rgb: 0x1E88E5), Color(rgb: 0x09162B)]
        case .crimsonVelvet:
            return [Color(rgb: 0x8E1027), Color(rgb: 0xFA2D48), Color(rgb: 0x26060D)]
        case .emeraldDusk:
            return [Color(rgb: 0x055B4E), Color(rgb: 0x03BA9E), Color(rgb: 0x08221E)]
        case .monoSilver:
            return [Color(rgb: 0x5A5A60), Color(rgb: 0x2C2C30), Color(rgb: 0x161618)]
        }
    }

    @MainActor
    public func renderUIImage(size: CGSize = CGSize(width: 128, height: 128)) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let colors: [CGColor]
            switch self {
            case .midnightCobalt:
                colors = [
                    UIColor(red: 0.04, green: 0.24, blue: 0.57, alpha: 1).cgColor,
                    UIColor(red: 0.12, green: 0.53, blue: 0.90, alpha: 1).cgColor,
                    UIColor(red: 0.04, green: 0.09, blue: 0.17, alpha: 1).cgColor
                ]
            case .crimsonVelvet:
                colors = [
                    UIColor(red: 0.56, green: 0.06, blue: 0.15, alpha: 1).cgColor,
                    UIColor(red: 0.98, green: 0.18, blue: 0.28, alpha: 1).cgColor,
                    UIColor(red: 0.15, green: 0.02, blue: 0.05, alpha: 1).cgColor
                ]
            case .emeraldDusk:
                colors = [
                    UIColor(red: 0.02, green: 0.36, blue: 0.31, alpha: 1).cgColor,
                    UIColor(red: 0.01, green: 0.73, blue: 0.62, alpha: 1).cgColor,
                    UIColor(red: 0.03, green: 0.13, blue: 0.12, alpha: 1).cgColor
                ]
            case .monoSilver:
                colors = [
                    UIColor(white: 0.35, alpha: 1).cgColor,
                    UIColor(white: 0.18, alpha: 1).cgColor,
                    UIColor(white: 0.09, alpha: 1).cgColor
                ]
            }
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors as CFArray,
                locations: [0.0, 0.5, 1.0]
            ) {
                context.cgContext.drawLinearGradient(
                    gradient,
                    start: .zero,
                    end: CGPoint(x: size.width, y: size.height),
                    options: []
                )
            }
        }
    }
}

@MainActor
public final class ArtworkController: ObservableObject {
    @Published public private(set) var image: UIImage?
    @Published public private(set) var blurredImage: UIImage?
    @Published public private(set) var seed: ArtworkSeed?

    private var activeTask: Task<Void, Never>?
    private var activeSourceToken: String = ""
    private var blurCache: [String: UIImage] = [:]

    public init() {}

    public func load(source: ArtworkSource) {
        activeTask?.cancel()
        switch source {
        case .none:
            activeSourceToken = ""
            image = nil
            blurredImage = nil
            seed = nil
        case .generatedPreset(let preset):
            let cacheKey = "preset:\(preset.rawValue)"
            activeSourceToken = cacheKey
            let rendered = preset.renderUIImage()
            image = rendered
            if let cached = ArtworkSeedCache.shared.seed(for: cacheKey) {
                seed = cached
            }
            if let cachedBlur = blurCache[cacheKey] {
                blurredImage = cachedBlur
            }
            let cachedSeed = ArtworkSeedCache.shared.seed(for: cacheKey)
            let hasBlur = blurCache[cacheKey] != nil
            if cachedSeed == nil || !hasBlur {
                activeTask = Task {
                    let computed = await Task.detached(priority: .userInitiated) { () -> (ArtworkSeed?, UIImage) in
                        let s = cachedSeed ?? rendered.cgImage.flatMap { ArtworkColorMath.extractSeed(from: $0) }
                        let b = AudenImageCache.makeBlurredBackdrop(from: rendered)
                        return (s, b)
                    }.value
                    guard !Task.isCancelled, self.activeSourceToken == cacheKey else { return }
                    if let s = computed.0 {
                        ArtworkSeedCache.shared.store(s, for: cacheKey)
                        self.seed = s
                    }
                    self.blurCache[cacheKey] = computed.1
                    self.blurredImage = computed.1
                }
            }
        case .asset(let name):
            let cacheKey = "asset:\(name)"
            activeSourceToken = cacheKey
            let loaded = UIImage(named: name)
            image = loaded
            let cachedSeed = ArtworkSeedCache.shared.seed(for: cacheKey)
            if let cachedSeed { seed = cachedSeed }
            if let cachedBlur = blurCache[cacheKey] { blurredImage = cachedBlur }
            guard let loaded else {
                blurredImage = nil
                seed = nil
                return
            }
            if cachedSeed == nil || blurCache[cacheKey] == nil {
                activeTask = Task {
                    let computed = await Task.detached(priority: .userInitiated) { () -> (ArtworkSeed?, UIImage) in
                        let s = cachedSeed ?? loaded.cgImage.flatMap { ArtworkColorMath.extractSeed(from: $0) }
                        let b = AudenImageCache.makeBlurredBackdrop(from: loaded)
                        return (s, b)
                    }.value
                    guard !Task.isCancelled, self.activeSourceToken == cacheKey else { return }
                    if let s = computed.0 {
                        ArtworkSeedCache.shared.store(s, for: cacheKey)
                        self.seed = s
                    }
                    self.blurCache[cacheKey] = computed.1
                    self.blurredImage = computed.1
                }
            }
        case .remote(let url):
            let cacheKey = url.absoluteString
            activeSourceToken = cacheKey
            let cachedSeed = ArtworkSeedCache.shared.seed(for: cacheKey)
            if let cachedSeed { seed = cachedSeed }

            let cachedMemImage = AudenImageCache.shared.cachedImage(for: url, targetPx: Song.cardArtPx)
            if let cachedMemImage {
                self.image = cachedMemImage
            }
            if let cachedBlur = blurCache[cacheKey] {
                self.blurredImage = cachedBlur
            }
            if let cachedMemImage, let cachedBlur = blurCache[cacheKey], cachedSeed != nil {
                _ = cachedMemImage
                _ = cachedBlur
                return
            }

            activeTask = Task {
                let loaded: UIImage?
                if let cachedMemImage {
                    loaded = cachedMemImage
                } else {
                    loaded = await AudenImageCache.shared.image(for: url, targetPx: Song.cardArtPx)
                }
                guard !Task.isCancelled, self.activeSourceToken == cacheKey, let downloaded = loaded else { return }
                self.image = downloaded
                let computed = await Task.detached(priority: .userInitiated) { () -> (ArtworkSeed?, UIImage) in
                    let s = cachedSeed ?? downloaded.cgImage.flatMap { ArtworkColorMath.extractSeed(from: $0) }
                    let b = AudenImageCache.makeBlurredBackdrop(from: downloaded)
                    return (s, b)
                }.value
                guard !Task.isCancelled, self.activeSourceToken == cacheKey else { return }
                if let s = computed.0 {
                    ArtworkSeedCache.shared.store(s, for: cacheKey)
                    self.seed = s
                }
                self.blurCache[cacheKey] = computed.1
                self.blurredImage = computed.1
            }
        }
    }

    public func palette(isDark: Bool, fallbackAccent: Color) -> ArtworkPalette {
        seed?.toPalette(isDark: isDark) ?? ArtworkPalette.fallback(isDark: isDark, accent: fallbackAccent)
    }
}

/// Full-cover blurred backdrop inspired by Apple Music & `BlurredBackdrop.kt` / `ArtworkMeshBackdrop.kt`.
public struct FullCoverBlurredBackdrop: View {
    public let image: UIImage?
    public let blurredImage: UIImage?
    public let palette: ArtworkPalette
    public let topBandLuminance: Double?
    public let isDark: Bool
    public let reduceAnimation: Bool
    public let isPlaying: Bool

    public init(
        image: UIImage?,
        blurredImage: UIImage? = nil,
        palette: ArtworkPalette,
        topBandLuminance: Double?,
        isDark: Bool,
        reduceAnimation: Bool,
        isPlaying: Bool = true
    ) {
        self.image = image
        self.blurredImage = blurredImage
        self.palette = palette
        self.topBandLuminance = topBandLuminance
        self.isDark = isDark
        self.reduceAnimation = reduceAnimation
        self.isPlaying = isPlaying
    }

    public var body: some View {
        ZStack {
            palette.background

            if let blurredImage {
                GeometryReader { proxy in
                    TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: reduceAnimation || !isPlaying)) { ctx in
                        let t = reduceAnimation ? 0.0 : ctx.date.timeIntervalSinceReferenceDate * 0.22
                        let dx1 = CGFloat(sin(t) * 22.0)
                        let dy1 = CGFloat(cos(t * 0.77) * 20.0)
                        let s1 = CGFloat(1.22 + 0.06 * sin(t * 0.65))
                        let dx2 = CGFloat(cos(t * 0.85) * 24.0)
                        let dy2 = CGFloat(sin(t * 0.63) * 22.0)
                        let s2 = CGFloat(1.26 + 0.06 * cos(t * 0.55))
                        let rot = Angle.degrees(reduceAnimation ? 0 : sin(t * 0.45) * 6.0)
                        ZStack {
                            Image(uiImage: blurredImage)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fill)
                                .frame(width: proxy.size.width * s1, height: proxy.size.height * s1)
                                .rotationEffect(rot)
                                .position(x: proxy.size.width / 2 + dx1, y: proxy.size.height / 2 + dy1)
                                .saturation(isDark ? 1.36 : 1.15)
                                .opacity(isDark ? 0.54 : 0.36)

                            Image(uiImage: blurredImage)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fill)
                                .frame(width: proxy.size.width * s2, height: proxy.size.height * s2)
                                .rotationEffect(-rot * 0.8)
                                .position(x: proxy.size.width / 2 + dx2, y: proxy.size.height / 2 + dy2)
                                .saturation(isDark ? 1.38 : 1.16)
                                .opacity(isDark ? 0.38 : 0.24)
                        }
                    }
                }
                .clipped()
                .animation(reduceAnimation ? nil : .easeInOut(duration: 0.55), value: blurredImage)
            } else if let image {
                GeometryReader { proxy in
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width * 1.18, height: proxy.size.height * 1.18)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                        .blur(radius: 24, opaque: true)
                        .saturation(isDark ? 1.32 : 1.12)
                        .opacity(isDark ? 0.65 : 0.45)
                }
                .clipped()
            }

            if #available(iOS 18, *) {
                TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: reduceAnimation || !isPlaying)) { ctx in
                    let t = reduceAnimation ? 0.0 : ctx.date.timeIntervalSinceReferenceDate * 0.35
                    let dx = Float(sin(t) * 0.14)
                    let dy = Float(cos(t * 0.83) * 0.14)
                    MeshGradient(
                        width: 3,
                        height: 3,
                        points: [
                            [0.0, 0.0], [0.5, 0.0], [1.0, 0.0],
                            [0.0, 0.5], [0.5 + dx, 0.5 + dy], [1.0, 0.5],
                            [0.0, 1.0], [0.5, 1.0], [1.0, 1.0]
                        ],
                        colors: [
                            palette.wash.opacity(0.65), palette.accent.opacity(0.42), palette.elevated.opacity(0.55),
                            palette.elevated.opacity(0.55), palette.wash.opacity(0.75), palette.background.opacity(0.82),
                            palette.background, palette.background.opacity(0.92), palette.background
                        ]
                    )
                    .opacity(isDark ? 0.46 : 0.32)
                }
            }

            LinearGradient(
                stops: [
                    .init(color: palette.wash.opacity(isDark ? 0.25 : 0.45), location: 0.0),
                    .init(color: palette.background.opacity(isDark ? 0.58 : 0.72), location: 0.55),
                    .init(color: palette.background.opacity(0.94), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            // Adaptive top scrim so status bar & header glyphs keep contrast over bright covers.
            LinearGradient(
                colors: [
                    (isDark ? Color.black : Color.white)
                        .opacity(ArtworkColorMath.topBandScrimAlpha(artworkLuminance: topBandLuminance) * (isDark ? 0.60 : 0.32)),
                    .clear
                ],
                startPoint: .top,
                endPoint: .center
            )
        }
        .ignoresSafeArea()
        .animation(reduceAnimation ? nil : .easeInOut(duration: 0.45), value: palette)
    }
}
