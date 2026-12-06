// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI

public struct HomeRootView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                headerRow

                VStack(alignment: .leading, spacing: 12) {
                    Text("Tema dinámico por portada")
                        .font(AppTypography.headlineMedium(theme.typography))
                        .foregroundStyle(colors.onBackground)

                    Text("Toca una portada para aplicar su paleta extraída y el fondo blur completo en el reproductor y la ficha.")
                        .font(AppTypography.bodyMedium())
                        .foregroundStyle(colors.onSurfaceVariant)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(ArtworkPresetSample.allCases) { preset in
                                CoverPreviewCard(
                                    preset: preset,
                                    isSelected: router.activeCoverPreset == preset,
                                    accent: accent,
                                    colors: colors
                                ) {
                                    router.activeCoverPreset = preset
                                    artworkController.load(source: .generatedPreset(preset))
                                    router.push(.releaseDetail(
                                        title: preset.title,
                                        subtitle: preset.artist,
                                        preset: preset
                                    ))
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Accesos rápidos")
                        .font(AppTypography.titleLarge(theme.typography))
                        .foregroundStyle(colors.onBackground)

                    QuickActionRow(
                        title: "Apariencia y Tema",
                        subtitle: "Modo \(theme.mode.displayName) · Acento \(theme.accent.displayName)",
                        systemImage: "paintbrush.fill",
                        accent: accent,
                        colors: colors
                    ) {
                        router.push(.settingsSection(.appearance))
                    }

                    QuickActionRow(
                        title: "Reproductor con fondo blur",
                        subtitle: "Abre el reproductor completo con paleta de portada",
                        systemImage: "play.rectangle.fill",
                        accent: accent,
                        colors: colors
                    ) {
                        router.isNowPlayingPresented = true
                    }

                    QuickActionRow(
                        title: "Licencia GPL-3.0 y Créditos",
                        subtitle: "BitChord · am-lyrics · Yahel0506/Auden",
                        systemImage: "doc.text.fill",
                        accent: accent,
                        colors: colors
                    ) {
                        router.push(.settingsSection(.about))
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 150)
        }
        .background(colors.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }

    private var headerRow: some View {
        HStack {
            Text("Inicio")
                .font(AppTypography.displayLarge(theme.typography))
                .foregroundStyle(colors.onBackground)
            Spacer()
            Button {
                router.isAccountSheetPresented = true
            } label: {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(accent)
            }
            .accessibilityLabel("Cuenta y Ajustes")
        }
    }
}

public struct ExploreRootView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Explorar")
                    .font(AppTypography.displayLarge(theme.typography))
                    .foregroundStyle(colors.onBackground)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ExploreTile(title: "Estados de ánimo", icon: "sparkles", accent: accent, colors: colors) {
                        router.push(.moods)
                    }
                    ExploreTile(title: "Auden DJ", icon: "waveform.and.mic", accent: accent, colors: colors) {
                        router.push(.dj)
                    }
                    ExploreTile(title: "Replay", icon: "chart.bar.fill", accent: accent, colors: colors) {
                        router.push(.replay)
                    }
                    ExploreTile(title: "Escuchar juntos", icon: "person.2.wave.2.fill", accent: accent, colors: colors) {
                        router.push(.listenTogether)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 150)
        }
        .background(colors.background.ignoresSafeArea())
    }
}

public struct LibraryRootView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        List {
            Section {
                LibraryCategoryRow(title: "Canciones", icon: "music.note", accent: accent) {
                    router.push(.downloads)
                }
                LibraryCategoryRow(title: "Géneros", icon: "guitars.fill", accent: accent) {
                    router.push(.moods)
                }
                LibraryCategoryRow(title: "Carpetas", icon: "folder.fill", accent: accent) {
                    router.push(.downloads)
                }
                LibraryCategoryRow(title: "Descargas", icon: "arrow.down.circle.fill", accent: accent) {
                    router.push(.downloads)
                }
                LibraryCategoryRow(title: "Historial", icon: "clock.fill", accent: accent) {
                    router.push(.history)
                }
                LibraryCategoryRow(title: "Ecualizador", icon: "slider.vertical.3", accent: accent) {
                    router.push(.equalizer)
                }
            }
            .listRowBackground(colors.surface)
        }
        .scrollContentBackground(.hidden)
        .background(colors.background.ignoresSafeArea())
        .navigationTitle("Biblioteca")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    router.push(.settings)
                } label: {
                    Image(systemName: "gearshape.fill")
                        .foregroundStyle(accent)
                }
                .accessibilityLabel("Ajustes")
            }
        }
    }
}

