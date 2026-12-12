// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI

/// Layout constants shared by the root screens.
public enum AudenLayout {
    /// Scroll bottom padding. The iOS 26 tab bar and its accessory are native and inset the content
    /// themselves; before iOS 26 the floating pill bar and mini player are overlaid and need room.
    public static var bottomScrollPadding: CGFloat { AudenGlassSupport.isNative ? 24 : 150 }
}

public struct MainShellView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @EnvironmentObject private var authStore: YtMusicAuthStore
    @ObservedObject private var automixEngine = AutomixEngine.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var glassNamespace

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }
    private var navAccent: Color { theme.accent.navColor(isLightTheme: !isDark) }

    public var body: some View {
        shell
            .tint(accent)
            .sheet(isPresented: $router.isAccountSheetPresented) {
                AccountSheetView()
                    .environmentObject(router)
                    .environmentObject(theme)
                    .environmentObject(authStore)
            }
            .sheet(isPresented: Binding(
                get: { automixEngine.promptVisible && !router.isNowPlayingPresented },
                set: { if !$0 { automixEngine.dismissPrompt() } }
            )) {
                AutomixEngineAlertView()
                    .presentationDetents([.medium])
            }
            .fullScreenCover(isPresented: $router.isNowPlayingPresented) {
                NowPlayingSheetView(player: AudioPlayerEngine.shared)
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
    private var shell: some View {
        if #available(iOS 26, *) {
            nativeShell
        } else {
            legacyShell
        }
    }

    // MARK: iOS 26+ — native Liquid Glass tab bar, minimize on scroll, mini player as bottom accessory

    @available(iOS 26.0, *)
    private var nativeShell: some View {
        let selection = Binding<AppTab>(
            get: { router.selectedTab },
            set: { router.selectTab($0) }
        )
        return TabView(selection: selection) {
            Tab(AppTab.home.title, systemImage: AppTab.home.systemImage, value: AppTab.home) {
                rootStack(.home) { HomeRootView() }
            }
            Tab(AppTab.explore.title, systemImage: AppTab.explore.systemImage, value: AppTab.explore) {
                rootStack(.explore) { ExploreRootView() }
            }
            Tab(AppTab.library.title, systemImage: AppTab.library.systemImage, value: AppTab.library) {
                rootStack(.library) { LibraryRootView() }
            }
            Tab(AppTab.search.title, systemImage: AppTab.search.systemImage, value: AppTab.search, role: .search) {
                rootStack(.search) { SearchRootView() }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory {
            NativeMiniPlayerAccessory(player: AudioPlayerEngine.shared)
                .environmentObject(router)
                .environmentObject(theme)
                .environmentObject(artworkController)
        }
    }

    @available(iOS 26.0, *)
    private func rootStack<Root: View>(_ tab: AppTab, @ViewBuilder root: () -> Root) -> some View {
        NavigationStack(path: router.bindingForStack(of: tab)) {
            root()
                .navigationDestination(for: AppRoute.self) { RouteDestinationView(route: $0) }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            AudenHaptics.light()
                            router.push(.dj)
                        } label: {
                            Image(systemName: "waveform.and.mic")
                        }
                        .accessibilityLabel("Auden DJ")
                    }
                }
                .audenSoftScrollEdge()
        }
    }

    // MARK: iOS 16–25 — Android's floating pill bar + pill mini player on the material fallback

    private var legacyShell: some View {
        ZStack(alignment: .bottom) {
            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 8) {
                miniPlayerBar
                floatingBottomBar
            }
            .padding(.horizontal, AudenMetrics.navGutter)
            .padding(.bottom, AudenMetrics.navLift)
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
        MiniPlayerPill(player: AudioPlayerEngine.shared, colors: colors) {
            router.isNowPlayingPresented = true
        }
    }

    /// `FloatingBottomBar.kt`: pill, 4pt inset, accent indicator at 14% that stretches 16% while it travels.
    private var floatingBottomBar: some View {
        HStack(spacing: 8) {
            FloatingPillTabBar(
                tabs: AppTab.allCases,
                selected: router.selectedTab,
                accent: navAccent,
                inactive: colors.onSurfaceVariant,
                reduceMotion: reduceMotion || theme.reduceAnimation
            ) { tab in
                AudenHaptics.selection()
                router.selectTab(tab)
            }

            Button {
                AudenHaptics.light()
                router.push(.dj)
            } label: {
                Image(systemName: "waveform.and.mic")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(navAccent)
                    .frame(width: 52, height: 52)
                    .audenGlass(in: Circle(), interactive: true, solidFill: colors.surface)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Auden DJ")
        }
    }
}

