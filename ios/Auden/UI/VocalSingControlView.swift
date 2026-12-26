// SPDX-License-Identifier: GPL-3.0-or-later
// Apple Music Sing-style vocal/instrumental button, compact vertical vocal volume bar (Lyrics-only),
// and model/cache management settings rows.

import SwiftUI

// MARK: - Apple Music Sing Button (Mic + Sparkles Glyph)

public struct AppleMusicSingButton: View {
    @ObservedObject var player: AudioPlayerEngine
    let isPanelOpen: Bool
    var compact: Bool = true
    var reduceMotion: Bool = false
    let action: () -> Void

    public init(
        player: AudioPlayerEngine,
        isPanelOpen: Bool = false,
        compact: Bool = true,
        reduceMotion: Bool = false,
        action: @escaping () -> Void
    ) {
        self.player = player
        self.isPanelOpen = isPanelOpen
        self.compact = compact
        self.reduceMotion = reduceMotion
        self.action = action
    }

    private var active: Bool { player.singEnabled }
    private var highlighted: Bool { player.singEnabled || isPanelOpen }
    private var buttonSide: CGFloat { compact ? 38 : 42 }

    public var body: some View {
        Button {
            AudenHaptics.selection()
            action()
        } label: {
            ZStack {
                if active && !reduceMotion {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color.white.opacity(0.42), Color(rgb: 0xFF375F).opacity(0.24), .clear],
                                center: .center,
                                startRadius: 4,
                                endRadius: compact ? 25 : 30
                            )
                        )
                        .frame(width: buttonSide + 14, height: buttonSide + 14)
                        .transition(.scale(scale: 0.72).combined(with: .opacity))
                }

                Circle()
                    .fill(active ? Color.white.opacity(0.92) : (isPanelOpen ? Color.white.opacity(0.28) : Color.clear))
                    .frame(width: buttonSide, height: buttonSide)
                    .scaleEffect(highlighted ? 1.0 : 0.86)

                if case .separatingAI(let progress) = player.singState {
                    Circle()
                        .trim(from: 0, to: CGFloat(max(0.06, min(1.0, progress))))
                        .stroke(
                            active ? Color(rgb: 0xFF375F) : Color.white.opacity(0.92),
                            style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: buttonSide - 3, height: buttonSide - 3)
                } else if player.singState == .preparingAudio {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .scaleEffect(0.62)
                        .tint(active ? .black : .white)
                }

                ZStack(alignment: .topTrailing) {
                    Image(systemName: active ? "mic.fill" : "mic")
                        .font(.system(size: compact ? 15.5 : 18, weight: .semibold))
                        .foregroundStyle(
                            active
                                ? (player.singState == .preparingAudio ? .clear : Color.black.opacity(0.86))
                                : Color.white.opacity(0.92)
                        )
                        .offset(x: -1, y: 1)

                    Image(systemName: "sparkle")
                        .font(.system(size: compact ? 7 : 8, weight: .bold))
                        .foregroundStyle(
                            active
                                ? (player.singState == .preparingAudio ? .clear : Color(rgb: 0xFF375F))
                                : Color.white.opacity(0.90)
                        )
                        .scaleEffect(active ? 1.12 : 0.92)
                        .offset(x: 4.5, y: -3.5)
                }
                .audenSymbolBounce(value: active)
            }
            .frame(width: buttonSide, height: buttonSide)
            .contentShape(Circle())
            .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.80), value: active)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: player.singState)
        }
        .buttonStyle(AudenIconBounceButtonStyle())
        .accessibilityLabel(active ? "Auden Sing activo" : "Activar Auden Sing")
    }
}

// MARK: - Apple Music Sing Vertical Vocal Volume Bar (Lyrics-only)

