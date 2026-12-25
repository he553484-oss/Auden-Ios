// SPDX-License-Identifier: GPL-3.0-or-later
// Beautiful AutoMix visual choreography: prismatic liquid aura, dual-artwork 3D morph,
// beat-matched radial handoff flash, and live glass blending banner.

import SwiftUI

// MARK: - Dual-Artwork 3D Convergence & Prismatic Liquid Aura

public struct AutomixArtworkMorphView: View {
    @ObservedObject var player: AudioPlayerEngine
    let state: AutomixVisualState
    let targetRect: CGRect
    let cornerRadius: CGFloat
    let isFullBleed: Bool
    let accent: Color
    var reduceMotion: Bool = false

    @State private var progress: Double = 0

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

    public var body: some View {
        let p = CGFloat(min(1, max(0, progress)))
        // Smooth S-curve shaping for optical convergence
        let eased = p * p * (3.0 - 2.0 * p)
        // Peak aura envelope around the beat-matched transition (0 -> 1 -> 0)
        let auraStrength = sin(Double(p) * .pi)
        // Crystalline handoff ring blooms sharply right at midpoint t = 0.5
        let ringPhase = max(0, min(1, (p - 0.36) / 0.40))
        let ringOpacity = p >= 0.36 && p <= 0.78 ? sin(Double(ringPhase) * .pi) : 0.0
        let flashOpacity = max(0, 1.0 - abs(Double(p) - 0.50) * 11.0)

        let outOpacity = Double(max(0, min(1, 1.0 - (eased - 0.20) / 0.56)))
        let inOpacity = Double(max(0, min(1, (eased - 0.14) / 0.52)))

        let outScale: CGFloat = reduceMotion ? 1.0 : (1.0 - eased * 0.11)
        let inScale: CGFloat = reduceMotion ? 1.0 : (0.86 + eased * 0.14 + (eased > 0.5 ? (1.0 - eased) * 0.05 : 0))
        let outOffsetX: CGFloat = (reduceMotion || isFullBleed) ? 0 : (-eased * 34.0)
        let inOffsetX: CGFloat = (reduceMotion || isFullBleed) ? 0 : ((1.0 - eased) * 42.0)
        let outBlur: CGFloat = reduceMotion ? 0 : eased * 6.5
        let inBlur: CGFloat = reduceMotion ? 0 : max(0, (1.0 - eased * 1.25) * 8.0)

        let width = max(1, targetRect.width)
        let height = max(1, targetRect.height)

        ZStack {
            if !reduceMotion {
                // Prismatic liquid aura orbiting the artwork frame
                RoundedRectangle(cornerRadius: cornerRadius + 6, style: .continuous)
                    .fill(
                        AngularGradient(
                            colors: [
                                accent.opacity(0.75),
                                Color(rgb: 0xBF5AF2).opacity(0.80),
                                Color(rgb: 0x64D2FF).opacity(0.78),
                                Color(rgb: 0xFF375F).opacity(0.72),
                                accent.opacity(0.75)
                            ],
                            center: .center,
                            angle: .degrees(Double(p) * 320.0)
                        )
                    )
                    .frame(width: width + 18, height: height + 18)
                    .blur(radius: isFullBleed ? 26 : 22)
                    .opacity(auraStrength * 0.62)
                    .scaleEffect(0.98 + CGFloat(auraStrength) * 0.05)
                    .allowsHitTesting(false)
            }

            // Outgoing cover gently recesses
            RemoteArtworkView(
                urlString: state.outgoingSong.artworkAt(Song.playerArtPx) ?? state.outgoingSong.thumbnailUrl,
                px: Song.playerArtPx,
                cornerRadius: cornerRadius
            )
            .frame(width: width, height: height)
            .blur(radius: outBlur)
            .scaleEffect(outScale)
            .offset(x: outOffsetX)
            .rotation3DEffect(.degrees(reduceMotion || isFullBleed ? 0 : Double(-eased * 7.5)), axis: (x: 0, y: 1, z: 0), perspective: 0.62)
            .opacity(outOpacity)
            .shadow(color: .black.opacity(isFullBleed ? 0 : 0.34 * outOpacity), radius: 18, y: 10)

            // Incoming cover glides in and crystallizes at midpoint
            RemoteArtworkView(
                urlString: state.incomingSong.artworkAt(Song.playerArtPx) ?? state.incomingSong.thumbnailUrl,
                px: Song.playerArtPx,
                cornerRadius: cornerRadius
            )
            .frame(width: width, height: height)
            .blur(radius: inBlur)
            .scaleEffect(inScale)
            .offset(x: inOffsetX)
            .rotation3DEffect(.degrees(reduceMotion || isFullBleed ? 0 : Double((1.0 - eased) * 8.0)), axis: (x: 0, y: 1, z: 0), perspective: 0.62)
            .opacity(inOpacity)
            .shadow(color: .black.opacity(isFullBleed ? 0 : 0.38 * inOpacity), radius: 20, y: 12)

            if !reduceMotion {
                // Specular iridescent rim
                if !isFullBleed {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            AngularGradient(
                                colors: [
                                    .white.opacity(0.75),
                                    Color(rgb: 0x64D2FF).opacity(0.85),
                                    Color(rgb: 0xBF5AF2).opacity(0.85),
                                    Color(rgb: 0xFF375F).opacity(0.80),
                                    .white.opacity(0.75)
                                ],
                                center: .center,
                                angle: .degrees(Double(p) * 360.0)
                            ),
                            lineWidth: 2.0
                        )
                        .frame(width: width, height: height)
                        .opacity(auraStrength * 0.85)
                }

                // Soft radial beat-matched handoff ring + specular flash
                if ringOpacity > 0.01 {
                    Circle()
                        .stroke(
                            RadialGradient(
                                colors: [.white.opacity(0.92), Color(rgb: 0x64D2FF).opacity(0.60), .clear],
                                center: .center,
                                startRadius: 0,
                                endRadius: width * 0.65
                            ),
                            lineWidth: max(2, 10 * (1.0 - ringPhase))
                        )
                        .frame(width: width * (0.35 + ringPhase * 1.15), height: width * (0.35 + ringPhase * 1.15))
                        .opacity(ringOpacity * 0.85)
                        .allowsHitTesting(false)
                }

                if flashOpacity > 0.01 {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            RadialGradient(
                                colors: [.white.opacity(0.32), .clear],
                                center: .center,
                                startRadius: 8,
                                endRadius: width * 0.72
                            )
                        )
                        .frame(width: width, height: height)
                        .blendMode(.screen)
                        .opacity(flashOpacity)
                        .allowsHitTesting(false)
                }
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
    }
}

