// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public struct QueueSource: Equatable, Sendable {
    public let title: String
    public let type: PlaybackSourceType
    public let id: String?

    public init(title: String, type: PlaybackSourceType, id: String? = nil) {
        self.title = title
        self.type = type
        self.id = id
    }
}

public struct ContextQueueResult: Equatable, Sendable {
    public let timeline: [Song]
    public let startIndex: Int

    public init(timeline: [Song], startIndex: Int) {
        self.timeline = timeline
        self.startIndex = startIndex
    }
}

public struct JumpOrderPlan: Equatable, Sendable {
    public let isPureSeek: Bool
    public let newOrderIndices: [Int]
    public let newTargetIndex: Int
    public let promoteTargetToContext: Bool

    public init(isPureSeek: Bool, newOrderIndices: [Int], newTargetIndex: Int, promoteTargetToContext: Bool = false) {
        self.isPureSeek = isPureSeek
        self.newOrderIndices = newOrderIndices
        self.newTargetIndex = newTargetIndex
        self.promoteTargetToContext = promoteTargetToContext
    }
}

public enum RepeatMode: String, CaseIterable, Codable, Sendable {
    case off
    case all
    case one

    public var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    public var systemImage: String {
        switch self {
        case .off: return "repeat"
        case .all: return "repeat"
        case .one: return "repeat.1"
        }
    }

    public var label: String {
        switch self {
        case .off: return "Desactivado"
        case .all: return "Repetir todo"
        case .one: return "Repetir una"
        }
    }
}

/// Three-tier Spotify/Apple-style queue timeline rules ported from `QueueTimeline.kt`.
public enum QueueTimeline {
    public static func asQueueEntry(_ song: Song, tier: QueueTier, source: QueueSource? = nil) -> Song {
        Song(
            videoId: song.videoId,
            title: song.title,
            artist: song.artist,
            thumbnailUrl: song.thumbnailUrl,
            durationText: song.durationText,
            artistId: song.artistId,
            artists: song.artists,
            albumId: song.albumId,
            albumName: song.albumName,
            isVideo: song.isVideo,
            isVideoOrigin: song.isVideoOrigin,
            setVideoId: song.setVideoId,
            queueTier: tier,
            queueEntryId: song.queueEntryId ?? UUID().uuidString,
            radioName: song.radioName,
            localUri: song.localUri,
            downloadFormat: song.downloadFormat,
            localPath: song.localPath,
            localLyricsUri: song.localLyricsUri,
            localLyricsSource: song.localLyricsSource,
            localLyricsFormat: song.localLyricsFormat,
            localDateAddedSeconds: song.localDateAddedSeconds,
            localDateModifiedSeconds: song.localDateModifiedSeconds,
            localGenre: song.localGenre,
            spotifyId: song.spotifyId,
            trackNumber: song.trackNumber,
            sourceQuality: song.sourceQuality,
            sourceHiRes: song.sourceHiRes,
            isExplicit: song.isExplicit,
            playbackSource: source?.title ?? song.playbackSource,
            playbackSourceType: source?.type ?? song.playbackSourceType,
            playbackSourceId: source?.id ?? song.playbackSourceId,
            feedbackToken: song.feedbackToken
        )
    }

    public static func upcomingUserQueue(in timeline: [Song], currentIndex: Int) -> [Song] {
        guard timeline.indices.contains(currentIndex) else { return [] }
        return timeline[(currentIndex + 1)...].filter { $0.queueTier == .userQueue }
    }

    public static func buildContextQueue(
        currentTimeline: [Song],
        currentIndex: Int,
        newContextSongs: [Song],
        selectedIndex: Int,
        contextSource: QueueSource
    ) -> ContextQueueResult {
        guard !newContextSongs.isEmpty else {
            return ContextQueueResult(timeline: [], startIndex: 0)
        }
        let preservedUser = upcomingUserQueue(in: currentTimeline, currentIndex: currentIndex)
        let entries = newContextSongs.map { asQueueEntry($0, tier: .context, source: contextSource) }
        let safeIndex = min(max(selectedIndex, 0), entries.count - 1)
        let preceding = Array(entries[..<safeIndex])
        let selected = entries[safeIndex]
        let following = Array(entries[(safeIndex + 1)...])
        return ContextQueueResult(
            timeline: preceding + [selected] + preservedUser + following,
            startIndex: preceding.count
        )
    }

    public static func buildOneOffQueue(
        currentTimeline: [Song],
        currentIndex: Int,
        tappedSong: Song,
        source: QueueSource
    ) -> [Song] {
        let entry = asQueueEntry(tappedSong, tier: .context, source: source)
        return [entry] + upcomingUserQueue(in: currentTimeline, currentIndex: currentIndex)
    }

    public static func findUserQueueInsertionIndex(
        timeline: [Song],
        currentIndex: Int,
        isNext: Bool
    ) -> Int {
        guard !timeline.isEmpty else { return 0 }
        let start = min(max(currentIndex + 1, 0), timeline.count)
        if isNext { return start }
        for i in start..<timeline.count where timeline[i].queueTier != .userQueue {
            return i
        }
        return timeline.count
    }

