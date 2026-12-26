// SPDX-License-Identifier: GPL-3.0-or-later
// Glorious Apple-style AutoMix visual choreography:
// - Organic outgoing/incoming artwork color extraction with subtle midpoint prismatic bloom
// - GPU Canvas silk-glass refractive light ribbons + beat-locked bokeh aura
// - Cinematic 3D spatial dual-artwork cross-morph with diagonal specular sheen sweep
// - Liquid Glass AutoMix capsule banner with harmonic twin-orb figure-8 emblem

import SwiftUI

// MARK: - Shared Artwork Seed Loader Helper

@MainActor
private func loadTrackAccentColor(for song: Song, fallback: Color) async -> Color {
    guard let urlStr = song.artworkAt(Song.cardArtPx) ?? song.thumbnailUrl,
          let url = URL(string: urlStr) else {
        return fallback
    }
    let key = url.absoluteString
    if let cachedSeed = ArtworkSeedCache.shared.seed(for: key) {
        return cachedSeed.toPalette(isDark: true).accent
    }
    guard let image = await AudenImageCache.shared.image(for: url, targetPx: Song.cardArtPx) else {
        return fallback
    }
    let seed = await Task.detached(priority: .utility) {
        image.cgImage.flatMap { ArtworkColorMath.extractSeed(from: $0) }
    }.value
    guard let seed else { return fallback }
    ArtworkSeedCache.shared.store(seed, for: key)
    return seed.toPalette(isDark: true).accent
}

// MARK: - Dual-Artwork 3D Spatial Morph & Liquid Light Ribbon Stage

public struct AutomixArtworkMorphView: View {
    @ObservedObject var player: AudioPlayerEngine
    let state: AutomixVisualState
    let targetRect: CGRect
    let cornerRadius: CGFloat
    let isFullBleed: Bool
    let accent: Color
    var reduceMotion: Bool = false

    @State private var progress: Double = 0
    @State private var outgoingTint: Color?
    @State private var incomingTint: Color?

    public init(
        player: AudioPlayerEngine,
        state: AutomixVisualState,
        targetRect: CGRect,
        cornerRadius: CGFloat,
        isFullBleed: Bool,
        accent: Color,
        reduceMotion: Bool = false
    ) {
        self.player = player
        self.state = state
        self.targetRect = targetRect
        self.cornerRadius = cornerRadius
        self.isFullBleed = isFullBleed
        self.accent = accent
        self.reduceMotion = reduceMotion
    }

    private var outColor: Color { outgoingTint ?? accent }
    private var inColor: Color { incomingTint ?? Color(rgb: 0x64D2FF) }

