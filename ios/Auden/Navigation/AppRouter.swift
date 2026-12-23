// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation
import SwiftUI

public enum SettingsCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    case appearance
    case playback
    case lyrics
    case downloads
    case accounts
    case about

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .appearance: return "Apariencia"
        case .playback: return "Reproducción y Audio"
        case .lyrics: return "Letras"
        case .downloads: return "Descargas y Archivos"
        case .accounts: return "Cuentas y Transferencia"
        case .about: return "Licencia y Créditos"
        }
    }

    public var systemImage: String {
        switch self {
        case .appearance: return "paintbrush.fill"
        case .playback: return "waveform"
        case .lyrics: return "quote.bubble.fill"
        case .downloads: return "arrow.down.circle.fill"
        case .accounts: return "person.crop.circle.fill"
        case .about: return "doc.text.fill"
        }
    }
}

/// App navigation routes adapted from `app/.../ui/navigation/AppNavigator.kt` for iOS.
public enum AppRoute: Hashable, Sendable {
    case settings
    case settingsSection(SettingsCategory)
    case accountScrobbling
    case transfer
    case sources
    case listenTogether
    case equalizer
    case replay
    case history
    case downloads
    case dj
    case moods
    case releaseDetail(title: String, subtitle: String, preset: ArtworkPresetSample)
    case browseDetail(browseId: String, title: String, subtitle: String, thumbnailUrl: String?)
    case artistDetail(browseId: String, name: String, thumbnailUrl: String?)
    case moodDetail(MoodGenre)
    case shelfShowAll(HomeShelf)
    case localLibrary(LocalLibraryTab)
    case localPlaylist(id: String)
    case favorites

    public var title: String {
        switch self {
        case .settings: return "Ajustes"
        case .settingsSection(let category): return category.title
        case .accountScrobbling: return "Scrobbling"
        case .transfer: return "Transferir música"
        case .sources: return "Fuentes"
        case .listenTogether: return "Escuchar juntos"
        case .equalizer: return "Ecualizador"
        case .replay: return "Replay"
        case .history: return "Historial"
        case .downloads: return "Descargas"
        case .dj: return "Auden DJ"
        case .moods: return "Estados de ánimo"
        case .releaseDetail(let title, _, _): return title
        case .browseDetail(_, let title, _, _): return title
        case .artistDetail(_, let name, _): return name
        case .moodDetail(let mood): return mood.title
        case .shelfShowAll(let shelf): return shelf.title
        case .localLibrary(let tab): return tab.rawValue
        case .localPlaylist: return "Playlist local"
        case .favorites: return "Favoritos"
        }
    }
}

@MainActor
public final class AppRouter: ObservableObject {
    @Published public var selectedTab: AppTab = .home
    @Published public var stacks: [AppTab: [AppRoute]] = [
        .home: [],
        .explore: [],
        .library: [],
        .search: []
    ]
    @Published public var isNowPlayingPresented: Bool = false
    @Published public var isAccountSheetPresented: Bool = false
    @Published public var activeCoverPreset: ArtworkPresetSample = .midnightCobalt
    @Published public var activeSong: Song?

    public init() {}

    public func openShelfItem(_ item: ShelfItem, artworkController: ArtworkController) {
        if let browseId = item.browseId {
            if browseId.hasPrefix("local:playlist:") {
                let plId = browseId.replacingOccurrences(of: "local:playlist:", with: "")
                push(.localPlaylist(id: plId))
            } else if item.isArtist || browseId.hasPrefix("UC") {
                push(.artistDetail(browseId: browseId, name: item.title, thumbnailUrl: item.thumbnailUrl))
            } else {
                push(.browseDetail(browseId: browseId, title: item.title, subtitle: item.subtitle, thumbnailUrl: item.thumbnailUrl))
            }
        } else if item.videoId != nil || item.localUri != nil {
            let vid = item.videoId ?? item.localUri ?? UUID().uuidString
            let song = Song(
                videoId: vid,
                title: item.title,
                artist: InnertubeParser.artistFromSubtitle(item.subtitle),
                thumbnailUrl: item.thumbnailUrl,
                isVideo: item.isVideo,
                localUri: item.localUri,
                localPath: item.localUri.flatMap { URL(string: $0)?.isFileURL == true ? URL(string: $0)?.path : nil }
            )
            selectSong(song, artworkController: artworkController)
        }
    }

    public func openBrowseItem(_ item: BrowseItem, artworkController: ArtworkController) {
        switch item.type {
        case .artist:
            push(.artistDetail(browseId: item.browseId, name: item.title, thumbnailUrl: item.thumbnailUrl))
        case .album, .playlist, .other:
            push(.browseDetail(browseId: item.browseId, title: item.title, subtitle: item.subtitle, thumbnailUrl: item.thumbnailUrl))
        }
    }

    public func selectSong(_ song: Song, artworkController: ArtworkController, source: QueueSource = QueueSource(title: "Auden", type: .home)) {
        activeSong = song
        if song.isVideo {
            AudioPlayerEngine.shared.preferAudioOnlyForVideo = false
        }
        AudioPlayerEngine.shared.playSong(song, source: source)
        if let urlStr = song.artworkAt(Song.cardArtPx), let url = URL(string: urlStr) {
            artworkController.load(source: .remote(url))
        } else {
            artworkController.load(source: .none)
        }
        if song.isVideo {
            isNowPlayingPresented = true
        }
    }

    public func playContext(songs: [Song], startIndex: Int, artworkController: ArtworkController, source: QueueSource) {
        guard songs.indices.contains(startIndex) else { return }
        let song = songs[startIndex]
        activeSong = song
        if song.isVideo {
            AudioPlayerEngine.shared.preferAudioOnlyForVideo = false
        }
        AudioPlayerEngine.shared.playContext(songs: songs, startIndex: startIndex, source: source)
        if let urlStr = song.artworkAt(Song.cardArtPx), let url = URL(string: urlStr) {
            artworkController.load(source: .remote(url))
        } else {
            artworkController.load(source: .none)
        }
        if song.isVideo {
            isNowPlayingPresented = true
        }
    }

    public var currentStack: [AppRoute] {
        stacks[selectedTab] ?? []
    }

    public var visibleRoute: AppRoute? {
        currentStack.last
    }

    public func bindingForStack(of tab: AppTab) -> Binding<[AppRoute]> {
        Binding(
            get: { self.stacks[tab] ?? [] },
            set: { self.stacks[tab] = $0 }
        )
    }

    public func push(_ route: AppRoute, on tab: AppTab? = nil) {
        let target = tab ?? selectedTab
        var stack = stacks[target] ?? []
        if stack.last == route { return }
        stack.append(route)
        stacks[target] = stack
    }

    public func pushAll(_ routes: [AppRoute], on tab: AppTab? = nil) {
        for route in routes {
            push(route, on: tab)
        }
    }

    @discardableResult
    public func pop(on tab: AppTab? = nil) -> Bool {
        let target = tab ?? selectedTab
        var stack = stacks[target] ?? []
        guard !stack.isEmpty else { return false }
        stack.removeLast()
        stacks[target] = stack
        return true
    }

    public func clear(tab: AppTab? = nil) {
        if let tab {
            stacks[tab] = []
        } else {
            for key in AppTab.allCases {
                stacks[key] = []
            }
        }
    }

    public func selectTab(_ tab: AppTab) {
        if selectedTab == tab {
            // Re-tapping active tab pops back to root, matching Apple Music.
            stacks[tab] = []
        } else {
            selectedTab = tab
        }
    }
}
