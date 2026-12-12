// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI

/// Modal sheet / alert dialog ported from Auden's `AutomixEngineAlert.kt` for downloading,
/// tracking progress in the background, cancelling, retrying, or removing Automix ONNX models.
public struct AutomixEngineAlertView: View {
    @ObservedObject private var engine = AutomixEngine.shared
    @Environment(\.dismiss) private var dismiss

    public init() {}

    public var body: some View {
        let totalBytes = engine.bytesToFetch()
        let isDownloading: Bool = {
            if case .downloading = engine.state { return true }
            return false
        }()

        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 54, height: 54)
                    .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .audenPulseGlow(active: true, color: .accentColor, radius: 14)
                    .scaleEffect(isDownloading ? 1.06 : 1.0)
                    .animation(.audenBouncySpring, value: isDownloading)
                    .padding(.top, 8)

                Text("Descargar el motor de Automix")
                    .font(.headline.weight(.semibold))
                    .multilineTextAlignment(.center)

                Text("Para que la app pese menos, Automix no viene instalado. Su motor es una descarga aparte que se queda en tu dispositivo. Automix se activa al terminar.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Text("Versión \(engine.version)  ·  \(Self.formatBytes(totalBytes))")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)

                switch engine.state {
                case .downloading(let done, let total):
                    VStack(spacing: 8) {
                        ProgressView(value: Double(done), total: Double(max(1, total)))
                            .tint(.accentColor)
                            .animation(.linear(duration: 0.2), value: done)
                        Text("\(Self.formatBytes(done)) de \(Self.formatBytes(total))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .audenNumericTransition(value: done)
                        Text("Puedes cerrar esto: la descarga sigue y la barra estará aquí cuando vuelvas.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 4)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))

                case .failed(let reason):
                    Text("La descarga falló: \(reason)")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))

                case .ready:
                    Label("Motor listo en el dispositivo", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))

                case .missing:
                    EmptyView()
                }

                VStack(spacing: 10) {
                    switch engine.state {
                    case .downloading:
                        Button {
                            AudenHaptics.light()
                            engine.dismissPrompt()
                            dismiss()
                        } label: {
                            Text("Cerrar")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .audenGlassButtonStyle(prominent: true, tint: .accentColor)
                        .clipShape(Capsule())

                        Button(role: .destructive) {
                            AudenHaptics.medium()
                            engine.cancel()
                            engine.dismissPrompt()
                            dismiss()
                        } label: {
                            Text("Detener la descarga")
                                .font(.body.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .audenGlassButtonStyle(prominent: false)
                        .clipShape(Capsule())

                    case .ready:
                        Button {
                            AudenHaptics.selection()
                            engine.dismissPrompt()
                            dismiss()
                        } label: {
                            Text("Listo")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .audenGlassButtonStyle(prominent: true, tint: .accentColor)
                        .clipShape(Capsule())

                    case .failed, .missing:
                        let label = {
                            if case .failed = engine.state { return "Reintentar" }
                            return "Descargar"
                        }()
                        Button {
                            AudenHaptics.medium()
                            engine.start()
                        } label: {
                            Text(label)
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .audenGlassButtonStyle(prominent: true, tint: .accentColor)
                        .clipShape(Capsule())

                        Button(role: .cancel) {
                            AudenHaptics.light()
                            engine.enableWhenReady = false
                            engine.dismissPrompt()
                            dismiss()
                        } label: {
                            Text("Cancelar")
                                .font(.body)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .audenGlassButtonStyle(prominent: false)
                        .clipShape(Capsule())
                    }
                }
                .padding(.top, 4)
            }
            .padding(22)
            .animation(.audenAppleSpring, value: isDownloading)
        }
        .onChange(of: engine.state) { newState in
            if case .ready = newState {
                engine.dismissPrompt()
                dismiss()
            }
        }
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }
}
