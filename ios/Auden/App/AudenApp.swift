// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI

@main
public struct AudenApp: App {
    @StateObject private var theme = ThemeSettings()
    @StateObject private var router = AppRouter()
    @StateObject private var artworkController = ArtworkController()
    @StateObject private var authStore = YtMusicAuthStore.shared
    @StateObject private var player = AudioPlayerEngine.shared
    @State private var audioStatus: BackgroundAudioStatus
    @Environment(\.scenePhase) private var scenePhase

    public init() {
        _audioStatus = State(initialValue: AudioSessionHelper.configurePlaybackSession())
        _ = ScrobblingService.shared
    }

    public var body: some Scene {
        WindowGroup {
            MainShellView()
                .environmentObject(theme)
                .environmentObject(router)
                .environmentObject(artworkController)
                .environmentObject(authStore)
                .environmentObject(player)
                .preferredColorScheme(theme.mode.colorScheme)
                .onChange(of: scenePhase) { phase in
                    if phase == .inactive || phase == .background {
                        player.saveSessionSnapshot()
                    }
                }
        }
    }
}
