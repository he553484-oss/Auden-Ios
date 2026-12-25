// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI

public struct HomeRootView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @EnvironmentObject private var authStore: YtMusicAuthStore
    @StateObject private var viewModel = HomeFeedViewModel()
    @ObservedObject private var dj = DjSessionManager.shared
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        let featuredSize = AudenDeviceLayout.featuredCardSize(for: UIScreen.main.bounds.width)
        let standardSide = AudenDeviceLayout.standardCardSide(for: UIScreen.main.bounds.width)

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if viewModel.isLoading && viewModel.shelves.isEmpty {
                    VStack(alignment: .leading, spacing: 22) {
                        HStack(spacing: 14) {
                            AudenShimmerBox(cornerRadius: 18)
                                .frame(width: featuredSize.width, height: featuredSize.height)
                            AudenShimmerBox(cornerRadius: 18)
                                .frame(width: featuredSize.width, height: featuredSize.height)
                        }
                        .padding(.leading, 20)

                        djHomeBanner
                            .padding(.horizontal, 20)

                        VStack(alignment: .leading, spacing: 12) {
                            AudenShimmerBox(cornerRadius: 8)
                                .frame(width: 190, height: 22)
                                .padding(.horizontal, 20)
                            HStack(spacing: 14) {
                                AudenShimmerBox(cornerRadius: 12)
                                    .frame(width: standardSide, height: standardSide)
                                AudenShimmerBox(cornerRadius: 12)
                                    .frame(width: standardSide, height: standardSide)
                            }
                            .padding(.leading, 20)
                        }
                    }
                    .audenSmoothReveal()
                } else if let err = viewModel.errorMessage, viewModel.shelves.isEmpty {
                    djHomeBanner
                        .padding(.horizontal, 20)
                    VStack(spacing: 10) {
                        Text(err)
                            .audenFont(.bodyMedium)
                            .foregroundStyle(colors.onSurfaceVariant)
                            .multilineTextAlignment(.center)
                        Button("Reintentar") {
                            AudenHaptics.light()
                            Task { await viewModel.reload() }
                        }
                        .audenGlassButtonStyle(prominent: true)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 24)
                } else {
                    ForEach(Array(viewModel.shelves.enumerated()), id: \.element.id) { idx, shelf in
                        HomeShelfSectionView(
                            shelf: shelf,
                            colors: colors,
                            accent: accent,
                            isFeatured: idx == 0 && shelf.layout != .list,
                            horizontalInset: 20,
                            onSelectItem: { router.openShelfItem($0, artworkController: artworkController) },
                            onShowAll: { router.push(.shelfShowAll(shelf)) }
                        )
                        .audenStaggeredAppear(index: idx, offsetY: 16)
                        if idx == 0 {
                            djHomeBanner
                                .audenPulseGlow(active: dj.isRunning || dj.isBusy, color: accent, radius: 14)
                                .padding(.horizontal, 20)
                                .audenStaggeredAppear(index: 1, offsetY: 12)
                        }
                    }

                    Button {
                        AudenHaptics.light()
                        Task { await viewModel.loadMoreIfNeeded() }
                    } label: {
                        HStack {
                            Spacer()
                            if viewModel.isLoadingMore {
                                ProgressView()
                            } else {
                                Text("Cargar más recomendaciones")
                                    .audenFont(.labelMedium)
                                    .foregroundStyle(accent)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(AudenRowPressStyle())
                    .padding(.horizontal, 20)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, AudenLayout.bottomScrollPadding)
            .animation(.audenAppleSpring, value: viewModel.shelves.count)
            .animation(.audenMorphSpring, value: viewModel.isLoading)
        }
        .refreshable {
            await viewModel.reload()
        }
        .background(colors.background.ignoresSafeArea())
        .navigationTitle("Inicio")
        .navigationBarTitleDisplayMode(.large)
        .audenSoftScrollEdge()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                AccountAvatarToolbarButton()
            }
        }
        .task(id: authStore.isSignedIn) {
            await authStore.applyToClient()
            await viewModel.loadIfNeeded()
        }
    }

    private var djHomeBanner: some View {
        Button {
            AudenHaptics.light()
            router.push(.dj)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "waveform.and.mic")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(accent, in: Circle())
                    .audenPulseGlow(active: dj.isRunning || dj.isBusy, color: accent, radius: 10)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Auden DJ")
                        .audenFont(.titleMedium)
                        .foregroundStyle(colors.onBackground)
                    Text(dj.currentScriptText ?? "Mezcla inteligente para ti")
                        .audenFont(.labelSmall)
                        .foregroundStyle(colors.onSurfaceVariant)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .audenGlass(
                in: Capsule(),
                interactive: true,
                tint: accent.opacity(0.10),
                solidFill: colors.surface
            )
        }
        .buttonStyle(AudenCardPressStyle())
    }
}

private struct AccountAvatarToolbarButton: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var authStore: YtMusicAuthStore
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    var body: some View {
        Button {
            AudenHaptics.light()
            router.isAccountSheetPresented = true
        } label: {
            if let avatar = authStore.account?.thumbnailUrl {
                RemoteArtworkView(urlString: avatar, px: 96, cornerRadius: 17, isCircle: true)
                    .frame(width: 34, height: 34)
                    .overlay(Circle().strokeBorder(colors.outline.opacity(0.65), lineWidth: 0.75))
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(accent)
            }
        }
        .buttonStyle(AudenIconBounceButtonStyle(pressedScale: 0.88))
        .accessibilityLabel("Cuenta y Ajustes")
    }
}