public struct AppleMusicSingVerticalBar: View {
    @ObservedObject var player: AudioPlayerEngine
    @ObservedObject private var modelManager = VocalSingModelManager.shared
    let accent: Color
    var reduceMotion: Bool = false
    var onInteractionChanged: ((Bool) -> Void)? = nil
    let onClose: () -> Void

    @State private var sliderVocal: Float = 0.15
    @State private var isDragging = false
    @State private var elasticStretch: CGFloat = 0
    @State private var lastDetentBucket: Int = -1
    @State private var hitBoundaryTop = false
    @State private var hitBoundaryBottom = false
    @GestureState private var isGestureAlive = false

    private let trackHeight: CGFloat = 184

    public init(
        player: AudioPlayerEngine,
        accent: Color = Color(rgb: 0xFF375F),
        reduceMotion: Bool = false,
        onInteractionChanged: ((Bool) -> Void)? = nil,
        onClose: @escaping () -> Void
    ) {
        self.player = player
        self.accent = accent
        self.reduceMotion = reduceMotion
        self.onInteractionChanged = onInteractionChanged
        self.onClose = onClose
    }

    private var trackWidth: CGFloat { isDragging ? 54 : 48 }

    private var currentPreset: VocalSingPreset? {
        VocalSingPreset.closest(vocal: sliderVocal, instrumental: player.singInstrumentalLevel)
    }

    private var engineColor: Color {
        switch player.singState {
        case .aiStemsReady: return Color(rgb: 0x30D158)
        case .separatingAI, .preparingAudio: return Color(rgb: 0xFFD60A)
        case .failed: return Color(rgb: 0xFF9F0A)
        case .dspRealtime: return Color(rgb: 0x64D2FF)
        case .off: return Color.white.opacity(0.60)
        }
    }

    private var shortEngineText: String {
        switch player.singState {
        case .aiStemsReady: return "IA"
        case .separatingAI(let p): return "IA \(Int((min(1, max(0, p)) * 100).rounded()))%"
        case .preparingAudio: return "Prep…"
        case .failed: return "DSP"
        case .dspRealtime: return "DSP"
        case .off: return "Off"
        }
    }

    private var micSymbolName: String {
        sliderVocal <= 0.02 ? "mic.slash.fill" : "music.mic"
    }

