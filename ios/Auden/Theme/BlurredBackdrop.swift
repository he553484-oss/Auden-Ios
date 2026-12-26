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
    @Published public private(set) var softBlurImage: UIImage?
    @Published public private(set) var appleMusicBackdropImage: UIImage?
    @Published public private(set) var opticalMidBlurImage: UIImage?
    @Published public private(set) var opticalDeepBlurImage: UIImage?
    @Published public private(set) var seed: ArtworkSeed?

    private var activeTask: Task<Void, Never>?
    private var prewarmTask: Task<Void, Never>?
    private var activeSourceToken: String = ""
    private let blurCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 48
        return c
    }()
    private let softBlurCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 48
        return c
    }()
    private let appleMusicCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 48
        return c
    }()
    private let opticalMidCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 48
        return c
    }()
    private let opticalDeepCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 48
        return c
    }()
    private var memoryWarningObserver: NSObjectProtocol?

    public init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clearCachedBackdrops()
            }
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
        prewarmTask?.cancel()
        activeTask?.cancel()
    }

    public func clearCachedBackdrops() {
        blurCache.removeAllObjects()
        softBlurCache.removeAllObjects()
        appleMusicCache.removeAllObjects()
        opticalMidCache.removeAllObjects()
        opticalDeepCache.removeAllObjects()
    }

    public func activeSourceMatches(song: Song?) -> Bool {
        guard let song, !activeSourceToken.isEmpty else { return false }
        let candidates = [
            song.artworkAt(Song.cardArtPx),
            song.artworkAt(Song.playerArtPx),
            song.thumbnailUrl
        ].compactMap { $0 }
        return candidates.contains(activeSourceToken)
    }

    public func prewarm(url: URL) {
        let cacheKey = url.absoluteString
        let nsKey = cacheKey as NSString
        let hasSeed = ArtworkSeedCache.shared.seed(for: cacheKey) != nil
        let hasAllBlurs = blurCache.object(forKey: nsKey) != nil
            && softBlurCache.object(forKey: nsKey) != nil
            && appleMusicCache.object(forKey: nsKey) != nil
            && opticalMidCache.object(forKey: nsKey) != nil
            && opticalDeepCache.object(forKey: nsKey) != nil
        let hasImage = AudenImageCache.shared.cachedImage(for: url, targetPx: Song.cardArtPx) != nil
        if hasSeed && hasAllBlurs && hasImage {
            return
        }

        prewarmTask?.cancel()
        prewarmTask = Task(priority: .utility) { [weak self] in
            let cachedSeed = ArtworkSeedCache.shared.seed(for: cacheKey)
            let downloaded = await AudenImageCache.shared.image(for: url, targetPx: Song.cardArtPx)
            guard !Task.isCancelled, let downloaded else { return }
            let computed = await Task.detached(priority: .utility) { () -> (ArtworkSeed?, UIImage, UIImage, UIImage, UIImage, UIImage) in
                let s = cachedSeed ?? downloaded.cgImage.flatMap { ArtworkColorMath.extractSeed(from: $0) }
                let b = AudenImageCache.makeBlurredBackdrop(from: downloaded)
                let sb = AudenImageCache.makePlayerSoftBlur(from: downloaded)
                let am = AudenImageCache.makeAppleMusicBackdrop(from: downloaded)
                let om = AudenImageCache.makeOpticalMidBlur(from: downloaded)
                let od = AudenImageCache.makeOpticalDeepBlur(from: downloaded)
                return (s, b, sb, am, om, od)
            }.value
            guard !Task.isCancelled else { return }
            if let s = computed.0 {
                ArtworkSeedCache.shared.store(s, for: cacheKey)
            }
            guard let self else { return }
            self.blurCache.setObject(computed.1, forKey: nsKey)
            self.softBlurCache.setObject(computed.2, forKey: nsKey)
            self.appleMusicCache.setObject(computed.3, forKey: nsKey)
            self.opticalMidCache.setObject(computed.4, forKey: nsKey)
            self.opticalDeepCache.setObject(computed.5, forKey: nsKey)
        }
    }

    public func load(source: ArtworkSource) {
        activeTask?.cancel()
        switch source {
        case .none:
            activeSourceToken = ""
            image = nil
            blurredImage = nil
            softBlurImage = nil
            appleMusicBackdropImage = nil
            opticalMidBlurImage = nil
            opticalDeepBlurImage = nil
            seed = nil
        case .generatedPreset(let preset):
            let cacheKey = "preset:\(preset.rawValue)"
            let nsKey = cacheKey as NSString
            activeSourceToken = cacheKey
            let rendered = preset.renderUIImage()
            image = rendered
            let cachedSeed = ArtworkSeedCache.shared.seed(for: cacheKey)
            if let cachedSeed { seed = cachedSeed }
            let cachedBlur = blurCache.object(forKey: nsKey)
            let cachedSoft = softBlurCache.object(forKey: nsKey)
            let cachedAM = appleMusicCache.object(forKey: nsKey)
            let cachedOM = opticalMidCache.object(forKey: nsKey)
            let cachedOD = opticalDeepCache.object(forKey: nsKey)
            if let cachedBlur { blurredImage = cachedBlur }
            if let cachedSoft { softBlurImage = cachedSoft }
            if let cachedAM { appleMusicBackdropImage = cachedAM }
            if let cachedOM { opticalMidBlurImage = cachedOM }
            if let cachedOD { opticalDeepBlurImage = cachedOD }
            let hasBlur = cachedBlur != nil && cachedSoft != nil && cachedAM != nil && cachedOM != nil && cachedOD != nil
            if cachedSeed == nil || !hasBlur {
                activeTask = Task {
                    let computed = await Task.detached(priority: .userInitiated) { () -> (ArtworkSeed?, UIImage, UIImage, UIImage, UIImage, UIImage) in
                        let s = cachedSeed ?? rendered.cgImage.flatMap { ArtworkColorMath.extractSeed(from: $0) }
                        let b = AudenImageCache.makeBlurredBackdrop(from: rendered)
                        let sb = AudenImageCache.makePlayerSoftBlur(from: rendered)
                        let am = AudenImageCache.makeAppleMusicBackdrop(from: rendered)
                        let om = AudenImageCache.makeOpticalMidBlur(from: rendered)
                        let od = AudenImageCache.makeOpticalDeepBlur(from: rendered)
                        return (s, b, sb, am, om, od)
                    }.value
                    guard !Task.isCancelled, self.activeSourceToken == cacheKey else { return }
                    if let s = computed.0 {
                        ArtworkSeedCache.shared.store(s, for: cacheKey)
                        self.seed = s
                    }
                    self.blurCache.setObject(computed.1, forKey: nsKey)
                    self.blurredImage = computed.1
                    self.softBlurCache.setObject(computed.2, forKey: nsKey)
                    self.softBlurImage = computed.2
                    self.appleMusicCache.setObject(computed.3, forKey: nsKey)
                    self.appleMusicBackdropImage = computed.3
                    self.opticalMidCache.setObject(computed.4, forKey: nsKey)
                    self.opticalMidBlurImage = computed.4
                    self.opticalDeepCache.setObject(computed.5, forKey: nsKey)
                    self.opticalDeepBlurImage = computed.5
                }
            }
        case .asset(let name):
            let cacheKey = "asset:\(name)"
            let nsKey = cacheKey as NSString
            activeSourceToken = cacheKey
            let loaded = UIImage(named: name)
            image = loaded
            let cachedSeed = ArtworkSeedCache.shared.seed(for: cacheKey)
            if let cachedSeed { seed = cachedSeed }
            let cachedBlur = blurCache.object(forKey: nsKey)
            let cachedSoft = softBlurCache.object(forKey: nsKey)
            let cachedAM = appleMusicCache.object(forKey: nsKey)
            let cachedOM = opticalMidCache.object(forKey: nsKey)
            let cachedOD = opticalDeepCache.object(forKey: nsKey)
            if let cachedBlur { blurredImage = cachedBlur }
            if let cachedSoft { softBlurImage = cachedSoft }
            if let cachedAM { appleMusicBackdropImage = cachedAM }
            if let cachedOM { opticalMidBlurImage = cachedOM }
            if let cachedOD { opticalDeepBlurImage = cachedOD }
            guard let loaded else {
                blurredImage = nil
                softBlurImage = nil
                appleMusicBackdropImage = nil
                opticalMidBlurImage = nil
                opticalDeepBlurImage = nil
                seed = nil
                return
            }
            if cachedSeed == nil || cachedBlur == nil || cachedSoft == nil || cachedAM == nil || cachedOM == nil || cachedOD == nil {
                activeTask = Task {
                    let computed = await Task.detached(priority: .userInitiated) { () -> (ArtworkSeed?, UIImage, UIImage, UIImage, UIImage, UIImage) in
                        let s = cachedSeed ?? loaded.cgImage.flatMap { ArtworkColorMath.extractSeed(from: $0) }
                        let b = AudenImageCache.makeBlurredBackdrop(from: loaded)
                        let sb = AudenImageCache.makePlayerSoftBlur(from: loaded)
                        let am = AudenImageCache.makeAppleMusicBackdrop(from: loaded)
                        let om = AudenImageCache.makeOpticalMidBlur(from: loaded)
                        let od = AudenImageCache.makeOpticalDeepBlur(from: loaded)
                        return (s, b, sb, am, om, od)
                    }.value
                    guard !Task.isCancelled, self.activeSourceToken == cacheKey else { return }
                    if let s = computed.0 {
                        ArtworkSeedCache.shared.store(s, for: cacheKey)
                        self.seed = s
                    }
                    self.blurCache.setObject(computed.1, forKey: nsKey)
                    self.blurredImage = computed.1
                    self.softBlurCache.setObject(computed.2, forKey: nsKey)
                    self.softBlurImage = computed.2
                    self.appleMusicCache.setObject(computed.3, forKey: nsKey)
                    self.appleMusicBackdropImage = computed.3
                    self.opticalMidCache.setObject(computed.4, forKey: nsKey)
                    self.opticalMidBlurImage = computed.4
                    self.opticalDeepCache.setObject(computed.5, forKey: nsKey)
                    self.opticalDeepBlurImage = computed.5
                }
            }
        case .remote(let url):
            let cacheKey = url.absoluteString
            let nsKey = cacheKey as NSString
            activeSourceToken = cacheKey
            let cachedSeed = ArtworkSeedCache.shared.seed(for: cacheKey)
            if let cachedSeed { seed = cachedSeed }

            let cachedMemImage = AudenImageCache.shared.cachedImage(for: url, targetPx: Song.cardArtPx)
            if let cachedMemImage {
                self.image = cachedMemImage
            }
            let cachedBlur = blurCache.object(forKey: nsKey)
            let cachedSoft = softBlurCache.object(forKey: nsKey)
            let cachedAM = appleMusicCache.object(forKey: nsKey)
            let cachedOM = opticalMidCache.object(forKey: nsKey)
            let cachedOD = opticalDeepCache.object(forKey: nsKey)
            if let cachedBlur {
                self.blurredImage = cachedBlur
            }
            if let cachedSoft {
                self.softBlurImage = cachedSoft
            }
            if let cachedAM {
                self.appleMusicBackdropImage = cachedAM
            }
            if let cachedOM {
                self.opticalMidBlurImage = cachedOM
            }
            if let cachedOD {
                self.opticalDeepBlurImage = cachedOD
            }
            if cachedMemImage != nil && cachedBlur != nil && cachedSoft != nil && cachedAM != nil && cachedOM != nil && cachedOD != nil && cachedSeed != nil {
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
                let computed = await Task.detached(priority: .userInitiated) { () -> (ArtworkSeed?, UIImage, UIImage, UIImage, UIImage, UIImage) in
                    let s = cachedSeed ?? downloaded.cgImage.flatMap { ArtworkColorMath.extractSeed(from: $0) }
                    let b = AudenImageCache.makeBlurredBackdrop(from: downloaded)
                    let sb = AudenImageCache.makePlayerSoftBlur(from: downloaded)
                    let am = AudenImageCache.makeAppleMusicBackdrop(from: downloaded)
                    let om = AudenImageCache.makeOpticalMidBlur(from: downloaded)
                    let od = AudenImageCache.makeOpticalDeepBlur(from: downloaded)
                    return (s, b, sb, am, om, od)
                }.value
                guard !Task.isCancelled, self.activeSourceToken == cacheKey else { return }
                if let s = computed.0 {
                    ArtworkSeedCache.shared.store(s, for: cacheKey)
                    self.seed = s
                }
                self.blurCache.setObject(computed.1, forKey: nsKey)
                self.blurredImage = computed.1
                self.softBlurCache.setObject(computed.2, forKey: nsKey)
                self.softBlurImage = computed.2
                self.appleMusicCache.setObject(computed.3, forKey: nsKey)
                self.appleMusicBackdropImage = computed.3
                self.opticalMidCache.setObject(computed.4, forKey: nsKey)
                self.opticalMidBlurImage = computed.4
                self.opticalDeepCache.setObject(computed.5, forKey: nsKey)
                self.opticalDeepBlurImage = computed.5
            }
        }
    }

    public func palette(isDark: Bool, fallbackAccent: Color) -> ArtworkPalette {
        seed?.toPalette(isDark: isDark) ?? ArtworkPalette.fallback(isDark: isDark, accent: fallbackAccent)
    }
}

