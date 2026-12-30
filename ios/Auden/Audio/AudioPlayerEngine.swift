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

public struct AutomixVisualState: Equatable, Sendable {
    public let outgoingSong: Song
    public let incomingSong: Song
    public let beatAligned: Bool
    public let tempoRatio: Float
    public let overlapSeconds: Double
    public let outgoingBpm: Double?
    public let incomingBpm: Double?
    public var didHandoff: Bool

    public init(
        outgoingSong: Song,
        incomingSong: Song,
        beatAligned: Bool,
        tempoRatio: Float,
        overlapSeconds: Double,
        outgoingBpm: Double? = nil,
        incomingBpm: Double? = nil,
        didHandoff: Bool = false
    ) {
        self.outgoingSong = outgoingSong
        self.incomingSong = incomingSong
        self.beatAligned = beatAligned
        self.tempoRatio = tempoRatio
        self.overlapSeconds = overlapSeconds
        self.outgoingBpm = outgoingBpm
        self.incomingBpm = incomingBpm
        self.didHandoff = didHandoff
    }
}

public struct PlaybackSessionSnapshot: Codable, Equatable, Sendable {
    public let timeline: [Song]
    public let currentIndex: Int
    public let positionSeconds: TimeInterval
    public let savedAt: Date

    public init(timeline: [Song], currentIndex: Int, positionSeconds: TimeInterval, savedAt: Date = Date()) {
        self.timeline = timeline
        self.currentIndex = currentIndex
        self.positionSeconds = positionSeconds
        self.savedAt = savedAt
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
    @Published public private(set) var audioSourceReadyToken: Int = 0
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
    @Published public private(set) var activeAutomixState: AutomixVisualState?
    public let automixProgressSubject = CurrentValueSubject<Double, Never>(0)
    @Published public private(set) var activeStreamInfo: String?
    @Published public private(set) var activeVideoPlayer: AVPlayer?
    @Published public private(set) var isPlayingVideo: Bool = false
    @Published public var preferAudioOnlyForVideo: Bool = false

    // Apple Music Sing (Vocal / Instrumental separation)
    @Published public private(set) var singEnabled: Bool = false
    @Published public private(set) var singVocalLevel: Float = 1.0
    @Published public private(set) var singInstrumentalLevel: Float = 1.0
    @Published public private(set) var singState: VocalSingState = .off
    public var isPlayingAIStems: Bool { activeVocalStemFile != nil && activeInstrumentalStemFile != nil }

    internal func setAutomixVisualStateForTesting(_ state: AutomixVisualState?, progress: Double) {
        activeAutomixState = state
        isAutomixBlending = (state != nil)
        automixProgressSubject.send(progress)
    }

    public var shouldShowVideoPlayer: Bool {
        (currentSong?.isVideo == true || isPlayingVideo) && !preferAudioOnlyForVideo
    }

    public func toggleVideoAudioMode() {
        let savedPos = livePositionSeconds()
        let wasPlaying = isPlaying
        preferAudioOnlyForVideo.toggle()
        guard currentSong?.isVideo == true else { return }
        startCurrentTrack(initialSeekSeconds: savedPos)
        if !wasPlaying {
            pause()
        }
    }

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
        let stream: ResolvedStream
        let song: Song?
        let clientName: String
        let generation: Int
        let isLoopbackProxy: Bool
        var statusObserver: NSKeyValueObservation?
        var timeControlObserver: NSKeyValueObservation?
        var endObserver: NSObjectProtocol?

        init(
            player: AVPlayer,
            asset: AVURLAsset,
            item: AVPlayerItem,
            loader: ChunkedStreamResourceLoader?,
            stream: ResolvedStream,
            song: Song?,
            clientName: String,
            generation: Int,
            isLoopbackProxy: Bool = false
        ) {
            self.player = player
            self.asset = asset
            self.item = item
            self.loader = loader
            self.stream = stream
            self.song = song
            self.clientName = clientName
            self.generation = generation
            self.isLoopbackProxy = isLoopbackProxy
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
    private let stemVocalDeck = AVAudioPlayerNode()
    private let deckMixer = AVAudioMixerNode()
    private var vocalDSPUnit: AVAudioUnitEffect?
    private let timePitch = AVAudioUnitTimePitch()
    private let eqUnit = AVAudioUnitEQ(numberOfBands: EqLayout.slotsCount)
    private var activeDeckIsA = true
    private var engineConfigured = false
    private var engineNeedsReconnect = false
    private var wasPlayingBeforeInterruption = false
    private var activeSecurityScopedURL: URL?
    private var configObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var fallbackTriggeredGenerations: Set<Int> = []

    private var activeFile: AVAudioFile?
    private var activeOriginalAudioFile: AVAudioFile?
    private var activeVocalStemFile: AVAudioFile?
    private var activeInstrumentalStemFile: AVAudioFile?
    private var activeSampleRate: Double = 44_100
    private var activeTotalFrames: AVAudioFramePosition = 0
    private var scheduleBaseFrame: AVAudioFramePosition = 0
    private var activeGeneration: Int = 0
    private var deckScheduleToken: Int = 0
    private var lastSeekUptime: TimeInterval = 0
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
    private var singTask: Task<Void, Never>?
    private var sessionSaveTask: Task<Void, Never>?
    private var prefetchedStreamVideoId: String?
    private var prefetchingVideoId: String?
    private var prewarmedNextVideoId: String?
    private var failedPrefetchUntil: [String: Date] = [:]
    private var cachedArtworkImage: (url: String, image: UIImage)?
    private var cachedLockScreenAnimated: (key: String, entries: [String: Any])?
    private var artworkLoadTask: Task<Void, Never>?

    // Skip silence state
    nonisolated(unsafe) private var skipSilenceFastFlag: Bool = false
    private var silenceRunSeconds: Double = 0
    private var isSkippingSilenceNow = false
    private let silenceThresholdRMS: Float = 0.004 // ~ -48 dBFS
    private let silenceTriggerSeconds: Double = 0.35

    private let audioCacheDirectory: URL
    private let sessionSnapshotURL: URL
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

    internal nonisolated static let maxPersistedQueueItems = 200
    internal nonisolated static let sessionMaxAgeSeconds: TimeInterval = 14 * 24 * 3600

    internal nonisolated static func sessionFileURL(in baseDir: URL) -> URL {
        baseDir.appendingPathComponent("AudenPlaybackSession.json")
    }

    internal nonisolated static func shouldReusePrefetchedStream(
        prefetchedVideoId: String?,
        targetVideoId: String,
        expiresAt: Date,
        now: Date = Date()
    ) -> Bool {
        guard let prefetchedVideoId, prefetchedVideoId == targetVideoId else { return false }
        return expiresAt > now.addingTimeInterval(30)
    }

    internal nonisolated static func trimmedSnapshot(
        timeline: [Song],
        currentIndex: Int,
        positionSeconds: TimeInterval,
        savedAt: Date = Date(),
        limit: Int = maxPersistedQueueItems
    ) -> PlaybackSessionSnapshot? {
        guard !timeline.isEmpty, timeline.indices.contains(currentIndex) else { return nil }
        let safePos = positionSeconds.isFinite ? max(0, positionSeconds) : 0
        if timeline.count <= limit {
            return PlaybackSessionSnapshot(
                timeline: timeline,
                currentIndex: currentIndex,
                positionSeconds: safePos,
                savedAt: savedAt
            )
        }
        let half = limit / 2
        var start = max(0, currentIndex - half)
        var end = start + limit
        if end > timeline.count {
            end = timeline.count
            start = max(0, end - limit)
        }
        let slice = Array(timeline[start..<end])
        let adjustedIndex = min(max(0, currentIndex - start), slice.count - 1)
        return PlaybackSessionSnapshot(
            timeline: slice,
            currentIndex: adjustedIndex,
            positionSeconds: safePos,
            savedAt: savedAt
        )
    }

    internal nonisolated static func writeSessionSnapshot(_ snapshot: PlaybackSessionSnapshot, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: url, options: .atomic)
    }

    internal nonisolated static func loadSessionSnapshot(
        from url: URL,
        maxAge: TimeInterval = sessionMaxAgeSeconds,
        now: Date = Date()
    ) -> PlaybackSessionSnapshot? {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(PlaybackSessionSnapshot.self, from: data),
              !decoded.timeline.isEmpty,
              decoded.timeline.indices.contains(decoded.currentIndex),
              now.timeIntervalSince(decoded.savedAt) <= maxAge else {
            return nil
        }
        let clampedPos = decoded.positionSeconds.isFinite ? max(0, decoded.positionSeconds) : 0
        return PlaybackSessionSnapshot(
            timeline: decoded.timeline,
            currentIndex: decoded.currentIndex,
            positionSeconds: clampedPos,
            savedAt: decoded.savedAt
        )
    }

    public func saveSessionSnapshot(to customURL: URL? = nil) {
        sessionSaveTask?.cancel()
        let url = customURL ?? sessionSnapshotURL
        let livePos = livePositionSeconds()
        guard let snapshot = Self.trimmedSnapshot(
            timeline: timeline,
            currentIndex: currentIndex,
            positionSeconds: livePos
        ) else {
            return
        }
        Task.detached(priority: .utility) {
            try? Self.writeSessionSnapshot(snapshot, to: url)
        }
    }

    private func scheduleSessionSave() {
        sessionSaveTask?.cancel()
        sessionSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.saveSessionSnapshot()
        }
    }

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.audioCacheDirectory = caches.appendingPathComponent("AudenAudioCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: audioCacheDirectory, withIntermediateDirectories: true)

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? caches
        self.sessionSnapshotURL = Self.sessionFileURL(in: appSupport)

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
        setupAudioLifecycleObservers()
        setupRemoteCommands()
        applyEqualizerCurve()

        if let restored = Self.loadSessionSnapshot(from: sessionSnapshotURL) {
            self.timeline = restored.timeline
            self.currentIndex = restored.currentIndex
            let song = restored.timeline[restored.currentIndex]
            let dur = max(0, Double(song.durationMillis) / 1000.0)
            self.duration = dur
            self.currentTime = dur > 1 ? min(restored.positionSeconds, dur - 1) : max(0, restored.positionSeconds)
            self.playbackState = .paused
            publishNowPlayingInfo()
        }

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

    public func currentPlayableAudioSource(for videoId: String) -> (localURL: URL?, stream: ResolvedStream?) {
        if let local = activeAudioFileURL(for: videoId) {
            return (local, nil)
        }
        if currentSong?.videoId == videoId, let deck = activeStreamDeck {
            return (nil, deck.stream)
        }
        return (nil, nil)
    }

    private func invalidateScheduledDeckCallbacks() {
        deckScheduleToken &+= 1
        isGaplessScheduled = false
    }

    internal nonisolated static func clampedSeekTarget(_ seconds: TimeInterval, duration: TimeInterval) -> TimeInterval {
        let safeDuration = max(duration, 0)
        let upperBound = safeDuration > 0.35 ? safeDuration - 0.15 : safeDuration
        return min(max(seconds, 0), upperBound)
    }

    internal nonisolated static func shouldHandleDeckCompletion(
        capturedGeneration: Int,
        currentGeneration: Int,
        capturedToken: Int,
        currentToken: Int,
        timeSinceSeek: TimeInterval
    ) -> Bool {
        guard capturedGeneration == currentGeneration,
              capturedToken == currentToken else {
            return false
        }
        return timeSinceSeek >= 0.25
    }

    internal nonisolated static func shouldIgnoreSpuriousEndAfterSeek(
        currentTime: TimeInterval,
        duration: TimeInterval,
        timeSinceSeek: TimeInterval
    ) -> Bool {
        guard timeSinceSeek < 0.75 else { return false }
        return duration <= 0 || (duration - currentTime) > 1.2
    }

    // MARK: - Graph & DSP

    private func setupAudioGraph() {
        guard !engineConfigured else { return }
        AudioSessionHelper.configurePlaybackSession()
        VocalIsolationAudioUnit.registerOnce()

        engine.attach(deckA)
        engine.attach(deckB)
        engine.attach(stemVocalDeck)
        engine.attach(deckMixer)
        let dspNode = AVAudioUnitEffect(audioComponentDescription: VocalIsolationAudioUnit.componentDescription)
        vocalDSPUnit = dspNode
        engine.attach(dspNode)
        engine.attach(timePitch)
        engine.attach(eqUnit)

        let format = engine.outputNode.inputFormat(forBus: 0)
        let stereoFormat = AVAudioFormat(
            standardFormatWithSampleRate: format.sampleRate > 0 ? format.sampleRate : 44_100,
            channels: 2
        )

        engine.connect(deckA, to: deckMixer, fromBus: 0, toBus: 0, format: stereoFormat)
        engine.connect(deckB, to: deckMixer, fromBus: 0, toBus: 1, format: stereoFormat)
        engine.connect(stemVocalDeck, to: deckMixer, fromBus: 0, toBus: 2, format: stereoFormat)
        engine.connect(deckMixer, to: dspNode, format: stereoFormat)
        engine.connect(dspNode, to: timePitch, format: stereoFormat)
        engine.connect(timePitch, to: eqUnit, format: stereoFormat)
        engine.connect(eqUnit, to: engine.mainMixerNode, format: stereoFormat)

        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let self else { return }
            AudioReactivityMonitor.shared.ingestAudioBuffer(buffer)
            guard self.skipSilenceFastFlag else { return }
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

    private func setupAudioLifecycleObservers() {
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.engineNeedsReconnect = true
            }
        }

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor [weak self] in
                guard let self, let typeRaw,
                      let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
                switch type {
                case .began:
                    self.wasPlayingBeforeInterruption = self.isPlaying
                    if self.isPlaying { self.pause() }
                case .ended:
                    let opts = optionsRaw.map(AVAudioSession.InterruptionOptions.init(rawValue:)) ?? []
                    if self.wasPlayingBeforeInterruption && opts.contains(.shouldResume) {
                        self.wasPlayingBeforeInterruption = false
                        self.resume()
                    } else {
                        self.wasPlayingBeforeInterruption = false
                    }
                @unknown default:
                    break
                }
            }
        }
    }

    /// Guarantees `deck -> deckMixer -> vocalDSPUnit -> timePitch -> eqUnit -> mainMixerNode` is connected
    /// with a compatible audio format and that `engine.isRunning` is true before `.play()`.
    private func ensureDeckReady(_ deck: AVAudioPlayerNode, for format: AVAudioFormat) throws {
        AudioSessionHelper.configurePlaybackSession()
        if !engineConfigured {
            setupAudioGraph()
        }

        let bus: AVAudioNodeBus
        if deck === deckA {
            bus = 0
        } else if deck === deckB {
            bus = 1
        } else {
            bus = 2
        }
        let dspMissing = vocalDSPUnit.map { engine.outputConnectionPoints(for: $0, outputBus: 0).isEmpty } ?? false
        let downstreamMissing = engine.outputConnectionPoints(for: deckMixer, outputBus: 0).isEmpty
            || dspMissing
            || engine.outputConnectionPoints(for: timePitch, outputBus: 0).isEmpty
            || engine.outputConnectionPoints(for: eqUnit, outputBus: 0).isEmpty

        if engineNeedsReconnect || downstreamMissing {
            if let vocalDSPUnit {
                engine.connect(deckMixer, to: vocalDSPUnit, format: nil)
                engine.connect(vocalDSPUnit, to: timePitch, format: nil)
            } else {
                engine.connect(deckMixer, to: timePitch, format: nil)
            }
            engine.connect(timePitch, to: eqUnit, format: nil)
            engine.connect(eqUnit, to: engine.mainMixerNode, format: nil)
            engineNeedsReconnect = false
        }

        let points = engine.outputConnectionPoints(for: deck, outputBus: 0)
        let currentOutFormat = deck.outputFormat(forBus: 0)
        let formatMismatch = abs(currentOutFormat.sampleRate - format.sampleRate) > 1.0
            || currentOutFormat.channelCount != format.channelCount

        if points.isEmpty || formatMismatch {
            if !points.isEmpty {
                deck.stop()
                engine.disconnectNodeOutput(deck)
            }
            engine.connect(deck, to: deckMixer, fromBus: 0, toBus: bus, format: format)
        }

        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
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
        scheduleSessionSave()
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
        scheduleSessionSave()
        Task { await appendAutoplayIfNeeded() }
    }

    public func enqueue(_ song: Song, playNext: Bool) {
        let entry = QueueTimeline.asQueueEntry(song, tier: .userQueue)
        if timeline.isEmpty {
            timeline = [entry]
            currentIndex = 0
            startCurrentTrack()
            scheduleSessionSave()
            return
        }
        let insertAt = QueueTimeline.findUserQueueInsertionIndex(
            timeline: timeline,
            currentIndex: currentIndex,
            isNext: playNext
        )
        timeline.insert(entry, at: insertAt)
        prefetchNextTrackIfNeeded()
        scheduleSessionSave()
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
        stemVocalDeck.pause()
        activeStreamDeck?.player.pause()
        outgoingStreamDeck?.player.pause()
        playbackState = .paused
        AudioReactivityMonitor.shared.resetLivePulse()
        publishNowPlayingInfo()
        scheduleSessionSave()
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
        if let instFile = activeInstrumentalStemFile, let vocFile = activeVocalStemFile {
            do {
                try playDualStems(
                    instrumental: instFile,
                    vocals: vocFile,
                    atSeconds: currentTime,
                    shouldPlay: true
                )
                return
            } catch {
                // Fall through to regular single-deck resume
            }
        }
        if let file = activeFile {
            do {
                try ensureDeckReady(activeDeck, for: file.processingFormat)
            } catch {
                if let localURL = activeLocalFileURL {
                    let resumedAt = currentTime
                    playLocalViaAVPlayerFallback(fileURL: localURL, generation: activeGeneration, seekTo: resumedAt)
                    return
                }
            }
            activeDeck.play()
            playbackState = .playing
            applyRateToActiveEngine()
            publishNowPlayingInfo()
            return
        }
        if currentSong != nil {
            startCurrentTrack(initialSeekSeconds: currentTime)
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
            scheduleSessionSave()
        } else if repeatMode == .all {
            let firstContext = timeline.firstIndex(where: { $0.queueTier == .context }) ?? 0
            currentIndex = firstContext
            startCurrentTrack()
            scheduleSessionSave()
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
            scheduleSessionSave()
        } else {
            seek(to: 0)
        }
    }

    public func seek(to seconds: TimeInterval) {
        let clamped = Self.clampedSeekTarget(seconds, duration: duration)
        let now = ProcessInfo.processInfo.systemUptime
        lastSeekUptime = now
        lastSyncUptime = now
        discontinuityCount &+= 1
        currentTime = clamped
        invalidateScheduledDeckCallbacks()
        scheduleSessionSave()
        if let deck = activeStreamDeck {
            deck.player.seek(
                to: CMTime(seconds: clamped, preferredTimescale: 600),
                toleranceBefore: .zero,
                toleranceAfter: .zero
            )
            publishNowPlayingInfo()
            return
        }
        if let instFile = activeInstrumentalStemFile, let vocFile = activeVocalStemFile {
            do {
                try playDualStems(
                    instrumental: instFile,
                    vocals: vocFile,
                    atSeconds: clamped,
                    shouldPlay: isPlaying
                )
                return
            } catch {
                // Fall back to regular single deck
            }
        }
        guard let file = activeFile else { return }
        do {
            try ensureDeckReady(activeDeck, for: file.processingFormat)
            let frame = AVAudioFramePosition(clamped * activeSampleRate)
            schedulePlayback(of: file, startingFrame: frame, deck: activeDeck, crossfadeIn: false)
            if isPlaying {
                activeDeck.play()
            }
            publishNowPlayingInfo()
        } catch {
            if let localURL = activeLocalFileURL {
                playLocalViaAVPlayerFallback(fileURL: localURL, generation: activeGeneration, seekTo: clamped)
            }
        }
    }

    // MARK: - Apple Music Sing (Vocal / Instrumental Separation)

    public func toggleSingMode() {
        if singEnabled {
            singEnabled = false
            singVocalLevel = 1.0
            singInstrumentalLevel = 1.0
            singTask?.cancel()
            singTask = nil
            singState = .off
            applyVocalDSPLevels()
            if isPlayingAIStems, let orig = activeOriginalAudioFile {
                let pos = livePositionSeconds()
                let wasPlaying = isPlaying
                clearStemFiles()
                playAudioFile(orig, fileURL: activeLocalFileURL ?? URL(fileURLWithPath: ""), generation: activeGeneration, initialSeekSeconds: pos)
                if !wasPlaying { pause() }
            }
        } else {
            singEnabled = true
            singVocalLevel = VocalSingPreset.sing.vocalLevel
            singInstrumentalLevel = VocalSingPreset.sing.instrumentalLevel
            applyVocalDSPLevels()
            activateSingForCurrentTrack()
        }
    }

    public func setSingLevels(vocal: Float, instrumental: Float = 1.0) {
        let v = min(1.0, max(0.0, vocal))
        let inst = min(1.0, max(0.0, instrumental))
        singVocalLevel = v
        singInstrumentalLevel = inst
        let shouldBeOn = (v < 0.99 || inst < 0.99 || singEnabled)
        singEnabled = shouldBeOn

        if isPlayingAIStems {
            activeDeck.volume = inst
            stemVocalDeck.volume = v
            (vocalDSPUnit?.auAudioUnit as? VocalIsolationAudioUnit)?.setLevels(vocal: 1.0, instrumental: 1.0)
            return
        }

        applyVocalDSPLevels()
        if shouldBeOn && (singState == .off || singState == .dspRealtime) && singTask == nil {
            activateSingForCurrentTrack()
        }
    }

    public func applySingPreset(_ preset: VocalSingPreset) {
        singEnabled = (preset != .original) || singEnabled
        setSingLevels(vocal: preset.vocalLevel, instrumental: preset.instrumentalLevel)
    }

    public func triggerSingAIUpgradeIfReady() {
        guard singEnabled, !isPlayingAIStems, VocalSingModelManager.shared.modelPath != nil else { return }
        activateSingForCurrentTrack()
    }

    private func applyVocalDSPLevels() {
        if isPlayingAIStems {
            (vocalDSPUnit?.auAudioUnit as? VocalIsolationAudioUnit)?.setLevels(vocal: 1.0, instrumental: 1.0)
        } else {
            (vocalDSPUnit?.auAudioUnit as? VocalIsolationAudioUnit)?.setLevels(
                vocal: singEnabled ? singVocalLevel : 1.0,
                instrumental: singEnabled ? singInstrumentalLevel : 1.0
            )
        }
    }

    private func clearStemFiles() {
        stemVocalDeck.stop()
        stemVocalDeck.volume = 1.0
        activeVocalStemFile = nil
        activeInstrumentalStemFile = nil
    }

    private func activateSingForCurrentTrack() {
        guard singEnabled, let song = currentSong, !shouldShowVideoPlayer else { return }
        let capturedGen = activeGeneration
        singTask?.cancel()
        singState = (activeStreamDeck == nil && activeLocalFileURL != nil) ? .dspRealtime : .preparingAudio
        applyVocalDSPLevels()

        singTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.singTask = nil }

            var usableURL: URL? = self.activeLocalFileURL
            if usableURL == nil || !FileManager.default.fileExists(atPath: usableURL!.path) {
                if let path = song.localPath, FileManager.default.fileExists(atPath: path) {
                    usableURL = URL(fileURLWithPath: path)
                } else {
                    let cached = self.audioCacheDirectory.appendingPathComponent("\(song.videoId).m4a")
                    if FileManager.default.fileExists(atPath: cached.path) {
                        usableURL = cached
                    } else if !song.videoId.hasPrefix("local:") {
                        guard let stream = try? await StreamResolver.shared.resolve(videoId: song.videoId, requireM4a: true) else {
                            if self.activeGeneration == capturedGen { self.singState = .failed("Audio no disponible") }
                            return
                        }
                        guard !Task.isCancelled, self.activeGeneration == capturedGen, self.singEnabled else { return }
                        let partURL = FileManager.default.temporaryDirectory
                            .appendingPathComponent("auden-sing-\(song.videoId)-\(UUID().uuidString).part")
                        defer { try? FileManager.default.removeItem(at: partURL) }
                        do {
                            try await self.downloadBoundedChunks(initialStream: stream, to: partURL)
                            let remuxed = await Task.detached(priority: .utility) {
                                (try? Mp4FragmentRemuxer.remuxFileInPlace(at: partURL)) == true
                            }.value
                            if remuxed {
                                try? FileManager.default.removeItem(at: cached)
                                try FileManager.default.moveItem(at: partURL, to: cached)
                            } else {
                                try await Mp4MediaTagger.exportToM4a(sourceURL: partURL, destinationURL: cached)
                            }
                            self.trimCacheIfNeeded()
                            usableURL = cached
                        } catch {
                            if self.activeGeneration == capturedGen {
                                self.singState = .failed("Error preparando audio")
                            }
                            return
                        }
                    }
                }
            }

            guard !Task.isCancelled,
                  self.activeGeneration == capturedGen,
                  self.singEnabled,
                  let localURL = usableURL else { return }

            if self.activeStreamDeck != nil, let localFile = try? self.openLocalAudioFile(at: localURL) {
                let pos = self.livePositionSeconds()
                let wasPlaying = self.isPlaying
                self.activeStreamDeck?.invalidate()
                self.activeStreamDeck = nil
                self.activeLocalFileURL = localURL
                self.activeOriginalAudioFile = localFile
                self.applyVocalDSPLevels()
                self.playAudioFile(localFile, fileURL: localURL, generation: capturedGen, initialSeekSeconds: pos)
                if !wasPlaying { self.pause() }
            }

            guard let modelPath = VocalSingModelManager.shared.modelPath else {
                self.singState = .dspRealtime
                return
            }

            self.singState = .separatingAI(progress: 0.04)
            let stems = await VocalStemSeparator.shared.separate(
                videoId: song.videoId,
                audioURL: localURL,
                modelPath: modelPath
            ) { [weak self] prog in
                Task { @MainActor [weak self] in
                    guard let self, self.activeGeneration == capturedGen, self.singEnabled else { return }
                    self.singState = .separatingAI(progress: prog)
                }
            }

            guard !Task.isCancelled, self.activeGeneration == capturedGen, self.singEnabled else { return }
            guard let stems,
                  let instFile = try? AVAudioFile(forReading: stems.instrumentalURL),
                  let vocFile = try? AVAudioFile(forReading: stems.vocalsURL) else {
                self.singState = .dspRealtime
                return
            }

            let pos = self.livePositionSeconds()
            let wasPlaying = self.isPlaying
            do {
                try self.playDualStems(
                    instrumental: instFile,
                    vocals: vocFile,
                    atSeconds: pos,
                    shouldPlay: wasPlaying
                )
                self.singState = .aiStemsReady
            } catch {
                self.singState = .dspRealtime
            }
        }
    }

    private func playDualStems(
        instrumental: AVAudioFile,
        vocals: AVAudioFile,
        atSeconds: TimeInterval,
        shouldPlay: Bool
    ) throws {
        try ensureDeckReady(activeDeck, for: instrumental.processingFormat)
        try ensureDeckReady(stemVocalDeck, for: vocals.processingFormat)

        activeDeck.stop()
        stemVocalDeck.stop()
        invalidateScheduledDeckCallbacks()

        let sr = max(1, instrumental.processingFormat.sampleRate)
        let totalFrames = min(instrumental.length, vocals.length)
        let startFrame = min(max(0, AVAudioFramePosition(atSeconds * sr)), max(0, totalFrames - 1))
        let remFrames = AVAudioFrameCount(max(1, totalFrames - startFrame))

        activeInstrumentalStemFile = instrumental
        activeVocalStemFile = vocals
        activeFile = instrumental
        activeSampleRate = sr
        activeTotalFrames = totalFrames
        duration = Double(totalFrames) / sr
        scheduleBaseFrame = startFrame
        currentTime = Double(startFrame) / sr

        let token = deckScheduleToken
        let gen = activeGeneration

        activeDeck.scheduleSegment(
            instrumental,
            startingFrame: startFrame,
            frameCount: remFrames,
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let sinceSeek = ProcessInfo.processInfo.systemUptime - self.lastSeekUptime
                guard Self.shouldHandleDeckCompletion(
                    capturedGeneration: gen,
                    currentGeneration: self.activeGeneration,
                    capturedToken: token,
                    currentToken: self.deckScheduleToken,
                    timeSinceSeek: sinceSeek
                ) else { return }
                self.handleDeckSegmentCompleted()
            }
        }
        stemVocalDeck.scheduleSegment(
            vocals,
            startingFrame: startFrame,
            frameCount: remFrames,
            at: nil
        )

        activeDeck.volume = singInstrumentalLevel
        stemVocalDeck.volume = singVocalLevel
        (vocalDSPUnit?.auAudioUnit as? VocalIsolationAudioUnit)?.setLevels(vocal: 1.0, instrumental: 1.0)

        if shouldPlay {
            let startSec = AVAudioTime.seconds(forHostTime: mach_absolute_time()) + 0.025
            let syncTime = AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: startSec))
            activeDeck.play(at: syncTime)
            stemVocalDeck.play(at: syncTime)
            playbackState = .playing
            applyRateToActiveEngine()
        } else {
            playbackState = .paused
        }
        audioSourceReadyToken &+= 1
        publishNowPlayingInfo()
    }

    // MARK: - Track Loading & Dual-Deck Playback

    private var activeDeck: AVAudioPlayerNode { activeDeckIsA ? deckA : deckB }
    private var standbyDeck: AVAudioPlayerNode { activeDeckIsA ? deckB : deckA }

    private func setActiveSecurityScopedURL(_ url: URL?) {
        if let existing = activeSecurityScopedURL, existing != url {
            existing.stopAccessingSecurityScopedResource()
        }
        activeSecurityScopedURL = url
    }

    private func startCurrentTrack(initialSeekSeconds: TimeInterval = 0) {
        loadTask?.cancel()
        crossfadeTask?.cancel()
        singTask?.cancel()
        singTask = nil
        stopAllStreamDecks()
        setActiveSecurityScopedURL(nil)
        activeLocalFileURL = nil
        activeOriginalAudioFile = nil
        clearStemFiles()
        invalidateScheduledDeckCallbacks()
        deckA.stop()
        deckB.stop()
        deckA.volume = 1.0
        deckB.volume = 1.0
        isCrossfading = false
        isAutomixBlending = false
        activeTransitionLabel = nil
        activeAutomixState = nil
        automixProgressSubject.send(0)
        isGaplessScheduled = false
        activeVideoPlayer = nil
        isPlayingVideo = false
        silenceRunSeconds = 0
        isSkippingSilenceNow = false
        fallbackTriggeredGenerations.removeAll()
        singState = singEnabled ? .dspRealtime : .off
        applyVocalDSPLevels()

        guard let song = currentSong else {
            nextPreparedFile = nil
            nextPreparedStream = nil
            prefetchedStreamVideoId = nil
            prefetchingVideoId = nil
            prewarmedNextVideoId = nil
            AudioReactivityMonitor.shared.resetLivePulse(forVideoId: nil)
            playbackState = .idle
            return
        }

        if let preparedStream = nextPreparedStream,
           !Self.shouldReusePrefetchedStream(
            prefetchedVideoId: preparedStream.videoId,
            targetVideoId: song.videoId,
            expiresAt: preparedStream.stream.expiresAt
           ) {
            nextPreparedStream = nil
            prefetchedStreamVideoId = nil
            if prefetchingVideoId != song.videoId { prefetchingVideoId = nil }
        }
        if let preparedFile = nextPreparedFile, preparedFile.videoId != song.videoId {
            nextPreparedFile = nil
            if prefetchingVideoId != song.videoId { prefetchingVideoId = nil }
        }

        AudioReactivityMonitor.shared.resetLivePulse(forVideoId: song.videoId)
        AudioSessionHelper.configurePlaybackSession()
        activeGeneration += 1
        discontinuityCount &+= 1
        let generation = activeGeneration
        let safeInitialSeek = max(0, initialSeekSeconds)
        playbackState = .loading
        duration = Double(song.durationMillis) / 1000.0
        currentTime = safeInitialSeek > 0.5 ? min(safeInitialSeek, max(0, duration - 1)) : 0
        activeStreamInfo = nil
        publishNowPlayingInfo()

        loadTask = Task {
            do {
                let prepared = try await prepareAudioSource(for: song)
                guard !Task.isCancelled, generation == activeGeneration else {
                    if case .audioFile(_, _, _, let scoped) = prepared {
                        scoped?.stopAccessingSecurityScopedResource()
                    }
                    return
                }

                switch prepared {
                case .audioFile(let file, let url, let info, let scopedURL):
                    self.setActiveSecurityScopedURL(scopedURL)
                    self.activeLocalFileURL = url
                    self.activeStreamInfo = info
                    self.playAudioFile(file, fileURL: url, generation: generation, initialSeekSeconds: safeInitialSeek)
                    if crossfadeMode == .automix {
                        Task.detached(priority: .utility) {
                            _ = await AutomixAnalyzer.shared.analyzeIfNeeded(trackId: song.videoId, audioURL: url)
                        }
                    }
                case .remoteStream(let stream, let info):
                    self.setActiveSecurityScopedURL(nil)
                    self.activeLocalFileURL = nil
                    self.activeStreamInfo = info
                    await self.startStreamDeck(
                        stream: stream,
                        song: song,
                        generation: generation,
                        allowRetry: true,
                        initialSeekSeconds: safeInitialSeek
                    )
                }
                guard !Task.isCancelled, generation == activeGeneration else { return }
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
        case audioFile(AVAudioFile, URL, String, URL?)
        case remoteStream(ResolvedStream, String)
    }

    private func openLocalAudioFile(at url: URL) throws -> AVAudioFile {
        if Mp4BoxInspector.isFragmented(fileURL: url) {
            _ = try? Mp4FragmentRemuxer.remuxFileInPlace(at: url)
        }
        return try AVAudioFile(forReading: url)
    }

    private func prepareAudioSource(for song: Song) async throws -> PreparedSource {
        // 1a. Direct path on disk or security-scoped folder bookmark
        if let localPath = song.localPath, !localPath.isEmpty {
            let url = URL(fileURLWithPath: localPath)
            let scoped = LibraryIndexer.beginAccessingSecurityScopedFolder(containing: url)
            if FileManager.default.fileExists(atPath: url.path) {
                do {
                    let file = try openLocalAudioFile(at: url)
                    return .audioFile(file, url, "Archivo local", scoped)
                } catch {
                    scoped?.stopAccessingSecurityScopedResource()
                    throw error
                }
            }
            scoped?.stopAccessingSecurityScopedResource()
        }

        // 1b. localUri (file:// or ipod-library:// from MPMediaLibrary)
        if let localUri = song.localUri, let url = URL(string: localUri) {
            if url.scheme?.lowercased() == "ipod-library" {
                let mediaStream = ResolvedStream(
                    videoId: song.videoId,
                    url: url,
                    kbps: 256,
                    mimeType: "audio/mp4",
                    loudnessDb: nil,
                    clientName: "Biblioteca del iPhone",
                    headers: [:],
                    expiresAt: .distantFuture,
                    approxDurationMs: song.durationMillis > 0 ? song.durationMillis : nil
                )
                return .remoteStream(mediaStream, "Biblioteca del iPhone")
            }
            if url.isFileURL {
                let scoped = LibraryIndexer.beginAccessingSecurityScopedFolder(containing: url)
                if FileManager.default.fileExists(atPath: url.path) {
                    do {
                        let file = try openLocalAudioFile(at: url)
                        return .audioFile(file, url, "Archivo local", scoped)
                    } catch {
                        scoped?.stopAccessingSecurityScopedResource()
                        throw error
                    }
                }
                scoped?.stopAccessingSecurityScopedResource()
            }
        }

        if let dlURL = DownloadManager.shared.localFileURL(forVideoId: song.videoId),
           let file = try? openLocalAudioFile(at: dlURL) {
            return .audioFile(file, dlURL, "Descargado", nil)
        }

        // 2. Prepared gapless/prefetched file
        if let nextPreparedFile, nextPreparedFile.videoId == song.videoId {
            let prepared = nextPreparedFile
            self.nextPreparedFile = nil
            return .audioFile(prepared.file, prepared.url, prepared.info, nil)
        }

        // 3. Cached remote M4A
        let cachedURL = audioCacheDirectory.appendingPathComponent("\(song.videoId).m4a")
        if FileManager.default.fileExists(atPath: cachedURL.path) {
            if let file = try? openLocalAudioFile(at: cachedURL) {
                return .audioFile(file, cachedURL, "Caché M4A", nil)
            } else {
                try? FileManager.default.removeItem(at: cachedURL)
            }
        }

        // 4. Prefetched stream
        if let nextPreparedStream, nextPreparedStream.videoId == song.videoId {
            self.nextPreparedStream = nil
            return .remoteStream(nextPreparedStream.stream, nextPreparedStream.info)
        }

        // 4b. Dedicated native video stream (adaptive HLS / muxed MP4) for music videos
        if song.isVideo && !preferAudioOnlyForVideo {
            if let videoStream = try? await StreamResolver.shared.resolveVideo(videoId: song.videoId) {
                return .remoteStream(videoStream, "Video · \(videoStream.clientName)")
            }
        }

        // 5. Resolve live stream across sources (Addons -> JioSaavn -> YouTube Music with Zemer/PoToken)
        let stream = try await MultiSourceStreamResolver.resolve(for: song)
        let info = "\(stream.clientName) · \(stream.kbps) kbps"
        return .remoteStream(stream, info)
    }

    private func playAudioFile(_ file: AVAudioFile, fileURL: URL, generation: Int, initialSeekSeconds: TimeInterval = 0) {
        activeFile = file
        if !isPlayingAIStems {
            activeOriginalAudioFile = file
        }
        activeSampleRate = file.processingFormat.sampleRate
        activeTotalFrames = file.length
        duration = activeSampleRate > 0 ? Double(activeTotalFrames) / activeSampleRate : duration
        let safeSeek = initialSeekSeconds > 0.5 ? Self.clampedSeekTarget(initialSeekSeconds, duration: duration) : 0
        let startFrame = AVAudioFramePosition(safeSeek * activeSampleRate)

        do {
            try ensureDeckReady(activeDeck, for: file.processingFormat)
            schedulePlayback(of: file, startingFrame: startFrame, deck: activeDeck, crossfadeIn: false)
            activeDeck.volume = 1.0
            applyVocalDSPLevels()
            activeDeck.play()
            playbackState = .playing
            applyRateToActiveEngine()
            audioSourceReadyToken &+= 1
            publishNowPlayingInfo()
            if singEnabled && !isPlayingAIStems && singTask == nil && VocalSingModelManager.shared.modelPath != nil {
                activateSingForCurrentTrack()
            }
        } catch {
            playLocalViaAVPlayerFallback(fileURL: fileURL, generation: generation, seekTo: safeSeek > 0 ? safeSeek : nil)
        }
    }

    private func playLocalViaAVPlayerFallback(fileURL: URL, generation: Int, seekTo: TimeInterval?) {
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
        let deck = buildStreamDeck(stream: localStream, song: currentSong, generation: generation, initialVolume: 1.0)
        activeStreamDeck?.invalidate()
        activeStreamDeck = deck
        attachActiveObservers(to: deck, song: currentSong, generation: generation, allowRetry: false)
        if let seekTo, seekTo > 0 {
            deck.player.seek(
                to: CMTime(seconds: seekTo, preferredTimescale: 600),
                toleranceBefore: .zero,
                toleranceAfter: .zero
            )
        }
        deck.player.play()
        if playbackSpeed != 1.0 {
            deck.player.rate = playbackSpeed
        }
        audioSourceReadyToken &+= 1
        publishNowPlayingInfo()
    }

    private func schedulePlayback(
        of file: AVAudioFile,
        startingFrame: AVAudioFramePosition,
        deck: AVAudioPlayerNode,
        crossfadeIn: Bool
    ) {
        invalidateScheduledDeckCallbacks()
        deck.stop()
        let safeStart = min(max(startingFrame, 0), max(0, file.length - 1))
        let remaining = AVAudioFrameCount(max(1, file.length - safeStart))
        scheduleBaseFrame = safeStart
        let gen = activeGeneration
        let token = deckScheduleToken

        deck.scheduleSegment(
            file,
            startingFrame: safeStart,
            frameCount: remaining,
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let sinceSeek = ProcessInfo.processInfo.systemUptime - self.lastSeekUptime
                guard Self.shouldHandleDeckCompletion(
                    capturedGeneration: gen,
                    currentGeneration: self.activeGeneration,
                    capturedToken: token,
                    currentToken: self.deckScheduleToken,
                    timeSinceSeek: sinceSeek
                ) else { return }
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
            audioSourceReadyToken &+= 1
            publishNowPlayingInfo()
            prefetchNextTrackIfNeeded()
            Task { await appendAutoplayIfNeeded() }
            return
        }
        nextTrack()
    }

    // MARK: - Chunked / Loopback HLS AVPlayer Deck Builders

    private enum PlayableStreamResolution {
        case direct(stream: ResolvedStream, originalStream: ResolvedStream, isLoopbackProxy: Bool)
        case needsRemuxFallback(stream: ResolvedStream)
    }

    private func resolvePlayableStream(for stream: ResolvedStream) async -> PlayableStreamResolution {
        let mimeLower = stream.mimeType.lowercased()
        let isDirectContainer = stream.isVideoStream
            || stream.url.isFileURL
            || stream.url.scheme?.lowercased() == "ipod-library"
            || stream.isHLS
            || stream.url.pathExtension.lowercased() == "m3u8"
            || mimeLower.contains("mpegurl")
        if isDirectContainer {
            return .direct(stream: stream, originalStream: stream, isLoopbackProxy: false)
        }

        let mightBeFragmentedMp4 = mimeLower.contains("mp4")
            || mimeLower.contains("m4a")
            || stream.url.host?.lowercased().hasSuffix("googlevideo.com") == true
        guard mightBeFragmentedMp4 else {
            return .direct(stream: stream, originalStream: stream, isLoopbackProxy: false)
        }

        var headerBytes = stream.initialHeaderBytes
        if headerBytes == nil || (headerBytes?.count ?? 0) < 512 {
            headerBytes = await fetchInitialHeaderBytes(for: stream, maxByteEnd: 32_767)
        }

        guard let header = headerBytes, !header.isEmpty else {
            return .direct(stream: stream, originalStream: stream, isLoopbackProxy: false)
        }
        guard Mp4BoxInspector.isFragmented(header) else {
            return .direct(stream: stream, originalStream: stream, isLoopbackProxy: false)
        }

        var expandedHeader = header
        var initData = Mp4InitSanitizer.extractAndSanitizeInitSegment(from: expandedHeader)
        var sidx = Mp4SidxParser.parse(data: expandedHeader)

        if initData == nil || sidx == nil {
            let widerEnd = min(max((stream.indexRange?.upperBound ?? 65_536) + 2048, 98_303), 262_143)
            if let wider = await fetchInitialHeaderBytes(for: stream, maxByteEnd: widerEnd) {
                expandedHeader = wider
                initData = Mp4InitSanitizer.extractAndSanitizeInitSegment(from: expandedHeader)
                sidx = Mp4SidxParser.parse(data: expandedHeader)
            }
        }

        if let initData, let sidx,
           let proxyURL = await LocalDashHlsProxy.shared.register(stream: stream, initData: initData, sidx: sidx) {
            let hlsStream = ResolvedStream(
                videoId: stream.videoId,
                url: proxyURL,
                kbps: stream.kbps,
                mimeType: "application/vnd.apple.mpegurl",
                loudnessDb: stream.loudnessDb,
                clientName: stream.clientName,
                headers: [:],
                expiresAt: stream.expiresAt,
                isHLS: true,
                contentLength: stream.contentLength,
                approxDurationMs: stream.approxDurationMs ?? Int64(sidx.totalDurationSeconds * 1000.0),
                initRange: stream.initRange,
                indexRange: stream.indexRange,
                itag: stream.itag,
                initialHeaderBytes: expandedHeader
            )
            return .direct(stream: hlsStream, originalStream: stream, isLoopbackProxy: true)
        }

        return .needsRemuxFallback(stream: stream)
    }

    private func fetchInitialHeaderBytes(for stream: ResolvedStream, maxByteEnd: Int64) async -> Data? {
        var req = URLRequest(url: stream.url)
        for (k, v) in stream.headers { req.setValue(v, forHTTPHeaderField: k) }
        req.setValue("bytes=0-\(maxByteEnd)", forHTTPHeaderField: "Range")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (http.statusCode == 200 || http.statusCode == 206),
              !data.isEmpty else {
            return nil
        }
        return data
    }

    private func buildStreamDeck(
        stream: ResolvedStream,
        song: Song?,
        generation: Int,
        initialVolume: Float,
        originalStream: ResolvedStream? = nil,
        isLoopbackProxy: Bool = false
    ) -> StreamDeck {
        let loader: ChunkedStreamResourceLoader?
        let asset: AVURLAsset
        if !isLoopbackProxy && ChunkedStreamResourceLoader.shouldUseLoader(for: stream) {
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
            stream: originalStream ?? stream,
            song: song,
            clientName: (originalStream ?? stream).clientName,
            generation: generation,
            isLoopbackProxy: isLoopbackProxy
        )
    }

    private func startStreamDeck(
        stream: ResolvedStream,
        song: Song?,
        generation: Int,
        allowRetry: Bool,
        initialSeekSeconds: TimeInterval = 0
    ) async {
        if let expectedMs = stream.approxDurationMs, expectedMs > 0 {
            let expectedSec = Double(expectedMs) / 1000.0
            if duration <= 0 || abs(expectedSec - duration) > 1.0 {
                duration = expectedSec
            }
        }

        let resolution = await resolvePlayableStream(for: stream)
        guard activeGeneration == generation else { return }

        switch resolution {
        case .direct(let effectiveStream, let origStream, let isLoopbackProxy):
            let deck = buildStreamDeck(
                stream: effectiveStream,
                song: song,
                generation: generation,
                initialVolume: 1.0,
                originalStream: origStream,
                isLoopbackProxy: isLoopbackProxy
            )
            activeStreamDeck?.invalidate()
            activeStreamDeck = deck
            if effectiveStream.isVideoStream || origStream.isVideoStream {
                activeVideoPlayer = deck.player
                isPlayingVideo = true
            } else {
                activeVideoPlayer = nil
                isPlayingVideo = false
            }
            attachActiveObservers(to: deck, song: song, generation: generation, allowRetry: allowRetry)

            if initialSeekSeconds > 0.5 {
                let target = Self.clampedSeekTarget(initialSeekSeconds, duration: duration > 0 ? duration : initialSeekSeconds + 1)
                deck.player.seek(
                    to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero,
                    toleranceAfter: .zero
                ) { _ in }
            }

            deck.player.play()
            if playbackSpeed != 1.0 {
                deck.player.rate = playbackSpeed
            }
            audioSourceReadyToken &+= 1
            publishNowPlayingInfo()

        case .needsRemuxFallback(let origStream):
            await fallbackDownloadAndRemuxToCache(stream: origStream, song: song, generation: generation)
        }
    }

    private func isPhantomDoubleDuration(_ reportedSec: Double, for stream: ResolvedStream) -> Bool {
        guard reportedSec.isFinite, reportedSec > 0 else { return false }
        let expectedMs = stream.approxDurationMs ?? currentSong?.durationMillis
        guard let expectedMs, expectedMs >= 15_000 else { return false }
        let expectedSec = Double(expectedMs) / 1000.0
        return reportedSec > expectedSec * 1.45
    }

    private func fallbackDownloadAndRemuxToCache(
        stream: ResolvedStream,
        song: Song?,
        generation: Int
    ) async {
        guard activeGeneration == generation,
              !fallbackTriggeredGenerations.contains(generation) else { return }
        fallbackTriggeredGenerations.insert(generation)

        activeStreamDeck?.invalidate()
        activeStreamDeck = nil
        playbackState = .loading
        let baseInfo = "\(stream.clientName) · \(stream.kbps) kbps"
        activeStreamInfo = "\(baseInfo) · Optimizando M4A"

        let videoKey = song?.videoId ?? (stream.videoId.isEmpty ? UUID().uuidString : stream.videoId)
        let partURL = FileManager.default.temporaryDirectory.appendingPathComponent("auden-remux-\(videoKey)-\(UUID().uuidString).part")
        let cachedURL = audioCacheDirectory.appendingPathComponent("\(videoKey).m4a")
        defer { try? FileManager.default.removeItem(at: partURL) }

        do {
            try await downloadBoundedChunks(initialStream: stream, to: partURL)
            guard !Task.isCancelled, activeGeneration == generation else { return }

            let remuxResult: URL? = await Task.detached(priority: .userInitiated) {
                if (try? Mp4FragmentRemuxer.remuxFileInPlace(at: partURL)) == true {
                    return partURL
                }
                return nil
            }.value

            if remuxResult == nil {
                try await Mp4MediaTagger.exportToM4a(sourceURL: partURL, destinationURL: cachedURL)
            } else {
                if FileManager.default.fileExists(atPath: cachedURL.path) {
                    try? FileManager.default.removeItem(at: cachedURL)
                }
                try FileManager.default.moveItem(at: partURL, to: cachedURL)
            }

            guard !Task.isCancelled, activeGeneration == generation else { return }
            trimCacheIfNeeded()

            let audioFile = try AVAudioFile(forReading: cachedURL)
            activeLocalFileURL = cachedURL
            activeStreamInfo = baseInfo
            playAudioFile(audioFile, fileURL: cachedURL, generation: generation)
        } catch {
            guard !Task.isCancelled, activeGeneration == generation else { return }
            self.playbackState = .error(error.localizedDescription)
            self.activeStreamInfo = error.localizedDescription
        }
    }

    private func downloadBoundedChunks(initialStream: ResolvedStream, to destURL: URL) async throws {
        FileManager.default.createFile(atPath: destURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destURL)
        defer { try? handle.close() }

        var stream = initialStream
        var totalBytes = stream.contentLength ?? StreamResolver.extractClen(from: stream.url) ?? 0
        var offset: Int64 = 0
        var didRefresh = false

        while true {
            try Task.checkCancellation()
            let chunkSize = max(Int64(64 * 1024), StreamResolver.recommendedChunkBytes(for: stream.url))
            var endByte = offset + chunkSize - 1
            if totalBytes > 0 {
                endByte = min(endByte, totalBytes - 1)
            }
            if totalBytes > 0 && offset >= totalBytes {
                break
            }

            var req = URLRequest(url: stream.url)
            for (k, v) in stream.headers { req.setValue(v, forHTTPHeaderField: k) }
            req.setValue("bytes=\(offset)-\(endByte)", forHTTPHeaderField: "Range")

            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0

            if (code == 403 || code == 410), !didRefresh {
                didRefresh = true
                await StreamResolver.shared.markRefused(videoId: stream.videoId, clientName: stream.clientName)
                if let refreshed = try? await StreamResolver.shared.resolve(
                    videoId: stream.videoId,
                    maxKbps: stream.kbps > 0 ? stream.kbps : Int.max,
                    requireM4a: true
                ) {
                    stream = refreshed
                    totalBytes = refreshed.contentLength ?? StreamResolver.extractClen(from: refreshed.url) ?? totalBytes
                    continue
                }
            }

            guard (code == 200 || code == 206), !data.isEmpty else {
                throw NSError(domain: "AudenAudioFallback", code: code, userInfo: [NSLocalizedDescriptionKey: "Error HTTP \(code) al descargar flujo de audio."])
            }

            if totalBytes <= 0,
               let cr = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range"),
               let parsedTotal = StreamResolver.parseTotalFromContentRange(cr) {
                totalBytes = parsedTotal
            }

            let requestedCount = Int(endByte - offset + 1)
            if code == 200 && offset == 0 {
                try handle.write(contentsOf: data)
                offset = Int64(data.count)
                if totalBytes <= 0 || offset >= totalBytes { break }
            } else {
                try handle.write(contentsOf: data)
                offset += Int64(data.count)
                if totalBytes > 0 && offset >= totalBytes { break }
                if totalBytes <= 0 && data.count < requestedCount { break }
            }
        }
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
                    if self.isPhantomDoubleDuration(dur, for: deck.stream),
                       !deck.stream.url.isFileURL,
                       deck.stream.url.scheme?.lowercased() != "ipod-library",
                       !self.fallbackTriggeredGenerations.contains(generation) {
                        await self.fallbackDownloadAndRemuxToCache(stream: deck.stream, song: song, generation: generation)
                        return
                    }
                    if dur.isFinite && dur > 0 { self.duration = dur }
                    if self.playbackState == .loading && deck.player.timeControlStatus == .playing {
                        self.playbackState = .playing
                    }
                    self.publishNowPlayingInfo()
                case .failed:
                    if deck.isLoopbackProxy,
                       !self.fallbackTriggeredGenerations.contains(generation) {
                        await self.fallbackDownloadAndRemuxToCache(stream: deck.stream, song: song, generation: generation)
                        return
                    }
                    let errText = observedItem.error?.localizedDescription ?? "No se pudo cargar el audio."
                    if allowRetry, let song {
                        await StreamResolver.shared.markRefused(videoId: song.videoId, clientName: deck.clientName)
                        await StreamResolver.shared.forgetResolved(videoId: song.videoId)
                        if let fresh = try? await StreamResolver.shared.resolve(videoId: song.videoId, requireM4a: false),
                           self.activeGeneration == generation {
                            self.activeStreamInfo = "\(fresh.clientName) · \(fresh.kbps) kbps"
                            await self.startStreamDeck(stream: fresh, song: song, generation: generation, allowRetry: false)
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
                let sinceSeek = ProcessInfo.processInfo.systemUptime - self.lastSeekUptime
                if Self.shouldIgnoreSpuriousEndAfterSeek(
                    currentTime: self.currentTime,
                    duration: self.duration,
                    timeSinceSeek: sinceSeek
                ) {
                    if self.isPlaying && deck.player.timeControlStatus == .paused {
                        deck.player.play()
                    }
                    return
                }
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
        activeVideoPlayer = nil
        isPlayingVideo = false
    }

    // MARK: - Ticker, Gapless, Crossfade & Automix

    private func startTicker() {
        tickerTask?.cancel()
        tickerTask = Task {
            while !Task.isCancelled {
                let active = isPlaying || sleepTimer.isRunning
                let intervalNs: UInt64 = active ? 250_000_000 : 1_000_000_000
                try? await Task.sleep(nanoseconds: intervalNs)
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
        if abs(engine.mainMixerNode.outputVolume - timerState.volumeScale) > 0.001 {
            engine.mainMixerNode.outputVolume = timerState.volumeScale
        }
        if !isCrossfading, let deck = activeStreamDeck, abs(deck.player.volume - timerState.volumeScale) > 0.001 {
            deck.player.volume = timerState.volumeScale
        }

        guard isPlaying else { return }

        // 2. Update elapsed position
        if let deck = activeStreamDeck {
            let secs = CMTimeGetSeconds(deck.player.currentTime())
            if secs.isFinite && secs >= 0 { currentTime = secs }
            if let itemDur = deck.item.duration as CMTime?, itemDur.isNumeric {
                let d = CMTimeGetSeconds(itemDur)
                if isPhantomDoubleDuration(d, for: deck.stream),
                   !deck.stream.url.isFileURL,
                   deck.stream.url.scheme?.lowercased() != "ipod-library",
                   !fallbackTriggeredGenerations.contains(activeGeneration) {
                    let song = currentSong
                    let gen = activeGeneration
                    Task { await self.fallbackDownloadAndRemuxToCache(stream: deck.stream, song: song, generation: gen) }
                    return
                }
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
        let expectedGenAfterPromote = activeGeneration + 1
        let token = deckScheduleToken
        activeDeck.scheduleFile(nextFile, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let sinceSeek = ProcessInfo.processInfo.systemUptime - self.lastSeekUptime
                guard Self.shouldHandleDeckCompletion(
                    capturedGeneration: expectedGenAfterPromote,
                    currentGeneration: self.activeGeneration,
                    capturedToken: token,
                    currentToken: self.deckScheduleToken,
                    timeSinceSeek: sinceSeek
                ) else { return }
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

        let outSong = currentSong
        let outSongId = outSong?.videoId
        let usingAutomix = (crossfadeMode == .automix)
        let baseSpeed = playbackSpeed

        // Prewarm incoming artwork immediately so the AutoMix morph starts crisp with zero flash
        if let artStr = nextSong.artworkAt(Song.playerArtPx) ?? nextSong.thumbnailUrl,
           let artURL = URL(string: artStr) {
            AudenImageCache.shared.prewarm(url: artURL, targetPx: Song.playerArtPx)
        }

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
            var outBpm: Double?
            var inBpm: Double?

            if usingAutomix, let outSongId {
                async let outAnalysis = AutomixAnalyzer.shared.cachedAnalysis(for: outSongId)
                async let inAnalysis = AutomixAnalyzer.shared.cachedAnalysis(for: nextSong.videoId)
                let (oA, iA) = await (outAnalysis, inAnalysis)
                outBpm = (oA?.bpm ?? 0) > 0 ? oA?.bpm : nil
                inBpm = (iA?.bpm ?? 0) > 0 ? iA?.bpm : nil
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
            self.automixProgressSubject.send(0)
            if usingAutomix, let outSong {
                self.activeAutomixState = AutomixVisualState(
                    outgoingSong: outSong,
                    incomingSong: nextSong,
                    beatAligned: plan.beatAligned,
                    tempoRatio: plan.outgoingTempoRatio,
                    overlapSeconds: overlapSec,
                    outgoingBpm: outBpm,
                    incomingBpm: inBpm,
                    didHandoff: false
                )
            } else {
                self.activeAutomixState = nil
            }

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
                let targetDeck = self.standbyDeck
                let scopedNext = LibraryIndexer.beginAccessingSecurityScopedFolder(containing: preparedFile.url)
                do {
                    try self.ensureDeckReady(targetDeck, for: preparedFile.file.processingFormat)
                } catch {
                    scopedNext?.stopAccessingSecurityScopedResource()
                    self.isCrossfading = false
                    self.isAutomixBlending = false
                    self.activeTransitionLabel = nil
                    self.activeAutomixState = nil
                    self.automixProgressSubject.send(0)
                    return
                }
                self.activeDeckIsA.toggle()
                newAudioDeck = targetDeck
                targetDeck.volume = 0
                let startFrame = AVAudioFramePosition(plan.incomingStartSec * preparedFile.file.processingFormat.sampleRate)
                let safeFrame = min(max(0, startFrame), max(0, preparedFile.file.length - 1))
                let remFrames = AVAudioFrameCount(max(1, preparedFile.file.length - safeFrame))
                self.invalidateScheduledDeckCallbacks()
                let token = self.deckScheduleToken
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
                        guard let self else { return }
                        let sinceSeek = ProcessInfo.processInfo.systemUptime - self.lastSeekUptime
                        guard Self.shouldHandleDeckCompletion(
                            capturedGeneration: newGen,
                            currentGeneration: self.activeGeneration,
                            capturedToken: token,
                            currentToken: self.deckScheduleToken,
                            timeSinceSeek: sinceSeek
                        ) else { return }
                        self.handleDeckSegmentCompleted()
                    }
                }
                targetDeck.play()
                self.activeFile = preparedFile.file
                self.activeOriginalAudioFile = preparedFile.file
                self.activeSampleRate = preparedFile.file.processingFormat.sampleRate
                self.activeTotalFrames = preparedFile.file.length
                self.duration = Double(self.activeTotalFrames) / max(1, self.activeSampleRate)
                self.currentTime = plan.incomingStartSec
            } else if let preparedStream {
                self.nextPreparedStream = nil
                incomingInfo = preparedStream.info
                let resolved = await self.resolvePlayableStream(for: preparedStream.stream)
                switch resolved {
                case .direct(let effectiveStream, let origStream, let isLoopbackProxy):
                    let deck = self.buildStreamDeck(
                        stream: effectiveStream,
                        song: nextSong,
                        generation: newGen,
                        initialVolume: 0,
                        originalStream: origStream,
                        isLoopbackProxy: isLoopbackProxy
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
                case .needsRemuxFallback:
                    self.isCrossfading = false
                    self.isAutomixBlending = false
                    self.activeTransitionLabel = nil
                    self.activeAutomixState = nil
                    self.automixProgressSubject.send(0)
                    return
                }
            }

            if newAudioDeck == nil && newStreamDeck == nil {
                self.isCrossfading = false
                self.isAutomixBlending = false
                self.activeTransitionLabel = nil
                self.activeAutomixState = nil
                self.automixProgressSubject.send(0)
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
                    self.activeAutomixState = nil
                    self.automixProgressSubject.send(0)
                    return
                }

                let t = Float(step) / Float(totalSteps)
                self.automixProgressSubject.send(Double(t))
                let angle = t * Float.pi * 0.5
                let rawOut = cos(angle)
                let rawIn = sin(angle)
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
                    self.clearStemFiles()
                    if var st = self.activeAutomixState {
                        st.didHandoff = true
                        self.activeAutomixState = st
                        AudenHaptics.light()
                    }
                    if self.currentIndex + 1 < self.timeline.count {
                        self.currentIndex += 1
                    } else if self.repeatMode == .all {
                        self.currentIndex = self.timeline.firstIndex(where: { $0.queueTier == .context }) ?? 0
                    }
                    self.activeLocalFileURL = incomingLocalURL
                    if let incomingLocalURL {
                        let scoped = LibraryIndexer.beginAccessingSecurityScopedFolder(containing: incomingLocalURL)
                        self.setActiveSecurityScopedURL(scoped)
                    } else {
                        self.setActiveSecurityScopedURL(nil)
                    }
                    self.activeStreamInfo = incomingInfo
                    self.discontinuityCount &+= 1
                    self.audioSourceReadyToken &+= 1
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
            self.activeAutomixState = nil
            self.automixProgressSubject.send(0)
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
        let targetId = nextSong.videoId

        // Prewarm next cover art + color seed and cached lyrics once per upcoming track.
        if prewarmedNextVideoId != targetId {
            prewarmedNextVideoId = targetId
            if let artStr = nextSong.artworkAt(Song.cardArtPx) ?? nextSong.thumbnailUrl,
               let artURL = URL(string: artStr) {
                AudenImageCache.shared.prewarm(url: artURL, targetPx: Song.cardArtPx)
                let cacheKey = artURL.absoluteString
                if ArtworkSeedCache.shared.seed(for: cacheKey) == nil {
                    Task.detached(priority: .utility) {
                        if let img = await AudenImageCache.shared.image(for: artURL, targetPx: Song.cardArtPx),
                           let cg = img.cgImage,
                           let seed = ArtworkColorMath.extractSeed(from: cg) {
                            ArtworkSeedCache.shared.store(seed, for: cacheKey)
                        }
                    }
                }
            }
            if let heroStr = nextSong.artworkAt(Song.playerArtPx),
               let heroURL = URL(string: heroStr) {
                AudenImageCache.shared.prewarm(url: heroURL, targetPx: Song.playerArtPx)
            }
            ActiveLyricsController.shared.prefetch(song: nextSong)
        }

        if nextPreparedFile?.videoId == targetId
            || nextPreparedStream?.videoId == targetId
            || prefetchingVideoId == targetId {
            return
        }
        if let retryAfter = failedPrefetchUntil[targetId], retryAfter > Date() {
            return
        }

        prefetchingVideoId = targetId
        prefetchTask?.cancel()
        prefetchTask = Task {
            defer {
                if self.prefetchingVideoId == targetId {
                    self.prefetchingVideoId = nil
                }
            }
            guard let prepared = try? await prepareAudioSource(for: nextSong) else {
                if !Task.isCancelled {
                    if self.failedPrefetchUntil.count > 32 {
                        let now = Date()
                        self.failedPrefetchUntil = self.failedPrefetchUntil.filter { $0.value > now }
                    }
                    self.failedPrefetchUntil[targetId] = Date().addingTimeInterval(12)
                }
                return
            }
            guard !Task.isCancelled else { return }
            self.failedPrefetchUntil.removeValue(forKey: targetId)
            switch prepared {
            case .audioFile(let file, let url, let info, let scopedURL):
                scopedURL?.stopAccessingSecurityScopedResource()
                self.nextPreparedFile = (targetId, file, url, info)
                if crossfadeMode == .automix {
                    Task.detached(priority: .utility) {
                        _ = await AutomixAnalyzer.shared.analyzeIfNeeded(trackId: targetId, audioURL: url)
                    }
                }
            case .remoteStream(let stream, let info):
                self.nextPreparedStream = (targetId, stream, info)
                self.prefetchedStreamVideoId = targetId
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

    public func refreshNowPlayingArtwork() {
        cachedLockScreenAnimated = nil
        publishNowPlayingInfo()
    }

    private func publishNowPlayingInfo() {
        guard let song = currentSong else {
            artworkLoadTask?.cancel()
            cachedLockScreenAnimated = nil
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(playbackSpeed) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue
        ]
        if let album = song.albumName {
            info[MPMediaItemPropertyAlbumTitle] = album
        }

        let remoteArtStr = song.artworkAt(Song.playerArtPx) ?? song.thumbnailUrl
        let cacheKey = remoteArtStr ?? "local:\(song.videoId)"
        let trimBars = remoteArtStr?.contains("ytimg.com") ?? false

        if let cached = cachedArtworkImage, cached.url == cacheKey {
            let square = LockScreenArtworkService.centerCroppedImage(
                cached.image,
                aspectWidth: 1,
                aspectHeight: 1,
                targetSize: CGSize(width: 1000, height: 1000),
                trimYouTubeBars: trimBars
            )
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: square.size) { _ in square }

            if #available(iOS 26.0, *) {
                let animCacheKey = "\(song.videoId)|\(cacheKey)|\(LockScreenArtworkService.shared.isEnabled)"
                let animatedEntries: [String: Any]
                if let cachedAnim = cachedLockScreenAnimated, cachedAnim.key == animCacheKey {
                    animatedEntries = cachedAnim.entries
                } else {
                    animatedEntries = LockScreenArtworkService.shared.buildAnimatedArtworkEntries(
                        for: song,
                        coverImage: cached.image,
                        artworkKey: cacheKey
                    )
                    cachedLockScreenAnimated = (animCacheKey, animatedEntries)
                }
                for (k, v) in animatedEntries {
                    info[k] = v
                }
            }
        } else {
            let downloadedURL = DownloadManager.shared.localFileURL(forVideoId: song.videoId)
            let targetSong = song
            let urlToFetch = remoteArtStr.flatMap(URL.init(string:))
            artworkLoadTask?.cancel()
            artworkLoadTask = Task {
                var resolved: UIImage?
                if let urlToFetch {
                    resolved = await AudenImageCache.shared.image(for: urlToFetch, targetPx: Song.playerArtPx)
                }
                if resolved == nil {
                    resolved = await LockScreenArtworkService.loadLocalArtwork(for: targetSong, downloadedURL: downloadedURL)
                }
                guard !Task.isCancelled, let resolved else { return }
                await MainActor.run {
                    self.cachedArtworkImage = (cacheKey, resolved)
                    if self.currentSong?.videoId == targetSong.videoId {
                        self.publishNowPlayingInfo()
                    }
                }
            }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
