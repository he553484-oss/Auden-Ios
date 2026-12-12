// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Accelerate
import AVFoundation
import Combine
import Foundation
import MediaPlayer
import UIKit

public enum PlaybackState: Equatable, Sendable {
    case idle
    case loading
    case playing
    case paused
    case error(String)
}

public enum CrossfadeMode: String, CaseIterable, Codable, Sendable {
    case off
    case standard
    case automix

    public var label: String {
        switch self {
        case .off: return "Desactivado"
        case .standard: return "Crossfade"
        case .automix: return "Automix"
        }
    }
}

@MainActor
public final class AudioPlayerEngine: ObservableObject {
    public static let shared = AudioPlayerEngine()

    @Published public private(set) var timeline: [Song] = []
    @Published public private(set) var currentIndex: Int = -1
    @Published public private(set) var playbackState: PlaybackState = .idle
    public private(set) var currentTime: TimeInterval = 0 {
        didSet {
            lastSyncUptime = ProcessInfo.processInfo.systemUptime
            positionSubject.send(currentTime)
        }
    }
    @Published public private(set) var duration: TimeInterval = 0
    public let positionSubject = CurrentValueSubject<TimeInterval, Never>(0)
    public private(set) var discontinuityCount: Int = 0
    private var lastSyncUptime: TimeInterval = ProcessInfo.processInfo.systemUptime

    public func livePositionSeconds() -> TimeInterval {
        if let activeStreamDeck {
            let secs = CMTimeGetSeconds(activeStreamDeck.player.currentTime())
            if secs.isFinite && secs >= 0 {
                return duration > 0 ? min(duration, secs) : secs
            }
        }
        if isPlaying,
           let nodeTime = activeDeck.lastRenderTime,
           let playerTime = activeDeck.playerTime(forNodeTime: nodeTime),
           activeSampleRate > 0 {
            let playedFrames = scheduleBaseFrame + playerTime.sampleTime
            let secs = max(0, Double(playedFrames) / activeSampleRate)
            return duration > 0 ? min(duration, secs) : secs
        }
        guard isPlaying else { return currentTime }
        let elapsed = max(0, ProcessInfo.processInfo.systemUptime - lastSyncUptime)
        let est = currentTime + elapsed * Double(playbackSpeed)
        return duration > 0 ? min(duration, est) : est
    }

    public func livePositionMs() -> Int64 {
        Int64(livePositionSeconds() * 1000.0)
    }

    @Published public var repeatMode: RepeatMode = .off {
        didSet { UserDefaults.standard.set(repeatMode.rawValue, forKey: Keys.repeatMode) }
    }
    @Published public var shuffleEnabled: Bool = false {
        didSet { UserDefaults.standard.set(shuffleEnabled, forKey: Keys.shuffle) }
    }
    @Published public var autoplayEnabled: Bool = true {
        didSet { UserDefaults.standard.set(autoplayEnabled, forKey: Keys.autoplay) }
    }
    @Published public var skipSilenceEnabled: Bool = false {
        didSet {
            skipSilenceFastFlag = skipSilenceEnabled
            UserDefaults.standard.set(skipSilenceEnabled, forKey: Keys.skipSilence)
        }
    }
    @Published public private(set) var crossfadeMode: CrossfadeMode = .off {
        didSet { UserDefaults.standard.set(crossfadeMode.rawValue, forKey: Keys.crossfadeMode) }
    }
    @Published public var crossfadeSeconds: Double = 0 {
        didSet {
            let clamped = min(max(crossfadeSeconds, 0), 12)
            if clamped != crossfadeSeconds { crossfadeSeconds = clamped }
            UserDefaults.standard.set(clamped, forKey: Keys.crossfade)
            if clamped < 0.5 && crossfadeMode != .off {
                crossfadeMode = .off
            } else if clamped >= 0.5 && crossfadeMode == .off {
                crossfadeMode = .standard
            }
        }
    }
    @Published public var playbackSpeed: Float = 1.0 {
        didSet {
            let clamped = min(max(playbackSpeed, 0.5), 2.0)
            if clamped != playbackSpeed { playbackSpeed = clamped }
            UserDefaults.standard.set(clamped, forKey: Keys.speed)
            applyRateToActiveEngine()
            publishNowPlayingInfo()
        }
    }
    @Published public private(set) var isCrossfading: Bool = false
    @Published public private(set) var isAutomixBlending: Bool = false
    @Published public private(set) var activeTransitionLabel: String?
    @Published public private(set) var activeStreamInfo: String?

    public let equalizerSettings = EqualizerSettings()
    public let sleepTimer = SleepTimerManager()
    public let outputMonitor = AudioOutputMonitor()

    public var currentSong: Song? {
        guard timeline.indices.contains(currentIndex) else { return nil }
        return timeline[currentIndex]
    }

    public var isPlaying: Bool { playbackState == .playing }

    // MARK: - Audio Graph (Dual Deck AVAudioEngine + Dual Deck AVPlayer)

    private final class StreamDeck {
        let player: AVPlayer
        let asset: AVURLAsset
        let item: AVPlayerItem
        let loader: ChunkedStreamResourceLoader?
        let song: Song?
        let clientName: String
        let generation: Int
        var statusObserver: NSKeyValueObservation?
        var timeControlObserver: NSKeyValueObservation?
        var endObserver: NSObjectProtocol?

        init(
            player: AVPlayer,
            asset: AVURLAsset,
            item: AVPlayerItem,
            loader: ChunkedStreamResourceLoader?,
            song: Song?,
            clientName: String,
            generation: Int
        ) {
            self.player = player
            self.asset = asset
            self.item = item
            self.loader = loader
            self.song = song
            self.clientName = clientName
            self.generation = generation
        }