public enum BackdropPresentationMode: Equatable, Sendable {
    case fullBleedPlayer
    case squarePlayer
    case lyricsFluid
}

/// Full-cover backdrop supporting distinct Apple Music player matte (`fullBleedPlayer`, `IMG_1501`),
/// deep sculpted fluid lyrics blur (`lyricsFluid`, `IMG_1502`), progressive optical cover blur (`photo-2.jpg`),
/// and classic blurred backdrop (`style == .classic`).
@MainActor
public struct FullCoverBlurredBackdrop: View {
    public let image: UIImage?
    public let blurredImage: UIImage?
    public let appleMusicImage: UIImage?
    public let opticalMidImage: UIImage?
    public let opticalDeepImage: UIImage?
    public let palette: ArtworkPalette
    public let seed: ArtworkSeed?
    public let topBandLuminance: Double?
    public let isDark: Bool
    public let reduceAnimation: Bool
    public let isPlaying: Bool
    public let style: PlayerBackdropStyle
    public let reactive: Bool
    public let trackId: String?
    public let player: AudioPlayerEngine?
    public let mode: BackdropPresentationMode

    public init(
        image: UIImage?,
        blurredImage: UIImage? = nil,
        appleMusicImage: UIImage? = nil,
        opticalMidImage: UIImage? = nil,
        opticalDeepImage: UIImage? = nil,
        palette: ArtworkPalette,
        seed: ArtworkSeed? = nil,
        topBandLuminance: Double?,
        isDark: Bool,
        reduceAnimation: Bool,
        isPlaying: Bool = true,
        style: PlayerBackdropStyle = .appleMusic,
        reactive: Bool = false,
        trackId: String? = nil,
        player: AudioPlayerEngine? = nil,
        mode: BackdropPresentationMode = .squarePlayer
    ) {
        self.image = image
        self.blurredImage = blurredImage
        self.appleMusicImage = appleMusicImage
        self.opticalMidImage = opticalMidImage
        self.opticalDeepImage = opticalDeepImage
        self.palette = palette
        self.seed = seed
        self.topBandLuminance = topBandLuminance
        self.isDark = isDark
        self.reduceAnimation = reduceAnimation
        self.isPlaying = isPlaying
        self.style = style
        self.reactive = reactive
        self.trackId = trackId
        self.player = player
        self.mode = mode
    }

