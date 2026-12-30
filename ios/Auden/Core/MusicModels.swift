// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public enum QueueTier: String, Codable, Sendable {
    case userQueue = "USER_QUEUE"
    case context = "CONTEXT"
    case autoplay = "AUTOPLAY"
}

public enum PlaybackSourceType: String, Codable, Sendable {
    case home = "HOME"
    case search = "SEARCH"
    case history = "HISTORY"
    case replay = "REPLAY"
    case explore = "EXPLORE"
    case browse = "BROWSE"
    case sharedLink = "SHARED_LINK"
    case queue = "QUEUE"
}

public struct ArtistRef: Identifiable, Hashable, Codable, Sendable {
    public var id: String { browseId ?? name }
    public let name: String
    public let browseId: String?

    public init(name: String, browseId: String? = nil) {
        self.name = name
        self.browseId = browseId
    }
}

public struct Song: Identifiable, Hashable, Codable, Sendable {
    public var id: String { queueEntryId ?? "\(videoId)::\(setVideoId ?? "")" }

    public let videoId: String
    public let title: String
    public let artist: String
    public let thumbnailUrl: String?
    public let durationText: String?
    public let artistId: String?
    public let artists: [ArtistRef]
    public let albumId: String?
    public let albumName: String?
    public let isVideo: Bool
    public let isVideoOrigin: Bool
    public let setVideoId: String?
    public let queueTier: QueueTier
    public let queueEntryId: String?
    public let radioName: String?
    public let localUri: String?
    public let downloadFormat: String?
    public let localPath: String?
    public let localLyricsUri: String?
    public let localLyricsSource: String?
    public let localLyricsFormat: String?
    public let localDateAddedSeconds: Int64?
    public let localDateModifiedSeconds: Int64?
    public let localGenre: String?
    public let spotifyId: String?
    public let trackNumber: Int?
    public let sourceQuality: String?
    public let sourceHiRes: Bool
    public let isExplicit: Bool?
    public let playbackSource: String?
    public let playbackSourceType: PlaybackSourceType?
    public let playbackSourceId: String?
    public let feedbackToken: String?

    public init(
        videoId: String,
        title: String,
        artist: String,
        thumbnailUrl: String? = nil,
        durationText: String? = nil,
        artistId: String? = nil,
        artists: [ArtistRef] = [],
        albumId: String? = nil,
        albumName: String? = nil,
        isVideo: Bool = false,
        isVideoOrigin: Bool? = nil,
        setVideoId: String? = nil,
        queueTier: QueueTier = .context,
        queueEntryId: String? = nil,
        radioName: String? = nil,
        localUri: String? = nil,
        downloadFormat: String? = nil,
        localPath: String? = nil,
        localLyricsUri: String? = nil,
        localLyricsSource: String? = nil,
        localLyricsFormat: String? = nil,
        localDateAddedSeconds: Int64? = nil,
        localDateModifiedSeconds: Int64? = nil,
        localGenre: String? = nil,
        spotifyId: String? = nil,
        trackNumber: Int? = nil,
        sourceQuality: String? = nil,
        sourceHiRes: Bool = false,
        isExplicit: Bool? = nil,
        playbackSource: String? = nil,
        playbackSourceType: PlaybackSourceType? = nil,
        playbackSourceId: String? = nil,
        feedbackToken: String? = nil
    ) {
        self.videoId = videoId
        self.title = title
        self.artist = artist
        self.thumbnailUrl = thumbnailUrl
        self.durationText = durationText
        self.artistId = artistId
        self.artists = artists
        self.albumId = albumId
        self.albumName = albumName
        self.isVideo = isVideo
        self.isVideoOrigin = isVideoOrigin ?? isVideo
        self.setVideoId = setVideoId
        self.queueTier = queueTier
        self.queueEntryId = queueEntryId
        self.radioName = radioName
        self.localUri = localUri
        self.downloadFormat = downloadFormat
        self.localPath = localPath
        self.localLyricsUri = localLyricsUri
        self.localLyricsSource = localLyricsSource
        self.localLyricsFormat = localLyricsFormat
        self.localDateAddedSeconds = localDateAddedSeconds
        self.localDateModifiedSeconds = localDateModifiedSeconds
        self.localGenre = localGenre
        self.spotifyId = spotifyId
        self.trackNumber = trackNumber
        self.sourceQuality = sourceQuality
        self.sourceHiRes = sourceHiRes
        self.isExplicit = isExplicit
        self.playbackSource = playbackSource
        self.playbackSourceType = playbackSourceType
        self.playbackSourceId = playbackSourceId
        self.feedbackToken = feedbackToken
    }

