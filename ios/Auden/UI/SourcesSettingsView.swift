// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI

public struct SourcesSettingsView: View {
    @ObservedObject private var registry = MusicSourcesRegistry.shared
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.colorScheme) private var colorScheme

    @State private var addonName = ""
    @State private var addonUrl = ""
    @State private var isAdding = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var isReordering = false

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        List {
            Section {
                ForEach(Array(registry.sources.enumerated()), id: \.element.id) { idx, source in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(source.displayName)
                                    .audenFont(.titleMedium)
                                    .foregroundStyle(colors.onBackground)
                                if source.kind == .addon {
                                    Text("FLAC / Addon")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(accent.opacity(0.18), in: Capsule())
                                        .foregroundStyle(accent)
                                } else if source.kind == .jiosaavn {
                                    Text("320 kbps")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(accent.opacity(0.18), in: Capsule())
                                        .foregroundStyle(accent)
                                }
                            }
                            Text(source.kind == .addon ? source.baseUrl : source.kind.detail)
                                .audenFont(.labelSmall)
                                .foregroundStyle(colors.onSurfaceVariant)
                                .lineLimit(2)
                        }

                        Spacer()

                        if source.kind != .youtube {
                            Toggle("", isOn: Binding(
                                get: { source.enabled },
                                set: { _ in
                                    AudenHaptics.selection()
                                    withAnimation(.audenBouncySpring) {
                                        registry.toggleEnabled(id: source.id)
                                    }
                                }
                            ))
                            .labelsHidden()
                        } else {
                            Text("Base")
                                .audenFont(.labelSmall)
                                .foregroundStyle(colors.onSurfaceVariant)
                        }
                    }
                    .audenStaggeredAppear(index: idx, offsetY: 8)
                    .deleteDisabled(source.kind != .addon)
                    .swipeActions(edge: .trailing) {
                        if source.kind == .addon {
                            Button(role: .destructive) {
                                AudenHaptics.medium()
                                withAnimation(.audenAppleSpring) {
                                    registry.removeAddon(id: source.id)
                                }
                            } label: {
                                Label("Eliminar", systemImage: "trash")
                            }
                        }
                    }
                }
                .onMove { offsets, dest in
                    registry.moveSources(from: offsets, to: dest)
                }
            } header: {
                Text("Prioridad de fuentes de audio")
            } footer: {
                Text("Toca «Ordenar» arriba para cambiar el orden en que Auden busca el stream de mayor calidad antes de YouTube Music.")
            }
            .listRowBackground(colors.surface)

            Section {
                TextField("Nombre (opcional)", text: $addonName)
                TextField("https://tu-addon.ejemplo", text: $addonUrl)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                Button {
                    AudenHaptics.medium()
                    Task { await addAddon() }
                } label: {
                    HStack {
                        Text(isAdding ? "Comprobando /manifest.json..." : "Añadir servidor Addon")
                        Spacer()
                        if isAdding { ProgressView() }
                    }
                }
                .disabled(addonUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isAdding)

                if let statusMessage {
                    Text(statusMessage)
                        .audenFont(.labelSmall)
                        .foregroundStyle(.green)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if let errorMessage {
                    Text(errorMessage)
                        .audenFont(.labelSmall)
                        .foregroundStyle(colors.accentRed)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            } header: {
                Text("Añadir Addon HTTP (FLAC / Lossless)")
            } footer: {
                Text("Compatible con servidores BitChord/Auden que exponen /manifest.json, /search y /stream/{id}.")
            }
            .listRowBackground(colors.surface)
            .animation(.audenAppleSpring, value: statusMessage != nil || errorMessage != nil)
        }
        .environment(\.editMode, .constant(isReordering ? .active : .inactive))
        .scrollContentBackground(.hidden)
        .background(colors.background.ignoresSafeArea())
        .navigationTitle("Fuentes de música")
        .navigationBarTitleDisplayMode(.inline)
        .audenSoftScrollEdge()
        .tint(accent)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(isReordering ? "Listo" : "Ordenar") {
                    AudenHaptics.selection()
                    withAnimation(.audenAppleSpring) {
                        isReordering.toggle()
                    }
                }
            }
        }
    }

    private func addAddon() async {
        isAdding = true
        statusMessage = nil
        errorMessage = nil
        defer { isAdding = false }
        do {
            let added = try await registry.addAddon(label: addonName, baseUrl: addonUrl)
            statusMessage = "Conectado: \(added.displayName)"
            addonName = ""
            addonUrl = ""
        } catch {
            errorMessage = "No se pudo validar /manifest.json en esa URL (\(error.localizedDescription))."
        }
    }
}