    public var body: some View {
        Group {
            switch style {
            case .appleMusic:
                appleMusicBackdropLayer
            case .blurredArtwork:
                blurredArtworkBackdropLayer
            case .classic:
                classicBackdropLayer
            }
        }
        .ignoresSafeArea()
        .animation(reduceAnimation ? nil : .easeInOut(duration: 0.56), value: palette)
        .animation(reduceAnimation ? nil : .easeInOut(duration: 0.72), value: trackId)
        .animation(reduceAnimation ? nil : .easeInOut(duration: 0.42), value: style)
        .animation(reduceAnimation ? nil : .spring(response: 0.54, dampingFraction: 0.88), value: mode)
    }

    private var resolvedCloudColors: [Color] {
        if let seed {
            return seed.appleMusicCloudColors(isDark: isDark)
        }
        return [
            palette.background,
            palette.wash,
            palette.accent,
            palette.elevated,
            palette.wash,
            palette.accent
        ]
    }

    private var resolvedMatteColors: (upper: Color, lower: Color) {
        if let seed {
            return seed.playerMatteColors(isDark: isDark)
        }
        return (palette.wash, palette.background)
    }

    @ViewBuilder
    private var appleMusicBackdropLayer: some View {
        let clouds = resolvedCloudColors
        let activeImage = appleMusicImage ?? blurredImage
        let isReactivePlaying = reactive && isPlaying && !reduceAnimation
        let fpsInterval = isReactivePlaying ? (1.0 / 30.0) : (1.0 / 20.0)

        ZStack {
            if mode == .fullBleedPlayer {
                fullBleedMatteBackdrop(activeImage: activeImage, fpsInterval: fpsInterval, isReactivePlaying: isReactivePlaying)
                    .transition(.opacity)
            } else {
                sculptedFluidBackdrop(
                    clouds: clouds,
                    activeImage: activeImage,
                    fpsInterval: fpsInterval,
                    isReactivePlaying: isReactivePlaying,
                    intensity: mode == .lyricsFluid ? 1.0 : 0.80
                )
                .transition(.opacity)
            }

            // Anti-banding OLED micro-grain overlay
            Image(uiImage: AudenImageCache.antiBandingGrainImage)
                .resizable(resizingMode: .tile)
                .opacity(0.024)
                .blendMode(.overlay)
                .allowsHitTesting(false)

            // Adaptive top contrast scrim solely behind Dynamic Island / status bar
            LinearGradient(
                colors: [
                    (isDark ? Color.black : Color.white)
                        .opacity(ArtworkColorMath.topBandScrimAlpha(artworkLuminance: topBandLuminance) * (isDark ? 0.36 : 0.20)),
                    .clear
                ],
                startPoint: .top,
                endPoint: UnitPoint(x: 0.5, y: 0.28)
            )
        }
    }