    public var isDjClip: Bool { videoId.hasPrefix(Self.djClipPrefix) }
    public var fromAutoplay: Bool { queueTier == .autoplay }

    public func artworkAt(_ px: Int) -> String? {
        ArtworkURLHelper.artworkAt(thumbnailUrl, px: px)
    }

    public var durationMillis: Int64 {
        Self.parseDurationMillis(durationText)
    }

    public static func parseDurationMillis(_ text: String?) -> Int64 {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return 0
        }
        let parts = trimmed.split(separator: ":").compactMap { Int64($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == trimmed.split(separator: ":").count else { return 0 }
        let seconds: Int64
        switch parts.count {
        case 2:
            seconds = parts[0] * 60 + parts[1]
        case 3:
            seconds = parts[0] * 3600 + parts[1] * 60 + parts[2]
        default:
            return 0
        }
        return max(0, seconds * 1000)
    }

    public func isSameTrack(as other: Song?) -> Bool {
        guard let other else { return false }
        return title == other.title && artist == other.artist
    }

    public static let djClipPrefix = "dj:"
    public static let rowArtPx = 160
    public static let cardArtPx = 480
    public static let headerArtPx = 720
    public static let notificationArtPx = 544
    public static let playerArtPx = 1200
}

public enum ArtworkURLHelper {
    private static let sizeHintRegex = try! NSRegularExpression(pattern: #"w\d+-h\d+"#)
    private static let paramSizeHintRegex = try! NSRegularExpression(pattern: #"=s\d+"#)
    private static let ytThumbRegex = try! NSRegularExpression(
        pattern: #"/(default|mqdefault|hqdefault|sddefault|hq720|maxresdefault)\.([a-zA-Z0-9]+)"#
    )
    private static let upgradedRenditions: Set<String> = ["sddefault", "hq720", "maxresdefault"]

    public static func artworkAt(_ url: String?, px: Int) -> String? {
        guard let url, !url.isEmpty else { return nil }
        let ns = url as NSString
        let range = NSRange(location: 0, length: ns.length)
        let sized = sizeHintRegex.stringByReplacingMatches(in: url, range: range, withTemplate: "w\(px)-h\(px)")

        if isGoogleImageHost(url) {
            let sizedNs = sized as NSString
            return paramSizeHintRegex.stringByReplacingMatches(
                in: sized,
                range: NSRange(location: 0, length: sizedNs.length),
                withTemplate: "=s\(px)"
            )
        }
        if isYouTubeThumbnailHost(url) {
            return upgradeYouTubeThumbnail(sized, px: px)
        }
        return sized
    }

    public static func isGoogleImageHost(_ url: String) -> Bool {
        let host = extractHost(url)
        return host == "ggpht.com" || host.hasSuffix(".ggpht.com")
            || host == "googleusercontent.com" || host.hasSuffix(".googleusercontent.com")
    }

    public static func isYouTubeThumbnailHost(_ url: String) -> Bool {
        let host = extractHost(url)
        return host == "i.ytimg.com" || host.hasSuffix(".ytimg.com")
            || host == "img.youtube.com" || host.hasSuffix(".youtube.com")
    }

    public static func upgradeYouTubeThumbnail(_ url: String, px: Int) -> String {
        let ns = url as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let match = ytThumbRegex.firstMatch(in: url, range: range),
              match.numberOfRanges >= 3 else {
            return url
        }
        let current = ns.substring(with: match.range(at: 1))
        let ext = ns.substring(with: match.range(at: 2))
        let target: String
        if px >= 480 {
            target = "maxresdefault"
        } else if px >= 240 {
            target = "sddefault"
        } else if upgradedRenditions.contains(current) {
            target = "hqdefault"
        } else {
            return url
        }
        guard target != current else { return url }
        let prefix = ns.substring(to: match.range.location)
        let suffix = ns.substring(from: match.range.location + match.range.length)
        let rebuilt = "\(prefix)/\(target).\(ext)\(suffix)"
        return rebuilt.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rebuilt
    }

    private static func extractHost(_ url: String) -> String {
        let afterScheme: Substring
        if let range = url.range(of: "://") {
            afterScheme = url[range.upperBound...]
        } else if url.hasPrefix("//") {
            afterScheme = url.dropFirst(2)
        } else {
            afterScheme = Substring(url)
        }
        let pathHead = afterScheme.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        let hostOnly = pathHead.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        let clean = hostOnly.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        return String(clean).lowercased()
    }
}

public enum BrowseType: String, Codable, Sendable {
    case album
    case artist
    case playlist
    case other
}

public struct BrowseItem: Identifiable, Hashable, Codable, Sendable {
    public var id: String { browseId }
    public let browseId: String
    public let title: String
    public let subtitle: String
    public let thumbnailUrl: String?
    public let type: BrowseType

    public init(browseId: String, title: String, subtitle: String, thumbnailUrl: String?, type: BrowseType) {
        self.browseId = browseId
        self.title = title
        self.subtitle = subtitle
        self.thumbnailUrl = thumbnailUrl
        self.type = type
    }
}

public enum SearchResult: Identifiable, Hashable, Sendable {
    case topTrack(Song)
    case track(Song)
    case browse(BrowseItem)

    public var id: String { identityKey }

    public var identityKey: String {
        switch self {
        case .topTrack(let s): return "top:\(s.videoId)"
        case .track(let s): return "v:\(s.videoId)"
        case .browse(let b): return "b:\(b.browseId)"
        }
    }

    public var dedupKey: String {
        switch self {
        case .topTrack(let s), .track(let s): return "v:\(s.videoId)"
        case .browse(let b): return "b:\(b.browseId)"
        }
    }
}

public enum SearchFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case songs
    case videos
    case albums
    case artists
    case playlists
    case library

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .all: return "Todo"
        case .songs: return "Canciones"
        case .videos: return "Videos"
        case .albums: return "Álbumes"
        case .artists: return "Artistas"
        case .playlists: return "Playlists"
        case .library: return "Biblioteca"
        }
    }