// MARK: - Mini player (shared content)

/// Android `MiniPlayer.kt`: 40pt art with 8pt corner, title/artist, 40pt glyph slots with 8pt gap.
private struct MiniPlayerContent: View {
    @ObservedObject var player: AudioPlayerEngine
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var artworkController: ArtworkController
    let colors: AppThemeColors
    let compact: Bool
    let open: () -> Void
    @State private var nextBounceCount = 0

    private var song: Song? { player.currentSong ?? router.activeSong }

    var body: some View {
        HStack(spacing: AudenMetrics.miniTitleGap) {
            Button(action: open) {
                HStack(spacing: AudenMetrics.miniTitleGap) {
                    artwork
                        .id("art-\(song?.videoId ?? router.activeCoverPreset.rawValue)")
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song?.title ?? router.activeCoverPreset.title)
                            .audenFont(.titleMedium)
                            .foregroundStyle(colors.onBackground)
                            .lineLimit(1)
                        if !compact {
                            Text(song?.artist ?? router.activeCoverPreset.artist)
                                .audenFont(.labelMedium)
                                .foregroundStyle(colors.onSurfaceVariant)
                                .lineLimit(1)
                        }
                    }
                    .id(song?.videoId ?? router.activeCoverPreset.rawValue)
                    .transition(.asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .move(edge: .leading).combined(with: .opacity)
                    ))
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(MiniPlayerPressStyle())
            .accessibilityLabel("Mini reproductor")

            HStack(spacing: AudenMetrics.miniTransportGap) {
                Button {
                    AudenHaptics.light()
                    player.togglePlayPause()
                } label: {
                    Group {
                        if player.playbackState == .loading {
                            ProgressView().controlSize(.small)
                        } else if #available(iOS 17, *) {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(colors.onBackground)
                                .contentTransition(.symbolEffect(.replace))
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(colors.onBackground)
                        }
                    }
                    .frame(width: AudenMetrics.miniGlyphSlot, height: AudenMetrics.miniGlyphSlot)
                    .contentShape(Rectangle())
                }
                .buttonStyle(MiniPlayerPressStyle())
                .accessibilityLabel(player.isPlaying ? "Pausar" : "Reproducir")

                if !compact {
                    Button {
                        AudenHaptics.light()
                        nextBounceCount += 1
                        player.nextTrack()
                    } label: {
                        Group {
                            if #available(iOS 17, *) {
                                Image(systemName: "forward.fill")
                                    .symbolEffect(.bounce, value: nextBounceCount)
                            } else {
                                Image(systemName: "forward.fill")
                            }
                        }
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(colors.onBackground)
                        .frame(width: AudenMetrics.miniGlyphSlot, height: AudenMetrics.miniGlyphSlot)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(MiniPlayerPressStyle())
                    .accessibilityLabel("Siguiente")
                }
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.84), value: song?.videoId)
        .onAppear { syncArtwork() }
        .onChange(of: song?.videoId) { _ in syncArtwork() }
        .onReceive(player.$timeline) { _ in syncArtwork() }
        .onReceive(player.$currentIndex) { _ in syncArtwork() }
        .gesture(
            DragGesture(minimumDistance: 18)
                .onEnded { value in
                    if value.translation.height < -24 && abs(value.translation.height) > abs(value.translation.width) {
                        AudenHaptics.light()
                        open()
                    } else if abs(value.translation.width) > 42 && abs(value.translation.width) > abs(value.translation.height) * 1.3 {
                        AudenHaptics.light()
                        if value.translation.width < 0 {
                            player.nextTrack()
                        } else {
                            player.previousTrack()
                        }
                    }
                }
        )
    }

    private func syncArtwork() {
        if let song,
           let urlStr = song.artworkAt(Song.cardArtPx) ?? song.thumbnailUrl,
           let url = URL(string: urlStr) {
            artworkController.load(source: .remote(url))
        }
    }

    @ViewBuilder
    private var artwork: some View {
        if let song {
            RemoteArtworkView(urlString: song.thumbnailUrl, px: Song.rowArtPx, cornerRadius: AudenMetrics.miniArtCorner)
                .frame(width: AudenMetrics.miniArt, height: AudenMetrics.miniArt)
        } else {
            RoundedRectangle(cornerRadius: AudenMetrics.miniArtCorner, style: .continuous)
                .fill(LinearGradient(colors: router.activeCoverPreset.gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: AudenMetrics.miniArt, height: AudenMetrics.miniArt)
                .overlay(Image(systemName: "music.note").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white.opacity(0.9)))
        }
    }
}

