// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

/// Parses YouTube Music Innertube JSON responses into domain models.
/// Ported from `shared/src/jvmSharedMain/.../data/innertube/InnertubeParser.kt`.
public enum InnertubeParser {
    private static let durationRegex = try! NSRegularExpression(pattern: #"^\d+:\d{2}(:\d{2})?$"#)
    private static let yearRegex = try! NSRegularExpression(pattern: #"^\d{4}$"#)
    private static let runtimePartRegex = try! NSRegularExpression(
        pattern: #"(\d+)\s*(hours?|hr|min|sec)"#,
        options: [.caseInsensitive]
    )
    private static let tallyRegex = try! NSRegularExpression(
        pattern: #"^[\d.,]+\s*[KMB]?\s+(plays|views|likes|songs|tracks|subscribers|hours?|minutes?|seconds?)\b.*"#,
        options: [.caseInsensitive]
    )
    private static let videoWordRegex = try! NSRegularExpression(pattern: #"\bvideos?\b"#, options: [.caseInsensitive])
    private static let typeWords: Set<String> = ["song", "video", "album", "single", "ep", "artist", "playlist", "podcast", "episode"]
    private static let releaseWords: Set<String> = ["album", "single", "ep"]
    private static let headerRenderers = ["musicResponsiveHeaderRenderer", "musicDetailHeaderRenderer"]
    private static let headerCreditLines = ["straplineTextOne", "subtitle"]
    private static let nonEditablePrefixes = ["LM", "SE", "RD", "OLAK", "MPRE"]
    private static let ownerIcons: Set<String> = ["DELETE", "EDIT"]

    private struct Credits {
        var artistId: String?
        var artistName: String?
        var artists: [ArtistRef] = []
        var albumId: String?
        var albumName: String?
    }

    // MARK: - Search

    public static func parseSearch(_ response: [String: Any]) -> [SearchResult] {
        parseSearchPage(response).rows
    }

    public static func parseSearchSongs(_ response: [String: Any]) -> [Song] {
        parseSearch(response).compactMap {
            if case .track(let s) = $0 { return s }
            if case .topTrack(let s) = $0 { return s }
            return nil
        }
    }

    public static func parseSearchPage(_ response: [String: Any], includeVideos: Bool = false) -> SearchPageResult {
        var topResults: [SearchResult] = []
        var cardCredits: [(objId: ObjectIdentifier, credits: Credits)] = []

        if !includeVideos {
            let cards = collectRenderers(in: response, named: "musicCardShelfRenderer")
            for card in cards {
                if let song = parseCardShelfSong(card) {
                    topResults.append(.topTrack(song))
                } else if let browse = parseCardShelfBrowse(card) {
                    topResults.append(.browse(browse))
                }
                if let credit = cardShelfCredit(card) {
                    for innerRow in collectRenderers(in: card, named: "musicResponsiveListItemRenderer") {
                        cardCredits.append((ObjectIdentifier(innerRow as AnyObject), credit))
                    }
                }
            }
        }

        let rows = collectRenderers(in: response, named: "musicResponsiveListItemRenderer")
        var seen = Set<String>()
        var parsed: [SearchResult] = []

        for result in topResults {
            switch result {
            case .topTrack(let song):
                if !song.isVideo && seen.insert("v:\(song.videoId)").inserted {
                    parsed.append(result)
                }
            case .browse(let item):
                if seen.insert("b:\(item.browseId)").inserted {
                    parsed.append(result)
                }
            case .track:
                break
            }
        }

        for row in rows {
            if let browse = parseBrowseItem(row) {
                if seen.insert("b:\(browse.browseId)").inserted {
                    parsed.append(.browse(browse))
                }
            } else {
                let rowRef = ObjectIdentifier(row as AnyObject)
                let fallback = cardCredits.first(where: { $0.objId == rowRef })?.credits ?? Credits()
                if let song = parseResponsiveListItem(row, fallback: fallback),
                   song.isVideo == includeVideos,
                   seen.insert("v:\(song.videoId)").inserted {
                    parsed.append(.track(song))
                }
            }
        }

        return SearchPageResult(rows: parsed, continuation: continuationToken(in: response))
    }

    public static func parseSearchSuggestions(_ response: [String: Any]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for renderer in collectRenderers(in: response, named: "searchSuggestionRenderer") {
            let query = renderer.dict("navigationEndpoint")?.dict("searchEndpoint")?.str("query")
                ?? renderer.dict("suggestion")?.runsText()
                ?? ""
            if !query.isEmpty && seen.insert(query).inserted {
                result.append(query)
            }
        }
        return result
    }

    public static func parseSearchSuggestionEntities(_ response: [String: Any]) -> [SearchResult] {
        parseSearchPage(response).rows
    }

    // MARK: - Home & Explore

    public static func parseHome(_ response: [String: Any]) -> [HomeShelf] {
        let sections = response.dict("contents")?
            .dict("singleColumnBrowseResultsRenderer")?
            .arr("tabs")?.first as? [String: Any]
        let sectionContents = sections?
            .dict("tabRenderer")?.dict("content")?.dict("sectionListRenderer")?.arr("contents") ?? []

        return sectionContents.compactMap { section -> HomeShelf? in
            guard let dict = section as? [String: Any] else { return nil }
            if let carousel = dict.dict("musicCarouselShelfRenderer") {
                return parseCarouselShelf(carousel)
            }
            if let plain = dict.dict("musicShelfRenderer") {
                return parsePlainShelf(plain)
            }
            return nil
        }
    }

    public static func parseHomeContinuation(_ root: Any) -> [HomeShelf] {
        var out: [HomeShelf] = []
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let carousel = dict["musicCarouselShelfRenderer"] as? [String: Any],
                   let parsed = parseCarouselShelf(carousel) {
                    out.append(parsed)
                }
                if let shelf = dict["musicShelfRenderer"] as? [String: Any],
                   let parsed = parsePlainShelf(shelf) {
                    out.append(parsed)
                }
                for value in dict.values { walk(value) }
            } else if let arr = node as? [Any] {
                for item in arr { walk(item) }
            }
        }
        walk(root)
        return out
    }

    public static func parseMoodAndGenres(_ response: [String: Any]) -> [MoodGenreSection] {
        let tab = response.dict("contents")?
            .dict("singleColumnBrowseResultsRenderer")?
            .arr("tabs")?.first as? [String: Any]
        let sections = tab?.dict("tabRenderer")?.dict("content")?.dict("sectionListRenderer")?.arr("contents") ?? []

        let parsed: [MoodGenreSection] = sections.compactMap { raw in
            guard let dict = raw as? [String: Any], let grid = dict.dict("gridRenderer") else { return nil }
            let title = grid.dict("header")?.dict("gridHeaderRenderer")?.dict("title")?.runsText() ?? ""
            let items: [MoodGenre] = (grid.arr("items") ?? []).compactMap { entry in
                guard let button = (entry as? [String: Any])?.dict("musicNavigationButtonRenderer") else { return nil }
                let endpoint = button.dict("clickCommand")?.dict("browseEndpoint")
                    ?? button.dict("navigationEndpoint")?.dict("browseEndpoint")
                guard let browseId = endpoint?.str("browseId") else { return nil }
                let label = button.dict("buttonText")?.runsText() ?? ""
                guard !label.isEmpty else { return nil }
                let stripe = (button.dict("solid")?["leftStripeColor"] as? NSNumber)?.int64Value
                    ?? button.dict("solid")?.str("leftStripeColor").flatMap(Int64.init)
                return MoodGenre(
                    title: label,
                    browseId: browseId,
                    params: endpoint?.str("params"),
                    stripeColor: stripe
                )
            }
            guard !title.isEmpty && !items.isEmpty else { return nil }
            return MoodGenreSection(title: title, items: items)
        }

        return parsed.enumerated().compactMap { index, section in
            let laterKeys = Set(parsed.dropFirst(index + 1).flatMap { $0.items.map { "\($0.browseId)::\($0.params ?? "")" } })
            let hasShortcut = section.items.contains { laterKeys.contains("\($0.browseId)::\($0.params ?? "")") }
            if hasShortcut || section.title.caseInsensitiveCompare("For you") == .orderedSame {
                return nil
            }
            return section
        }
    }

    // MARK: - Artist, Album & Playlist

    public static func parseArtistPage(_ response: [String: Any]) -> ArtistPageData {
        let tab = response.dict("contents")?
            .dict("singleColumnBrowseResultsRenderer")?
            .arr("tabs")?.first as? [String: Any]
        let sections = tab?.dict("tabRenderer")?.dict("content")?.dict("sectionListRenderer")?.arr("contents") ?? []

        var songs: [Song] = []
        var moreSongs: String?
        var shelves: [HomeShelf] = []
        let header = response["header"]
        let artist = artistName(header)
        let credit = Credits(artistName: artist)

        for raw in sections {
            guard let section = raw as? [String: Any] else { continue }
            if let shelf = section.dict("musicShelfRenderer") {
                for row in shelf.arr("contents") ?? [] {
                    if let dict = (row as? [String: Any])?.dict("musicResponsiveListItemRenderer"),
                       let song = parseResponsiveListItem(dict, fallback: credit) {
                        songs.append(song)
                    }
                }
                if moreSongs == nil {
                    moreSongs = (shelf.dict("title")?.arr("runs")?.first as? [String: Any])?
                        .dict("navigationEndpoint")?.dict("browseEndpoint")?.str("browseId")
                }
            }
            if let carousel = section.dict("musicCarouselShelfRenderer") {
                let cHeader = carousel.dict("header")?.dict("musicCarouselShelfBasicHeaderRenderer")
                let title = cHeader?.dict("title")?.runsText() ?? ""
                let items = (carousel.arr("contents") ?? []).compactMap { entry in
                    parseTwoRowItem((entry as? [String: Any])?.dict("musicTwoRowItemRenderer"))
                }.filter { $0.browseId != nil || $0.isVideo }

                let moreEndpoint = findCarouselMoreEndpoint(cHeader)
                if !title.isEmpty && !items.isEmpty {
                    shelves.append(HomeShelf(
                        title: title,
                        items: items,
                        moreBrowseId: moreEndpoint?.str("browseId"),
                        moreParams: moreEndpoint?.str("params"),
                        layout: HomeShelf.layoutFor(title: title, items: items, fromList: false)
                    ))
                }
            }
        }

        return ArtistPageData(
            songs: songs,
            moreSongsBrowseId: moreSongs,
            sections: shelves,
            thumbnailUrl: artistThumbnail(header),
            name: artist,
            description: parseDescription(response),
            subscriberCountText: subscriberCount(header),
            monthlyListenerCount: monthlyListeners(header),
            subscription: parseSubscription(header),
            radio: headerWatchTarget(header, button: "startRadioButton"),
            shuffle: headerWatchTarget(header, button: "playButton")
        )
    }

    public static func collectSongsDeep(in root: Any, show: String? = nil) -> [Song] {
        var orderedKeys: [String] = []
        var byId: [String: Song] = [:]
        let pageCredit = pageCredit(in: root)

        func insert(_ song: Song) {
            if byId[song.videoId] == nil {
                orderedKeys.append(song.videoId)
            }
            byId[song.videoId] = song
        }

        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let renderer = dict["musicResponsiveListItemRenderer"] as? [String: Any],
                   let song = parseResponsiveListItem(renderer, fallback: pageCredit) {
                    insert(song)
                }
                if let multi = dict["musicMultiRowListItemRenderer"] as? [String: Any],
                   let song = parseMultiRowListItem(multi, show: show) {
                    insert(song)
                }
                for value in dict.values { walk(value) }
            } else if let arr = node as? [Any] {
                for item in arr { walk(item) }
            }
        }