    /// Type A (`IMG_1501`): calm velvety matte lower controls surface paired with full-bleed sharp hero art.
    @ViewBuilder
    private func fullBleedMatteBackdrop(
        activeImage: UIImage?,
        fpsInterval: TimeInterval,
        isReactivePlaying: Bool
    ) -> some View {
        let matte = resolvedMatteColors
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: matte.upper, location: 0.0),
                    .init(color: matte.upper, location: 0.52),
                    .init(color: matte.lower, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            if let underlay = blurredImage ?? activeImage ?? image {
                TimelineView(.animation(minimumInterval: fpsInterval, paused: reduceAnimation || !isPlaying)) { ctx in
                    let t = reduceAnimation ? 0.0 : ctx.date.timeIntervalSinceReferenceDate * 0.14
                    let snap: AudioEnergySnapshot = isReactivePlaying
                        ? AudioReactivityMonitor.shared.sample(
                            videoId: trackId,
                            atSeconds: (player ?? AudioPlayerEngine.shared).livePositionSeconds(),
                            isPlaying: true,
                            enabled: true
                        )
                        : .idle
                    let breathScale = CGFloat(1.36 + 0.04 * sin(t) + Double(snap.bass * 0.05))
                    GeometryReader { proxy in
                        Image(uiImage: underlay)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .frame(width: proxy.size.width * breathScale, height: proxy.size.height * breathScale)
                            .position(
                                x: proxy.size.width / 2 + CGFloat(sin(t * 0.7) * 14.0),
                                y: proxy.size.height / 2 + CGFloat(cos(t * 0.6) * 14.0)
                            )
                            .blur(radius: image === underlay ? 36 : 0, opaque: true)
                            .saturation(isDark ? 1.05 : 1.02)
                            .opacity((isDark ? 0.30 : 0.22) + Double(snap.energy) * 0.06)
                    }
                    .clipped()
                }
            }
        }
    }

    /// Type B (`IMG_1502`): deep sculpted creamy diagonal blur ribbons directly from artwork + `.softLight` mesh.
    @ViewBuilder
    private func sculptedFluidBackdrop(
        clouds: [Color],
        activeImage: UIImage?,
        fpsInterval: TimeInterval,
        isReactivePlaying: Bool,
        intensity: Double
    ) -> some View {
        ZStack {
            clouds[0]

            TimelineView(.animation(minimumInterval: fpsInterval, paused: reduceAnimation || !isPlaying)) { ctx in
                let t = reduceAnimation ? 0.0 : ctx.date.timeIntervalSinceReferenceDate * 0.22
                let snap: AudioEnergySnapshot = isReactivePlaying
                    ? AudioReactivityMonitor.shared.sample(
                        videoId: trackId,
                        atSeconds: (player ?? AudioPlayerEngine.shared).livePositionSeconds(),
                        isPlaying: true,
                        enabled: true
                    )
                    : .idle
                appleMusicFluidField(
                    activeImage: activeImage,
                    clouds: clouds,
                    time: t,
                    snap: snap,
                    intensity: intensity
                )
            }

            // Soft vignette keeping warm diagonal ridges sculpted cleanly from top to bottom
            LinearGradient(
                stops: [
                    .init(color: clouds[0].opacity(isDark ? 0.05 : 0.10), location: 0.0),
                    .init(color: clouds[0].opacity(isDark ? 0.12 : 0.18), location: 0.55),
                    .init(color: clouds[0].opacity(isDark ? 0.26 : 0.34), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    @ViewBuilder
    private func appleMusicFluidField(
        activeImage: UIImage?,
        clouds: [Color],
        time: TimeInterval,
        snap: AudioEnergySnapshot,
        intensity: Double = 1.0
    ) -> some View {
        ZStack {
            if let activeImage {
                appleMusicPainterlyCoverLayers(image: activeImage, t: time, snap: snap, intensity: intensity)
            } else if let image {
                GeometryReader { proxy in
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width * 1.95, height: proxy.size.height * 1.95)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                        .blur(radius: 42, opaque: true)
                        .saturation(isDark ? 1.24 : 1.12)
                        .opacity(isDark ? 0.86 * intensity : 0.50 * intensity)
                }
                .clipped()
            }

            if #available(iOS 18, *) {
                appleMusicMeshLayer(clouds: clouds, t: time * 1.35, snap: snap)
                    .blendMode(.softLight)
                    .opacity(0.62 * intensity)
            } else {
                appleMusicRadialFallback(clouds: clouds, t: time * 1.28, snap: snap)
                    .blendMode(.softLight)
                    .opacity(0.64 * intensity)
            }
        }
    }

    @ViewBuilder
    private func appleMusicPainterlyCoverLayers(
        image: UIImage,
        t: TimeInterval,
        snap: AudioEnergySnapshot,
        intensity: Double
    ) -> some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let bassScale = CGFloat(snap.bass * 0.12)
            let beatScale = CGFloat(snap.beatPulse * 0.10)

            // Layer 1: huge creamy zoomed artwork fold forming warm/dark diagonal ridges (IMG_1502)
            let s1 = CGFloat(2.08 + 0.10 * sin(t * 0.45)) + bassScale
            let dx1 = CGFloat(sin(t * 0.62) * w * 0.16)
            let dy1 = CGFloat(cos(t * 0.51) * h * 0.10)
            let rot1 = Angle.degrees(reduceAnimation ? -14.0 : (-14.0 + sin(t * 0.29) * 20.0))

            // Layer 2: counter-rotated deep cross-fold adding lush tonal depth
            let s2 = CGFloat(2.38 + 0.11 * cos(t * 0.39)) + beatScale
            let dx2 = CGFloat(cos(t * 0.53 + 1.2) * w * 0.18)
            let dy2 = CGFloat(sin(t * 0.43 + 0.6) * h * 0.12)
            let rot2 = Angle.degrees(reduceAnimation ? 118.0 : (118.0 + cos(t * 0.24) * 22.0))

            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: w * s1, height: h * s1)
                    .rotationEffect(rot1)
                    .position(x: w / 2 + dx1, y: h / 2 + dy1)
                    .saturation(isDark ? 1.24 : 1.14)
                    .contrast(isDark ? 1.12 : 1.04)
                    .opacity((isDark ? 0.90 : 0.52) * intensity)

                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: w * s2, height: h * s2)
                    .rotationEffect(rot2)
                    .position(x: w / 2 + dx2, y: h / 2 + dy2)
                    .saturation(isDark ? 1.32 : 1.18)
                    .blendMode(.softLight)
                    .opacity(((isDark ? 0.44 : 0.34) + Double(snap.energy) * 0.22) * intensity)
            }
        }
        .clipped()
        .animation(reduceAnimation ? nil : .easeInOut(duration: 0.72), value: image)
    }

    @available(iOS 18, *)
    @ViewBuilder
    private func appleMusicMeshLayer(clouds: [Color], t: TimeInterval, snap: AudioEnergySnapshot) -> some View {
        let orbit = 0.16 + Double(snap.bass * 0.065 + snap.beatPulse * 0.045)
        let ax = Float(sin(t) * orbit)
        let ay = Float(cos(t * 0.83) * orbit)
        let bx = Float(cos(t * 0.71) * orbit)
        let by = Float(sin(t * 1.13) * orbit)
        let cx = Float(sin(t * 0.63 + 1.4) * orbit)
        let cy = Float(cos(t * 0.91 + 0.8) * orbit)
        let dx = Float(cos(t * 0.87 + 2.1) * orbit)
        let dy = Float(sin(t * 0.73 + 1.9) * orbit)
        let edgeBreath = Float(sin(t * 0.55) * (0.04 + Double(snap.mid) * 0.05))

        MeshGradient(
            width: 4,
            height: 4,
            points: [
                [0.0, 0.0], [max(0.1, min(0.55, 0.33 + edgeBreath)), 0.0], [max(0.45, min(0.9, 0.67 - edgeBreath)), 0.0], [1.0, 0.0],
                [0.0, 0.33], [0.34 + ax, 0.34 + ay], [0.66 + bx, 0.33 + by], [1.0, 0.33],
                [0.0, 0.67], [0.33 + cx, 0.66 + cy], [0.67 + dx, 0.67 + dy], [1.0, 0.67],
                [0.0, 1.0], [0.33, 1.0], [0.67, 1.0], [1.0, 1.0]
            ],
            colors: [
                clouds[1], clouds[2], clouds[5], clouds[1],
                clouds[3], clouds[5], clouds[1], clouds[2],
                clouds[0], clouds[2], clouds[4], clouds[3],
                clouds[0], clouds[3], clouds[0], clouds[4]
            ]
        )
        .saturation(1.0 + Double(snap.beatPulse * 0.18))
        .brightness(isDark ? Double(snap.beatPulse * 0.035) : 0.0)
        .opacity((isDark ? 0.76 : 0.54) + Double(snap.energy * 0.16))
    }

    @ViewBuilder
    private func appleMusicRadialFallback(clouds: [Color], t: TimeInterval, snap: AudioEnergySnapshot) -> some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let rScale = CGFloat(1.0 + snap.bass * 0.14 + snap.beatPulse * 0.12)
            ZStack {
                RadialGradient(
                    colors: [clouds[1].opacity(0.84), .clear],
                    center: UnitPoint(x: 0.25 + 0.18 * sin(t), y: 0.22 + 0.14 * cos(t * 0.8)),
                    startRadius: 12,
                    endRadius: w * 0.88 * rScale
                )
                RadialGradient(
                    colors: [clouds[5].opacity(0.74), .clear],
                    center: UnitPoint(x: 0.78 + 0.16 * cos(t * 0.7), y: 0.34 + 0.16 * sin(t * 0.9)),
                    startRadius: 12,
                    endRadius: w * 0.84 * rScale
                )
                RadialGradient(
                    colors: [clouds[2].opacity(0.72), .clear],
                    center: UnitPoint(x: 0.30 + 0.18 * cos(t * 0.6), y: 0.70 + 0.14 * sin(t * 0.75)),
                    startRadius: 10,
                    endRadius: max(w, h) * 0.58 * rScale
                )
                RadialGradient(
                    colors: [clouds[4].opacity(0.68), .clear],
                    center: UnitPoint(x: 0.72 + 0.16 * sin(t * 0.85), y: 0.78 + 0.12 * cos(t * 0.65)),
                    startRadius: 10,
                    endRadius: max(w, h) * 0.54 * rScale
                )
                RadialGradient(
                    colors: [clouds[3].opacity(0.50 + Double(snap.mid) * 0.20), .clear],
                    center: UnitPoint(x: 0.50 + 0.14 * sin(t * 0.5), y: 0.48 + 0.12 * cos(t * 0.55)),
                    startRadius: 8,
                    endRadius: w * 0.74 * rScale
                )
            }
        }
        .saturation(1.0 + Double(snap.beatPulse * 0.18))
        .opacity((isDark ? 0.76 : 0.56) + Double(snap.energy * 0.14))
    }

    /// Pre-baked optical artwork blur aligned 1:1 with the cover (zero live SwiftUI `.blur()`, matches `photo-2.jpg`).
    @ViewBuilder
    private var blurredArtworkBackdropLayer: some View {
        let deepSource = opticalDeepImage ?? blurredImage ?? image
        let midSource = opticalMidImage ?? image

        ZStack {
            palette.background

            if let deepSource {
                GeometryReader { proxy in
                    let w = proxy.size.width
                    let h = proxy.size.height

                    if mode == .fullBleedPlayer {
                        Image(uiImage: deepSource)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .frame(width: w, height: h, alignment: .top)
                            .clipped()
                    } else {
                        ZStack {
                            Image(uiImage: deepSource)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fill)
                                .frame(width: w, height: h, alignment: .center)
                                .clipped()

                            if let midSource {
                                Image(uiImage: midSource)
                                    .resizable()
                                    .interpolation(.high)
                                    .aspectRatio(contentMode: .fill)
                                    .frame(width: w, height: h, alignment: .center)
                                    .clipped()
                                    .mask(
                                        LinearGradient(
                                            stops: [
                                                .init(color: .clear, location: 0.0),
                                                .init(color: .white.opacity(0.45), location: 0.16),
                                                .init(color: .white.opacity(0.42), location: 0.56),
                                                .init(color: .clear, location: 0.88)
                                            ],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                            }
                        }
                    }
                }
                .id("optical-art-\(trackId ?? "none")-\(mode)")
                .transition(.opacity)
            }

            if mode == .fullBleedPlayer {
                LinearGradient(
                    stops: [
                        .init(color: Color.clear, location: 0.0),
                        .init(color: Color.clear, location: 0.46),
                        .init(color: Color.black.opacity(0.32), location: 0.68),
                        .init(color: Color.black.opacity(0.54), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                Color.black.opacity(mode == .lyricsFluid ? 0.32 : 0.24)
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(isDark ? 0.20 : 0.06), location: 0.0),
                        .init(color: .clear, location: 0.28),
                        .init(color: .clear, location: 0.66),
                        .init(color: Color.black.opacity(mode == .lyricsFluid ? 0.40 : 0.46), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

            Image(uiImage: AudenImageCache.antiBandingGrainImage)
                .resizable(resizingMode: .tile)
                .opacity(0.028)
                .blendMode(.overlay)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var classicBackdropLayer: some View {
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
    }
}