public struct ExploreRootView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @StateObject private var viewModel = ExploreFeedViewModel()
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        let standardSide = AudenDeviceLayout.standardCardSide(for: UIScreen.main.bounds.width)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if viewModel.isLoading && viewModel.moodSections.isEmpty && viewModel.newReleases.isEmpty {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack(spacing: 14) {
                            AudenShimmerBox(cornerRadius: 12)
                                .frame(width: standardSide, height: standardSide)
                            AudenShimmerBox(cornerRadius: 12)
                                .frame(width: standardSide, height: standardSide)
                        }
                        .padding(.leading, 20)

                        ForEach(0..<4, id: \.self) { idx in
                            HStack(spacing: 12) {
                                AudenShimmerBox(cornerRadius: 8)
                                    .frame(width: 50, height: 50)
                                VStack(alignment: .leading, spacing: 6) {
                                    AudenShimmerBox(cornerRadius: 6)
                                        .frame(width: idx.isMultiple(of: 2) ? 190 : 150, height: 15)
                                    AudenShimmerBox(cornerRadius: 5)
                                        .frame(width: 110, height: 12)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 20)
                        }
                    }
                    .padding(.top, 8)
                } else {
                    ForEach(Array(viewModel.newReleases.enumerated()), id: \.element.id) { idx, shelf in
                        HomeShelfSectionView(
                            shelf: shelf,
                            colors: colors,
                            accent: accent,
                            horizontalInset: 20,
                            onSelectItem: { router.openShelfItem($0, artworkController: artworkController) },
                            onShowAll: { router.push(.shelfShowAll(shelf)) }
                        )
                        .audenStaggeredAppear(index: idx, offsetY: 14)
                    }

                    if !viewModel.chartSongs.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Éxitos del momento")
                                .audenFont(.headlineMedium)
                                .foregroundStyle(colors.onBackground)
                            ForEach(Array(viewModel.chartSongs.prefix(10).enumerated()), id: \.element.id) { rank, song in
                                HStack(spacing: 12) {
                                    Text("\(rank + 1)")
                                        .font(.system(size: 16, weight: .bold).monospacedDigit())
                                        .foregroundStyle(colors.onSurfaceVariant)
                                        .frame(width: 22, alignment: .center)

                                    SongRowView(
                                        song: song,
                                        isPlaying: router.activeSong?.videoId == song.videoId,
                                        colors: colors,
                                        accent: accent
                                    ) {
                                        AudenHaptics.light()
                                        router.selectSong(song, artworkController: artworkController)
                                    }
                                }
                                .audenStaggeredAppear(index: rank, offsetY: 10)
                                if rank < min(viewModel.chartSongs.count, 10) - 1 {
                                    Divider().padding(.leading, 88)
                                }
                            }
                        }
                        .padding(.horizontal, 20)
                    }

                    ForEach(viewModel.moodSections) { section in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(section.title)
                                .audenFont(.headlineMedium)
                                .foregroundStyle(colors.onBackground)
                            LazyVGrid(
                                columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                                spacing: 12
                            ) {
                                ForEach(Array(section.items.prefix(12).enumerated()), id: \.element.id) { idx, mood in
                                    let base = moodToneColor(mood)
                                    Button {
                                        AudenHaptics.light()
                                        router.push(.moodDetail(mood))
                                    } label: {
                                        ZStack(alignment: .topLeading) {
                                            LinearGradient(
                                                colors: [base, base.opacity(0.72), Color.black.opacity(0.55)],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                            LinearGradient(
                                                colors: [Color.black.opacity(0.24), .clear],
                                                startPoint: .top,
                                                endPoint: .center
                                            )
                                            HStack {
                                                RoundedRectangle(cornerRadius: 2)
                                                    .fill(base.opacity(0.95))
                                                    .frame(width: 5)
                                                Spacer()
                                            }
                                            .opacity(0.28)
                                            Text(mood.title)
                                                .audenFont(.titleMedium)
                                                .fontWeight(.bold)
                                                .foregroundStyle(.white)
                                                .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                                .padding(.horizontal, 14)
                                                .padding(.vertical, 12)
                                        }
                                        .aspectRatio(1.72, contentMode: .fit)
                                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                                        )
                                        .audenStaggeredAppear(index: idx, offsetY: 12)
                                    }
                                    .buttonStyle(AudenCardPressStyle())
                                }
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, AudenLayout.bottomScrollPadding)
            .animation(.audenAppleSpring, value: viewModel.moodSections.count + viewModel.chartSongs.count)
        }
        .refreshable { await viewModel.reload() }
        .background(colors.background.ignoresSafeArea())
        .navigationTitle("Explorar")
        .navigationBarTitleDisplayMode(.large)
        .audenSoftScrollEdge()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                AccountAvatarToolbarButton()
            }
        }
        .task { await viewModel.loadIfNeeded() }
    }

    private func moodToneColor(_ mood: MoodGenre) -> Color {
        if let raw = mood.stripeColor {
            return Color(rgb: UInt32(truncatingIfNeeded: raw & 0x00FFFFFF))
        }
        let fallbacks: [UInt32] = [0xCC6A55, 0xC07A92, 0x9C8AC0, 0x8090C8, 0xD0A060, 0x6A88B0, 0x7AAED0, 0x86B890]
        let hash = mood.title.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFFFFFF }
        return Color(rgb: fallbacks[hash % fallbacks.count])
    }
}