public struct SearchRootView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.colorScheme) private var colorScheme
    @State private var query = ""

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }

    public var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(colors.onSurfaceVariant)
                Text(query.isEmpty ? "Buscar música, álbumes y artistas" : "Buscando «\(query)»")
                    .font(AppTypography.titleMedium(theme.typography))
                    .foregroundStyle(colors.onBackground)
                Text("El cliente de streaming InnerTube y la indexación local se conectan en las fases 2 y 4.")
                    .font(AppTypography.bodyMedium())
                    .foregroundStyle(colors.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(colors.background.ignoresSafeArea())
        .navigationTitle("Buscar")
        .searchable(text: $query, prompt: "Artistas, canciones, letras y más")
    }
}

public struct RouteDestinationView: View {
    public let route: AppRoute

    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.colorScheme) private var colorScheme

    public init(route: AppRoute) {
        self.route = route
    }

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }

    public var body: some View {
        switch route {
        case .settings:
            SettingsRootView()
        case .settingsSection(let category):
            SettingsSectionView(category: category)
        case .releaseDetail(let title, let subtitle, let preset):
            ReleaseDetailPreviewView(title: title, subtitle: subtitle, preset: preset)
        default:
            FeatureStageView(
                title: route.title,
                detail: "Ruta registrada en AppRouter. Su módulo funcional se implementa en su fase correspondiente."
            )
            .background(colors.background.ignoresSafeArea())
        }
    }
}

public struct ReleaseDetailPreviewView: View {
    public let title: String
    public let subtitle: String
    public let preset: ArtworkPresetSample

    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @EnvironmentObject private var router: AppRouter
    @Environment(\.colorScheme) private var colorScheme

    public init(title: String, subtitle: String, preset: ArtworkPresetSample) {
        self.title = title
        self.subtitle = subtitle
        self.preset = preset
    }

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }
    private var palette: ArtworkPalette {
        if theme.dynamicArtworkTheme {
            return artworkController.palette(isDark: isDark, fallbackAccent: accent)
        }
        return ArtworkPalette.fallback(isDark: isDark, accent: accent)
    }

    public var body: some View {
        ZStack {
            FullCoverBlurredBackdrop(
                image: artworkController.image,
                palette: palette,
                topBandLuminance: artworkController.seed?.topBandLuminance,
                isDark: isDark,
                reduceAnimation: theme.reduceAnimation
            )

            ScrollView {
                VStack(spacing: 20) {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: preset.gradientColors,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 220, height: 220)
                        .overlay(
                            Image(systemName: "music.note")
                                .font(.system(size: 58, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.85))
                        )
                        .shadow(color: .black.opacity(0.35), radius: 24, y: 12)

                    VStack(spacing: 6) {
                        Text(title)
                            .font(AppTypography.headlineMedium(theme.typography))
                            .foregroundStyle(palette.onBackground)
                        Text(subtitle)
                            .font(AppTypography.bodyLarge())
                            .foregroundStyle(palette.onBackgroundVariant)
                    }

                    Button {
                        router.isNowPlayingPresented = true
                    } label: {
                        Label("Abrir reproductor", systemImage: "play.fill")
                            .font(AppTypography.titleMedium(theme.typography))
                            .foregroundStyle(palette.onBackground)
                            .padding(.horizontal, 26)
                            .padding(.vertical, 12)
                            .background(palette.elevated, in: Capsule())
                    }

                    Divider().overlay(palette.divider)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Paleta extraída")
                            .font(AppTypography.labelMedium())
                            .foregroundStyle(palette.onBackgroundVariant)
                        HStack(spacing: 12) {
                            PaletteChip(label: "Fondo", color: palette.background, textColor: palette.onBackground)
                            PaletteChip(label: "Wash", color: palette.wash, textColor: palette.onBackground)
                            PaletteChip(label: "Elevado", color: palette.elevated, textColor: palette.onBackground)
                            PaletteChip(label: "Acento", color: palette.accent, textColor: .black)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(palette.elevated.opacity(0.75), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .padding(.horizontal, 20)
                .padding(.top, 24)
                .padding(.bottom, 150)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            router.activeCoverPreset = preset
            artworkController.load(source: .generatedPreset(preset))
        }
    }
}

public struct SettingsRootView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        List {
            Section("Configuración") {
                ForEach(SettingsCategory.allCases) { category in
                    Button {
                        router.push(.settingsSection(category))
                    } label: {
                        Label {
                            Text(category.title)
                                .foregroundStyle(colors.onBackground)
                        } icon: {
                            Image(systemName: category.systemImage)
                                .foregroundStyle(accent)
                        }
                    }
                }
            }
            .listRowBackground(colors.surface)
        }
        .scrollContentBackground(.hidden)
        .background(colors.background.ignoresSafeArea())
        .navigationTitle("Ajustes")
    }
}