    public var params: String? {
        switch self {
        case .all: return nil
        case .songs: return "EgWKAQIIAWoKEAkQChAFEAMQBA=="
        case .videos: return "EgWKAQIQAWoKEAkQChAFEAMQBA=="
        case .albums: return "EgWKAQIYAWoKEAkQChAFEAMQBA=="
        case .artists: return "EgWKAQIgAWoKEAkQChAFEAMQBA=="
        case .playlists: return "EgWKAQIoAWoKEAkQChAFEAMQBA=="
        case .library: return "agIYBA=="
        }
    }

    public var requiresAuth: Bool {
        self == .library
    }
}

public enum ShelfLayout: String, Codable, Sendable {
    case cards
    case list
    case video
}

public struct ShelfItem: Identifiable, Hashable, Codable, Sendable {
    public var id: String { browseId ?? videoId ?? "\(title)::\(subtitle)" }
    public let title: String
    public let subtitle: String
    public let thumbnailUrl: String?
    public let videoId: String?
    public let browseId: String?
    public let localUri: String?
    public let isVideo: Bool
    public let platform: String?
    public let isArtist: Bool
    public let addedAt: Int64

    public init(
        title: String,
        subtitle: String,
        thumbnailUrl: String?,
        videoId: String?,
        browseId: String?,
        localUri: String? = nil,
        isVideo: Bool = false,
        platform: String? = nil,
        isArtist: Bool = false,
        addedAt: Int64 = 0
    ) {
        self.title = title
        self.subtitle = subtitle
        self.thumbnailUrl = thumbnailUrl
        self.videoId = videoId
        self.browseId = browseId
        self.localUri = localUri
        self.isVideo = isVideo
        self.platform = platform
        self.isArtist = isArtist
        self.addedAt = addedAt
    }

    public static let platformSpotify = "spotify"
    public static let platformYtMusic = "ytmusic"
}

public struct HomeShelf: Identifiable, Hashable, Codable, Sendable {
    public var id: String { "\(title)::\(moreBrowseId ?? "")" }
    public let title: String
    public let items: [ShelfItem]
    public let subtitle: String
    public let moreBrowseId: String?
    public let moreParams: String?
    public let layout: ShelfLayout

    public init(
        title: String,
        items: [ShelfItem],
        subtitle: String = "",
        moreBrowseId: String? = nil,
        moreParams: String? = nil,
        layout: ShelfLayout = .cards
    ) {
        self.title = title
        self.items = items
        self.subtitle = subtitle
        self.moreBrowseId = moreBrowseId
        self.moreParams = moreParams
        self.layout = layout
    }

    public static func layoutFor(title: String, items: [ShelfItem], fromList: Bool) -> ShelfLayout {
        guard let first = items.first else { return .cards }
        if fromList && first.videoId != nil { return .list }
        if title.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("Listen again") == .orderedSame {
            return .list
        }
        if items.filter({ $0.isVideo }).count * 2 > items.count { return .video }
        return .cards
    }
}