    public static func computeJumpOrder(
        tiers: [QueueTier],
        currentIndex: Int,
        targetIndex: Int
    ) -> JumpOrderPlan? {
        guard tiers.indices.contains(currentIndex), tiers.indices.contains(targetIndex) else {
            return nil
        }
        if targetIndex <= currentIndex {
            return JumpOrderPlan(
                isPureSeek: true,
                newOrderIndices: Array(tiers.indices),
                newTargetIndex: targetIndex
            )
        }

        switch tiers[targetIndex] {
        case .context:
            let crossedUser = ((currentIndex + 1)..<targetIndex).filter { tiers[$0] == .userQueue }
            if crossedUser.isEmpty {
                return JumpOrderPlan(
                    isPureSeek: true,
                    newOrderIndices: Array(tiers.indices),
                    newTargetIndex: targetIndex
                )
            }
            let precedingHistory = Array(0...currentIndex)
            let bypassedContext = ((currentIndex + 1)..<targetIndex).filter { tiers[$0] == .context }
            let target = [targetIndex]
            let followingUser = ((targetIndex + 1)..<tiers.count).filter { tiers[$0] == .userQueue }
            let followingContext = ((targetIndex + 1)..<tiers.count).filter { tiers[$0] == .context }
            let followingAutoplay = ((targetIndex + 1)..<tiers.count).filter { tiers[$0] == .autoplay }
            let order = precedingHistory + bypassedContext + target + crossedUser + followingUser + followingContext + followingAutoplay
            return JumpOrderPlan(
                isPureSeek: false,
                newOrderIndices: order,
                newTargetIndex: precedingHistory.count + bypassedContext.count
            )

        case .userQueue:
            let history = Array(0...currentIndex)
            let subsequentUser = ((targetIndex + 1)..<tiers.count).filter { tiers[$0] == .userQueue }
            let upcomingContext = ((currentIndex + 1)..<tiers.count).filter { tiers[$0] == .context }
            let upcomingAutoplay = ((currentIndex + 1)..<tiers.count).filter { tiers[$0] == .autoplay }
            let order = history + [targetIndex] + subsequentUser + upcomingContext + upcomingAutoplay
            return JumpOrderPlan(isPureSeek: false, newOrderIndices: order, newTargetIndex: history.count)

        case .autoplay:
            let history = Array(0...currentIndex)
            let preservedUser = ((currentIndex + 1)..<tiers.count).filter { tiers[$0] == .userQueue }
            let subsequentAutoplay = ((targetIndex + 1)..<tiers.count).filter { tiers[$0] == .autoplay }
            let order = history + [targetIndex] + preservedUser + subsequentAutoplay
            return JumpOrderPlan(
                isPureSeek: false,
                newOrderIndices: order,
                newTargetIndex: history.count,
                promoteTargetToContext: true
            )
        }
    }

    public static func buildJumpQueue(
        currentTimeline: [Song],
        currentIndex: Int,
        targetIndex: Int
    ) -> [Song]? {
        let tiers = currentTimeline.map(\.queueTier)
        guard let plan = computeJumpOrder(tiers: tiers, currentIndex: currentIndex, targetIndex: targetIndex) else {
            return nil
        }
        if plan.isPureSeek && targetIndex <= currentIndex { return nil }

        let targetSong = currentTimeline[targetIndex]
        return plan.newOrderIndices.dropFirst(plan.newTargetIndex).map { idx in
            let song = currentTimeline[idx]
            if idx == targetIndex && plan.promoteTargetToContext {
                let source = QueueSource(
                    title: (targetSong.playbackSource?.isEmpty == false ? targetSong.playbackSource : nil) ?? targetSong.title,
                    type: targetSong.playbackSourceType ?? .queue,
                    id: targetSong.playbackSourceId
                )
                return asQueueEntry(song, tier: .context, source: source)
            }
            return song
        }
    }

    public static func shuffledStartingOrder(songs: [Song], startIndex: Int) -> [Song] {
        guard !songs.isEmpty else { return [] }
        let safe = min(max(startIndex, 0), songs.count - 1)
        let picked = songs[safe]
        let rest = songs.enumerated().filter { $0.offset != safe }.map(\.element)
        return [picked]
            + rest.filter { $0.queueTier == .userQueue }
            + rest.filter { $0.queueTier == .context }.shuffled()
            + rest.filter { $0.queueTier == .autoplay }.shuffled()
    }

    public static func shuffledUpcomingOrder(tiers: [QueueTier]) -> [Int] {
        let user = tiers.indices.filter { tiers[$0] == .userQueue }
        let context = tiers.indices.filter { tiers[$0] == .context }
        let autoplay = tiers.indices.filter { tiers[$0] == .autoplay }
        return user
            + avoidIdentityShuffle(original: context, shuffled: context.shuffled())
            + avoidIdentityShuffle(original: autoplay, shuffled: autoplay.shuffled())
    }

    public static func avoidIdentityShuffle(original: [Int], shuffled: [Int]) -> [Int] {
        guard original.count > 1, shuffled == original else { return shuffled }
        return Array(shuffled.dropFirst()) + [shuffled[0]]
    }
}
