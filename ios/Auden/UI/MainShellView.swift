// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI

public struct MainShellView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @EnvironmentObject private var authStore: YtMusicAuthStore
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }
    private var navAccent: Color { theme.accent.navColor(isLightTheme: !isDark) }

    private var activePalette: ArtworkPalette {
        if theme.dynamicArtworkTheme {
            return artworkController.palette(isDark: isDark, fallbackAccent: accent)
        }
        return ArtworkPalette.fallback(isDark: isDark, accent: accent)
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 8) {
                miniPlayerBar
                floatingBottomBar
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
        }
        .tint(accent)
        .sheet(isPresented: $router.isAccountSheetPresented) {
            AccountSheetView()
                .environmentObject(router)
                .environmentObject(theme)
                .environmentObject(authStore)
        }
        .fullScreenCover(isPresented: $router.isNowPlayingPresented) {
            NowPlayingBackdropSheet(
                palette: activePalette,
                song: router.activeSong,
                preset: router.activeCoverPreset,
                isDark: isDark
            )
            .environmentObject(router)
            .environmentObject(theme)
            .environmentObject(artworkController)
        }
        .onAppear {
            if artworkController.image == nil {
                artworkController.load(source: .generatedPreset(router.activeCoverPreset))
            }
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch router.selectedTab {
        case .home:
            NavigationStack(path: router.bindingForStack(of: .home)) {
                HomeRootView()
                    .navigationDestination(for: AppRoute.self) { RouteDestinationView(route: $0) }
            }
        case .explore:
            NavigationStack(path: router.bindingForStack(of: .explore)) {
                ExploreRootView()
                    .navigationDestination(for: AppRoute.self) { RouteDestinationView(route: $0) }
            }
        case .library:
            NavigationStack(path: router.bindingForStack(of: .library)) {
                LibraryRootView()
                    .navigationDestination(for: AppRoute.self) { RouteDestinationView(route: $0) }
            }
        case .search:
            NavigationStack(path: router.bindingForStack(of: .search)) {
                SearchRootView()
                    .navigationDestination(for: AppRoute.self) { RouteDestinationView(route: $0) }
            }
        }
    }

    private var miniPlayerBar: some View {
        Button {
            router.isNowPlayingPresented = true
        } label: {
            HStack(spacing: 12) {
                if let song = router.activeSong {
                    RemoteArtworkView(urlString: song.thumbnailUrl, px: Song.rowArtPx, cornerRadius: 8)
                        .frame(width: 40, height: 40)
                } else {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: router.activeCoverPreset.gradientColors,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 40, height: 40)
                        .overlay(
                            Image(systemName: "music.note")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.9))
                        )
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(router.activeSong?.title ?? router.activeCoverPreset.title)
                        .font(AppTypography.titleMedium(theme.typography))
                        .foregroundStyle(colors.onBackground)
                        .lineLimit(1)
                    Text(router.activeSong?.artist ?? router.activeCoverPreset.artist)
                        .font(AppTypography.labelMedium())
                        .foregroundStyle(colors.onSurfaceVariant)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "play.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(colors.onBackground)
                Image(systemName: "forward.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(colors.onSurfaceVariant)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(colors.outline.opacity(0.6), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(isDark ? 0.35 : 0.10), radius: 14, y: 6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Mini reproductor")
    }

    private var floatingBottomBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(AppTab.allCases) { tab in
                    let isSelected = router.selectedTab == tab
                    Button {
                        router.selectTab(tab)
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage)
                                .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                            Text(tab.title)
                                .font(AppTypography.labelSmall())
                                .lineLimit(1)
                        }
                        .foregroundStyle(isSelected ? navAccent : colors.onSurfaceVariant)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            isSelected ? navAccent.opacity(isDark ? 0.16 : 0.12) : .clear,
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(colors.outline.opacity(0.55), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(isDark ? 0.40 : 0.12), radius: 16, y: 6)

            Button {
                router.push(.dj)
            } label: {
                Image(systemName: "waveform.and.mic")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(navAccent)
                    .frame(width: 52, height: 52)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(colors.outline.opacity(0.55), lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(isDark ? 0.40 : 0.12), radius: 16, y: 6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Auden DJ")
        }
    }
}