    public var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            // Minimal floating companion stack on the left of the vertical vocal bar
            VStack(alignment: .trailing, spacing: 7) {
                if isDragging {
                    Text("\(Int((sliderVocal * 100).rounded()))%")
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .audenGlass(in: Capsule(), interactive: false, solidFill: Color.black.opacity(0.42))
                        .audenSpecularRim(cornerRadius: 14, opacity: 0.24)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }

                // Engine / compact Open-Unmix download pill
                engineOrDownloadPill

                // Compact quick presets (0%, 15%, Solo voz)
                HStack(spacing: 5) {
                    quickChip(title: "0%", preset: .instrumental, icon: "pianokeys")
                    quickChip(title: "15%", preset: .sing, icon: "music.mic")
                    quickChip(title: "Voz", preset: .vocalsOnly, icon: "person.wave.2.fill")
                }

                Button {
                    AudenHaptics.light()
                    if player.singEnabled {
                        player.toggleSingMode()
                    }
                    onClose()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Apagar")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.88))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .audenGlass(in: Capsule(), interactive: true, solidFill: Color.black.opacity(0.36))
                }
                .buttonStyle(AudenCardPressStyle())
                .accessibilityLabel("Apagar Auden Sing")
            }
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84), value: isDragging)

            // Iconic Apple Music / Control Center vertical vocal fader capsule
            verticalVocalCapsule
        }
        .onAppear {
            sliderVocal = player.singVocalLevel
            modelManager.refreshState()
        }
        .onChange(of: player.singVocalLevel) { next in
            if !isDragging {
                sliderVocal = next
            }
        }
        .onChange(of: isGestureAlive) { alive in
            if !alive && isDragging {
                isDragging = false
                onInteractionChanged?(false)
                withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.72)) {
                    elasticStretch = 0
                }
            }
        }
    }

    private var verticalVocalCapsule: some View {
        let pct = CGFloat(min(1, max(0, sliderVocal)))
        let fillHeight = trackHeight * pct
        let micSubmerged = fillHeight > 28
        let dynamicHeight = trackHeight + abs(elasticStretch)
        let stretchOffsetY: CGFloat = elasticStretch > 0 ? -elasticStretch * 0.5 : abs(elasticStretch) * 0.5

        return ZStack(alignment: .bottom) {
            // Frosted translucent dark glass well
            Capsule()
                .fill(.ultraThinMaterial)
                .environment(\.colorScheme, .dark)
                .overlay(
                    Capsule()
                        .fill(Color.black.opacity(0.34))
                )

            // Bright frosted liquid fill rising from bottom
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.95),
                                Color.white.opacity(0.86)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: max(0, fillHeight + max(0, elasticStretch * 0.45)))
            }
            .clipShape(Capsule())

            // Dynamic bottom microphone icon flipping contrast when submerged by liquid fill
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Image(systemName: micSymbolName)
                    .font(.system(size: isDragging ? 19 : 17.5, weight: .semibold))
                    .foregroundStyle(micSubmerged ? Color.black.opacity(0.82) : Color.white.opacity(0.92))
                    .scaleEffect(0.90 + 0.18 * pct)
                    .padding(.bottom, 14)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: micSubmerged)
                    .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.78), value: sliderVocal <= 0.02)
            }
        }
        .frame(width: trackWidth, height: dynamicHeight)
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(isDragging ? 0.36 : 0.20), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(isDragging ? 0.42 : 0.28), radius: isDragging ? 20 : 12, y: 8)
        .offset(y: stretchOffsetY)
        .contentShape(Capsule().inset(by: -8))
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .updating($isGestureAlive) { _, state, _ in
                    state = true
                }
                .onChanged { value in
                    if !isDragging {
                        isDragging = true
                        onInteractionChanged?(true)
                    }
                    let raw = Float(1.0 - (value.location.y / trackHeight))
                    let clamped = min(1.0, max(0.0, raw))

                    if raw > 1.0 {
                        let extra = min(1.0, CGFloat(raw - 1.0) * 1.6)
                        elasticStretch = 8.0 * extra
                        if !hitBoundaryTop {
                            hitBoundaryTop = true
                            AudenHaptics.light()
                        }
                    } else if raw < 0.0 {
                        let extra = min(1.0, CGFloat(-raw) * 1.6)
                        elasticStretch = -8.0 * extra
                        if !hitBoundaryBottom {
                            hitBoundaryBottom = true
                            AudenHaptics.light()
                        }
                    } else {
                        elasticStretch = 0
                        hitBoundaryTop = false
                        hitBoundaryBottom = false
                    }

                    sliderVocal = clamped
                    emitDetentHapticIfNeeded(for: clamped)
                    player.setSingLevels(vocal: clamped, instrumental: 1.0)
                }
                .onEnded { value in
                    let raw = Float(1.0 - (value.location.y / trackHeight))
                    let clamped = min(1.0, max(0.0, raw))
                    sliderVocal = clamped
                    isDragging = false
                    hitBoundaryTop = false
                    hitBoundaryBottom = false
                    onInteractionChanged?(false)
                    player.setSingLevels(vocal: clamped, instrumental: 1.0)
                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.68)) {
                        elasticStretch = 0
                    }
                }
        )
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78), value: isDragging)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Nivel vocal Auden Sing")
        .accessibilityValue("\(Int((sliderVocal * 100).rounded())) por ciento")
        .accessibilityAdjustableAction { direction in
            let step: Float = 0.05
            let next: Float = direction == .increment
                ? min(1.0, sliderVocal + step)
                : max(0.0, sliderVocal - step)
            sliderVocal = next
            player.setSingLevels(vocal: next, instrumental: 1.0)
        }
    }

    @ViewBuilder
    private var engineOrDownloadPill: some View {
        if modelManager.isModelReady {
            HStack(spacing: 5) {
                Circle()
                    .fill(engineColor)
                    .frame(width: 6, height: 6)
                Text(shortEngineText)
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.92))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .audenGlass(in: Capsule(), interactive: false, solidFill: Color.black.opacity(0.36))
        } else {
            switch modelManager.state {
            case .downloading(let done, let total):
                let frac = total > 0 ? min(1, max(0, Double(done) / Double(total))) : 0
                HStack(spacing: 6) {
                    ProgressView(value: frac)
                        .progressViewStyle(.linear)
                        .tint(Color(rgb: 0xFFD60A))
                        .frame(width: 48)
                    Text("\(Int((frac * 100).rounded()))%")
                        .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                    Button {
                        AudenHaptics.light()
                        modelManager.cancelDownload()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.86))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .audenGlass(in: Capsule(), interactive: true, solidFill: Color.black.opacity(0.42))
            case .failed:
                Button {
                    AudenHaptics.medium()
                    modelManager.startDownload()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .bold))
                        Text("Reintentar IA")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(Color(rgb: 0xFF9F0A))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .audenGlass(in: Capsule(), interactive: true, solidFill: Color.black.opacity(0.42))
                }
                .buttonStyle(AudenCardPressStyle())
            default:
                Button {
                    AudenHaptics.medium()
                    modelManager.startDownload()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(Color(rgb: 0xFFD60A))
                        Text("IA · 9 MB")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .audenGlass(in: Capsule(), interactive: true, solidFill: Color.black.opacity(0.42))
                }
                .buttonStyle(AudenCardPressStyle())
            }
        }
    }

    private func quickChip(title: String, preset: VocalSingPreset, icon: String) -> some View {
        let selected = (currentPreset == preset) && player.singEnabled
        return Button {
            AudenHaptics.selection()
            onInteractionChanged?(true)
            withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80)) {
                sliderVocal = preset.vocalLevel
                player.applySingPreset(preset)
            }
            onInteractionChanged?(false)
        } label: {
            HStack(spacing: 3.5) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: .bold))
            }
            .foregroundStyle(selected ? Color.black.opacity(0.88) : .white.opacity(0.88))
            .padding(.horizontal, 8.5)
            .padding(.vertical, 5.5)
            .background(
                Capsule()
                    .fill(selected ? Color.white.opacity(0.90) : Color.black.opacity(0.32))
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.white.opacity(selected ? 0.0 : 0.16), lineWidth: 0.6)
            )
        }
        .buttonStyle(AudenCardPressStyle())
        .accessibilityLabel(preset.title)
    }

    private func emitDetentHapticIfNeeded(for value: Float) {
        let bucket: Int
        if value <= 0.03 {
            bucket = 0
        } else if abs(value - 0.15) <= 0.03 {
            bucket = 15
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

/// Backwards-compatible alias forwarding to `AppleMusicSingVerticalBar`.
public typealias AppleMusicSingPanelView = AppleMusicSingVerticalBar

// MARK: - Settings Rows (Model & Cache Only — Playback Control Lives Exclusively in Lyrics)

public struct AudenSingSettingsRows: View {
    @ObservedObject private var modelManager = VocalSingModelManager.shared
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
                    Text("Descargando modelo vocal IA (4 conexiones)…")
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

            Text("Auden Sing se activa exclusivamente desde la vista de Letras. Comparte vocals_umxhq_int8.onnx (MIT) con Automix.")
                .font(.caption)
                .foregroundStyle(colors.onSurfaceVariant)
        }
        .onAppear {
            modelManager.refreshState()
            Task {
                cacheBytes = await VocalStemSeparator.shared.cacheSizeBytes()
            }
        }
    }
}