        walk(root)
        return orderedKeys.compactMap { byId[$0] }
    }

    public static func podcastShow(in root: Any) -> String? {
        guard !collectRenderers(in: root, named: "musicMultiRowListItemRenderer").isEmpty else { return nil }
        return parseBrowseHeader(root)?.title
    }

    public static func parsePlaylistShelf(_ root: [String: Any]) -> (songs: [Song], suggested: [Song], continuation: String?)? {
        let appended = (root.arr("onResponseReceivedActions") ?? [])
            .compactMap { ($0 as? [String: Any])?.dict("appendContinuationItemsAction") }
            .first
        let scope: [String: Any]? = root.dict("continuationContents")
            ?? appended
            ?? root.dict("contents")?.dict("twoColumnBrowseResultsRenderer")?.dict("secondaryContents")
        guard let scope else { return nil }

        let playlistScope: [String: Any]? = scope.dict("musicPlaylistShelfContinuation")
            ?? (appended != nil ? appended : nil)
            ?? collectRenderers(in: scope, named: "musicPlaylistShelfRenderer").first
        let suggestionShelves = collectRenderers(in: scope, named: "musicShelfRenderer")
            .filter { $0.dict("title")?.runsText() == "Suggestions" }

        guard playlistScope != nil || !suggestionShelves.isEmpty else { return nil }

        let credit = pageCredit(in: root)
        var songs: [Song] = []
        var known = Set<String>()
        if let playlistScope {
            for row in collectRenderers(in: playlistScope, named: "musicResponsiveListItemRenderer") {
                if let song = parseResponsiveListItem(row, fallback: credit),
                   known.insert(song.videoId).inserted {
                    songs.append(song)
                }
            }
        }

        var suggested: [Song] = []
        var seenSuggested = Set<String>()
        for shelf in suggestionShelves {
            for row in collectRenderers(in: shelf, named: "musicResponsiveListItemRenderer") {
                if let song = parseResponsiveListItem(row, fallback: credit),
                   !known.contains(song.videoId),
                   seenSuggested.insert(song.videoId).inserted {
                    suggested.append(song)
                }
            }
        }

        let token = playlistScope.flatMap { continuationToken(in: $0) }
        return (songs, suggested, token)
    }

    public static func parseBrowseHeader(_ root: Any) -> BrowseHeader? {
        guard let header = headerRenderers.lazy.compactMap({ collectRenderers(in: root, named: $0).first }).first else {
            return nil
        }
        let title = header.dict("title")?.runsText() ?? ""
        guard !title.isEmpty else { return nil }
        var seenParts = Set<String>()
        let subtitle = headerCreditLines
            .compactMap { header.dict($0)?.runsText().nilIfEmpty }
            .filter { seenParts.insert($0).inserted }
            .joined(separator: " • ")
        let thumb = collectRenderers(in: header, named: "musicThumbnailRenderer").first?
            .dict("thumbnail")?.arr("thumbnails")?.bestThumbnailURL()
        return BrowseHeader(title: title, subtitle: subtitle, thumbnailUrl: thumb)
    }

    public static func parseAlbumPlaylistId(_ root: Any) -> String? {
        if let header = headerRenderers.lazy.compactMap({ collectRenderers(in: root, named: $0).first }).first {
            for btn in collectRenderers(in: header, named: "musicPlayButtonRenderer") {
                if let pid = playlistIdFromPlayAction(btn) { return pid }
            }
            for btn in collectRenderers(in: header, named: "buttonRenderer") {
                if let pid = playlistIdFromPlayAction(btn) { return pid }
            }
        }
        guard let canonical = (root as? [String: Any])?.dict("microformat")?.dict("microformatDataRenderer")?.str("urlCanonical"),
              let range = canonical.range(of: "list=") else {
            return nil
        }
        let raw = String(canonical[range.upperBound...]).split(separator: "&", maxSplits: 1).first.map(String.init)
        return raw?.nilIfEmpty
    }

    public static func parseDescription(_ root: Any) -> String? {
        if let shelfDesc = collectRenderers(in: root, named: "musicDescriptionShelfRenderer").first?.dict("description")?.runsText().nilIfEmpty {
            return shelfDesc
        }
        for name in headerRenderers + ["musicImmersiveHeaderRenderer"] {
            if let desc = collectRenderers(in: root, named: name).first?.dict("description")?.runsText().nilIfEmpty {
                return desc
            }
        }
        return nil
    }

    public static func parseLibraryState(_ root: Any) -> LibraryState? {
        let buttons = collectRenderers(in: root, named: "musicResponsiveHeaderRenderer").first?.arr("buttons") ?? []
        let save = buttons.compactMap { ($0 as? [String: Any])?.dict("toggleButtonRenderer") }
            .first { isSaveToggle($0) }
        guard let save else { return nil }
        if save["isDisabled"] as? Bool == true || save.str("isDisabled") == "true" { return nil }

        let play = buttons.compactMap { ($0 as? [String: Any])?.dict("musicPlayButtonRenderer")?.dict("playNavigationEndpoint") }.first
        guard let playlistId = play?.dict("watchPlaylistEndpoint")?.str("playlistId")
            ?? play?.dict("watchEndpoint")?.str("playlistId") else {
            return nil
        }
        let saved = (save["isToggled"] as? Bool) ?? (save.str("isToggled") == "true")
        return LibraryState(playlistId: playlistId, saved: saved)
    }

    public static func parsePlaylistOwned(_ root: Any) -> Bool? {
        if !collectRenderers(in: root, named: "musicEditablePlaylistDetailHeaderRenderer").isEmpty {
            return true
        }
        guard let header = collectRenderers(in: root, named: "musicResponsiveHeaderRenderer").first else {
            return nil
        }
        let hasOwnerIcon = collectRenderers(in: header, named: "menuNavigationItemRenderer").contains { item in
            guard let iconType = item.dict("icon")?.str("iconType") else { return false }
            return ownerIcons.contains(iconType)
        }
        if hasOwnerIcon { return true }
        let buttons = header.arr("buttons") ?? []
        return !buttons.contains { entry in
            guard let toggle = (entry as? [String: Any])?.dict("toggleButtonRenderer") else { return false }
            return isSaveToggle(toggle)
        }
    }

    public static func parseLibraryItemPage(_ root: Any) -> (items: [ShelfItem], continuation: String?) {
        var keys: [String] = []
        var byKey: [String: ShelfItem] = [:]

        for renderer in collectRenderers(in: root, named: "musicTwoRowItemRenderer") {
            if let item = parseTwoRowItem(renderer), let bid = item.browseId, byKey[bid] == nil {
                keys.append(bid)
                byKey[bid] = item
            }
        }
        for renderer in collectRenderers(in: root, named: "musicResponsiveListItemRenderer") {
            if let browse = parseBrowseItem(renderer), byKey[browse.browseId] == nil {
                keys.append(browse.browseId)
                byKey[browse.browseId] = ShelfItem(
                    title: browse.title,
                    subtitle: browse.subtitle,
                    thumbnailUrl: browse.thumbnailUrl,
                    videoId: nil,
                    browseId: browse.browseId,
                    isArtist: browse.type == .artist
                )
            }
        }

        return (keys.compactMap { byKey[$0] }, continuationToken(in: root))
    }

    public static func parseUserPlaylists(from items: [ShelfItem]) -> [UserPlaylist] {
        items.compactMap { item in
            guard let browseId = item.browseId, browseId.hasPrefix("VL") else { return nil }
            let rawId = String(browseId.dropFirst(2))
            if nonEditablePrefixes.contains(where: { rawId.hasPrefix($0) }) { return nil }
            return UserPlaylist(
                playlistId: rawId,
                title: item.title,
                subtitle: item.subtitle,
                thumbnailUrl: item.thumbnailUrl
            )
        }
    }

    // MARK: - Account & Song Menu

    public static func parseAccount(_ response: Any) -> Account? {
        guard let header = collectRenderers(in: response, named: "activeAccountHeaderRenderer").first else {
            return nil
        }
        let name = header.dict("accountName")?.runsText() ?? ""
        guard !name.isEmpty else { return nil }
        let email = header.dict("email")?.runsText().nilIfEmpty
            ?? header.dict("email")?.str("simpleText")?.nilIfEmpty
            ?? header.dict("channelHandle")?.runsText()
            ?? ""
        let thumb = header.dict("accountPhoto")?.arr("thumbnails")?.bestThumbnailURL()
        return Account(name: name, email: email, thumbnailUrl: thumb)
    }

    public static func parseAccountChannels(_ root: Any) -> [AccountChannel] {
        var seen = Set<String>()
        var channels: [AccountChannel] = []
        for item in collectRenderers(in: root, named: "accountItem") {
            let name = item.dict("accountName")?.runsText().nilIfEmpty
                ?? item.dict("accountName")?.str("simpleText")?.nilIfEmpty
                ?? ""
            guard !name.isEmpty else { continue }
            let pageId = findString(in: item, key: "pageId")
            let dataSyncId = DataSyncIdHelper.normalize(findString(in: item, key: "datasyncIdToken"))
            if pageId == nil && dataSyncId == nil { continue }
            let subtitle = item.dict("channelHandle")?.runsText().nilIfEmpty
                ?? item.dict("channelHandle")?.str("simpleText")?.nilIfEmpty
                ?? item.dict("accountByline")?.runsText().nilIfEmpty
                ?? item.dict("accountByline")?.str("simpleText")
                ?? ""
            let isSelected = (item["isSelected"] as? Bool) ?? (item.str("isSelected") == "true")
            let channel = AccountChannel(
                name: name,
                subtitle: subtitle,
                thumbnailUrl: item.dict("accountPhoto")?.arr("thumbnails")?.bestThumbnailURL(),
                pageId: pageId,
                dataSyncId: dataSyncId,
                activeOnWeb: isSelected
            )
            if seen.insert(channel.key).inserted {
                channels.append(channel)
            }
        }
        return channels
    }

    public static func parseWatchQueue(_ root: Any, preferAudio: Bool = false) -> [Song] {
        var out: [Song] = []
        var seen = Set<String>()

        for item in collectRenderers(in: root, named: "playlistPanelVideoWrapperRenderer") {
            let candidates = ([item.dict("primaryRenderer")?.dict("playlistPanelVideoRenderer")] +
                (item.arr("counterpart")?.compactMap { ($0 as? [String: Any])?.dict("counterpartRenderer")?.dict("playlistPanelVideoRenderer") } ?? []))
                .compactMap { $0 }
            let picked = (preferAudio ? candidates.first(where: { isAudioTrack($0) }) : nil) ?? candidates.first
            if let picked, let song = parsePanelSong(picked), seen.insert(song.videoId).inserted {
                out.append(song)
            }
        }

        if out.isEmpty {
            for renderer in collectRenderers(in: root, named: "playlistPanelVideoRenderer") {
                if let song = parsePanelSong(renderer), seen.insert(song.videoId).inserted {
                    out.append(song)
                }
            }
        }
        return out
    }

    public static func parseSongMenu(_ root: Any, videoId: String) -> SongMenu? {
        let renderers = collectRenderers(in: root, named: "playlistPanelVideoRenderer")
            .filter { $0.str("videoId") == videoId }
        guard let target = renderers.first else { return nil }

        var likeStatus: LikeStatus?
        if let likeRenderer = collectRenderers(in: target, named: "likeButtonRenderer").first,
           let statusStr = likeRenderer.str("likeStatus") {
            likeStatus = LikeStatus(rawValue: statusStr)
        }

        var addToken: String?
        var removeToken: String?
        var inLibrary = false
        for toggle in collectRenderers(in: target, named: "toggleMenuServiceItemRenderer") {
            let defIcon = toggle.dict("defaultIcon")?.str("iconType") ?? ""
            let togIcon = toggle.dict("toggledIcon")?.str("iconType") ?? ""
            guard defIcon.hasPrefix("LIBRARY_") || togIcon.hasPrefix("LIBRARY_") else { continue }
            let isToggled = (toggle["isToggled"] as? Bool) ?? (toggle.str("isToggled") == "true")
            inLibrary = isToggled
            let defToken = toggle.dict("defaultServiceEndpoint")?.dict("feedbackEndpoint")?.str("feedbackToken")
            let togToken = toggle.dict("toggledServiceEndpoint")?.dict("feedbackEndpoint")?.str("feedbackToken")
            if isToggled {
                removeToken = defToken
                addToken = togToken
            } else {
                addToken = defToken
                removeToken = togToken
            }
        }
        return SongMenu(
            likeStatus: likeStatus,
            inLibrary: inLibrary,
            addToLibraryToken: addToken,
            removeFromLibraryToken: removeToken
        )
    }

    public static func continuationToken(in root: Any) -> String? {
        if let contRenderer = collectRenderers(in: root, named: "continuationItemRenderer").first {
            let endpoint = contRenderer.dict("continuationEndpoint")
            if let token = endpoint?.dict("continuationCommand")?.str("token") {
                return token
            }
            if let commands = endpoint?.dict("commandExecutorCommand")?.arr("commands") {
                for cmd in commands {
                    if let token = (cmd as? [String: Any])?.dict("continuationCommand")?.str("token") {
                        return token
                    }
                }
            }
        }
        return collectRenderers(in: root, named: "nextContinuationData").first?.str("continuation")
    }

    public static func artistFromSubtitle(_ subtitle: String) -> String {
        let parts = subtitle.components(separatedBy: " • ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.first { part in
            !typeWords.contains(part.lowercased())
                && !matches(tallyRegex, part)
                && !matches(durationRegex, part)
        } ?? subtitle
    }

    // MARK: - Private Item Parsers

    private static func parseCarouselShelf(_ carousel: [String: Any]) -> HomeShelf? {
        let header = carousel.dict("header")?.dict("musicCarouselShelfBasicHeaderRenderer")
        let title = header?.dict("title")?.runsText() ?? ""
        let strapline = header?.dict("strapline")?.runsText() ?? ""
        let contents = carousel.arr("contents") ?? []

        let parsed: [ShelfItem] = contents.compactMap { entry in
            guard let dict = entry as? [String: Any] else { return nil }
            if let twoRow = dict.dict("musicTwoRowItemRenderer"), let item = parseTwoRowItem(twoRow) {
                return item
            }
            if let listRow = dict.dict("musicResponsiveListItemRenderer") {
                if let song = parseResponsiveListItem(listRow) {
                    return ShelfItem(
                        title: song.title,
                        subtitle: song.artist,
                        thumbnailUrl: song.thumbnailUrl,
                        videoId: song.videoId,
                        browseId: nil,
                        isVideo: song.isVideo
                    )
                }
                return parseArtistRow(listRow)
            }
            return nil
        }

        let items = matches(videoWordRegex, title) ? parsed.filter { $0.videoId != nil } : parsed
        guard !items.isEmpty else { return nil }
        let shelfTitle = title.isEmpty ? "Para ti" : title
        let fromList = (contents.first as? [String: Any])?.dict("musicResponsiveListItemRenderer") != nil
        return HomeShelf(
            title: shelfTitle,
            items: items,
            subtitle: strapline,
            layout: HomeShelf.layoutFor(title: shelfTitle, items: items, fromList: fromList)
        )
    }

    private static func parsePlainShelf(_ shelf: [String: Any]) -> HomeShelf? {
        let title = shelf.dict("title")?.runsText() ?? ""
        let items: [ShelfItem] = (shelf.arr("contents") ?? []).compactMap { entry in
            guard let dict = (entry as? [String: Any])?.dict("musicResponsiveListItemRenderer"),
                  let song = parseResponsiveListItem(dict) else { return nil }
            return ShelfItem(
                title: song.title,
                subtitle: song.artist,
                thumbnailUrl: song.thumbnailUrl,
                videoId: song.videoId,
                browseId: nil,
                isVideo: song.isVideo
            )
        }
        guard !items.isEmpty else { return nil }
        let shelfTitle = title.isEmpty ? "Para ti" : title
        return HomeShelf(
            title: shelfTitle,
            items: items,
            layout: HomeShelf.layoutFor(title: shelfTitle, items: items, fromList: true)
        )
    }

    private static func parseBrowseItem(_ renderer: [String: Any]) -> BrowseItem? {
        guard let endpoint = renderer.dict("navigationEndpoint")?.dict("browseEndpoint"),
              let browseId = endpoint.str("browseId") else {
            return nil
        }
        let pageType = endpoint.dict("browseEndpointContextSupportedConfigs")?
            .dict("browseEndpointContextMusicConfig")?.str("pageType") ?? ""
        let columns = renderer.arr("flexColumns") ?? []
        let title = (columns.first as? [String: Any])?
            .dict("musicResponsiveListItemFlexColumnRenderer")?.dict("text")?.runsText() ?? ""
        guard !title.isEmpty else { return nil }
        let subtitle = (columns.dropFirst().first as? [String: Any])?
            .dict("musicResponsiveListItemFlexColumnRenderer")?.dict("text")?.runsText() ?? ""
        if matches(videoWordRegex, title) || matches(videoWordRegex, subtitle) {
            return nil
        }
        let thumb = renderer.dict("thumbnail")?.dict("musicThumbnailRenderer")?
            .dict("thumbnail")?.arr("thumbnails")?.bestThumbnailURL()
        return BrowseItem(
            browseId: browseId,
            title: title,
            subtitle: subtitle,
            thumbnailUrl: thumb,
            type: browseType(for: pageType)
        )
    }

    private static func parseResponsiveListItem(_ renderer: [String: Any], fallback: Credits = Credits()) -> Song? {
        let videoId = renderer.dict("playlistItemData")?.str("videoId")
            ?? renderer.dict("overlay")?.dict("musicItemThumbnailOverlayRenderer")?
                .dict("content")?.dict("musicPlayButtonRenderer")?
                .dict("playNavigationEndpoint")?.dict("watchEndpoint")?.str("videoId")
        guard let videoId else { return nil }

        let columns = renderer.arr("flexColumns") ?? []
        let title = (columns.first as? [String: Any])?
            .dict("musicResponsiveListItemFlexColumnRenderer")?.dict("text")?.runsText() ?? ""
        guard !title.isEmpty else { return nil }

        let subtitleRuns = (columns.dropFirst().first as? [String: Any])?
            .dict("musicResponsiveListItemFlexColumnRenderer")?.dict("text")?.arr("runs") ?? []
        let subtitle = subtitleRuns.compactMap { ($0 as? [String: Any])?.str("text") }.joined()
        let parts = subtitle.components(separatedBy: " • ").filter { !$0.isEmpty }

        let duration = parts.last.flatMap { matches(durationRegex, $0) ? $0 : nil }
            ?? (renderer.arr("fixedColumns") ?? []).compactMap { col in
                let text = (col as? [String: Any])?.dict("musicResponsiveListItemFixedColumnRenderer")?.dict("text")?.runsText() ?? ""
                return matches(durationRegex, text) ? text : nil
            }.first

        let rowType = parts.first { typeWords.contains($0.lowercased()) }?.lowercased()
        let parsedArtist = parts.first { part in
            !matches(durationRegex, part) && !typeWords.contains(part.lowercased()) && !matches(tallyRegex, part)
        }

        let allRuns = columns.flatMap {
            ($0 as? [String: Any])?.dict("musicResponsiveListItemFlexColumnRenderer")?.dict("text")?.arr("runs") ?? []
        }
        let credits = creditsOf(runs: allRuns)
        let creditedArtists = artistNamesFromRuns(subtitleRuns)
        let episode = rowType == "episode" || findString(in: renderer, key: "musicVideoType") == "MUSIC_VIDEO_TYPE_PODCAST_EPISODE"
        let show = episode ? showNameFromRuns(subtitleRuns) : nil

        let thumbnails = renderer.dict("thumbnail")?.dict("musicThumbnailRenderer")?
            .dict("thumbnail")?.arr("thumbnails")

        let resolvedArtist = creditedArtists
            ?? credits.artistName?.nilIfEmpty
            ?? show
            ?? parsedArtist
            ?? fallback.artistName
            ?? "Artista desconocido"

        return Song(
            videoId: videoId,
            title: title,
            artist: resolvedArtist,
            thumbnailUrl: thumbnails?.bestThumbnailURL(),
            durationText: duration,
            artistId: credits.artistId ?? fallback.artistId,
            artists: credits.artists.isEmpty ? fallback.artists : credits.artists,
            albumId: credits.albumId ?? fallback.albumId,
            albumName: credits.albumName ?? fallback.albumName,
            isVideo: !episode && (rowType == "video" || (thumbnails?.isNotSquare() ?? false)),
            setVideoId: renderer.dict("playlistItemData")?.str("playlistSetVideoId"),
            isExplicit: hasExplicitBadge(in: renderer) ? true : nil,
            feedbackToken: extractFeedbackToken(renderer)
        )
    }

    private static func parseMultiRowListItem(_ renderer: [String: Any], show: String?) -> Song? {
        let videoId = renderer.dict("onTap")?.dict("watchEndpoint")?.str("videoId")
            ?? renderer.dict("overlay")?.dict("musicItemThumbnailOverlayRenderer")?
                .dict("content")?.dict("musicPlayButtonRenderer")?
                .dict("playNavigationEndpoint")?.dict("watchEndpoint")?.str("videoId")
        guard let videoId else { return nil }
        let title = renderer.dict("title")?.runsText() ?? ""
        guard !title.isEmpty else { return nil }
        let artist = renderer.dict("secondTitle")?.runsText().nilIfEmpty ?? show ?? "Artista desconocido"
        let thumb = renderer.dict("thumbnail")?.dict("musicThumbnailRenderer")?
            .dict("thumbnail")?.arr("thumbnails")?.bestThumbnailURL()
        let durationRaw = renderer.dict("playbackProgress")?.dict("musicPlaybackProgressRenderer")?
            .dict("durationText")?.runsText() ?? ""
        return Song(
            videoId: videoId,
            title: title,
            artist: artist,
            thumbnailUrl: thumb,
            durationText: episodeRuntime(durationRaw),
            isExplicit: hasExplicitBadge(in: renderer) ? true : nil
        )
    }

    private static func parsePanelSong(_ renderer: [String: Any]) -> Song? {
        guard let videoId = renderer.str("videoId") else { return nil }
        let title = renderer.dict("title")?.runsText() ?? ""
        guard !title.isEmpty else { return nil }
        let runs = renderer.dict("longBylineText")?.arr("runs") ?? renderer.dict("shortBylineText")?.arr("runs") ?? []
        let credits = creditsOf(runs: runs)
        let artist = artistNamesFromRuns(runs)
            ?? credits.artistName
            ?? renderer.dict("shortBylineText")?.runsText().nilIfEmpty
            ?? "Artista desconocido"
        let thumbnails = renderer.dict("thumbnail")?.arr("thumbnails")
        let duration = renderer.dict("lengthText")?.runsText().nilIfEmpty
        return Song(
            videoId: videoId,
            title: title,
            artist: artist,
            thumbnailUrl: thumbnails?.bestThumbnailURL(),
            durationText: duration,
            artistId: credits.artistId,
            artists: credits.artists,
            albumId: credits.albumId,
            albumName: credits.albumName,
            isVideo: thumbnails?.isNotSquare() ?? false,
            isExplicit: hasExplicitBadge(in: renderer) ? true : nil,
            feedbackToken: extractFeedbackToken(renderer)
        )
    }

    private static func parseCardShelfSong(_ renderer: [String: Any]) -> Song? {
        guard let videoId = renderer.dict("onTap")?.dict("watchEndpoint")?.str("videoId") else { return nil }
        let title = renderer.dict("title")?.runsText() ?? ""
        guard !title.isEmpty else { return nil }

        let subtitleRuns = renderer.dict("subtitle")?.arr("runs") ?? []
        let subtitle = subtitleRuns.compactMap { ($0 as? [String: Any])?.str("text") }.joined()
        let parts = subtitle.components(separatedBy: " • ").filter { !$0.isEmpty }
        let duration = parts.last.flatMap { matches(durationRegex, $0) ? $0 : nil }
        let rowType = parts.first { typeWords.contains($0.lowercased()) }?.lowercased()
        let credits = creditsOf(runs: subtitleRuns)
        let creditedArtists = artistNamesFromRuns(subtitleRuns)
        let artist = parts.first { part in
            !matches(durationRegex, part) && !typeWords.contains(part.lowercased()) && !matches(tallyRegex, part)
        }
        let thumbnails = renderer.dict("thumbnail")?.dict("musicThumbnailRenderer")?.dict("thumbnail")?.arr("thumbnails")
        return Song(
            videoId: videoId,
            title: title,
            artist: creditedArtists ?? credits.artistName?.nilIfEmpty ?? artist ?? "Artista desconocido",
            thumbnailUrl: thumbnails?.bestThumbnailURL(),
            durationText: duration,
            artistId: credits.artistId,
            artists: credits.artists,
            albumId: credits.albumId,
            albumName: credits.albumName,
            isVideo: rowType == "video" || (thumbnails?.isNotSquare() ?? false),
            isExplicit: (renderer["subtitleBadges"].map { hasExplicitBadge(in: $0) } ?? false) ? true : nil
        )
    }

    private static func cardShelfCredit(_ card: [String: Any]) -> Credits? {
        guard let endpoint = card.dict("onTap")?.dict("browseEndpoint") else { return nil }
        let pageType = endpoint.dict("browseEndpointContextSupportedConfigs")?
            .dict("browseEndpointContextMusicConfig")?.str("pageType") ?? ""
        guard pageType.contains("ARTIST") else { return nil }
        let name = card.dict("title")?.runsText() ?? ""
        guard !name.isEmpty else { return nil }
        return Credits(artistId: endpoint.str("browseId"), artistName: name)
    }

    private static func parseCardShelfBrowse(_ renderer: [String: Any]) -> BrowseItem? {
        guard let endpoint = renderer.dict("onTap")?.dict("browseEndpoint"),
              let browseId = endpoint.str("browseId") else { return nil }
        let pageType = endpoint.dict("browseEndpointContextSupportedConfigs")?
            .dict("browseEndpointContextMusicConfig")?.str("pageType") ?? ""
        if pageType.contains("NON_MUSIC_AUDIO_TRACK") { return nil }
        let title = renderer.dict("title")?.runsText() ?? ""
        guard !title.isEmpty else { return nil }
        let subtitle = renderer.dict("subtitle")?.runsText() ?? ""
        if matches(videoWordRegex, title) || matches(videoWordRegex, subtitle) { return nil }
        return BrowseItem(
            browseId: browseId,
            title: title,
            subtitle: subtitle,
            thumbnailUrl: renderer.dict("thumbnail")?.dict("musicThumbnailRenderer")?.dict("thumbnail")?.arr("thumbnails")?.bestThumbnailURL(),
            type: browseType(for: pageType)
        )
    }

    private static func parseTwoRowItem(_ renderer: [String: Any]?) -> ShelfItem? {
        guard let renderer else { return nil }
        let title = renderer.dict("title")?.runsText() ?? ""
        guard !title.isEmpty else { return nil }
        let endpoint = renderer.dict("navigationEndpoint")
        let rawBrowseId = endpoint?.dict("browseEndpoint")?.str("browseId")
        let videoId = endpoint?.dict("watchEndpoint")?.str("videoId")
            ?? rawBrowseId.flatMap { $0.hasPrefix("MPED") ? String($0.dropFirst(4)) : nil }
        let resolvedBrowseId = rawBrowseId.flatMap { $0.hasPrefix("MPED") ? nil : $0 }
        let thumbnails = renderer.dict("thumbnailRenderer")?.dict("musicThumbnailRenderer")?.dict("thumbnail")?.arr("thumbnails")
        let subtitle = renderer.dict("subtitle")?.runsText() ?? ""
        let isVideo = resolvedBrowseId == nil && videoId != nil && (
            (thumbnails?.isNotSquare() ?? false) || (renderer.str("aspectRatio")?.contains("16_9") == true)
        )

        if let bid = resolvedBrowseId,
           !bid.hasPrefix("VL"), !bid.hasPrefix("PL"), !bid.hasPrefix("MPRE"), !bid.hasPrefix("UC"),
           (matches(videoWordRegex, title) || matches(videoWordRegex, subtitle)) {
            return nil
        }

        let pageType = endpoint?.dict("browseEndpoint")?.dict("browseEndpointContextSupportedConfigs")?
            .dict("browseEndpointContextMusicConfig")?.str("pageType") ?? ""

        return ShelfItem(
            title: title,
            subtitle: subtitle,
            thumbnailUrl: thumbnails?.bestThumbnailURL(),
            videoId: videoId,
            browseId: resolvedBrowseId,
            isVideo: isVideo,
            isArtist: pageType.contains("ARTIST") || (resolvedBrowseId?.hasPrefix("UC") == true)
        )
    }

    private static func parseArtistRow(_ renderer: [String: Any]) -> ShelfItem? {
        guard let endpoint = renderer.dict("navigationEndpoint")?.dict("browseEndpoint") else { return nil }
        let pageType = endpoint.dict("browseEndpointContextSupportedConfigs")?
            .dict("browseEndpointContextMusicConfig")?.str("pageType") ?? ""
        guard pageType.contains("ARTIST"), let browseId = endpoint.str("browseId") else { return nil }
        let columns = renderer.arr("flexColumns") ?? []
        let title = (columns.first as? [String: Any])?
            .dict("musicResponsiveListItemFlexColumnRenderer")?.dict("text")?.runsText() ?? ""
        guard !title.isEmpty else { return nil }
        let subtitle = (columns.dropFirst().first as? [String: Any])?
            .dict("musicResponsiveListItemFlexColumnRenderer")?.dict("text")?.runsText() ?? ""
        let thumb = renderer.dict("thumbnail")?.dict("musicThumbnailRenderer")?.dict("thumbnail")?.arr("thumbnails")?.bestThumbnailURL()
        return ShelfItem(title: title, subtitle: subtitle, thumbnailUrl: thumb, videoId: nil, browseId: browseId, isArtist: true)
    }

    // MARK: - Helpers

    private static func creditsOf(runs: [Any]) -> Credits {
        var credits = Credits()
        for raw in runs {
            guard let run = raw as? [String: Any],
                  let browse = run.dict("navigationEndpoint")?.dict("browseEndpoint"),
                  let bid = browse.str("browseId") else { continue }
            let pageType = browse.dict("browseEndpointContextSupportedConfigs")?
                .dict("browseEndpointContextMusicConfig")?.str("pageType") ?? ""
            guard pageType.contains("ARTIST") || pageType.contains("ALBUM") else { continue }
            let name = run.str("text") ?? ""
            if pageType.contains("ARTIST") {
                if !name.isEmpty {
                    credits.artists.append(ArtistRef(name: name, browseId: bid))
                }
                if credits.artistId == nil {
                    credits.artistId = bid
                    credits.artistName = name
                }
            } else if credits.albumId == nil {
                credits.albumId = bid
                credits.albumName = name
            }
        }
        return credits
    }

    private static func artistNamesFromRuns(_ runs: [Any]) -> String? {
        var groups: [[[String: Any]]] = [[]]
        for raw in runs {
            guard let run = raw as? [String: Any] else { continue }
            if run.str("text")?.trimmingCharacters(in: .whitespaces) == "•" {
                groups.append([])
            } else {
                groups[groups.count - 1].append(run)
            }
        }
        guard let artistGroup = groups.first(where: { group in
            group.contains { run in
                let pageType = run.dict("navigationEndpoint")?.dict("browseEndpoint")?
                    .dict("browseEndpointContextSupportedConfigs")?
                    .dict("browseEndpointContextMusicConfig")?.str("pageType") ?? ""
                return pageType.contains("ARTIST")
            }
        }) else {
            return nil
        }
        var seen = Set<String>()
        var names: [String] = []
        for (idx, run) in artistGroup.enumerated() where idx % 2 == 0 {
            if let text = run.str("text")?.trimmingCharacters(in: .whitespaces), !text.isEmpty, seen.insert(text).inserted {
                names.append(text)
            }
        }
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    private static func pageCredit(in root: Any) -> Credits {
        guard let header = headerRenderers.lazy.compactMap({ collectRenderers(in: root, named: $0).first }).first else {
            return Credits()
        }
        let lines = headerCreditLines.map { header.dict($0)?.arr("runs") ?? [] }
        let parts = lines.flatMap { runs in
            runs.compactMap { ($0 as? [String: Any])?.str("text") }
                .joined()
                .components(separatedBy: CharacterSet(charactersIn: "•·"))
                .map { $0.trimmingCharacters(in: .whitespaces) }
        }
        guard parts.contains(where: { releaseWords.contains($0.lowercased()) }) else { return Credits() }

        var credits = creditsOf(runs: lines.flatMap { $0 })
        if let artistsText = lines.lazy.compactMap({ artistNamesFromRuns($0) }).first {
            credits.artistName = artistsText
            return credits
        }
        let fallbackName = parts.first { part in
            !part.isEmpty
                && !typeWords.contains(part.lowercased())
                && !matches(tallyRegex, part)
                && !matches(yearRegex, part)
                && !matches(durationRegex, part)
        }
        credits.artistName = fallbackName
        return credits
    }

    private static func findCarouselMoreEndpoint(_ header: [String: Any]?) -> [String: Any]? {
        guard let header else { return nil }
        if let titleRuns = header.dict("title")?.arr("runs") {
            for r in titleRuns {
                if let ep = (r as? [String: Any])?.dict("navigationEndpoint")?.dict("browseEndpoint") {
                    return ep
                }
            }
        }
        if let ep = header.dict("moreContentButton")?.dict("buttonRenderer")?.dict("navigationEndpoint")?.dict("browseEndpoint") {
            return ep
        }
        if let ep = header.dict("moreContentButton")?.dict("musicMoreContentButtonRenderer")?.dict("navigationEndpoint")?.dict("browseEndpoint") {
            return ep
        }
        return header.dict("navigationEndpoint")?.dict("browseEndpoint")
    }

    private static func headerWatchTarget(_ header: Any?, button: String) -> WatchTarget? {
        guard let dict = header as? [String: Any],
              let ep = dict.dict("musicImmersiveHeaderRenderer")?.dict(button)?
                .dict("buttonRenderer")?.dict("navigationEndpoint")?.dict("watchEndpoint"),
              let playlistId = ep.str("playlistId") else {
            return nil
        }
        return WatchTarget(
            playlistId: playlistId,
            videoId: ep.str("videoId"),
            params: ep.str("params")?.removingPercentEncoding
        )
    }

    private static func parseSubscription(_ header: Any?) -> SubscriptionState? {
        guard let immersive = (header as? [String: Any])?.dict("musicImmersiveHeaderRenderer") else { return nil }
        let candidates = [
            immersive.dict("subscriptionButton2")?.dict("subscribeButtonRenderer"),
            immersive.dict("subscriptionButton")?.dict("subscribeButtonRenderer")
        ].compactMap { $0 }
        for button in candidates {
            guard let subscribed = button["subscribed"] as? Bool else { continue }
            let channelId = button.str("channelId")
                ?? (button.arr("serviceEndpoints") ?? []).compactMap { ep in
                    (ep as? [String: Any])?.dict("subscribeEndpoint")?.arr("channelIds")?.first as? String
                }.first
            if let channelId {
                return SubscriptionState(channelId: channelId, subscribed: subscribed)
            }
        }
        return nil
    }

    private static func subscriberCount(_ header: Any?) -> String? {
        guard let immersive = (header as? [String: Any])?.dict("musicImmersiveHeaderRenderer") else { return nil }
        let b2 = immersive.dict("subscriptionButton2")?.dict("subscribeButtonRenderer")
        let b1 = immersive.dict("subscriptionButton")?.dict("subscribeButtonRenderer")
        return b2?.dict("subscriberCountWithSubscribeText")?.firstRunText()
            ?? b1?.dict("longSubscriberCountText")?.firstRunText()
            ?? b1?.dict("shortSubscriberCountText")?.firstRunText()
    }

    private static func monthlyListeners(_ header: Any?) -> String? {
        (header as? [String: Any])?.dict("musicImmersiveHeaderRenderer")?.dict("monthlyListenerCount")?.firstRunText()
    }

    private static func artistName(_ header: Any?) -> String? {
        guard let dict = header as? [String: Any] else { return nil }
        let renderer = dict.dict("musicImmersiveHeaderRenderer") ?? dict.dict("musicVisualHeaderRenderer")
        return renderer?.dict("title")?.runsText().nilIfEmpty
    }

    private static func artistThumbnail(_ header: Any?) -> String? {
        guard let header else { return nil }
        let dict = header as? [String: Any]
        let immersive = dict?.dict("musicImmersiveHeaderRenderer")
        let visual = dict?.dict("musicVisualHeaderRenderer")
        let renderer = (immersive?.dict("thumbnail") ?? visual?.dict("foregroundThumbnail") ?? visual?.dict("thumbnail"))?
            .dict("musicThumbnailRenderer")
            ?? collectRenderers(in: header, named: "musicThumbnailRenderer").first
        return renderer?.dict("thumbnail")?.arr("thumbnails")?.bestThumbnailURL()
    }

    private static func playlistIdFromPlayAction(_ element: [String: Any]) -> String? {
        let ep = element.dict("playNavigationEndpoint") ?? element.dict("navigationEndpoint") ?? element
        return ep.dict("watchPlaylistEndpoint")?.str("playlistId") ?? ep.dict("watchEndpoint")?.str("playlistId")
    }

    private static func isSaveToggle(_ toggle: [String: Any]) -> Bool {
        toggle.dict("defaultIcon")?.str("iconType") == "BOOKMARK_BORDER"
            || toggle.dict("toggledIcon")?.str("iconType") == "BOOKMARK"
    }

    private static func isAudioTrack(_ renderer: [String: Any]) -> Bool {
        findString(in: renderer, key: "musicVideoType") == "MUSIC_VIDEO_TYPE_ATV"
    }

    private static func extractFeedbackToken(_ renderer: [String: Any]) -> String? {
        for item in collectRenderers(in: renderer, named: "menuServiceItemRenderer") {
            let icon = item.dict("icon")?.str("iconType")
            if icon == "DELETE" || icon == "REMOVE_FROM_HISTORY" {
                return item.dict("serviceEndpoint")?.dict("feedbackEndpoint")?.str("feedbackToken")
            }
        }
        return nil
    }

    private static func showNameFromRuns(_ runs: [Any]) -> String? {
        for raw in runs {
            guard let run = raw as? [String: Any] else { continue }
            let pageType = run.dict("navigationEndpoint")?.dict("browseEndpoint")?
                .dict("browseEndpointContextSupportedConfigs")?
                .dict("browseEndpointContextMusicConfig")?.str("pageType") ?? ""
            if pageType.contains("PODCAST_SHOW"),
               let name = run.str("text")?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
                return name
            }
        }
        return nil
    }

    private static func episodeRuntime(_ text: String) -> String? {
        let ns = text as NSString
        let matches = runtimePartRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var seconds: Int64 = 0
        for match in matches where match.numberOfRanges >= 3 {
            let count = Int64(ns.substring(with: match.range(at: 1))) ?? 0
            let unit = ns.substring(with: match.range(at: 2)).lowercased()
            if unit.hasPrefix("h") { seconds += count * 3600 }
            else if unit.hasPrefix("m") { seconds += count * 60 }
            else { seconds += count }
        }
        guard seconds > 0 else { return nil }
        let hours = seconds / 3600
        let mins = (seconds % 3600) / 60
        let secs = seconds % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, mins, secs)
            : String(format: "%d:%02d", mins, secs)
    }

    private static func browseType(for pageType: String) -> BrowseType {
        if pageType.contains("ALBUM") { return .album }
        if pageType.contains("ARTIST") { return .artist }
        if pageType.contains("PLAYLIST") { return .playlist }
        return .other
    }

    private static func hasExplicitBadge(in node: Any) -> Bool {
        if let str = node as? String {
            return str == "MUSIC_EXPLICIT_BADGE"
        }
        if let arr = node as? [Any] {
            return arr.contains { hasExplicitBadge(in: $0) }
        }
        if let dict = node as? [String: Any] {
            return dict.values.contains { hasExplicitBadge(in: $0) }
        }
        return false
    }

    private static func collectRenderers(in root: Any, named key: String) -> [[String: Any]] {
        var out: [[String: Any]] = []
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let hit = dict[key] as? [String: Any] {
                    out.append(hit)
                }
                for value in dict.values { walk(value) }
            } else if let arr = node as? [Any] {
                for item in arr { walk(item) }
            }
        }
        walk(root)
        return out
    }

    private static func findString(in node: Any, key: String) -> String? {
        if let dict = node as? [String: Any] {
            if let str = dict[key] as? String { return str }
            for value in dict.values {
                if let hit = findString(in: value, key: key) { return hit }
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                if let hit = findString(in: item, key: key) { return hit }
            }
        }
        return nil
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }
}

private extension Dictionary where Key == String, Value == Any {
    func dict(_ key: String) -> [String: Any]? { self[key] as? [String: Any] }
    func arr(_ key: String) -> [Any]? { self[key] as? [Any] }
    func str(_ key: String) -> String? { self[key] as? String }

    func runsText() -> String {
        (arr("runs") ?? []).compactMap { ($0 as? [String: Any])?.str("text") }.joined()
    }

    func firstRunText() -> String? {
        (arr("runs")?.first as? [String: Any])?.str("text")
    }
}

private extension Array where Element == Any {
    func bestThumbnailURL() -> String? {
        (last as? [String: Any])?.str("url")
    }

    func isNotSquare() -> Bool {
        guard let lastDict = last as? [String: Any],
              let w = (lastDict["width"] as? NSNumber)?.doubleValue,
              let h = (lastDict["height"] as? NSNumber)?.doubleValue,
              w > 0 && h > 0 else {
            return false
        }
        let ratio = w / h
        return ratio < 0.85 || ratio > 1.15
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