public extension Array where Element == HomeShelf {
    func withoutVideos() -> [HomeShelf] {
        compactMap { shelf in
            if shelf.layout == .video { return nil }
            let filtered = shelf.items.filter { !$0.isVideo }
            guard !filtered.isEmpty else { return nil }
            return HomeShelf(
                title: shelf.title,
                items: filtered,
                subtitle: shelf.subtitle,
                moreBrowseId: shelf.moreBrowseId,
                moreParams: shelf.moreParams,
                layout: shelf.layout
            )
        }
    }

    func withoutRepeats(of existing: [HomeShelf]) -> [HomeShelf] {
        var shown = existing
        return filter { shelf in
            let keys = Set(shelf.items.compactMap(\.browseId))
            let repeatFound = !keys.isEmpty && shown.contains { other in
                let otherKeys = Set(other.items.compactMap(\.browseId))
                let shared = otherKeys.intersection(keys).count
                let minCount = Swift.min(shelf.items.count, other.items.count)
                return shared > 0 && Double(shared) >= 0.6 * Double(minCount)
            }
            if !repeatFound {
                shown.append(shelf)
            }
            return !repeatFound
        }
    }
}

public struct HomeFeed: Codable, Sendable {
    public let shelves: [HomeShelf]
    public let continuation: String?

    public init(shelves: [HomeShelf], continuation: String?) {
        self.shelves = shelves
        self.continuation = continuation
    }
}

public struct MoodGenre: Identifiable, Hashable, Sendable {
    public var id: String { "\(browseId)::\(params ?? "")" }
    public let title: String
    public let browseId: String
    public let params: String?
    public let thumbnailUrl: String?
    public let stripeColor: Int64?

    public init(title: String, browseId: String, params: String?, thumbnailUrl: String? = nil, stripeColor: Int64? = nil) {
        self.title = title
        self.browseId = browseId
        self.params = params
        self.thumbnailUrl = thumbnailUrl
        self.stripeColor = stripeColor
    }
}

public struct MoodGenreSection: Identifiable, Hashable, Sendable {
    public var id: String { title }
    public let title: String
    public let items: [MoodGenre]

    public init(title: String, items: [MoodGenre]) {
        self.title = title
        self.items = items
    }
}

public struct Account: Equatable, Codable, Sendable {
    public let name: String
    public let email: String
    public let thumbnailUrl: String?

    public init(name: String, email: String, thumbnailUrl: String?) {
        self.name = name
        self.email = email
        self.thumbnailUrl = thumbnailUrl
    }
}

public struct AccountChannel: Identifiable, Equatable, Codable, Sendable {
    public var id: String { key }
    public let name: String
    public let subtitle: String
    public let thumbnailUrl: String?
    public let pageId: String?
    public let dataSyncId: String?
    public let activeOnWeb: Bool

    public var key: String { pageId ?? dataSyncId ?? name }

    public init(
        name: String,
        subtitle: String,
        thumbnailUrl: String?,
        pageId: String?,
        dataSyncId: String?,
        activeOnWeb: Bool
    ) {
        self.name = name
        self.subtitle = subtitle
        self.thumbnailUrl = thumbnailUrl
        self.pageId = pageId
        self.dataSyncId = dataSyncId
        self.activeOnWeb = activeOnWeb
    }
}

public struct LibraryState: Equatable, Sendable {
    public let playlistId: String
    public let saved: Bool

    public init(playlistId: String, saved: Bool) {
        self.playlistId = playlistId
        self.saved = saved
    }
}

public struct SubscriptionState: Equatable, Sendable {
    public let channelId: String
    public let subscribed: Bool

    public init(channelId: String, subscribed: Bool) {
        self.channelId = channelId
        self.subscribed = subscribed
    }
}

public struct WatchTarget: Equatable, Hashable, Sendable {
    public let playlistId: String
    public let videoId: String?
    public let params: String?

    public init(playlistId: String, videoId: String? = nil, params: String? = nil) {
        self.playlistId = playlistId
        self.videoId = videoId
        self.params = params
    }
}

public struct BrowseHeader: Equatable, Sendable {
    public let title: String
    public let subtitle: String
    public let thumbnailUrl: String?

    public init(title: String, subtitle: String, thumbnailUrl: String?) {
        self.title = title
        self.subtitle = subtitle
        self.thumbnailUrl = thumbnailUrl
    }
}

