// SPDX-License-Identifier: GPL-3.0-or-later
// Apple Music Sing-style vocal/instrumental controls and tactile Glass panel.

import SwiftUI

public struct AppleMusicSingButton: View {
    @ObservedObject var player: AudioPlayerEngine
    let isPanelOpen: Bool
    var compact: Bool = false
    var reduceMotion: Bool = false
    let action: () -> Void

    public init(
        player: AudioPlayerEngine,
        isPanelOpen: Bool = false,
        compact: Bool = false,
        reduceMotion: Bool = false,
        action: @escaping () -> Void
    ) {
        self.player = player
        self.isPanelOpen = isPanelOpen
        self.compact = compact
        self.reduceMotion = reduceMotion
        self.action = action
    }

    private var active: Bool { player.singEnabled || isPanelOpen }
    private var buttonSide: CGFloat { compact ? 36 : 42 }

    public var body: some View {
        Button {
            AudenHaptics.selection()
            action()
        } label: {
            ZStack {
                if player.singEnabled && !reduceMotion {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color(rgb: 0xFF375F).opacity(0.36), .clear],
                                center: .center,
                                startRadius: 2,
                                endRadius: compact ? 22 : 28
                            )
                        )
                        .frame(width: buttonSide + 12, height: buttonSide + 12)
                        .transition(.scale(scale: 0.7).combined(with: .opacity))
                }

                Circle()
                    .fill(active ? Color.white.opacity(0.84) : Color.clear)
                    .frame(width: buttonSide, height: buttonSide)
                    .scaleEffect(active ? 1.0 : 0.76)

                if case .separatingAI(let progress) = player.singState {
                    Circle()
                        .trim(from: 0, to: CGFloat(max(0.06, min(1.0, progress))))
                        .stroke(
                            active ? Color(rgb: 0xFF375F) : Color.white.opacity(0.88),
                            style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: buttonSide - 4, height: buttonSide - 4)
                } else if player.singState == .preparingAudio {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .scaleEffect(0.62)
                        .tint(active ? .black : .white)
                }

                Image(systemName: player.singEnabled ? "music.mic.circle.fill" : "music.mic")
                    .font(.system(size: compact ? 16 : 19, weight: .semibold))
                    .foregroundStyle(
                        active
                            ? (player.singState == .preparingAudio ? .clear : Color.black.opacity(0.82))
                            : Color.white.opacity(0.74)
                    )
                    .audenSymbolBounce(value: player.singEnabled)
            }
            .frame(width: buttonSide, height: buttonSide)
            .contentShape(Circle())
            .animation(reduceMotion ? nil : .audenBouncySpring, value: active)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: player.singState)
        }
        .buttonStyle(AudenIconBounceButtonStyle())
        .accessibilityLabel(player.singEnabled ? "Controles de Auden Sing activos" : "Activar Auden Sing (separador vocal)")
    }
}

public struct AppleMusicSingPanelView: View {
    @ObservedObject var player: AudioPlayerEngine
    @ObservedObject private var modelManager = VocalSingModelManager.shared
    let accent: Color
    var reduceMotion: Bool = false
    let onClose: () -> Void

    @State private var lastDetentBucket: Int = -1
    @State private var sliderVocal: Float = 1.0
    @State private var isDraggingSlider = false

    public init(
        player: AudioPlayerEngine,
        accent: Color = Color(rgb: 0xFF375F),
        reduceMotion: Bool = false,
        onClose: @escaping () -> Void
    ) {
        self.player = player
        self.accent = accent
        self.reduceMotion = reduceMotion
        self.onClose = onClose
    }

    private var currentPreset: VocalSingPreset? {
        VocalSingPreset.closest(vocal: sliderVocal, instrumental: player.singInstrumentalLevel)
    }