private struct MiniPlayerPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .opacity(configuration.isPressed ? 0.86 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

private struct MiniProgressHairline: View {
    let player: AudioPlayerEngine
    let tint: Color
    @State private var fraction: Double = 0

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(tint.opacity(0.14))
                    .frame(height: 2)
                Capsule()
                    .fill(tint.opacity(0.68))
                    .frame(width: max(2, w * CGFloat(fraction)), height: 2)
            }
        }
        .frame(height: 2)
        .onAppear { updateFraction(position: player.livePositionSeconds(), total: player.duration) }
        .onReceive(player.positionSubject) { time in
            updateFraction(position: time, total: player.duration)
        }
        .onReceive(player.$duration) { total in
            updateFraction(position: player.livePositionSeconds(), total: total)
        }
    }

    private func updateFraction(position: TimeInterval, total: TimeInterval) {
        let next = total > 0.5 ? min(max(position / total, 0), 1) : 0
        if abs(next - fraction) > 0.002 {
            fraction = next
        }
    }
}

/// Pill mini player for iOS < 26 (Android: `RoundedCornerShape(percent = 50)`, 0.5dp white 10% border).
private struct MiniPlayerPill: View {
    @ObservedObject var player: AudioPlayerEngine
    let colors: AppThemeColors
    let open: () -> Void

    var body: some View {
        MiniPlayerContent(player: player, colors: colors, compact: false, open: open)
            .padding(.horizontal, AudenMetrics.miniPadH)
            .padding(.vertical, AudenMetrics.miniPadV)
            .overlay(alignment: .bottom) {
                MiniProgressHairline(player: player, tint: colors.onBackground)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 2)
            }
            .audenGlass(
                in: Capsule(),
                solidFill: colors.surface,
                edgeWidth: AudenMetrics.miniEdgeWidth,
                edgeOpacity: AudenMetrics.miniEdgeOpacity
            )
    }
}

/// Content of `.tabViewBottomAccessory` (iOS 26): the system draws the glass and morphs it with the tab bar.
@available(iOS 26.0, *)
private struct NativeMiniPlayerAccessory: View {
    @ObservedObject var player: AudioPlayerEngine
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        MiniPlayerContent(
            player: player,
            colors: .resolve(isDark: theme.isDark(systemScheme: colorScheme)),
            compact: placement == .inline
        ) {
            router.isNowPlayingPresented = true
        }
        .padding(.horizontal, AudenMetrics.miniPadH)
    }
}

// MARK: - Floating pill tab bar (iOS < 26)

private struct FloatingPillTabBar: View {
    let tabs: [AppTab]
    let selected: AppTab
    let accent: Color
    let inactive: Color
    let reduceMotion: Bool
    let onSelect: (AppTab) -> Void

    @Namespace private var indicatorSpace
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: AudenMetrics.tabGap) {
            ForEach(tabs) { tab in
                let isSelected = selected == tab
                Button { onSelect(tab) } label: {
                    VStack(spacing: 1) {
                        Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage)
                            .font(.system(size: 22, weight: isSelected ? .semibold : .regular))
                            .frame(height: AudenMetrics.tabIconSize)
                        Text(tab.title)
                            .font(.system(size: AudenMetrics.tabLabelSize, weight: .medium))
                            .tracking(AudenMetrics.tabLabelTracking)
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? accent : inactive)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(accent.opacity(AudenMetrics.indicatorOpacity))
                                .matchedGeometryEffect(id: "indicator", in: indicatorSpace)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(AudenMetrics.pillInset)
        .animation(reduceMotion ? nil : .audenGlassSpring, value: selected)
        .audenGlass(in: Capsule(), solidFill: colorScheme == .dark ? Color(rgb: 0x0D0D0F) : Color(rgb: 0xF7F7F9))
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
                                    .audenFont(.titleMedium)
                                    .foregroundStyle(colors.onBackground)
                                if let email = authStore.account?.email, !email.isEmpty {
                                    Text(email)
                                        .audenFont(.bodyMedium)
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
                                                    .audenFont(.labelMedium)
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