public struct SongPage: Sendable {
    public let songs: [Song]
    public let continuation: String?
    public let suggestedSongs: [Song]
    public let library: LibraryState?
    public let owned: Bool?
    public let header: BrowseHeader?
    public let description: String?

    public init(
        songs: [Song],
        continuation: String? = nil,
        suggestedSongs: [Song] = [],
        library: LibraryState? = nil,
        owned: Bool? = nil,
        header: BrowseHeader? = nil,
        description: String? = nil
    ) {
        self.songs = songs
        self.continuation = continuation
        self.suggestedSongs = suggestedSongs
        self.library = library
        self.owned = owned
        self.header = header
        self.description = description
    }
}

public struct ArtistPageData: Sendable {
    public let songs: [Song]
    public let moreSongsBrowseId: String?
    public let sections: [HomeShelf]
    public let thumbnailUrl: String?
    public let name: String?
    public let description: String?
    public let subscriberCountText: String?
    public let monthlyListenerCount: String?
    public let subscription: SubscriptionState?
    public let radio: WatchTarget?
    public let shuffle: WatchTarget?

    public init(
        songs: [Song],
        moreSongsBrowseId: String? = nil,
        sections: [HomeShelf] = [],
        thumbnailUrl: String? = nil,
        name: String? = nil,
        description: String? = nil,
        subscriberCountText: String? = nil,
        monthlyListenerCount: String? = nil,
        subscription: SubscriptionState? = nil,
        radio: WatchTarget? = nil,
        shuffle: WatchTarget? = nil
    ) {
        self.songs = songs
        self.moreSongsBrowseId = moreSongsBrowseId
        self.sections = sections
        self.thumbnailUrl = thumbnailUrl
        self.name = name
        self.description = description
        self.subscriberCountText = subscriberCountText
        self.monthlyListenerCount = monthlyListenerCount
        self.subscription = subscription
        self.radio = radio
        self.shuffle = shuffle
    }
}

public struct LibraryPageData: Sendable {
    public let likedSongs: [Song]
    public let librarySongs: [Song]
    public let shelves: [HomeShelf]
    public let likedContinuation: String?

    public var isEmpty: Bool {
        likedSongs.isEmpty && librarySongs.isEmpty && shelves.isEmpty
    }

    public init(
        likedSongs: [Song],
        librarySongs: [Song],
        shelves: [HomeShelf],
        likedContinuation: String? = nil
    ) {
        self.likedSongs = likedSongs
        self.librarySongs = librarySongs
        self.shelves = shelves
        self.likedContinuation = likedContinuation
    }
}

public enum LikeStatus: String, Codable, Sendable {
    case like = "LIKE"
    case dislike = "DISLIKE"
    case indifferent = "INDIFFERENT"
}

public enum PlaylistPrivacy: String, CaseIterable, Sendable {
    case `private` = "PRIVATE"
    case unlisted = "UNLISTED"
    case `public` = "PUBLIC"
    case device = "DEVICE"

    public var label: String {
        switch self {
        case .private: return "Privada"
        case .unlisted: return "No listada"
        case .public: return "Pública"
        case .device: return "Este dispositivo"
        }
    }
}

public struct UserPlaylist: Identifiable, Hashable, Codable, Sendable {
    public var id: String { browseId }
    public let playlistId: String
    public let title: String
    public let subtitle: String
    public let thumbnailUrl: String?
    public let pageId: String?

    public var browseId: String { pageId ?? "VL\(playlistId)" }
    public var isOnDevice: Bool { pageId != nil }

    public init(
        playlistId: String,
        title: String,
        subtitle: String,
        thumbnailUrl: String?,
        pageId: String? = nil
    ) {
        self.playlistId = playlistId
        self.title = title
        self.subtitle = subtitle
        self.thumbnailUrl = thumbnailUrl
        self.pageId = pageId
    }
}

public struct SongMenu: Equatable, Sendable {
    public let likeStatus: LikeStatus?
    public let inLibrary: Bool
    public let addToLibraryToken: String?
    public let removeFromLibraryToken: String?

    public init(
        likeStatus: LikeStatus?,
        inLibrary: Bool,
        addToLibraryToken: String?,
        removeFromLibraryToken: String?
    ) {
        self.likeStatus = likeStatus
        self.inLibrary = inLibrary
        self.addToLibraryToken = addToLibraryToken
        self.removeFromLibraryToken = removeFromLibraryToken
    }
}

public struct SearchPageResult: Sendable {
    public let rows: [SearchResult]
    public let continuation: String?

    public init(rows: [SearchResult], continuation: String?) {
        self.rows = rows
        self.continuation = continuation
    }
}