    private var badgeTint: Color {
        switch player.singState {
        case .aiStemsReady: return Color(rgb: 0x30D158)
        case .separatingAI, .preparingAudio: return Color(rgb: 0xFFD60A)
        case .failed: return Color(rgb: 0xFF9F0A)
        case .dspRealtime: return Color(rgb: 0x64D2FF)
        case .off: return Color.white.opacity(0.65)
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 10) {
                Image(systemName: "music.mic")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(
                        LinearGradient(
                            colors: [Color(rgb: 0xFF375F), Color(rgb: 0xBF5AF2)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: Circle()
                    )

                VStack(alignment: .leading, spacing: 1) {
                    Text("Auden Sing")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)

                    HStack(spacing: 5) {
                        Circle()
                            .fill(badgeTint)
                            .frame(width: 6, height: 6)
                        Text(player.singState.badgeText)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.78))
                    }
                }

                Spacer()

                Button {
                    AudenHaptics.light()
                    if player.singEnabled {
                        player.toggleSingMode()
                    }
                    onClose()
                } label: {
                    Text(player.singEnabled ? "Apagar" : "Cerrar")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if case .separatingAI(let p) = player.singState {
                ProgressView(value: max(0.02, min(1.0, p)))
                    .tint(Color(rgb: 0xFFD60A))
                    .animation(.linear(duration: 0.2), value: p)
            }

            // Apple Music Sing tactile vocal fader
            VStack(spacing: 6) {
                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    let pct = CGFloat(min(1, max(0, sliderVocal)))
                    let micScale = 0.84 + 0.30 * pct

                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.16))
                            .frame(height: 36)

                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(rgb: 0xFF375F).opacity(0.82),
                                        Color(rgb: 0xFF9F0A).opacity(0.86),
                                        Color.white.opacity(0.92)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(36, w * pct), height: 36)

                        HStack {
                            Image(systemName: "pianokeys")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white.opacity(pct < 0.25 ? 0.96 : 0.52))
                            Spacer()
                            Image(systemName: "music.mic")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(pct > 0.4 ? Color.black.opacity(0.82) : .white.opacity(0.92))
                                .scaleEffect(micScale)
                            Spacer()
                            Text("\(Int((sliderVocal * 100).rounded()))%")
                                .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(pct > 0.84 ? Color.black.opacity(0.82) : .white.opacity(0.90))
                        }
                        .padding(.horizontal, 12)
                    }
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                isDraggingSlider = true
                                let frac = Float(min(max(value.location.x / w, 0), 1))
                                sliderVocal = frac
                                emitDetentHapticIfNeeded(for: frac)
                                player.setSingLevels(vocal: frac, instrumental: 1.0)
                            }
                            .onEnded { value in
                                let frac = Float(min(max(value.location.x / w, 0), 1))
                                sliderVocal = frac
                                isDraggingSlider = false
                                player.setSingLevels(vocal: frac, instrumental: 1.0)
                            }
                    )
                }
                .frame(height: 36)

                HStack {
                    Text("Instrumental")
                    Spacer()
                    Text("Voz original")
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.60))
            }

            // 4 Quick Presets
            HStack(spacing: 7) {
                ForEach(VocalSingPreset.allCases) { preset in
                    let selected = (currentPreset == preset) && player.singEnabled
                    Button {
                        AudenHaptics.selection()
                        withAnimation(reduceMotion ? nil : .audenSnappySpring) {
                            sliderVocal = preset.vocalLevel
                            player.applySingPreset(preset)
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: preset.systemImage)
                                .font(.system(size: 12, weight: .semibold))
                            Text(preset.title)
                                .font(.system(size: 10.5, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(selected ? Color.black.opacity(0.88) : .white.opacity(0.86))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(selected ? Color.white.opacity(0.88) : Color.white.opacity(0.12))
                        )
                    }
                    .buttonStyle(AudenCardPressStyle())
                }
            }

            // Shared 9 MB Open-Unmix AI Model Card
            if !modelManager.isModelReady {
                modelUpgradeCard
            }
        }
        .padding(16)
        .audenGlass(
            in: RoundedRectangle(cornerRadius: 24, style: .continuous),
            solidFill: Color.black.opacity(0.62),
            edgeWidth: 0.75,
            edgeOpacity: 0.24
        )
        .shadow(color: .black.opacity(0.38), radius: 22, y: 10)
        .onAppear {
            sliderVocal = player.singVocalLevel
            modelManager.refreshState()
        }
        .onChange(of: player.singVocalLevel) { next in
            if !isDraggingSlider {
                sliderVocal = next
            }
        }
    }

    @ViewBuilder
    private var modelUpgradeCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color(rgb: 0xFFD60A))
                .frame(width: 28, height: 28)
                .background(Color.white.opacity(0.12), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text("Mejorar con IA Vocal (9 MB)")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                switch modelManager.state {
                case .downloading(let done, let total):
                    let pct = total > 0 ? Int((Double(done) / Double(total) * 100).rounded()) : 0
                    Text("Descargando Open-Unmix UMX-HQ… \(pct)%")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.70))
                    ProgressView(value: Double(done), total: Double(max(1, total)))
                        .tint(Color(rgb: 0xFFD60A))
                case .failed(let msg):
                    Text(msg)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color(rgb: 0xFF9F0A))
                        .lineLimit(1)
                default:
                    Text("Separación real en dispositivo · compartida con Automix")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            if case .downloading = modelManager.state {
                Button {
                    AudenHaptics.light()
                    modelManager.cancelDownload()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.18), in: Circle())
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    AudenHaptics.medium()
                    modelManager.startDownload()
                } label: {
                    Text("Descargar")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(AudenCardPressStyle())
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func emitDetentHapticIfNeeded(for value: Float) {
        let bucket: Int
        if value <= 0.03 {
            bucket = 0
        } else if abs(value - 0.20) <= 0.03 {
            bucket = 20
        } else if value >= 0.97 {
            bucket = 100
        } else {
            bucket = -1
        }
        if bucket != -1 && bucket != lastDetentBucket {
            AudenHaptics.selection()
        }
        lastDetentBucket = bucket
    }
}