public struct SettingsSectionView: View {
    public let category: SettingsCategory

    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.colorScheme) private var colorScheme

    public init(category: SettingsCategory) {
        self.category = category
    }

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        switch category {
        case .appearance:
            Form {
                Section("Tema") {
                    Picker("Modo", selection: $theme.mode) {
                        ForEach(ThemeMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Tipografía", selection: $theme.typography) {
                        ForEach(AppTypographyMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    Toggle("Color dinámico por portada", isOn: $theme.dynamicArtworkTheme)
                    Toggle("Reducir animaciones", isOn: $theme.reduceAnimation)
                }
                .listRowBackground(colors.surface)

                Section("Color de acento") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 14) {
                        ForEach(AccentChoice.allCases) { choice in
                            Button {
                                theme.accent = choice
                            } label: {
                                Circle()
                                    .fill(choice.shown(isLightTheme: !isDark))
                                    .frame(width: 34, height: 34)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(colors.onBackground, lineWidth: theme.accent == choice ? 3 : 0)
                                            .padding(-4)
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(choice.displayName)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .listRowBackground(colors.surface)
            }
            .scrollContentBackground(.hidden)
            .background(colors.background.ignoresSafeArea())
            .tint(accent)
            .navigationTitle(category.title)

        case .about:
            List {
                Section("Auden para iOS") {
                    LabeledContent("Versión", value: "2.1.0 (ios-port)")
                    LabeledContent("Licencia", value: "GPL-3.0")
                    LabeledContent("Audio en segundo plano", value: AudioSessionHelper.configurePlaybackSession().description)
                }
                .listRowBackground(colors.surface)

                Section("Créditos") {
                    Text("Basado en Yahel0506/Auden y BitChord (kushagrasinghx/BitChord) bajo licencia GNU GPLv3.")
                        .foregroundStyle(colors.onBackground)
                    Text("Animación de letras sincronizadas inspirada en binimum/am-lyrics.")
                        .foregroundStyle(colors.onSurfaceVariant)
                }
                .listRowBackground(colors.surface)
            }
            .scrollContentBackground(.hidden)
            .background(colors.background.ignoresSafeArea())
            .navigationTitle(category.title)

        default:
            FeatureStageView(
                title: category.title,
                detail: "Sección lista en el router de ajustes; sus controles se habilitan al completar su fase."
            )
            .background(colors.background.ignoresSafeArea())
        }
    }
}

private struct FeatureStageView: View {
    let title: String
    let detail: String

    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "music.quarternote.3")
                .font(.system(size: 36))
                .foregroundStyle(colors.onSurfaceVariant)
            Text(title)
                .font(AppTypography.headlineMedium(theme.typography))
                .foregroundStyle(colors.onBackground)
            Text(detail)
                .font(AppTypography.bodyMedium())
                .foregroundStyle(colors.onSurfaceVariant)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct CoverPreviewCard: View {
    let preset: ArtworkPresetSample
    let isSelected: Bool
    let accent: Color
    let colors: AppThemeColors
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: preset.gradientColors,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 148, height: 148)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(isSelected ? accent : .clear, lineWidth: 2.5)
                    )
                    .overlay(
                        Image(systemName: "waveform")
                            .font(.system(size: 32, weight: .medium))
                            .foregroundStyle(.white.opacity(0.82))
                    )

                Text(preset.title)
                    .font(AppTypography.titleMedium())
                    .foregroundStyle(colors.onBackground)
                    .lineLimit(1)
                Text(preset.artist)
                    .font(AppTypography.labelMedium())
                    .foregroundStyle(colors.onSurfaceVariant)
                    .lineLimit(1)
            }
            .frame(width: 148)
        }
        .buttonStyle(.plain)
    }
}

private struct QuickActionRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let accent: Color
    let colors: AppThemeColors
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 36, height: 36)
                    .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(AppTypography.titleMedium())
                        .foregroundStyle(colors.onBackground)
                    Text(subtitle)
                        .font(AppTypography.bodyMedium())
                        .foregroundStyle(colors.onSurfaceVariant)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(colors.onSurfaceVariant)
            }
            .padding(14)
            .background(colors.surfaceVariant, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct ExploreTile: View {
    let title: String
    let icon: String
    let accent: Color
    let colors: AppThemeColors
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(accent)
                Text(title)
                    .font(AppTypography.titleMedium())
                    .foregroundStyle(colors.onBackground)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(colors.surfaceVariant, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct LibraryCategoryRow: View {
    let title: String
    let icon: String
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(accent)
                    .frame(width: 24)
                Text(title)
                Spacer()
            }
        }
    }
}

private struct PaletteChip: View {
    let label: String
    let color: Color
    let textColor: Color

    var body: some View {
        VStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(color)
                .frame(height: 36)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                )
            Text(label)
                .font(AppTypography.labelSmall())
                .foregroundStyle(textColor)
        }
        .frame(maxWidth: .infinity)
    }
}