// MARK: - Floating Liquid Glass AutoMix Live Banner

public struct AutomixLiveBannerView: View {
    @ObservedObject var player: AudioPlayerEngine
    let state: AutomixVisualState
    var reduceMotion: Bool = false

    @State private var progress: Double = 0

    public init(
        player: AudioPlayerEngine,
        state: AutomixVisualState,
        reduceMotion: Bool = false
    ) {
        self.player = player
        self.state = state
        self.reduceMotion = reduceMotion
    }

    private var activeBpmLabel: String? {
        let bpm = state.didHandoff ? (state.incomingBpm ?? state.outgoingBpm) : (state.outgoingBpm ?? state.incomingBpm)
        guard let bpm, bpm >= 40, bpm <= 240 else { return nil }
        return "\(Int(bpm.rounded())) BPM"
    }

    public var body: some View {
        let p = min(1.0, max(0.0, progress))
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                // Revolving twin AutoMix orbs
                ZStack {
                    Circle()
                        .fill(Color(rgb: 0xFF375F).opacity(0.85))
                        .frame(width: 9, height: 9)
                        .offset(x: -3.2 * cos(p * .pi * 2.0), y: 2.0 * sin(p * .pi * 2.0))
                    Circle()
                        .fill(Color(rgb: 0x64D2FF).opacity(0.92))
                        .frame(width: 9, height: 9)
                        .offset(x: 3.2 * cos(p * .pi * 2.0), y: -2.0 * sin(p * .pi * 2.0))
                }
                .frame(width: 18, height: 14)

                // 5-bar dual-color animated blend wave
                if !reduceMotion {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { ctx in
                        let t = ctx.date.timeIntervalSinceReferenceDate * 5.2
                        HStack(spacing: 2) {
                            ForEach(0..<5, id: \.self) { idx in
                                let wave = 0.35 + 0.65 * abs(sin(t + Double(idx) * 0.85))
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [Color(rgb: 0x64D2FF), Color(rgb: 0xBF5AF2)],
                                            startPoint: .bottom,
                                            endPoint: .top
                                        )
                                    )
                                    .frame(width: 2.2, height: CGFloat(4.0 + wave * 9.0))
                            }
                        }
                        .frame(height: 14)
                    }
                }

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(state.beatAligned ? "AutoMix · Beat-matched" : "AutoMix")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                        if let bpm = activeBpmLabel {
                            Text(bpm)
                                .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.white.opacity(0.18), in: Capsule())
                        }
                    }

                    Text(state.didHandoff ? "Desde \(state.outgoingSong.title)" : "Mezclando → \(state.incomingSong.title)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.76))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text("\(Int((p * 100).rounded()))%")
                    .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.86))
            }

            // Luminous hairline blend progress bar
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.16))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color(rgb: 0xFF375F), Color(rgb: 0xBF5AF2), Color(rgb: 0x64D2FF)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(4, w * CGFloat(p)))
                }
            }
            .frame(height: 2.5)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .audenGlass(
            in: RoundedRectangle(cornerRadius: 18, style: .continuous),
            solidFill: Color.black.opacity(0.55),
            edgeWidth: 1.0,
            edgeOpacity: 0.36
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color(rgb: 0x64D2FF).opacity(0.55), Color(rgb: 0xBF5AF2).opacity(0.55), Color(rgb: 0xFF375F).opacity(0.55)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.9
                )
                .allowsHitTesting(false)
        )
        .shadow(color: Color(rgb: 0xBF5AF2).opacity(0.28), radius: 14, y: 6)
        .onAppear {
            progress = player.automixProgressSubject.value
        }
        .onReceive(player.automixProgressSubject) { value in
            progress = value
        }
    }
}