    public var body: some View {
        let p = CGFloat(min(1, max(0, progress)))
        // Smooth optical cubic ease-in-out curve
        let eased = p < 0.5
            ? 4.0 * p * p * p
            : 1.0 - pow(-2.0 * p + 2.0, 3.0) / 2.0
        let auraStrength = sin(Double(p) * .pi)
        let prismBloom = pow(max(0.0, auraStrength), 1.4)

        // Spatial depth handoff
        let outOpacity = Double(max(0, min(1, 1.0 - (eased - 0.16) / 0.58)))
        let inOpacity = Double(max(0, min(1, (eased - 0.12) / 0.56)))

        let outScale: CGFloat = reduceMotion ? 1.0 : (1.0 - eased * 0.10)
        // Incoming cover blooms gracefully to 1.022 right past midpoint then settles to 1.0
        let bloomBoost: CGFloat = (!reduceMotion && p > 0.48)
            ? sin(CGFloat((Double(p) - 0.48) / 0.52) * .pi) * 0.022
            : 0
        let inScale: CGFloat = reduceMotion ? 1.0 : (0.85 + eased * 0.15 + bloomBoost)
        let outOffsetX: CGFloat = (reduceMotion || isFullBleed) ? 0 : (-eased * 44.0)
        let inOffsetX: CGFloat = (reduceMotion || isFullBleed) ? 0 : ((1.0 - eased) * 52.0)
        let outOffsetY: CGFloat = (reduceMotion || isFullBleed) ? 0 : (eased * 8.0)
        let inOffsetY: CGFloat = (reduceMotion || isFullBleed) ? 0 : ((1.0 - eased) * 14.0)
        let outBlur: CGFloat = reduceMotion ? 0 : eased * 7.0
        let inBlur: CGFloat = reduceMotion ? 0 : max(0, (1.0 - eased * 1.28) * 9.0)

        // Diagonal crystalline sheen sweeping across the cover face around midpoint
        let sweepPhase = max(0, min(1, (p - 0.28) / 0.44))
        let sweepVisible = !reduceMotion && p >= 0.28 && p <= 0.72
        let ringPhase = max(0, min(1, (p - 0.34) / 0.42))
        let ringOpacity = (!reduceMotion && p >= 0.34 && p <= 0.76) ? sin(Double(ringPhase) * .pi) : 0.0

        let width = max(1, targetRect.width)
        let height = max(1, targetRect.height)

        let effectiveBpm: Double = {
            if let b = state.incomingBpm, state.didHandoff, b >= 40, b <= 240 { return b }
            if let b = state.outgoingBpm, b >= 40, b <= 240 { return b }
            return 120.0
        }()

        ZStack {
            if !reduceMotion {
                // GPU Canvas silk-glass refractive ribbons + beat-locked bokeh aura
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { ctx in
                    let time = ctx.date.timeIntervalSinceReferenceDate
                    let beatFreq = state.beatAligned ? (effectiveBpm / 60.0) : 1.0
                    let beatPulse = state.beatAligned
                        ? CGFloat(0.5 + 0.5 * pow(max(0, sin(time * beatFreq * .pi)), 2.0))
                        : CGFloat(0.45)

                    Canvas { gc, size in
                        let cx = size.width * 0.5
                        let cy = size.height * 0.5
                        let minDim = min(width, height)

                        // Soft background depth-of-field bokeh orbs blending outgoing -> prism -> incoming
                        let orbSpecs: [(CGFloat, CGFloat, CGFloat, Color, Double)] = [
                            (cos(time * 0.9 + Double(p) * 3.0) * width * 0.34,
                             sin(time * 0.75) * height * 0.28,
                             minDim * (0.48 + beatPulse * 0.08),
                             outColor,
                             0.42 * (1.0 - Double(eased) * 0.45) * auraStrength),
                            (cos(time * 0.8 + .pi + Double(p) * 2.8) * width * 0.34,
                             sin(time * 0.7 + 1.4) * height * 0.26,
                             minDim * (0.50 + beatPulse * 0.09),
                             inColor,
                             0.46 * (0.35 + Double(eased) * 0.65) * auraStrength),
                            (sin(time * 1.15) * width * 0.16,
                             cos(time * 1.05) * height * 0.18,
                             minDim * (0.42 + beatPulse * 0.11),
                             Color(rgb: 0xBF5AF2),
                             0.34 * prismBloom)
                        ]

                        for (ox, oy, rad, color, alpha) in orbSpecs where alpha > 0.01 {
                            let center = CGPoint(x: cx + ox, y: cy + oy)
                            let grad = Gradient(colors: [
                                color.opacity(alpha),
                                color.opacity(alpha * 0.38),
                                .clear
                            ])
                            gc.fill(
                                Path(ellipseIn: CGRect(x: center.x - rad, y: center.y - rad, width: rad * 2, height: rad * 2)),
                                with: .radialGradient(grad, center: center, startRadius: 0, endRadius: rad)
                            )
                        }

                        // 3 layered silk-glass refractive light ribbons orbiting the cover perimeter
                        if !isFullBleed {
                            let baseRect = CGRect(
                                x: cx - width * 0.5 - 6,
                                y: cy - height * 0.5 - 6,
                                width: width + 12,
                                height: height + 12
                            )
                            let ribbonColors: [Color] = [
                                outColor.opacity(0.68 * auraStrength),
                                Color(rgb: 0xFF375F).opacity(0.54 * prismBloom),
                                Color(rgb: 0xBF5AF2).opacity(0.66 * prismBloom),
                                Color(rgb: 0x64D2FF).opacity(0.72 * auraStrength),
                                inColor.opacity(0.70 * auraStrength),
                                outColor.opacity(0.68 * auraStrength)
                            ]
                            for layer in 0..<3 {
                                let inset = CGFloat(layer) * -6.0
                                let expand = CGFloat(layer) * 4.0 + beatPulse * 3.5
                                let rRect = baseRect.insetBy(dx: inset - expand * 0.5, dy: inset - expand * 0.5)
                                let path = Path(roundedRect: rRect, cornerRadius: cornerRadius + 8 + CGFloat(layer) * 3, style: .continuous)
                                let angle = Angle.degrees(time * (48 + Double(layer) * 18) + Double(p) * 260 + Double(layer) * 55)
                                gc.stroke(
                                    path,
                                    with: .conicGradient(
                                        Gradient(colors: ribbonColors),
                                        center: CGPoint(x: cx, y: cy),
                                        angle: angle
                                    ),
                                    style: StrokeStyle(lineWidth: layer == 0 ? 3.2 : (layer == 1 ? 2.0 : 1.2))
                                )
                            }
                        }
                    }
                    .frame(width: width + 96, height: height + 96)
                    .blur(radius: isFullBleed ? 22 : 12)
                    .allowsHitTesting(false)
                }
            }

            // Outgoing cover gently recesses in 3D space
            RemoteArtworkView(
                urlString: state.outgoingSong.artworkAt(Song.playerArtPx) ?? state.outgoingSong.thumbnailUrl,
                px: Song.playerArtPx,
                cornerRadius: cornerRadius
            )
            .frame(width: width, height: height)
            .mask(coverMask)
            .blur(radius: outBlur)
            .scaleEffect(outScale, anchor: isFullBleed ? .top : .center)
            .offset(x: outOffsetX, y: outOffsetY)
            .rotation3DEffect(
                .degrees(reduceMotion || isFullBleed ? 0 : Double(-eased * 9.0)),
                axis: (x: 0.12, y: 1, z: 0),
                perspective: 0.60
            )
            .opacity(outOpacity)
            .shadow(color: .black.opacity(isFullBleed ? 0 : 0.36 * outOpacity), radius: 22, y: 12)

            // Incoming cover rises gracefully forward and crystallizes at midpoint
            RemoteArtworkView(
                urlString: state.incomingSong.artworkAt(Song.playerArtPx) ?? state.incomingSong.thumbnailUrl,
                px: Song.playerArtPx,
                cornerRadius: cornerRadius
            )
            .frame(width: width, height: height)
            .mask(coverMask)
            .blur(radius: inBlur)
            .scaleEffect(inScale, anchor: isFullBleed ? .top : .center)
            .offset(x: inOffsetX, y: inOffsetY)
            .rotation3DEffect(
                .degrees(reduceMotion || isFullBleed ? 0 : Double((1.0 - eased) * 9.5)),
                axis: (x: -0.08, y: 1, z: 0),
                perspective: 0.60
            )
            .opacity(inOpacity)
            .shadow(color: .black.opacity(isFullBleed ? 0 : 0.42 * inOpacity), radius: 26, y: 14)

            // Crisp razor-fine iridescent specular glass border on square covers
            if !reduceMotion && !isFullBleed {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        AngularGradient(
                            colors: [
                                .white.opacity(0.86),
                                inColor.opacity(0.90),
                                Color(rgb: 0xBF5AF2).opacity(0.88),
                                Color(rgb: 0xFF375F).opacity(0.80),
                                outColor.opacity(0.88),
                                .white.opacity(0.86)
                            ],
                            center: .center,
                            angle: .degrees(Double(p) * 340.0)
                        ),
                        lineWidth: 1.5
                    )
                    .frame(width: width, height: height)
                    .scaleEffect(max(outScale, inScale))
                    .opacity(auraStrength * 0.90)
                    .allowsHitTesting(false)
            }

            // Diagonal crystalline specular glass sheen sweeping across the cover at midpoint
            if sweepVisible {
                let sweepX = (sweepPhase * 2.1 - 1.05) * width
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .white.opacity(0.06), location: 0.34),
                        .init(color: .white.opacity(0.42), location: 0.50),
                        .init(color: Color(rgb: 0x64D2FF).opacity(0.18), location: 0.60),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: width * 0.58, height: height * 1.45)
                .rotationEffect(.degrees(22))
                .offset(x: sweepX)
                .blendMode(.screen)
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .mask(coverMask)
                .opacity(sin(Double(sweepPhase) * .pi) * 0.85)
                .allowsHitTesting(false)
            }

            // Soft expanding crystalline halo ring at beat-matched handoff
            if ringOpacity > 0.01 {
                let ringDiam = min(width, height) * (0.42 + ringPhase * 0.98)
                Circle()
                    .stroke(
                        AngularGradient(
                            colors: [.white.opacity(0.88), inColor.opacity(0.68), Color(rgb: 0xBF5AF2).opacity(0.64), .white.opacity(0.88)],
                            center: .center
                        ),
                        lineWidth: max(1.2, 6.0 * (1.0 - ringPhase))
                    )
                    .frame(width: ringDiam, height: ringDiam)
                    .blur(radius: 2.0 + ringPhase * 4.0)
                    .opacity(ringOpacity * 0.62)
                    .allowsHitTesting(false)
            }
        }
        .position(x: targetRect.midX, y: targetRect.midY)
        .allowsHitTesting(false)
        .onAppear {
            progress = player.automixProgressSubject.value
        }
        .onReceive(player.automixProgressSubject) { value in
            progress = value
        }
        .task(id: "\(state.outgoingSong.videoId)-\(state.incomingSong.videoId)") {
            async let outC = loadTrackAccentColor(for: state.outgoingSong, fallback: accent)
            async let inC = loadTrackAccentColor(for: state.incomingSong, fallback: Color(rgb: 0x64D2FF))
            let (resolvedOut, resolvedIn) = await (outC, inC)
            if !Task.isCancelled {
                outgoingTint = resolvedOut
                incomingTint = resolvedIn
            }
        }
    }

    private var coverMask: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: .white, location: 0.0),
                .init(color: .white, location: isFullBleed ? 0.56 : 1.0),
                .init(color: .white.opacity(isFullBleed ? 0.42 : 1.0), location: isFullBleed ? 0.80 : 1.0),
                .init(color: .white.opacity(isFullBleed ? 0.0 : 1.0), location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

// MARK: - Apple Liquid Glass AutoMix Live Capsule Banner

public struct AutomixLiveBannerView: View {
    @ObservedObject var player: AudioPlayerEngine
    let state: AutomixVisualState
    var reduceMotion: Bool = false

    @State private var progress: Double = 0
    @State private var outgoingTint: Color?
    @State private var incomingTint: Color?

    public init(
        player: AudioPlayerEngine,
        state: AutomixVisualState,
        reduceMotion: Bool = false
    ) {
        self.player = player
        self.state = state
        self.reduceMotion = reduceMotion
    }

    private var outColor: Color { outgoingTint ?? Color(rgb: 0xFF375F) }
    private var inColor: Color { incomingTint ?? Color(rgb: 0x64D2FF) }

    private var activeBpmLabel: String? {
        guard state.beatAligned else { return nil }
        let bpm = state.didHandoff ? (state.incomingBpm ?? state.outgoingBpm) : (state.outgoingBpm ?? state.incomingBpm)
        guard let bpm, bpm >= 40, bpm <= 240 else { return nil }
        return "\(Int(bpm.rounded())) BPM"
    }

    public var body: some View {
        let p = min(1.0, max(0.0, progress))

        HStack(spacing: 10) {
            // Twin-orb figure-8 harmonic blend emblem
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { ctx in
                let t = reduceMotion ? (p * .pi * 2.0) : (ctx.date.timeIntervalSinceReferenceDate * 2.8)
                let x = 4.6 * sin(t)
                let y = 2.6 * sin(t * 2.0)
                ZStack {
                    Circle()
                        .fill(outColor.opacity(0.92))
                        .frame(width: 9, height: 9)
                        .shadow(color: outColor.opacity(0.75), radius: 5)
                        .offset(x: x, y: y)
                    Circle()
                        .fill(inColor.opacity(0.95))
                        .frame(width: 9, height: 9)
                        .shadow(color: inColor.opacity(0.78), radius: 5)
                        .offset(x: -x, y: -y)
                }
                .frame(width: 22, height: 16)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("AutoMix")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [
                                    .white,
                                    .white.opacity(0.96),
                                    inColor.opacity(0.90),
                                    .white
                                ],
                                startPoint: UnitPoint(x: max(-0.5, p * 1.6 - 0.5), y: 0),
                                endPoint: UnitPoint(x: min(1.5, p * 1.6 + 0.3), y: 1)
                            )
                        )

                    if let bpm = activeBpmLabel {
                        Text(bpm)
                            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.92))
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Color.white.opacity(0.16), in: Capsule())
                    }
                }

                Text(state.didHandoff ? "Ahora · \(state.incomingSong.title)" : "Mezclando con \(state.incomingSong.title)")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)
                    .id(state.didHandoff)
                    .transition(.opacity)
            }

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .audenGlass(
            in: Capsule(),
            solidFill: Color.black.opacity(0.50),
            edgeWidth: 0.9,
            edgeOpacity: 0.30
        )
        .overlay(alignment: .bottom) {
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.12))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [outColor, Color(rgb: 0xBF5AF2), inColor],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(6, w * CGFloat(p)))
                        .shadow(color: inColor.opacity(0.55), radius: 4)
                }
            }
            .frame(height: 2)
            .padding(.horizontal, 18)
            .padding(.bottom, 1)
        }
        .overlay(
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [outColor.opacity(0.52), Color.white.opacity(0.26), inColor.opacity(0.56)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )
                .allowsHitTesting(false)
        )
        .shadow(color: Color(rgb: 0xBF5AF2).opacity(0.24), radius: 14, y: 6)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: state.didHandoff)
        .onAppear {
            progress = player.automixProgressSubject.value
        }
        .onReceive(player.automixProgressSubject) { value in
            progress = value
        }
        .task(id: "\(state.outgoingSong.videoId)-\(state.incomingSong.videoId)") {
            async let outC = loadTrackAccentColor(for: state.outgoingSong, fallback: Color(rgb: 0xFF375F))
            async let inC = loadTrackAccentColor(for: state.incomingSong, fallback: Color(rgb: 0x64D2FF))
            let (resolvedOut, resolvedIn) = await (outC, inC)
            if !Task.isCancelled {
                outgoingTint = resolvedOut
                incomingTint = resolvedIn
            }
        }
    }
}