        func invalidate() {
            statusObserver?.invalidate()
            statusObserver = nil
            timeControlObserver?.invalidate()
            timeControlObserver = nil
            if let endObserver {
                NotificationCenter.default.removeObserver(endObserver)
                self.endObserver = nil
            }
            loader?.invalidate()
            player.pause()
        }
    }

    private let engine = AVAudioEngine()
    private let deckA = AVAudioPlayerNode()
    private let deckB = AVAudioPlayerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private let eqUnit = AVAudioUnitEQ(numberOfBands: EqLayout.slotsCount)
    private var activeDeckIsA = true
    private var engineConfigured = false

    private var activeFile: AVAudioFile?
    private var activeSampleRate: Double = 44_100
    private var activeTotalFrames: AVAudioFramePosition = 0
    private var scheduleBaseFrame: AVAudioFramePosition = 0
    private var activeGeneration: Int = 0
    private var crossfadeTriggeredForGeneration: Int = -1
    private var isGaplessScheduled = false
    private var nextPreparedFile: (videoId: String, file: AVAudioFile, url: URL, info: String)?
    private var nextPreparedStream: (videoId: String, stream: ResolvedStream, info: String)?

    // Dual stream players for crossfade/Automix across streamed tracks AND fallback
    private var activeStreamDeck: StreamDeck?
    private var outgoingStreamDeck: StreamDeck?
    private var activeLocalFileURL: URL?

    private var tickerTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var crossfadeTask: Task<Void, Never>?
    private var prefetchedStreamVideoId: String?
    private var cachedArtworkImage: (url: String, image: UIImage)?

    // Skip silence state
    nonisolated(unsafe) private var skipSilenceFastFlag: Bool = false
    private var silenceRunSeconds: Double = 0
    private var isSkippingSilenceNow = false
    private let silenceThresholdRMS: Float = 0.004 // ~ -48 dBFS
    private let silenceTriggerSeconds: Double = 0.35

    private let audioCacheDirectory: URL
    private let limiter = PeakLimiter()

    private enum Keys {
        static let repeatMode = "auden.player.repeat"
        static let shuffle = "auden.player.shuffle"
        static let autoplay = "auden.player.autoplay"
        static let skipSilence = "auden.player.skipSilence"
        static let crossfade = "auden.player.crossfade"
        static let crossfadeMode = "auden.crossfade.mode"
        static let speed = "auden.player.speed"
    }

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.audioCacheDirectory = caches.appendingPathComponent("AudenAudioCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: audioCacheDirectory, withIntermediateDirectories: true)

        let defaults = UserDefaults.standard
        if let rawRepeat = defaults.string(forKey: Keys.repeatMode), let mode = RepeatMode(rawValue: rawRepeat) {
            self.repeatMode = mode
        }
        self.shuffleEnabled = defaults.bool(forKey: Keys.shuffle)
        if defaults.object(forKey: Keys.autoplay) != nil {
            self.autoplayEnabled = defaults.bool(forKey: Keys.autoplay)
        }
        self.skipSilenceEnabled = defaults.bool(forKey: Keys.skipSilence)
        self.skipSilenceFastFlag = self.skipSilenceEnabled
        let savedFade = defaults.double(forKey: Keys.crossfade)
        self.crossfadeSeconds = savedFade
        if let rawMode = defaults.string(forKey: Keys.crossfadeMode), let m = CrossfadeMode(rawValue: rawMode) {
            self.crossfadeMode = m
        } else if savedFade >= 1.0 {
            self.crossfadeMode = .standard
        }
        let savedSpeed = defaults.float(forKey: Keys.speed)
        if savedSpeed >= 0.5 && savedSpeed <= 2.0 {
            self.playbackSpeed = savedSpeed
        }

        setupAudioGraph()
        setupRemoteCommands()
        applyEqualizerCurve()
        startTicker()
    }

    // MARK: - Crossfade / Automix Mode

    public func setCrossfadeMode(_ mode: CrossfadeMode) {
        crossfadeMode = mode
        switch mode {
        case .off:
            if crossfadeSeconds != 0 { crossfadeSeconds = 0 }
        case .standard:
            if crossfadeSeconds < 1.0 { crossfadeSeconds = 5.0 }
        case .automix:
            if crossfadeSeconds < 2.0 { crossfadeSeconds = 8.0 }
        }
    }

    public func activeAudioFileURL(for videoId: String) -> URL? {
        if currentSong?.videoId == videoId, let activeLocalFileURL,
           FileManager.default.fileExists(atPath: activeLocalFileURL.path) {
            return activeLocalFileURL
        }
        if let dl = DownloadManager.shared.localFileURL(forVideoId: videoId) {
            return dl
        }
        let cached = audioCacheDirectory.appendingPathComponent("\(videoId).m4a")
        return FileManager.default.fileExists(atPath: cached.path) ? cached : nil
    }

    // MARK: - Graph & DSP

    private func setupAudioGraph() {
        guard !engineConfigured else { return }
        engine.attach(deckA)
        engine.attach(deckB)
        engine.attach(timePitch)
        engine.attach(eqUnit)

        let format = engine.outputNode.inputFormat(forBus: 0)
        let stereoFormat = AVAudioFormat(
            standardFormatWithSampleRate: format.sampleRate > 0 ? format.sampleRate : 44_100,
            channels: 2
        )

        engine.connect(deckA, to: timePitch, format: stereoFormat)
        engine.connect(deckB, to: timePitch, format: stereoFormat)
        engine.connect(timePitch, to: eqUnit, format: stereoFormat)
        engine.connect(eqUnit, to: engine.mainMixerNode, format: stereoFormat)

        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 2048, format: nil) { [weak self] buffer, _ in
            guard let self, self.skipSilenceFastFlag else { return }
            guard let channelData = buffer.floatChannelData else { return }
            let frames = Int(buffer.frameLength)
            guard frames > 0 else { return }
            var rms: Float = 0
            vDSP_rmsqv(channelData[0], 1, &rms, vDSP_Length(frames))
            let frameDuration = Double(frames) / max(1, buffer.format.sampleRate)
            Task { @MainActor [weak self] in
                self?.handleAudioBufferRMS(rms, frameDuration: frameDuration)
            }
        }

