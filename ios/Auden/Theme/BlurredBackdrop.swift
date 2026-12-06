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
    @Published public private(set) var seed: ArtworkSeed?

    private var activeTask: Task<Void, Never>?

    public init() {}

    public func load(source: ArtworkSource) {
        activeTask?.cancel()
        switch source {
        case .none:
            image = nil
            seed = nil
        case .generatedPreset(let preset):
            let cacheKey = "preset:\(preset.rawValue)"
            let rendered = preset.renderUIImage()
            image = rendered
            if let cached = ArtworkSeedCache.shared.seed(for: cacheKey) {
                seed = cached
            } else if let cg = rendered.cgImage, let extracted = ArtworkColorMath.extractSeed(from: cg) {
                ArtworkSeedCache.shared.store(extracted, for: cacheKey)
                seed = extracted
            }
        case .asset(let name):
            let loaded = UIImage(named: name)
            image = loaded
            let cacheKey = "asset:\(name)"
            if let cached = ArtworkSeedCache.shared.seed(for: cacheKey) {
                seed = cached
            } else if let cg = loaded?.cgImage, let extracted = ArtworkColorMath.extractSeed(from: cg) {
                ArtworkSeedCache.shared.store(extracted, for: cacheKey)
                seed = extracted
            }
        case .remote(let url):
            let cacheKey = url.absoluteString
            if let cached = ArtworkSeedCache.shared.seed(for: cacheKey) {
                seed = cached
            }
            activeTask = Task {
                do {
                    let (data, _) = try await URLSession.shared.data(from: url)
                    guard !Task.isCancelled, let downloaded = UIImage(data: data) else { return }
                    self.image = downloaded
                    if let cg = downloaded.cgImage,
                       let extracted = ArtworkColorMath.extractSeed(from: cg) {
                        ArtworkSeedCache.shared.store(extracted, for: cacheKey)
                        self.seed = extracted
                    }
                } catch {
                    // Network errors leave fallback theme intact.
                }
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
    public let palette: ArtworkPalette
    public let topBandLuminance: Double?
    public let isDark: Bool
    public let reduceAnimation: Bool

    public init(
        image: UIImage?,
        palette: ArtworkPalette,
        topBandLuminance: Double?,
        isDark: Bool,
        reduceAnimation: Bool
    ) {
        self.image = image
        self.palette = palette
        self.topBandLuminance = topBandLuminance
        self.isDark = isDark
        self.reduceAnimation = reduceAnimation
    }

    public var body: some View {
        ZStack {
            palette.background

            if let image {
                GeometryReader { proxy in
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width * 1.25, height: proxy.size.height * 1.25)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                        .blur(radius: 72, opaque: true)
                        .saturation(isDark ? 1.25 : 1.05)
                        .opacity(isDark ? 0.58 : 0.42)
                }
                .clipped()
            }

            LinearGradient(
                stops: [
                    .init(color: palette.wash.opacity(isDark ? 0.35 : 0.50), location: 0.0),
                    .init(color: palette.background.opacity(isDark ? 0.72 : 0.78), location: 0.52),
                    .init(color: palette.background.opacity(0.95), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            // Adaptive top scrim so status bar & header glyphs keep contrast over bright covers.
            LinearGradient(
                colors: [
                    (isDark ? Color.black : Color.white)
                        .opacity(ArtworkColorMath.topBandScrimAlpha(artworkLuminance: topBandLuminance) * (isDark ? 0.65 : 0.35)),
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