public struct AudenSingSettingsRows: View {
    @ObservedObject private var modelManager = VocalSingModelManager.shared
    @ObservedObject private var player = AudioPlayerEngine.shared
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.colorScheme) private var colorScheme
    @State private var cacheBytes: Int64 = 0

    private var colors: AppThemeColors { .resolve(isDark: theme.isDark(systemScheme: colorScheme)) }

    public init() {}

    public var body: some View {
        Group {
            switch modelManager.state {
            case .ready:
                HStack {
                    Label("Modelo Open-Unmix listo", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Spacer()
                    Text(AutomixEngineAlertView.formatBytes(modelManager.modelSizeBytes))
                        .font(.caption)
                        .foregroundStyle(colors.onSurfaceVariant)
                }
            case .downloading(let done, let total):
                VStack(alignment: .leading, spacing: 6) {
                    Text("Descargando modelo vocal IA…")
                        .font(.subheadline.weight(.medium))
                    ProgressView(value: Double(done), total: Double(max(1, total)))
                    HStack {
                        Text("\(AutomixEngineAlertView.formatBytes(done)) / \(AutomixEngineAlertView.formatBytes(total))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(colors.onSurfaceVariant)
                        Spacer()
                        Button("Detener", role: .destructive) {
                            AudenHaptics.light()
                            modelManager.cancelDownload()
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                }
            case .failed(let msg):
                Text("Error: \(msg)")
                    .font(.caption)
                    .foregroundStyle(.red)
                Button("Reintentar descarga vocal IA") {
                    AudenHaptics.medium()
                    modelManager.startDownload()
                }
            case .missing:
                Button {
                    AudenHaptics.medium()
                    modelManager.startDownload()
                } label: {
                    HStack {
                        Text("Descargar modelo vocal IA")
                        Spacer()
                        Text(AutomixEngineAlertView.formatBytes(modelManager.modelSizeBytes))
                            .font(.caption)
                            .foregroundStyle(colors.onSurfaceVariant)
                    }
                }
                Text("Comparte vocals_umxhq_int8.onnx (MIT) con Automix. Sin descargar usa DSP instantáneo.")
                    .font(.caption)
                    .foregroundStyle(colors.onSurfaceVariant)
            }

            HStack {
                Text("Caché de pistas separadas")
                Spacer()
                Text(AutomixEngineAlertView.formatBytes(cacheBytes))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(colors.onSurfaceVariant)
            }

            if cacheBytes > 0 {
                Button("Limpiar caché de pistas separadas", role: .destructive) {
                    AudenHaptics.medium()
                    Task {
                        await VocalStemSeparator.shared.clearCache()
                        cacheBytes = 0
                    }
                }
            }

            Toggle("Activar Auden Sing en reproducción actual", isOn: Binding(
                get: { player.singEnabled },
                set: { wantOn in
                    if wantOn != player.singEnabled {
                        player.toggleSingMode()
                    }
                }
            ))
        }
        .onAppear {
            modelManager.refreshState()
            Task {
                cacheBytes = await VocalStemSeparator.shared.cacheSizeBytes()
            }
        }
    }
}