private struct AccountSheetView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var authStore: YtMusicAuthStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var showLoginSheet = false

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    var body: some View {
        NavigationStack {
            List {
                Section("Sesión de YouTube Music") {
                    if authStore.isSignedIn {
                        HStack(spacing: 12) {
                            RemoteArtworkView(
                                urlString: authStore.account?.thumbnailUrl,
                                px: 120,
                                cornerRadius: 24,
                                isCircle: true
                            )
                            .frame(width: 44, height: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(authStore.account?.name ?? "Cuenta conectada")
                                    .font(AppTypography.titleMedium())
                                    .foregroundStyle(colors.onBackground)
                                if let email = authStore.account?.email, !email.isEmpty {
                                    Text(email)
                                        .font(AppTypography.bodyMedium())
                                        .foregroundStyle(colors.onSurfaceVariant)
                                }
                            }
                        }

                        if !authStore.channels.isEmpty {
                            ForEach(authStore.channels) { channel in
                                Button {
                                    Task { await authStore.selectChannel(channel) }
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading) {
                                            Text(channel.name)
                                                .foregroundStyle(colors.onBackground)
                                            if !channel.subtitle.isEmpty {
                                                Text(channel.subtitle)
                                                    .font(AppTypography.labelMedium())
                                                    .foregroundStyle(colors.onSurfaceVariant)
                                            }
                                        }
                                        Spacer()
                                        if authStore.selectedChannel?.key == channel.key {
                                            Image(systemName: "checkmark").foregroundStyle(accent)
                                        }
                                    }
                                }
                            }
                        }

                        Button("Cerrar sesión", role: .destructive) {
                            Task { await authStore.signOut() }
                        }
                    } else {
                        Button {
                            showLoginSheet = true
                        } label: {
                            Label("Iniciar sesión en YouTube Music", systemImage: "person.badge.key.fill")
                        }
                    }
                }
                .listRowBackground(colors.surface)

                Section("Cuenta y Funciones") {
                    Button {
                        dismiss()
                        router.push(.settings)
                    } label: {
                        Label("Ajustes", systemImage: "gearshape.fill")
                    }
                    Button {
                        dismiss()
                        router.push(.settingsSection(.appearance))
                    } label: {
                        Label("Tema y color de acento", systemImage: "paintbrush.fill")
                    }
                    Button {
                        dismiss()
                        router.push(.accountScrobbling)
                    } label: {
                        Label("Last.fm y ListenBrainz", systemImage: "antenna.radiowaves.left.and.right")
                    }
                    Button {
                        dismiss()
                        router.push(.transfer)
                    } label: {
                        Label("Transferir desde Spotify", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .listRowBackground(colors.surface)
            }
            .scrollContentBackground(.hidden)
            .background(colors.background.ignoresSafeArea())
            .tint(accent)
            .navigationTitle("Cuenta")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Listo") { dismiss() }
                }
            }
            .sheet(isPresented: $showLoginSheet) {
                YtMusicLoginSheet { cookie, channel in
                    Task {
                        await authStore.saveCapturedSession(cookieHeader: cookie, pageChannel: channel)
                    }
                }
            }
        }
    }
}

private struct NowPlayingBackdropSheet: View {
    let palette: ArtworkPalette
    let song: Song?
    let preset: ArtworkPresetSample
    let isDark: Bool

    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            FullCoverBlurredBackdrop(
                image: artworkController.image,
                palette: palette,
                topBandLuminance: artworkController.seed?.topBandLuminance,
                isDark: isDark,
                reduceAnimation: theme.reduceAnimation
            )

            VStack(spacing: 26) {
                Capsule()
                    .fill(palette.onBackgroundVariant.opacity(0.45))
                    .frame(width: 40, height: 5)
                    .padding(.top, 12)
                    .onTapGesture { dismiss() }

                Spacer()

                if let song {
                    RemoteArtworkView(urlString: song.artworkAt(Song.playerArtPx), px: Song.playerArtPx, cornerRadius: 22)
                        .aspectRatio(1, contentMode: .fit)
                        .frame(maxWidth: 310)
                        .shadow(color: .black.opacity(0.45), radius: 28, y: 16)
                } else {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: preset.gradientColors,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .aspectRatio(1, contentMode: .fit)
                        .frame(maxWidth: 310)
                        .overlay(
                            Image(systemName: "music.note")
                                .font(.system(size: 76, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.88))
                        )
                        .shadow(color: .black.opacity(0.45), radius: 28, y: 16)
                }

                VStack(spacing: 6) {
                    Text(song?.title ?? preset.title)
                        .font(AppTypography.headlineMedium(theme.typography))
                        .foregroundStyle(palette.onBackground)
                        .multilineTextAlignment(.center)
                    Text(song?.artist ?? preset.artist)
                        .font(AppTypography.bodyLarge())
                        .foregroundStyle(palette.onBackgroundVariant)
                        .multilineTextAlignment(.center)
                }

                HStack(spacing: 42) {
                    Image(systemName: "backward.fill")
                    Image(systemName: "play.fill")
                        .font(.system(size: 40, weight: .semibold))
                    Image(systemName: "forward.fill")
                }
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(palette.onBackground)

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Text("Cerrar")
                        .font(AppTypography.labelMedium())
                        .foregroundStyle(palette.onBackground)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(palette.elevated.opacity(0.75), in: Capsule())
                }
                .padding(.bottom, 20)
            }
            .padding(.horizontal, 24)
        }
    }
}