public struct LibraryRootView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @EnvironmentObject private var authStore: YtMusicAuthStore
    @StateObject private var viewModel = LibraryViewModel()
    @ObservedObject private var favorites = FavoriteSongsStore.shared
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(spacing: 0) {
                    LibraryCategoryRow(
                        title: "Favoritos",
                        icon: "star.fill",
                        accent: accent,
                        colors: colors,
                        badge: favorites.songs.isEmpty ? nil : "\(favorites.songs.count)"
                    ) {
                        router.push(.favorites)
                    }
                    .audenStaggeredAppear(index: 0, offsetY: 8)
                    Divider().padding(.leading, 36)
                    LibraryCategoryRow(title: "Auden DJ", icon: "waveform.and.mic", accent: accent, colors: colors) {
                        router.push(.dj)
                    }
                    .audenStaggeredAppear(index: 1, offsetY: 8)
                    Divider().padding(.leading, 36)
                    LibraryCategoryRow(title: "Canciones locales", icon: "music.note", accent: accent, colors: colors) {
                        router.push(.localLibrary(.songs))
                    }
                    .audenStaggeredAppear(index: 2, offsetY: 8)
                    Divider().padding(.leading, 36)
                    LibraryCategoryRow(title: "Géneros", icon: "guitars.fill", accent: accent, colors: colors) {
                        router.push(.localLibrary(.genres))
                    }
                    .audenStaggeredAppear(index: 3, offsetY: 8)
                    Divider().padding(.leading, 36)
                    LibraryCategoryRow(title: "Carpetas", icon: "folder.fill", accent: accent, colors: colors) {
                        router.push(.localLibrary(.folders))
                    }
                    .audenStaggeredAppear(index: 4, offsetY: 8)
                    Divider().padding(.leading, 36)
                    LibraryCategoryRow(title: "Playlists locales", icon: "music.note.list", accent: accent, colors: colors) {
                        router.push(.localLibrary(.playlists))
                    }
                    .audenStaggeredAppear(index: 5, offsetY: 8)
                    Divider().padding(.leading, 36)
                    LibraryCategoryRow(title: "Descargas", icon: "arrow.down.circle.fill", accent: accent, colors: colors) {
                        router.push(.downloads)
                    }
                    .audenStaggeredAppear(index: 6, offsetY: 8)
                    Divider().padding(.leading, 36)
                    LibraryCategoryRow(title: "Ecualizador", icon: "slider.vertical.3", accent: accent, colors: colors) {
                        router.push(.equalizer)
                    }
                    .audenStaggeredAppear(index: 7, offsetY: 8)
                }
                .padding(.horizontal, 18)

                if !authStore.isSignedIn {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("YouTube Music")
                            .audenFont(.headlineMedium)
                            .foregroundStyle(colors.onBackground)
                        Text("Inicia sesión para ver tus playlists, álbumes guardados, artistas y Me gusta.")
                            .audenFont(.bodyMedium)
                            .foregroundStyle(colors.onSurfaceVariant)
                        Button {
                            AudenHaptics.light()
                            router.isAccountSheetPresented = true
                        } label: {
                            Text("Iniciar sesión")
                                .audenFont(.titleMedium)
                                .padding(.horizontal, 10)
                        }
                        .audenGlassButtonStyle(prominent: true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(colors.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .padding(.horizontal, 18)
                    .audenStaggeredAppear(index: 8, offsetY: 12)
                } else if viewModel.isLoading && viewModel.libraryPage == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
                } else if let lib = viewModel.libraryPage {
                    if !lib.likedSongs.isEmpty {
                        Button {
                            AudenHaptics.light()
                            router.push(.browseDetail(
                                browseId: YtMusicRepository.likedMusicBrowseId,
                                title: "Música que te gusta",
                                subtitle: "\(lib.likedSongs.count)+ canciones",
                                thumbnailUrl: lib.likedSongs.first?.thumbnailUrl
                            ))
                        } label: {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(accent.opacity(0.2))
                                    .frame(width: 56, height: 56)
                                    .overlay(Image(systemName: "heart.fill").foregroundStyle(accent))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Música que te gusta")
                                        .audenFont(.titleMedium)
                                        .foregroundStyle(colors.onBackground)
                                    Text("\(lib.likedSongs.count) pistas cargadas")
                                        .audenFont(.bodyMedium)
                                        .foregroundStyle(colors.onSurfaceVariant)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(colors.onSurfaceVariant)
                            }
                            .padding(14)
                            .background(colors.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        }
                        .buttonStyle(AudenCardPressStyle())
                        .padding(.horizontal, 18)
                        .audenStaggeredAppear(index: 8, offsetY: 12)
                    }

                    ForEach(Array(lib.shelves.enumerated()), id: \.element.id) { sIdx, shelf in
                        HomeShelfSectionView(
                            shelf: shelf,
                            colors: colors,
                            accent: accent,
                            horizontalInset: 18,
                            onSelectItem: { router.openShelfItem($0, artworkController: artworkController) },
                            onShowAll: { router.push(.shelfShowAll(shelf)) }
                        )
                        .audenStaggeredAppear(index: 9 + sIdx, offsetY: 14)
                    }
                }
            }
            .padding(.top, 12)
            .padding(.bottom, AudenLayout.bottomScrollPadding)
        }
        .refreshable {
            if authStore.isSignedIn { await viewModel.reload() }
        }
        .background(colors.background.ignoresSafeArea())
        .navigationTitle("Biblioteca")
        .audenSoftScrollEdge()
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    AudenHaptics.light()
                    router.push(.transfer)
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .foregroundStyle(accent)
                }
                .buttonStyle(AudenIconBounceButtonStyle())
                .accessibilityLabel("Importar desde Spotify")
                Button {
                    AudenHaptics.light()
                    router.push(.settings)
                } label: {
                    Image(systemName: "gearshape.fill")
                        .foregroundStyle(accent)
                }
                .buttonStyle(AudenIconBounceButtonStyle())
                .accessibilityLabel("Ajustes")
            }
        }
        .task(id: authStore.isSignedIn) {
            if authStore.isSignedIn {
                await authStore.applyToClient()
                await viewModel.reload()
            }
        }
    }
}