        limiter.configure(sampleRate: Int(stereoFormat?.sampleRate ?? 44_100))
        engine.prepare()
        engineConfigured = true
    }

    public func applyEqualizerCurve() {
        let curve = equalizerSettings.activeCurve
        eqUnit.bypass = !equalizerSettings.enabled
        eqUnit.globalGain = curve.preampDb

        for slotIndex in 0..<min(eqUnit.bands.count, EqLayout.slotsCount) {
            let slot = EqLayout.slots[slotIndex]
            let band = eqUnit.bands[slotIndex]
            band.frequency = slot.frequencyHz
            band.gain = curve.gainsDb[slotIndex]
            band.bypass = abs(curve.gainsDb[slotIndex]) < 0.01

            switch slot.kind {
            case .lowShelf:
                band.filterType = .lowShelf
            case .highShelf:
                band.filterType = .highShelf
            case .bell:
                band.filterType = .parametric
                let q = max(0.2, curve.qs[slotIndex])
                band.bandwidth = max(0.05, min(5.0, 1.4427 / q))
            }
        }

        engine.mainMixerNode.pan = equalizerSettings.enabled ? equalizerSettings.balance : 0
    }

    private func applyRateToActiveEngine() {
        let effectiveRate = isSkippingSilenceNow ? max(playbackSpeed, 2.8) : playbackSpeed
        timePitch.rate = effectiveRate
        if let deck = activeStreamDeck, isPlaying {
            deck.player.rate = effectiveRate
        }
    }

    private func handleAudioBufferRMS(_ rms: Float, frameDuration: Double) {
        guard skipSilenceEnabled, isPlaying, !isCrossfading else {
            if isSkippingSilenceNow {
                isSkippingSilenceNow = false
                silenceRunSeconds = 0
                applyRateToActiveEngine()
            }
            return
        }
        if rms < silenceThresholdRMS {
            silenceRunSeconds += frameDuration
            if silenceRunSeconds >= silenceTriggerSeconds && !isSkippingSilenceNow {
                isSkippingSilenceNow = true
                applyRateToActiveEngine()
            }
        } else {
            silenceRunSeconds = 0
            if isSkippingSilenceNow {
                isSkippingSilenceNow = false
                applyRateToActiveEngine()
            }
        }
    }

    // MARK: - Queue Operations

    public func playSong(_ song: Song, source: QueueSource) {
        let next = QueueTimeline.buildOneOffQueue(
            currentTimeline: timeline,
            currentIndex: currentIndex,
            tappedSong: song,
            source: source
        )
        timeline = next
        currentIndex = 0
        startCurrentTrack()
        Task { await appendAutoplayIfNeeded() }
    }

    public func playContext(songs: [Song], startIndex: Int, source: QueueSource) {
        let result = QueueTimeline.buildContextQueue(
            currentTimeline: timeline,
            currentIndex: currentIndex,
            newContextSongs: songs,
            selectedIndex: startIndex,
            contextSource: source
        )
        guard !result.timeline.isEmpty else { return }
        if shuffleEnabled {
            timeline = QueueTimeline.shuffledStartingOrder(songs: result.timeline, startIndex: result.startIndex)
            currentIndex = 0
        } else {
            timeline = result.timeline
            currentIndex = result.startIndex
        }
        startCurrentTrack()
        Task { await appendAutoplayIfNeeded() }
    }

    public func enqueue(_ song: Song, playNext: Bool) {
        let entry = QueueTimeline.asQueueEntry(song, tier: .userQueue)
        if timeline.isEmpty {
            timeline = [entry]
            currentIndex = 0
            startCurrentTrack()
            return
        }
        let insertAt = QueueTimeline.findUserQueueInsertionIndex(
            timeline: timeline,
            currentIndex: currentIndex,
            isNext: playNext
        )
        timeline.insert(entry, at: insertAt)
        prefetchNextTrackIfNeeded()
    }

    public func removeQueueItem(at index: Int) {
        guard timeline.indices.contains(index), index != currentIndex else { return }
        timeline.remove(at: index)
        if index < currentIndex {
            currentIndex -= 1
        }
        prefetchNextTrackIfNeeded()
    }

    public func moveQueueItem(from source: IndexSet, to destination: Int) {
        let currentVid = currentSong?.videoId
        timeline.move(fromOffsets: source, toOffset: destination)
        if let currentVid, let newIdx = timeline.firstIndex(where: { $0.videoId == currentVid }) {
            currentIndex = newIdx
        }
        prefetchNextTrackIfNeeded()
    }

    public func clearUserQueue() {
        guard timeline.indices.contains(currentIndex) else { return }
        var kept: [Song] = []
        for (idx, item) in timeline.enumerated() {
            if idx <= currentIndex || item.queueTier != .userQueue {
                kept.append(item)
            }
        }
        timeline = kept
        prefetchNextTrackIfNeeded()
    }

    public func jumpToQueueItem(at targetIndex: Int) {
        guard timeline.indices.contains(targetIndex) else { return }
        if targetIndex == currentIndex {
            seek(to: 0)
            return
        }
        if targetIndex < currentIndex {
            currentIndex = targetIndex
            startCurrentTrack()
            return
        }
        if let rebuilt = QueueTimeline.buildJumpQueue(
            currentTimeline: timeline,
            currentIndex: currentIndex,
            targetIndex: targetIndex
        ) {
            let history = Array(timeline[...currentIndex])
            timeline = history + rebuilt
            currentIndex = history.count
            startCurrentTrack()
        } else {
            currentIndex = targetIndex
            startCurrentTrack()
        }
    }

    public func toggleShuffle() {
        shuffleEnabled.toggle()
        guard timeline.indices.contains(currentIndex), currentIndex + 1 < timeline.count else { return }
        let prefix = Array(timeline[...currentIndex])
        let upcoming = Array(timeline[(currentIndex + 1)...])
        if shuffleEnabled {
            let order = QueueTimeline.shuffledUpcomingOrder(tiers: upcoming.map(\.queueTier))
            timeline = prefix + order.map { upcoming[$0] }
        }
        prefetchNextTrackIfNeeded()
    }

    public func togglePlayPause() {
        switch playbackState {
        case .playing:
            pause()
        case .paused:
            resume()
        case .idle, .error:
            if currentSong != nil { startCurrentTrack() }
        case .loading:
            break
        }
    }

    public func pause() {
        currentTime = livePositionSeconds()
        activeDeck.pause()
        standbyDeck.pause()
        activeStreamDeck?.player.pause()
        outgoingStreamDeck?.player.pause()
        playbackState = .paused
        publishNowPlayingInfo()
    }

    public func resume() {
        AudioSessionHelper.configurePlaybackSession()
        lastSyncUptime = ProcessInfo.processInfo.systemUptime
        if let deck = activeStreamDeck {
            deck.player.play()
            deck.player.rate = playbackSpeed
            playbackState = .playing
            publishNowPlayingInfo()
            return
        }
        if !engine.isRunning {
            try? engine.start()
        }
        activeDeck.play()
        playbackState = .playing
        applyRateToActiveEngine()
        publishNowPlayingInfo()
    }

    public func nextTrack() {
        guard !timeline.isEmpty else { return }
        if repeatMode == .one {
            seek(to: 0)
            if !isPlaying { resume() }
            return
        }
        if currentIndex + 1 < timeline.count {
            currentIndex += 1
            startCurrentTrack()
        } else if repeatMode == .all {
            let firstContext = timeline.firstIndex(where: { $0.queueTier == .context }) ?? 0
            currentIndex = firstContext
            startCurrentTrack()
        } else {
            pause()
            seek(to: 0)
        }
    }

    public func previousTrack() {
        guard !timeline.isEmpty else { return }
        if currentTime > 3.5 {
            seek(to: 0)
            return
        }
        if currentIndex > 0 {
            currentIndex -= 1
            startCurrentTrack()
        } else {
            seek(to: 0)
        }
    }

    public func seek(to seconds: TimeInterval) {
        let clamped = min(max(seconds, 0), max(duration, 0))
        discontinuityCount &+= 1
        currentTime = clamped
        if let deck = activeStreamDeck {
            deck.player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600))
            publishNowPlayingInfo()
            return
        }
        guard let file = activeFile else { return }
        let frame = AVAudioFramePosition(clamped * activeSampleRate)
        schedulePlayback(of: file, startingFrame: frame, deck: activeDeck, crossfadeIn: false)
        if isPlaying {
            activeDeck.play()
        }
        publishNowPlayingInfo()
    }

    // MARK: - Track Loading & Dual-Deck Playback

    private var activeDeck: AVAudioPlayerNode { activeDeckIsA ? deckA : deckB }
    private var standbyDeck: AVAudioPlayerNode { activeDeckIsA ? deckB : deckA }

    private func startCurrentTrack() {
        loadTask?.cancel()
        crossfadeTask?.cancel()
        stopAllStreamDecks()
        deckA.stop()
        deckB.stop()
        deckA.volume = 1.0
        deckB.volume = 1.0
        isCrossfading = false
        isAutomixBlending = false
        activeTransitionLabel = nil
        isGaplessScheduled = false
        prefetchedStreamVideoId = nil
        nextPreparedStream = nil
        silenceRunSeconds = 0
        isSkippingSilenceNow = false

        guard let song = currentSong else {
            playbackState = .idle
            return
        }

        AudioSessionHelper.configurePlaybackSession()
        activeGeneration += 1
        discontinuityCount &+= 1
        let generation = activeGeneration
        playbackState = .loading
        currentTime = 0
        duration = Double(song.durationMillis) / 1000.0
        activeStreamInfo = nil
        publishNowPlayingInfo()

        loadTask = Task {
            do {
                let prepared = try await prepareAudioSource(for: song)
                guard !Task.isCancelled, generation == activeGeneration else { return }

                switch prepared {
                case .audioFile(let file, let url, let info):
                    self.activeLocalFileURL = url
                    self.activeStreamInfo = info
                    self.playAudioFile(file, fileURL: url, generation: generation)
                    if crossfadeMode == .automix {
                        Task.detached(priority: .utility) {
                            _ = await AutomixAnalyzer.shared.analyzeIfNeeded(trackId: song.videoId, audioURL: url)
                        }
                    }
                case .remoteStream(let stream, let info):
                    self.activeLocalFileURL = nil
                    self.activeStreamInfo = info
                    self.startStreamDeck(
                        stream: stream,
                        song: song,
                        generation: generation,
                        allowRetry: true
                    )
                }
                prefetchNextTrackIfNeeded()
                await appendAutoplayIfNeeded()
            } catch {
                guard !Task.isCancelled, generation == activeGeneration else { return }
                self.playbackState = .error(error.localizedDescription)
                self.activeStreamInfo = error.localizedDescription
            }
        }
    }

    private enum PreparedSource {
        case audioFile(AVAudioFile, URL, String)
        case remoteStream(ResolvedStream, String)
    }

    private func prepareAudioSource(for song: Song) async throws -> PreparedSource {
        // 1. Local file on disk
        if let localPath = song.localPath, FileManager.default.fileExists(atPath: localPath) {
            let url = URL(fileURLWithPath: localPath)
            let file = try AVAudioFile(forReading: url)
            return .audioFile(file, url, "Archivo local")
        }
        if let localUri = song.localUri, let url = URL(string: localUri), url.isFileURL,
           FileManager.default.fileExists(atPath: url.path) {
            let file = try AVAudioFile(forReading: url)
            return .audioFile(file, url, "Archivo local")
        }

        if let dlURL = DownloadManager.shared.localFileURL(forVideoId: song.videoId),
           let file = try? AVAudioFile(forReading: dlURL) {
            return .audioFile(file, dlURL, "Descargado")
        }

        // 2. Prepared gapless/prefetched file
        if let nextPreparedFile, nextPreparedFile.videoId == song.videoId {
            self.nextPreparedFile = nil
            return .audioFile(nextPreparedFile.file, nextPreparedFile.url, nextPreparedFile.info)
        }

        // 3. Cached remote M4A
        let cachedURL = audioCacheDirectory.appendingPathComponent("\(song.videoId).m4a")
        if FileManager.default.fileExists(atPath: cachedURL.path),
           let file = try? AVAudioFile(forReading: cachedURL) {
            return .audioFile(file, cachedURL, "Caché M4A")
        }

        // 4. Prefetched stream
        if let nextPreparedStream, nextPreparedStream.videoId == song.videoId {
            self.nextPreparedStream = nil
            return .remoteStream(nextPreparedStream.stream, nextPreparedStream.info)
        }

        // 5. Resolve live stream across sources (Addons -> JioSaavn -> YouTube Music with Zemer/PoToken)
        let stream = try await MultiSourceStreamResolver.resolve(for: song)
        let info = "\(stream.clientName) · \(stream.kbps) kbps"
        return .remoteStream(stream, info)
    }

    private func playAudioFile(_ file: AVAudioFile, fileURL: URL, generation: Int) {
        activeFile = file
        activeSampleRate = file.processingFormat.sampleRate
        activeTotalFrames = file.length
        duration = activeSampleRate > 0 ? Double(activeTotalFrames) / activeSampleRate : duration

        do {
            if !engine.isRunning {
                try engine.start()
            }
            schedulePlayback(of: file, startingFrame: 0, deck: activeDeck, crossfadeIn: false)
            activeDeck.volume = 1.0
            activeDeck.play()
            playbackState = .playing
            applyRateToActiveEngine()
            publishNowPlayingInfo()
        } catch {
            // Audio engine fallback via AVPlayer on local file URL
            let localStream = ResolvedStream(
                videoId: currentSong?.videoId ?? "",
                url: fileURL,
                kbps: 256,
                mimeType: "audio/mp4",
                loudnessDb: nil,
                clientName: "Local AVPlayer",
                headers: [:],
                expiresAt: .distantFuture
            )
            startStreamDeck(stream: localStream, song: currentSong, generation: generation, allowRetry: false)
        }
    }

    private func schedulePlayback(
        of file: AVAudioFile,
        startingFrame: AVAudioFramePosition,
        deck: AVAudioPlayerNode,
        crossfadeIn: Bool
    ) {
        deck.stop()
        let safeStart = min(max(startingFrame, 0), max(0, file.length - 1))
        let remaining = AVAudioFrameCount(max(1, file.length - safeStart))
        scheduleBaseFrame = safeStart
        let gen = activeGeneration

        deck.scheduleSegment(
            file,
            startingFrame: safeStart,
            frameCount: remaining,
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.activeGeneration == gen else { return }
                self.handleDeckSegmentCompleted()
            }
        }
        if !crossfadeIn {
            currentTime = Double(safeStart) / max(1, file.processingFormat.sampleRate)
        }
    }

    private func handleDeckSegmentCompleted() {
        if sleepTimer.afterTrack {
            sleepTimer.cancel()
            pause()
            return
        }
        if repeatMode == .one {
            seek(to: 0)
            activeDeck.play()
            return
        }
        if isGaplessScheduled, let nextFile = nextPreparedFile,
           timeline.indices.contains(currentIndex + 1),
           timeline[currentIndex + 1].videoId == nextFile.videoId {
            nextPreparedFile = nil
            currentIndex += 1
            activeFile = nextFile.file
            activeLocalFileURL = nextFile.url
            activeStreamInfo = nextFile.info
            activeSampleRate = nextFile.file.processingFormat.sampleRate
            activeTotalFrames = nextFile.file.length
            scheduleBaseFrame = 0
            currentTime = 0
            duration = Double(activeTotalFrames) / max(1, activeSampleRate)
            isGaplessScheduled = false
            activeGeneration += 1
            discontinuityCount &+= 1
            publishNowPlayingInfo()
            prefetchNextTrackIfNeeded()
            Task { await appendAutoplayIfNeeded() }
            return
        }
        nextTrack()
    }

    // MARK: - Chunked AVPlayer Deck Builders

    private func buildStreamDeck(
        stream: ResolvedStream,
        song: Song?,
        generation: Int,
        initialVolume: Float
    ) -> StreamDeck {
        let loader: ChunkedStreamResourceLoader?
        let asset: AVURLAsset
        if ChunkedStreamResourceLoader.shouldUseLoader(for: stream) {
            let l = ChunkedStreamResourceLoader(stream: stream)
            let rewritten = ChunkedStreamResourceLoader.rewriteURL(stream.url)
            let a = AVURLAsset(url: rewritten)
            a.resourceLoader.setDelegate(l, queue: l.delegateQueue)
            loader = l
            asset = a
        } else {
            loader = nil
            asset = stream.headers.isEmpty
                ? AVURLAsset(url: stream.url)
                : AVURLAsset(url: stream.url, options: ["AVURLAssetHTTPHeaderFieldsKey": stream.headers])
        }

        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = true
        player.volume = initialVolume
        return StreamDeck(
            player: player,
            asset: asset,
            item: item,
            loader: loader,
            song: song,
            clientName: stream.clientName,
            generation: generation
        )
    }

    private func startStreamDeck(
        stream: ResolvedStream,
        song: Song?,
        generation: Int,
        allowRetry: Bool
    ) {
        let deck = buildStreamDeck(stream: stream, song: song, generation: generation, initialVolume: 1.0)
        activeStreamDeck?.invalidate()
        activeStreamDeck = deck
        attachActiveObservers(to: deck, song: song, generation: generation, allowRetry: allowRetry)

        deck.player.play()
        if playbackSpeed != 1.0 {
            deck.player.rate = playbackSpeed
        }
        publishNowPlayingInfo()
    }

    private func attachActiveObservers(
        to deck: StreamDeck,
        song: Song?,
        generation: Int,
        allowRetry: Bool
    ) {
        deck.statusObserver?.invalidate()
        deck.timeControlObserver?.invalidate()
        if let endObs = deck.endObserver {
            NotificationCenter.default.removeObserver(endObs)
        }

        deck.statusObserver = deck.item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            Task { @MainActor [weak self] in
                guard let self, self.activeGeneration == generation, self.activeStreamDeck === deck else { return }
                switch observedItem.status {
                case .readyToPlay:
                    let dur = CMTimeGetSeconds(observedItem.duration)
                    if dur.isFinite && dur > 0 { self.duration = dur }
                    if self.playbackState == .loading && deck.player.timeControlStatus == .playing {
                        self.playbackState = .playing
                    }
                    self.publishNowPlayingInfo()
                case .failed:
                    let errText = observedItem.error?.localizedDescription ?? "No se pudo cargar el audio."
                    if allowRetry, let song {
                        await StreamResolver.shared.markRefused(videoId: song.videoId, clientName: deck.clientName)
                        await StreamResolver.shared.forgetResolved(videoId: song.videoId)
                        if let fresh = try? await StreamResolver.shared.resolve(videoId: song.videoId, requireM4a: false),
                           self.activeGeneration == generation {
                            self.activeStreamInfo = "\(fresh.clientName) · \(fresh.kbps) kbps"
                            self.startStreamDeck(stream: fresh, song: song, generation: generation, allowRetry: false)
                            return
                        }
                    }
                    self.playbackState = .error(errText)
                    self.activeStreamInfo = errText
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }

        deck.timeControlObserver = deck.player.observe(\.timeControlStatus, options: [.new]) { [weak self] avPlayer, _ in
            Task { @MainActor [weak self] in
                guard let self, self.activeGeneration == generation, self.activeStreamDeck === deck else { return }
                switch avPlayer.timeControlStatus {
                case .playing:
                    self.lastSyncUptime = ProcessInfo.processInfo.systemUptime
                    self.discontinuityCount &+= 1
                    if self.playbackState != .playing {
                        self.playbackState = .playing
                    }
                    self.publishNowPlayingInfo()
                case .waitingToPlayAtSpecifiedRate:
                    if case .error = self.playbackState { break }
                    if self.playbackState != .loading && !self.isCrossfading {
                        self.playbackState = .loading
                    }
                case .paused:
                    break
                @unknown default:
                    break
                }
            }
        }

        deck.endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: deck.item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.activeGeneration == generation, self.activeStreamDeck === deck else { return }
                if self.sleepTimer.afterTrack {
                    self.sleepTimer.cancel()
                    self.pause()
                    return
                }
                self.nextTrack()
            }
        }
    }

    private func stopAllStreamDecks() {
        activeStreamDeck?.invalidate()
        activeStreamDeck = nil
        outgoingStreamDeck?.invalidate()
        outgoingStreamDeck = nil
    }

    // MARK: - Ticker, Gapless, Crossfade & Automix

    private func startTicker() {
        tickerTask?.cancel()
        tickerTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { break }
                tickPlayback()
            }
        }
    }

    private func tickPlayback() {
        // 1. Sleep Timer
        let timerState = sleepTimer.tick()
        if timerState.expired {
            sleepTimer.cancel()
            pause()
            engine.mainMixerNode.outputVolume = 1.0
            activeStreamDeck?.player.volume = 1.0
            return
        }
        engine.mainMixerNode.outputVolume = timerState.volumeScale
        if !isCrossfading {
            activeStreamDeck?.player.volume = timerState.volumeScale
        }

        guard isPlaying else { return }

        // 2. Update elapsed position
        if let deck = activeStreamDeck {
            let secs = CMTimeGetSeconds(deck.player.currentTime())
            if secs.isFinite && secs >= 0 { currentTime = secs }
            if let itemDur = deck.item.duration as CMTime?, itemDur.isNumeric {
                let d = CMTimeGetSeconds(itemDur)
                if d.isFinite && d > 0 && abs(d - duration) > 0.25 {
                    duration = d
                }
            }
        } else if let nodeTime = activeDeck.lastRenderTime,
                  let playerTime = activeDeck.playerTime(forNodeTime: nodeTime),
                  activeSampleRate > 0 {
            let playedFrames = scheduleBaseFrame + playerTime.sampleTime
            currentTime = min(duration, max(0, Double(playedFrames) / activeSampleRate))
        }

        // 3. Prefetch & Schedule Transitions
        let remaining = duration - currentTime
        if duration > 0 && remaining <= 18 {
            prefetchNextTrackIfNeeded()
        }

        let targetOverlap = crossfadeMode == .automix ? max(3.0, crossfadeSeconds) : crossfadeSeconds
        if crossfadeMode != .off,
           targetOverlap >= 1.0,
           repeatMode != .one,
           duration > targetOverlap + 2.0,
           remaining <= targetOverlap,
           remaining > 0.25,
           crossfadeTriggeredForGeneration != activeGeneration,
           !isCrossfading {
            triggerUniversalCrossfade(fallbackOverlap: targetOverlap)
        } else if crossfadeMode == .off,
                  activeStreamDeck == nil,
                  !isGaplessScheduled,
                  repeatMode != .one,
                  duration > 2.0,
                  remaining <= 4.0,
                  let nextSong = nextCandidateSong(),
                  let prepared = nextPreparedFile,
                  prepared.videoId == nextSong.videoId {
            scheduleGaplessSegment(prepared.file)
        }
    }

    private func scheduleGaplessSegment(_ nextFile: AVAudioFile) {
        isGaplessScheduled = true
        let gen = activeGeneration
        activeDeck.scheduleFile(nextFile, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.activeGeneration == gen else { return }
                self.handleDeckSegmentCompleted()
            }
        }
    }

    private func triggerUniversalCrossfade(fallbackOverlap: Double) {
        guard let nextSong = nextCandidateSong() else { return }
        let preparedFile = (nextPreparedFile?.videoId == nextSong.videoId) ? nextPreparedFile : nil
        let preparedStream = (nextPreparedStream?.videoId == nextSong.videoId) ? nextPreparedStream : nil
        guard preparedFile != nil || preparedStream != nil else { return }

        crossfadeTriggeredForGeneration = activeGeneration
        isCrossfading = true

        let outSongId = currentSong?.videoId
        let usingAutomix = (crossfadeMode == .automix)
        let baseSpeed = playbackSpeed

        crossfadeTask?.cancel()
        crossfadeTask = Task { @MainActor [weak self] in
            guard let self else { return }

            var plan = AutomixTransitionPlan(
                fadeStartSec: max(0, duration - fallbackOverlap),
                incomingStartSec: 0,
                overlapDurationSec: fallbackOverlap,
                outgoingTempoRatio: 1.0,
                beatAligned: false
            )

            if usingAutomix, let outSongId {
                async let outAnalysis = AutomixAnalyzer.shared.cachedAnalysis(for: outSongId)
                async let inAnalysis = AutomixAnalyzer.shared.cachedAnalysis(for: nextSong.videoId)
                let (oA, iA) = await (outAnalysis, inAnalysis)
                if oA != nil || iA != nil {
                    plan = AutomixAnalyzer.planTransition(
                        outgoing: oA,
                        incoming: iA,
                        outgoingDuration: duration,
                        maxOverlapSeconds: fallbackOverlap
                    )
                }
            }

            let overlapSec = min(max(1.5, plan.overlapDurationSec), max(1.5, duration - currentTime))
            self.isAutomixBlending = usingAutomix
            self.activeTransitionLabel = usingAutomix
                ? (plan.beatAligned ? "Automix · Beat-matched" : "Automix")
                : "Crossfade"

            // Capture outgoing references before handoff
            let prevStreamDeck = self.activeStreamDeck
            let prevAudioDeck = self.activeDeck
            let wasStreamOutgoing = (prevStreamDeck != nil)

            // Advance timeline at handoff midpoint, or stage incoming immediately at 0 volume
            let newGen = self.activeGeneration + 1
            var newStreamDeck: StreamDeck?
            var newAudioDeck: AVAudioPlayerNode?
            var incomingInfo: String = ""
            var incomingLocalURL: URL?

            if let preparedFile {
                self.nextPreparedFile = nil
                incomingInfo = preparedFile.info
                incomingLocalURL = preparedFile.url
                if !self.engine.isRunning {
                    try? self.engine.start()
                }
                let targetDeck = self.standbyDeck
                self.activeDeckIsA.toggle()
                newAudioDeck = targetDeck
                targetDeck.volume = 0
                let startFrame = AVAudioFramePosition(plan.incomingStartSec * preparedFile.file.processingFormat.sampleRate)
                let safeFrame = min(max(0, startFrame), max(0, preparedFile.file.length - 1))
                let remFrames = AVAudioFrameCount(max(1, preparedFile.file.length - safeFrame))
                self.activeGeneration = newGen
                self.scheduleBaseFrame = safeFrame
                targetDeck.scheduleSegment(
                    preparedFile.file,
                    startingFrame: safeFrame,
                    frameCount: remFrames,
                    at: nil,
                    completionCallbackType: .dataPlayedBack
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self, self.activeGeneration == newGen else { return }
                        self.handleDeckSegmentCompleted()
                    }
                }
                targetDeck.play()
                self.activeFile = preparedFile.file
                self.activeSampleRate = preparedFile.file.processingFormat.sampleRate
                self.activeTotalFrames = preparedFile.file.length
                self.duration = Double(self.activeTotalFrames) / max(1, self.activeSampleRate)
                self.currentTime = plan.incomingStartSec
            } else if let preparedStream {
                self.nextPreparedStream = nil
                incomingInfo = preparedStream.info
                let deck = self.buildStreamDeck(
                    stream: preparedStream.stream,
                    song: nextSong,
                    generation: newGen,
                    initialVolume: 0
                )
                if plan.incomingStartSec > 0.25 {
                    await deck.player.seek(to: CMTime(seconds: plan.incomingStartSec, preferredTimescale: 600))
                }
                newStreamDeck = deck
                self.outgoingStreamDeck = prevStreamDeck
                self.activeStreamDeck = deck
                self.activeGeneration = newGen
                self.attachActiveObservers(to: deck, song: nextSong, generation: newGen, allowRetry: false)
                deck.player.play()
                if baseSpeed != 1.0 { deck.player.rate = baseSpeed }
            }

            if newAudioDeck == nil && newStreamDeck == nil {
                self.isCrossfading = false
                self.isAutomixBlending = false
                self.activeTransitionLabel = nil
                return
            }

            // Equal-power cos/sin ramp + headroom trim + outgoing-only Automix tempo match at 30 Hz
            let fps = 30
            let totalSteps = max(12, Int(overlapSec * Double(fps)))
            let stepNs = UInt64((overlapSec / Double(totalSteps)) * 1_000_000_000)
            var didHandoff = false

            for step in 1...totalSteps {
                try? await Task.sleep(nanoseconds: stepNs)
                guard !Task.isCancelled else {
                    prevStreamDeck?.invalidate()
                    if self.outgoingStreamDeck === prevStreamDeck { self.outgoingStreamDeck = nil }
                    return
                }

                let t = Float(step) / Float(totalSteps)
                let angle = t * Float.pi * 0.5
                let rawOut = cos(angle)
                let rawIn = sin(angle)
                // Headroom trim matching CrossfadeController.kt (prevents clipping at midpoint)
                let trim = 1.0 / sqrt(max(0.25, rawOut + rawIn))
                let outVol = rawOut * trim
                let inVol = rawIn * trim

                if wasStreamOutgoing {
                    prevStreamDeck?.player.volume = outVol
                    if usingAutomix && plan.beatAligned && abs(plan.outgoingTempoRatio - 1.0) > 0.002 {
                        let ratio = 1.0 + (plan.outgoingTempoRatio - 1.0) * t
                        prevStreamDeck?.player.rate = baseSpeed * ratio
                    }
                } else {
                    prevAudioDeck.volume = outVol
                }

                if let newStreamDeck {
                    newStreamDeck.player.volume = inVol
                }
                if let newAudioDeck {
                    newAudioDeck.volume = inVol
                }

                // Midpoint handoff promotes queue index, metadata & lyrics cleanly
                if !didHandoff && t >= 0.5 {
                    didHandoff = true
                    if self.currentIndex + 1 < self.timeline.count {
                        self.currentIndex += 1
                    } else if self.repeatMode == .all {
                        self.currentIndex = self.timeline.firstIndex(where: { $0.queueTier == .context }) ?? 0
                    }
                    self.activeLocalFileURL = incomingLocalURL
                    self.activeStreamInfo = incomingInfo
                    self.discontinuityCount &+= 1
                    self.publishNowPlayingInfo()
                }
            }

            // Settle decks cleanly after blend finishes
            if wasStreamOutgoing {
                prevStreamDeck?.invalidate()
                if self.outgoingStreamDeck === prevStreamDeck { self.outgoingStreamDeck = nil }
            } else {
                prevAudioDeck.stop()
                prevAudioDeck.volume = 1.0
            }
            newStreamDeck?.player.volume = 1.0
            newAudioDeck?.volume = 1.0
            self.isCrossfading = false
            self.isAutomixBlending = false
            self.activeTransitionLabel = nil
            self.prefetchNextTrackIfNeeded()
            await self.appendAutoplayIfNeeded()
        }
    }

    private func nextCandidateSong() -> Song? {
        if currentIndex + 1 < timeline.count {
            return timeline[currentIndex + 1]
        }
        if repeatMode == .all, !timeline.isEmpty {
            let idx = timeline.firstIndex(where: { $0.queueTier == .context }) ?? 0
            return timeline[idx]
        }
        return nil
    }

    private func prefetchNextTrackIfNeeded() {
        guard let nextSong = nextCandidateSong() else { return }
        if nextPreparedFile?.videoId == nextSong.videoId || nextPreparedStream?.videoId == nextSong.videoId {
            return
        }
        prefetchTask?.cancel()
        prefetchTask = Task {
            guard let prepared = try? await prepareAudioSource(for: nextSong) else { return }
            switch prepared {
            case .audioFile(let file, let url, let info):
                self.nextPreparedFile = (nextSong.videoId, file, url, info)
                if crossfadeMode == .automix {
                    Task.detached(priority: .utility) {
                        _ = await AutomixAnalyzer.shared.analyzeIfNeeded(trackId: nextSong.videoId, audioURL: url)
                    }
                }
            case .remoteStream(let stream, let info):
                self.nextPreparedStream = (nextSong.videoId, stream, info)
            }
        }
    }

    private func appendAutoplayIfNeeded() async {
        guard autoplayEnabled,
              let last = timeline.last,
              timeline.count - currentIndex <= 2,
              !last.isDjClip else { return }
        guard let suggestions = try? await YtMusicRepository.shared.watchNext(videoId: last.videoId) else { return }
        let existingIds = Set(timeline.map(\.videoId))
        let fresh = suggestions
            .filter { !existingIds.contains($0.videoId) }
            .prefix(8)
            .map { QueueTimeline.asQueueEntry($0, tier: .autoplay) }
        timeline.append(contentsOf: fresh)
    }

    private func trimCacheIfNeeded() {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: audioCacheDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: .skipsHiddenFiles
        ), files.count > 25 else { return }
        let sorted = files.sorted {
            let d1 = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let d2 = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return d1 > d2
        }
        for stale in sorted.dropFirst(25) {
            try? FileManager.default.removeItem(at: stale)
        }
    }

    // MARK: - Lock Screen & Control Center

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.nextTrack() }
            return .success
        }
        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previousTrack() }
            return .success
        }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: posEvent.positionTime) }
            return .success
        }
    }

    private func publishNowPlayingInfo() {
        guard let song = currentSong else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(playbackSpeed) : 0.0
        ]
        if let album = song.albumName {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        if let artStr = song.artworkAt(Song.notificationArtPx) ?? song.thumbnailUrl {
            if let cached = cachedArtworkImage, cached.url == artStr {
                info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: cached.image.size) { _ in cached.image }
            } else if let url = URL(string: artStr) {
                Task {
                    if let (data, _) = try? await URLSession.shared.data(from: url),
                       let image = UIImage(data: data) {
                        self.cachedArtworkImage = (artStr, image)
                        if self.currentSong?.videoId == song.videoId {
                            self.publishNowPlayingInfo()
                        }
                    }
                }
            }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