public struct SearchRootView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @StateObject private var viewModel = SearchViewModel()
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var searchFilterNamespace

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                AudenGlassContainer(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(SearchFilter.allCases) { item in
                                let selected = viewModel.filter == item
                                Button {
                                    AudenHaptics.selection()
                                    withAnimation(.audenGlassSpring) {
                                        viewModel.filter = item
                                    }
                                    if !viewModel.query.isEmpty {
                                        viewModel.submitSearch()
                                    }
                                } label: {
                                    Text(item.label)
                                        .audenFont(.labelMedium)
                                        .foregroundStyle(selected ? .white : colors.onBackground)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background {
                                            if selected {
                                                Capsule()
                                                    .fill(accent)
                                                    .matchedGeometryEffect(id: "searchFilterPill", in: searchFilterNamespace)
                                            } else {
                                                Capsule()
                                                    .fill(colors.surfaceVariant)
                                            }
                                        }
                                }
                                .buttonStyle(AudenIconBounceButtonStyle(pressedScale: 0.93))
                            }
                        }
                        .padding(.horizontal, { () -> CGFloat in
                            if #available(iOS 17, *) { return 0 }
                            return 18
                        }())
                    }
                    .audenHorizontalMargins(18)
                }
                .animation(.audenGlassSpring, value: viewModel.filter)

                if viewModel.isLoading {
                    VStack(spacing: 12) {
                        ForEach(0..<6, id: \.self) { idx in
                            HStack(spacing: 12) {
                                AudenShimmerBox(cornerRadius: 8)
                                    .frame(width: 50, height: 50)
                                VStack(alignment: .leading, spacing: 6) {
                                    AudenShimmerBox(cornerRadius: 6)
                                        .frame(width: idx.isMultiple(of: 2) ? 185 : 145, height: 15)
                                    AudenShimmerBox(cornerRadius: 5)
                                        .frame(width: 110, height: 12)
                                }
                                Spacer()
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 6)
                    .transition(.opacity)
                } else if !viewModel.results.isEmpty {
                    LazyVStack(spacing: 12) {
                        ForEach(Array(viewModel.results.enumerated()), id: \.element.id) { idx, item in
                            searchResultRow(item)
                                .audenStaggeredAppear(index: idx, offsetY: 10)
                        }
                        Button {
                            Task { await viewModel.loadMoreIfNeeded() }
                        } label: {
                            if viewModel.isLoadingMore {
                                ProgressView()
                            } else {
                                Text("Cargar más resultados")
                                    .audenFont(.labelMedium)
                                    .foregroundStyle(accent)
                            }
                        }
                        .buttonStyle(AudenRowPressStyle())
                        .padding(.vertical, 8)
                    }
                    .padding(.horizontal, 18)
                    .transition(.opacity)
                } else if !viewModel.query.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        if !viewModel.typeaheadResults.isEmpty {
                            Text("Coincidencias rápidas")
                                .audenFont(.titleMedium)
                                .foregroundStyle(colors.onSurfaceVariant)
                            ForEach(Array(viewModel.typeaheadResults.enumerated()), id: \.element.id) { idx, item in
                                searchResultRow(item)
                                    .audenStaggeredAppear(index: idx, offsetY: 8)
                            }
                        }
                        if !viewModel.suggestions.isEmpty {
                            Text("Sugerencias")
                                .audenFont(.titleMedium)
                                .foregroundStyle(colors.onSurfaceVariant)
                            ForEach(Array(viewModel.suggestions.enumerated()), id: \.element) { idx, suggestion in
                                Button {
                                    viewModel.submitSearch(suggestion)
                                } label: {
                                    HStack {
                                        Image(systemName: "magnifyingglass")
                                            .foregroundStyle(colors.onSurfaceVariant)
                                        Text(suggestion)
                                            .foregroundStyle(colors.onBackground)
                                        Spacer()
                                    }
                                    .padding(.vertical, 6)
                                    .audenStaggeredAppear(index: idx, offsetY: 8)
                                }
                                .buttonStyle(AudenRowPressStyle())
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .transition(.opacity)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Explorar categorías")
                            .audenFont(.headlineMedium)
                            .foregroundStyle(colors.onBackground)
                            .padding(.top, 4)

                        let browseCategories: [(title: String, icon: String, color: UInt32)] = [
                            ("Éxitos de hoy", "flame.fill", 0xFA2D48),
                            ("Pop Latino", "music.mic", 0xFF6B35),
                            ("Urbano y Reggaetón", "bolt.fill", 0x8E44AD),
                            ("Rock", "guitars.fill", 0xC0392B),
                            ("Chill", "moon.stars.fill", 0x16A085),
                            ("Electrónica", "waveform", 0x2980B9),
                            ("Para entrenar", "figure.run", 0xD35400),
                            ("Clásicos", "opticaldisc", 0x34495E)
                        ]

                        LazyVGrid(
                            columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                            spacing: 12
                        ) {
                            ForEach(Array(browseCategories.enumerated()), id: \.element.title) { idx, cat in
                                let c = Color(rgb: cat.color)
                                Button {
                                    AudenHaptics.light()
                                    viewModel.submitSearch(cat.title)
                                } label: {
                                    ZStack(alignment: .bottomLeading) {
                                        LinearGradient(
                                            colors: [c.opacity(0.88), c, Color.black.opacity(0.45)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                        Image(systemName: cat.icon)
                                            .font(.system(size: 32, weight: .bold))
                                            .foregroundStyle(.white.opacity(0.22))
                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                                            .padding(12)
                                        Text(cat.title)
                                            .audenFont(.titleMedium)
                                            .fontWeight(.bold)
                                            .foregroundStyle(.white)
                                            .lineLimit(2)
                                            .padding(14)
                                    }
                                    .aspectRatio(1.68, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                                    )
                                    .audenStaggeredAppear(index: idx, offsetY: 12)
                                }
                                .buttonStyle(AudenCardPressStyle())
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                }

                if let error = viewModel.errorMessage {
                    VStack(spacing: 8) {
                        Text(error)
                            .audenFont(.bodyMedium)
                            .foregroundStyle(colors.accentRed)
                        Button("Reintentar") {
                            AudenHaptics.light()
                            viewModel.submitSearch()
                        }
                        .audenGlassButtonStyle()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, AudenLayout.bottomScrollPadding)
            .animation(.audenAppleSpring, value: viewModel.isLoading)
            .animation(.audenAppleSpring, value: viewModel.results.count)
        }
        .background(colors.background.ignoresSafeArea())
        .navigationTitle("Buscar")
        .audenSoftScrollEdge()
        .searchable(text: $viewModel.query, prompt: "Artistas, canciones, letras y más")
        .onChange(of: viewModel.query) { newValue in
            viewModel.onQueryChanged(newValue)
        }
        .onSubmit(of: .search) {
            viewModel.submitSearch()
        }
    }

    @ViewBuilder
    private func searchResultRow(_ item: SearchResult) -> some View {
        switch item {
        case .topTrack(let song), .track(let song):
            SongRowView(
                song: song,
                isPlaying: router.activeSong?.videoId == song.videoId,
                colors: colors,
                accent: accent
            ) {
                router.selectSong(song, artworkController: artworkController)
            }
        case .browse(let browse):
            Button {
                router.openBrowseItem(browse, artworkController: artworkController)
            } label: {
                HStack(spacing: 12) {
                    RemoteArtworkView(
                        urlString: browse.thumbnailUrl,
                        px: Song.rowArtPx,
                        cornerRadius: 8,
                        isCircle: browse.type == .artist
                    )
                    .frame(width: 50, height: 50)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(browse.title)
                            .audenFont(.titleMedium)
                            .foregroundStyle(colors.onBackground)
                            .lineLimit(1)
                        Text(browse.subtitle)
                            .audenFont(.bodyMedium)
                            .foregroundStyle(colors.onSurfaceVariant)
                            .lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(colors.onSurfaceVariant)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(AudenRowPressStyle())
        }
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
        case .browseDetail(let browseId, let title, let subtitle, let thumb):
            BrowseDetailView(browseId: browseId, initialTitle: title, initialSubtitle: subtitle, initialThumbnail: thumb)
        case .artistDetail(let browseId, let name, let thumb):
            ArtistDetailView(browseId: browseId, initialName: name, initialThumbnail: thumb)
        case .moodDetail(let mood):
            MoodDetailView(mood: mood)
        case .shelfShowAll(let shelf):
            ShelfShowAllView(shelf: shelf)
        case .equalizer:
            EqualizerView()
        case .localLibrary(let tab):
            LocalLibraryView(initialTab: tab)
        case .localPlaylist(let id):
            LocalPlaylistDetailView(playlistId: id)
        case .downloads:
            DownloadManagerSheet(embedded: true)
        case .dj:
            DjHubView()
        case .transfer:
            SpotifyTransferView()
        case .accountScrobbling:
            ScrobblingSettingsView()
        case .listenTogether:
            ListenTogetherView()
        case .sources:
            SourcesSettingsView()
        case .replay, .history:
            ReplayAndHistoryView()
        case .favorites:
            FavoritesListView()
        case .moods:
            ExploreRootView()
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
                blurredImage: artworkController.blurredImage,
                appleMusicImage: artworkController.appleMusicBackdropImage,
                palette: palette,
                seed: artworkController.seed,
                topBandLuminance: artworkController.seed?.topBandLuminance,
                isDark: isDark,
                reduceAnimation: theme.reduceAnimation,
                isPlaying: false,
                style: theme.playerBackdropStyle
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
                        .audenStaggeredAppear(index: 0, offsetY: 16)

                    VStack(spacing: 6) {
                        Text(title)
                            .audenFont(.headlineMedium)
                            .foregroundStyle(palette.onBackground)
                        Text(subtitle)
                            .audenFont(.bodyLarge)
                            .foregroundStyle(palette.onBackgroundVariant)
                    }
                    .audenStaggeredAppear(index: 1, offsetY: 12)

                    Button {
                        AudenHaptics.medium()
                        router.isNowPlayingPresented = true
                    } label: {
                        Label("Abrir reproductor", systemImage: "play.fill")
                            .audenFont(.titleMedium)
                            .foregroundStyle(palette.onBackground)
                            .padding(.horizontal, 26)
                            .padding(.vertical, 12)
                            .background(palette.elevated, in: Capsule())
                    }
                    .buttonStyle(AudenCardPressStyle())
                    .audenStaggeredAppear(index: 2, offsetY: 12)
                }
                .padding(.horizontal, 20)
                .padding(.top, 24)
                .padding(.bottom, AudenLayout.bottomScrollPadding)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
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
                ForEach(Array(SettingsCategory.allCases.enumerated()), id: \.element.id) { idx, category in
                    settingsNavRow(
                        index: idx,
                        title: category.title,
                        icon: category.systemImage,
                        tileColor: categoryColor(category)
                    ) {
                        router.push(.settingsSection(category))
                    }
                }
            }
            .listRowBackground(colors.surface)

            Section("Herramientas y extras") {
                settingsNavRow(index: 0, title: "Fuentes de música (JioSaavn / Addons)", icon: "server.rack", tileColor: Color(rgb: 0x0A84FF)) {
                    router.push(.sources)
                }
                settingsNavRow(index: 1, title: "Escuchar juntos (WebSocket)", icon: "person.2.wave.2.fill", tileColor: Color(rgb: 0xBF5AF2)) {
                    router.push(.listenTogether)
                }
                settingsNavRow(index: 2, title: "Scrobbling (Last.fm / ListenBrainz)", icon: "waveform.path.ecg", tileColor: Color(rgb: 0xFF9F0A)) {
                    router.push(.accountScrobbling)
                }
                settingsNavRow(index: 3, title: "Importar desde Spotify", icon: "arrow.triangle.2.circlepath", tileColor: Color(rgb: 0x1DB954)) {
                    router.push(.transfer)
                }
                settingsNavRow(index: 4, title: "Gestor de descargas", icon: "arrow.down.circle", tileColor: Color(rgb: 0x30D158)) {
                    router.push(.downloads)
                }
                settingsNavRow(index: 5, title: "Historial y Replay", icon: "clock.arrow.circlepath", tileColor: Color(rgb: 0x5E5CE6)) {
                    router.push(.replay)
                }
                settingsNavRow(index: 6, title: "Ecualizador de 10 bandas", icon: "slider.vertical.3", tileColor: Color(rgb: 0xFF375F)) {
                    router.push(.equalizer)
                }
            }
            .listRowBackground(colors.surface)
        }
        .scrollContentBackground(.hidden)
        .background(colors.background.ignoresSafeArea())
        .tint(accent)
        .navigationTitle("Ajustes")
        .audenSoftScrollEdge()
    }

    private func categoryColor(_ category: SettingsCategory) -> Color {
        switch category {
        case .appearance: return accent
        case .playback: return Color(rgb: 0xFF375F)
        case .lyrics: return Color(rgb: 0xBF5AF2)
        case .downloads: return Color(rgb: 0x30D158)
        case .accounts: return Color(rgb: 0x0A84FF)
        case .about: return Color(rgb: 0x636366)
        }
    }

    private func settingsNavRow(index: Int, title: String, icon: String, tileColor: Color, action: @escaping () -> Void) -> some View {
        Button {
            AudenHaptics.light()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(tileColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(title)
                    .foregroundStyle(colors.onBackground)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(colors.onSurfaceVariant.opacity(0.6))
            }
            .audenStaggeredAppear(index: index, offsetY: 8)
        }
        .buttonStyle(AudenRowPressStyle())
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
                Section {
                    ZStack {
                        FullCoverBlurredBackdrop(
                            image: nil,
                            blurredImage: nil,
                            appleMusicImage: nil,
                            palette: ArtworkPalette.fallback(isDark: isDark, accent: accent),
                            seed: ArtworkSeed(
                                dominant: RGBAColor(r: 0.24, g: 0.14, b: 0.56),
                                vibrant: RGBAColor(r: 0.96, g: 0.26, b: 0.45),
                                edge: RGBAColor(r: 0.12, g: 0.44, b: 0.86),
                                topBandLuminance: isDark ? 0.22 : 0.72,
                                meshColors: [
                                    RGBAColor(r: 0.96, g: 0.26, b: 0.45),
                                    RGBAColor(r: 0.25, g: 0.46, b: 0.94),
                                    RGBAColor(r: 0.64, g: 0.22, b: 0.84),
                                    RGBAColor(r: 0.16, g: 0.74, b: 0.80)
                                ]
                            ),
                            topBandLuminance: isDark ? 0.22 : 0.72,
                            isDark: isDark,
                            reduceAnimation: theme.reduceAnimation,
                            isPlaying: true,
                            style: theme.playerBackdropStyle,
                            reactive: theme.reactiveBackdrop,
                            mode: .lyricsFluid
                        )

                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(LinearGradient(colors: [accent, accent.opacity(0.45), .black.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 48, height: 48)
                                .overlay(Image(systemName: "music.note").foregroundStyle(.white))
                                .audenSpecularRim(cornerRadius: 10, opacity: 0.26)
                                .audenPulseGlow(active: true, color: accent, radius: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Auden · Estilo Apple Music")
                                    .audenFont(.titleMedium)
                                    .foregroundStyle(isDark ? .white : colors.onBackground)
                                Text("\(theme.playerBackdropStyle.displayName) · \(theme.typography.displayName) · \(theme.accent.displayName)")
                                    .audenFont(.labelSmall)
                                    .foregroundStyle(isDark ? .white.opacity(0.78) : colors.onSurfaceVariant)
                            }
                            Spacer()
                            Image(systemName: "play.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 30, height: 30)
                                .background(accent, in: Circle())
                                .audenSpecularRim(cornerRadius: 15, opacity: 0.28)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                    }
                    .frame(height: 82)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .audenSpecularRim(cornerRadius: 16, opacity: 0.20)
                    .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
                    .animation(.audenAppleSpring, value: theme.accent)
                    .animation(.audenAppleSpring, value: theme.playerBackdropStyle)
                    .animation(.audenAppleSpring, value: theme.reactiveBackdrop)
                    .animation(.audenSnappySpring, value: theme.typography)
                } header: {
                    Text("Vista previa")
                }
                .listRowBackground(Color.clear)

                Section("Tema") {
                    Picker("Modo", selection: $theme.mode.animation(.audenAppleSpring)) {
                        ForEach(ThemeMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Fondo del reproductor")
                            .audenFont(.bodyMedium)
                            .foregroundStyle(colors.onBackground)
                        Picker("Fondo del reproductor", selection: $theme.playerBackdropStyle.animation(.audenAppleSpring)) {
                            ForEach(PlayerBackdropStyle.allCases) { style in
                                Text(style.displayName).tag(style)
                            }
                        }
                        .pickerStyle(.segmented)
                        Text(theme.playerBackdropStyle.subtitle)
                            .audenFont(.labelSmall)
                            .foregroundStyle(colors.onSurfaceVariant)
                    }
                    .padding(.vertical, 2)

                    VStack(alignment: .leading, spacing: 3) {
                        Toggle("Portada desenfocada en Letras", isOn: $theme.blurredArtworkInLyrics.animation(.audenAppleSpring))
                        Text("Usa la misma carátula desenfocada detrás de las letras en lugar de colores planos")
                            .audenFont(.labelSmall)
                            .foregroundStyle(colors.onSurfaceVariant)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Toggle("Fondo reactivo al audio", isOn: $theme.reactiveBackdrop.animation(.audenAppleSpring))
                            .disabled(theme.reduceAnimation)
                        Text("El fondo respira y se mueve al ritmo de la canción")
                            .audenFont(.labelSmall)
                            .foregroundStyle(colors.onSurfaceVariant)
                    }

                    Picker("Tipografía", selection: $theme.typography) {
                        ForEach(AppTypographyMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    Toggle("Color dinámico por portada", isOn: $theme.dynamicArtworkTheme)
                    Toggle("Portada a pantalla completa", isOn: $theme.fullBleedArtwork)
                    Toggle("Portadas animadas (Apple Music)", isOn: $theme.animatedCoverArt)
                    VStack(alignment: .leading, spacing: 3) {
                        Toggle("Portada completa en pantalla de bloqueo", isOn: $theme.lockScreenFullArtwork)
                            .onChange(of: theme.lockScreenFullArtwork) { _ in
                                AudioPlayerEngine.shared.refreshNowPlayingArtwork()
                            }
                        Text("Muestra la carátula en pantalla completa al bloquear el iPhone (iOS 26+)")
                            .audenFont(.labelSmall)
                            .foregroundStyle(colors.onSurfaceVariant)
                    }
                    Toggle("Reducir animaciones", isOn: $theme.reduceAnimation)
                }
                .listRowBackground(colors.surface)

                Section("Color de acento") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 14) {
                        ForEach(AccentChoice.allCases) { choice in
                            let selected = theme.accent == choice
                            Button {
                                AudenHaptics.selection()
                                withAnimation(.audenBouncySpring) {
                                    theme.accent = choice
                                }
                            } label: {
                                Circle()
                                    .fill(choice.shown(isLightTheme: !isDark))
                                    .frame(width: 34, height: 34)
                                    .scaleEffect(selected ? 1.12 : 1.0)
                                    .overlay {
                                        if selected {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(.white)
                                                .transition(.scale.combined(with: .opacity))
                                        }
                                    }
                                    .overlay(
                                        Circle()
                                            .strokeBorder(colors.onBackground, lineWidth: selected ? 2.5 : 0)
                                            .padding(-4)
                                    )
                                    .animation(.audenBouncySpring, value: selected)
                            }
                            .buttonStyle(AudenIconBounceButtonStyle(pressedScale: 0.85))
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
            .audenSoftScrollEdge()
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
            .tint(accent)
            .audenSoftScrollEdge()
            .navigationTitle(category.title)

        case .lyrics:
            LyricsSettingsFormView(colors: colors, accent: accent)
                .navigationTitle(category.title)

        case .downloads:
            DownloadSettingsFormView(colors: colors, accent: accent)
                .navigationTitle(category.title)

        case .playback:
            PlaybackSettingsFormView()
                .scrollContentBackground(.hidden)
                .background(colors.background.ignoresSafeArea())
                .tint(accent)
                .audenSoftScrollEdge()
                .navigationTitle(category.title)

        case .accounts:
            AccountsSettingsFormView()
                .scrollContentBackground(.hidden)
                .background(colors.background.ignoresSafeArea())
                .tint(accent)
                .audenSoftScrollEdge()
                .navigationTitle(category.title)
        }
    }
}

private struct LyricsSettingsFormView: View {
    let colors: AppThemeColors
    let accent: Color
    @ObservedObject private var prefs = LyricsPreferences.shared
    @State private var isReordering = false

    var body: some View {
        List {
            Section("Comportamiento") {
                Toggle("Priorizar sincronización por palabra", isOn: $prefs.prioritizeSyllableSync)
                VStack(alignment: .leading, spacing: 6) {
                    let sec = Double(prefs.globalOffsetMs) / 1000.0
                    Text(String(format: "Desfase global: %+.1f s (%d ms)", sec, prefs.globalOffsetMs))
                        .audenFont(.bodyMedium).monospacedDigit()
                        .audenNumericTransition(value: prefs.globalOffsetMs)
                    Slider(
                        value: Binding(
                            get: { Double(prefs.globalOffsetMs) },
                            set: { prefs.globalOffsetMs = Int(($0 / 100.0).rounded() * 100) }
                        ),
                        in: -5000...5000,
                        step: 100
                    )
                }
            }
            .listRowBackground(colors.surface)

            Section {
                ForEach(prefs.sourceOrder) { source in
                    HStack(spacing: 12) {
                        Button {
                            AudenHaptics.selection()
                            withAnimation(.audenBouncySpring) {
                                prefs.toggleSource(source)
                            }
                        } label: {
                            Image(systemName: prefs.enabledSources.contains(source) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(prefs.enabledSources.contains(source) ? accent : colors.onSurfaceVariant)
                                .font(.title3)
                                .audenSymbolReplace()
                        }
                        .buttonStyle(AudenIconBounceButtonStyle())

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(source.label)
                                    .audenFont(.titleMedium)
                                    .foregroundStyle(colors.onBackground)
                                if source.wordSynced {
                                    Text("Palabra")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(accent.opacity(0.18), in: Capsule())
                                }
                            }
                            Text(source.detail)
                                .audenFont(.labelSmall)
                                .foregroundStyle(colors.onSurfaceVariant)
                        }
                    }
                    .deleteDisabled(true)
                }
                .onMove { indices, dest in
                    prefs.moveSources(from: indices, to: dest)
                }
            } header: {
                Text("Proveedores y orden")
            } footer: {
                Text("Toca «Ordenar» arriba para cambiar la prioridad, o el círculo para activar proveedores.")
            }
            .listRowBackground(colors.surface)
        }
        .environment(\.editMode, .constant(isReordering ? .active : .inactive))
        .scrollContentBackground(.hidden)
        .background(colors.background.ignoresSafeArea())
        .tint(accent)
        .audenSoftScrollEdge()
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
}

private struct QuickActionRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let accent: Color
    let colors: AppThemeColors
    let action: () -> Void

    var body: some View {
        Button {
            AudenHaptics.light()
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 36, height: 36)
                    .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .audenFont(.titleMedium)
                        .foregroundStyle(colors.onBackground)
                    Text(subtitle)
                        .audenFont(.bodyMedium)
                        .foregroundStyle(colors.onSurfaceVariant)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(colors.onSurfaceVariant)
            }
            .padding(14)
            .background(colors.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(AudenRowPressStyle())
    }
}

private struct LibraryCategoryRow: View {
    let title: String
    let icon: String
    let accent: Color
    let colors: AppThemeColors
    var badge: String? = nil
    let action: () -> Void

    var body: some View {
        Button {
            AudenHaptics.light()
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 22)
                Text(title)
                    .audenFont(.titleMedium)
                    .foregroundStyle(colors.onBackground)
                Spacer()
                if let badge, !badge.isEmpty {
                    Text(badge)
                        .audenFont(.labelMedium)
                        .foregroundStyle(colors.onSurfaceVariant)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(colors.surface, in: Capsule())
                        .audenNumericTransition(value: badge)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(colors.onSurfaceVariant)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(AudenRowPressStyle())
    }
}

public struct FavoritesListView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var theme: ThemeSettings
    @EnvironmentObject private var artworkController: ArtworkController
    @ObservedObject private var favorites = FavoriteSongsStore.shared
    @ObservedObject private var favoriteArtists = FavoriteArtistsStore.shared
    @ObservedObject private var player = AudioPlayerEngine.shared
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    private var isDark: Bool { theme.isDark(systemScheme: colorScheme) }
    private var colors: AppThemeColors { .resolve(isDark: isDark) }
    private var accent: Color { theme.accent.shown(isLightTheme: !isDark) }
    private var activeId: String? { player.currentSong?.videoId ?? router.activeSong?.videoId }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if favorites.songs.isEmpty && favoriteArtists.artists.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "star.slash")
                            .font(.system(size: 40))
                            .foregroundStyle(colors.onSurfaceVariant.opacity(0.65))
                            .audenPulseGlow(active: true, color: accent.opacity(0.4), radius: 14)
                        Text("Sin favoritos aún")
                            .audenFont(.headlineMedium)
                            .foregroundStyle(colors.onBackground)
                        Text("Pulsa la estrella en una canción, video o artista para guardarlo aquí.")
                            .audenFont(.bodyMedium)
                            .foregroundStyle(colors.onSurfaceVariant)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
                    .padding(.horizontal, 24)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else {
                    if !favoriteArtists.artists.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Artistas favoritos")
                                .audenFont(.titleLarge)
                                .foregroundStyle(colors.onBackground)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 14) {
                                    ForEach(favoriteArtists.artists) { artist in
                                        Button {
                                            AudenHaptics.light()
                                            router.push(.artistDetail(
                                                browseId: artist.browseId,
                                                name: artist.name,
                                                thumbnailUrl: artist.thumbnailUrl
                                            ))
                                        } label: {
                                            VStack(spacing: 8) {
                                                ZStack(alignment: .bottomTrailing) {
                                                    RemoteArtworkView(
                                                        urlString: artist.thumbnailUrl,
                                                        px: Song.cardArtPx,
                                                        cornerRadius: 48,
                                                        isCircle: true
                                                    )
                                                    .frame(width: 84, height: 84)
                                                    .shadow(color: .black.opacity(isDark ? 0.35 : 0.14), radius: 8, y: 4)

                                                    Image(systemName: "star.fill")
                                                        .font(.system(size: 11, weight: .bold))
                                                        .foregroundStyle(Color(rgb: 0xFFD60A))
                                                        .frame(width: 22, height: 22)
                                                        .background(colors.background.opacity(0.92), in: Circle())
                                                        .shadow(color: Color(rgb: 0xFFD60A).opacity(0.45), radius: 5)
                                                }

                                                Text(artist.name)
                                                    .audenFont(.labelMedium)
                                                    .foregroundStyle(colors.onBackground)
                                                    .lineLimit(1)
                                                    .frame(width: 86)
                                            }
                                        }
                                        .buttonStyle(AudenCardPressStyle())
                                        .contextMenu {
                                            Button(role: .destructive) {
                                                withAnimation(.audenAppleSpring) {
                                                    favoriteArtists.remove(artist.browseId)
                                                }
                                            } label: {
                                                Label("Quitar de favoritos", systemImage: "star.slash")
                                            }
                                        }
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                        .animation(.audenAppleSpring, value: favoriteArtists.artists.count)
                    }

                    if !favorites.songs.isEmpty {
                        if !favoriteArtists.artists.isEmpty {
                            Text("Canciones favoritas")
                                .audenFont(.titleLarge)
                                .foregroundStyle(colors.onBackground)
                        }

                        HStack(spacing: 12) {
                            Button {
                                AudenHaptics.medium()
                                router.playContext(
                                    songs: favorites.songs,
                                    startIndex: 0,
                                    artworkController: artworkController,
                                    source: QueueSource(title: "Favoritos", type: .queue)
                                )
                            } label: {
                                Label("Reproducir", systemImage: "play.fill")
                                    .audenFont(.titleMedium)
                                    .foregroundStyle(colors.onBackground)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 46)
                                    .audenGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous), interactive: true, solidFill: colors.surface)
                            }
                            .buttonStyle(AudenCardPressStyle())

                            Button {
                                AudenHaptics.medium()
                                if !player.shuffleEnabled {
                                    player.toggleShuffle()
                                }
                                let idx = Int.random(in: 0..<favorites.songs.count)
                                router.playContext(
                                    songs: favorites.songs,
                                    startIndex: idx,
                                    artworkController: artworkController,
                                    source: QueueSource(title: "Favoritos", type: .queue)
                                )
                            } label: {
                                Label("Aleatorio", systemImage: "shuffle")
                                    .audenFont(.titleMedium)
                                    .foregroundStyle(colors.onBackground)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 46)
                                    .audenGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous), interactive: true, solidFill: colors.surface)
                            }
                            .buttonStyle(AudenCardPressStyle())
                        }

                        LazyVStack(spacing: 12) {
                            ForEach(Array(favorites.songs.enumerated()), id: \.element.videoId) { idx, song in
                                HStack(spacing: 6) {
                                    SongRowView(
                                        song: song,
                                        isPlaying: activeId == song.videoId,
                                        colors: colors,
                                        accent: accent
                                    ) {
                                        AudenHaptics.light()
                                        router.playContext(
                                            songs: favorites.songs,
                                            startIndex: idx,
                                            artworkController: artworkController,
                                            source: QueueSource(title: "Favoritos", type: .queue)
                                        )
                                    }

                                    AppleMusicStarButton(
                                        isLiked: true,
                                        size: 16,
                                        hitSize: 32,
                                        inactiveColor: colors.onSurfaceVariant,
                                        accessibilityLabel: "Quitar de favoritos"
                                    ) {
                                        withAnimation(.audenBouncySpring) {
                                            _ = favorites.toggle(song)
                                        }
                                    }
                                }
                                .audenStaggeredAppear(index: idx, offsetY: 10)
                            }
                        }
                        .animation(.audenAppleSpring, value: favorites.songs.count)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, AudenLayout.bottomScrollPadding)
        }
        .background(colors.background.ignoresSafeArea())
        .tint(accent)
        .navigationTitle("Favoritos")
        .navigationBarTitleDisplayMode(.large)
        .audenSoftScrollEdge()
    }
}
