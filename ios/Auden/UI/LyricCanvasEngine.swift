// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).
// Monotonic 120Hz lyric clock, focus driver, and GPU CALayer karaoke renderer inspired by am-lyrics / BitChord.

import Foundation
import QuartzCore
import SwiftUI
import UIKit

// MARK: - Monotonic 120Hz Lyric Clock

/// Smooths noisy player position polls into a strictly monotonic 60-120Hz clock,
/// ported conceptually from `LyricClock.kt` in the Android codebase.
public final class MonotonicLyricClock {
    private var estimatedMs: Double = 0
    private var lastFrameTimestamp: CFTimeInterval?
    private var lastSeenDiscontinuity: Int = Int.min

    private let deadbandMs: Double = 24
    private let snapThresholdMs: Double = 650
    private let gentleCorrectionWindowMs: Double = 120

    public var currentMs: Int64 { Int64(estimatedMs.rounded()) }
    public var currentPreciseMs: Double { estimatedMs }

    public init(initialMs: Int64 = 0) {
        self.estimatedMs = Double(initialMs)
    }

    public func reset(toMs ms: Int64 = 0, discontinuity: Int = Int.min) {
        estimatedMs = Double(ms)
        lastFrameTimestamp = nil
        if discontinuity != Int.min {
            lastSeenDiscontinuity = discontinuity
        }
    }

    @discardableResult
    public func advance(
        frameTimestamp: CFTimeInterval,
        reportedMs: Int64,
        isPlaying: Bool,
        playbackRate: Double = 1.0,
        discontinuity: Int = 0
    ) -> Int64 {
        let target = Double(reportedMs)

        if lastFrameTimestamp == nil || discontinuity != lastSeenDiscontinuity {
            lastSeenDiscontinuity = discontinuity
            lastFrameTimestamp = frameTimestamp
            estimatedMs = target
            return reportedMs
        }

        let prevEstimated = estimatedMs
        let rawDt = frameTimestamp - (lastFrameTimestamp ?? frameTimestamp)
        let dt = min(max(rawDt, 0), 0.1)
        lastFrameTimestamp = frameTimestamp

        if !isPlaying {
            estimatedMs = target
            return reportedMs
        }

        let rate = max(0.25, playbackRate)
        estimatedMs += dt * 1000.0 * rate

        let error = target - estimatedMs
        let absError = abs(error)

        if absError >= snapThresholdMs {
            estimatedMs = target
        } else if absError > deadbandMs {
            let pull = error * min(1.0, dt * 7.5)
            estimatedMs += pull
            if error < 0 && absError <= gentleCorrectionWindowMs {
                estimatedMs = max(prevEstimated, estimatedMs)
            }
        }

        return currentMs
    }
}

// MARK: - <16ms Lyric Focus Driver (Single Shared 60Hz Clock for Active Row + Auto-Scroll)

@MainActor
private final class HubDisplayLinkProxy: NSObject {
    weak var hub: LyricDisplayLinkHub?

    init(hub: LyricDisplayLinkHub) {
        self.hub = hub
    }

    @objc func handleTick(_ link: CADisplayLink) {
        hub?.broadcastTick(link)
    }
}

/// Shared 120Hz `CADisplayLink` hub so active karaoke lines and the focus driver all share
/// a single main-loop display link instead of allocating one per visible row.
@MainActor
private final class LyricDisplayLinkHub {
    static let shared = LyricDisplayLinkHub()

    private final class Subscriber {
        weak var owner: AnyObject?
        let handler: (CADisplayLink) -> Void

        init(owner: AnyObject, handler: @escaping (CADisplayLink) -> Void) {
            self.owner = owner
            self.handler = handler
        }
    }

    private var subscribers: [ObjectIdentifier: Subscriber] = [:]
    private var cachedSubscribers: [(ObjectIdentifier, Subscriber)] = []
    private var displayLink: CADisplayLink?
    private var proxy: HubDisplayLinkProxy?

    private init() {}

    private func rebuildSnapshot() {
        cachedSubscribers = Array(subscribers)
    }

    func register(_ owner: AnyObject, handler: @escaping (CADisplayLink) -> Void) {
        let key = ObjectIdentifier(owner)
        subscribers[key] = Subscriber(owner: owner, handler: handler)
        rebuildSnapshot()
        startIfNeeded()
    }

    func unregister(_ owner: AnyObject) {
        subscribers.removeValue(forKey: ObjectIdentifier(owner))
        rebuildSnapshot()
        stopIfEmpty()
    }

    func unregister(identifier: ObjectIdentifier) {
        subscribers.removeValue(forKey: identifier)
        rebuildSnapshot()
        stopIfEmpty()
    }

    private func startIfNeeded() {
        guard displayLink == nil, !subscribers.isEmpty else { return }
        let p = HubDisplayLinkProxy(hub: self)
        let link = CADisplayLink(target: p, selector: #selector(HubDisplayLinkProxy.handleTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        proxy = p
        displayLink = link
    }

    private func stopIfEmpty() {
        guard subscribers.isEmpty else { return }
        displayLink?.invalidate()
        displayLink = nil
        proxy = nil
    }

    fileprivate func broadcastTick(_ link: CADisplayLink) {
        var deadKeys: [ObjectIdentifier]?
        for (key, sub) in cachedSubscribers {
            if sub.owner != nil {
                sub.handler(link)
            } else {
                if deadKeys == nil { deadKeys = [] }
                deadKeys?.append(key)
            }
        }
        if let deadKeys {
            for key in deadKeys {
                subscribers.removeValue(forKey: key)
            }
            rebuildSnapshot()
            stopIfEmpty()
        }
    }
}

/// Computes `activeRows` and `scrollTarget` at display refresh rate using `MonotonicLyricClock`
/// so lyric row handovers fire within <16ms instead of waiting on 250ms ticker hops, while
/// publishing to SwiftUI ONLY when row indices actually transition.
@MainActor
public final class LyricFocusDriver: ObservableObject {
    @Published public private(set) var activeRows: [Int] = []
    @Published public private(set) var scrollTarget: Int?

    private weak var player: AudioPlayerEngine?
    private var lines: [LyricLine] = []
    private var offsetMs: Int64 = 0
    private var isPlaying: Bool = false
    private var isVisible: Bool = false
    private var hasSyncedLines: Bool = false
    private var eventBoundaries: [Int64] = []
    private var validWindowLower: Int64 = Int64.min
    private var validWindowUpper: Int64 = Int64.min

    private let clock = MonotonicLyricClock()
    private var isSubscribed = false

    public init() {}

    deinit {
        let id = ObjectIdentifier(self)
        Task { @MainActor in
            LyricDisplayLinkHub.shared.unregister(identifier: id)
        }
    }

    public func configure(
        player: AudioPlayerEngine,
        lines: [LyricLine],
        offsetMs: Int64,
        isPlaying: Bool,
        isVisible: Bool
    ) {
        let linesChanged = self.lines != lines
        let offsetChanged = self.offsetMs != offsetMs
        self.player = player
        self.lines = lines
        self.offsetMs = offsetMs
        self.isPlaying = isPlaying
        self.isVisible = isVisible

        if linesChanged {
            hasSyncedLines = lines.contains { $0.timeMs > 0 }
            eventBoundaries = hasSyncedLines ? Self.buildEventBoundaries(for: lines) : []
            validWindowLower = Int64.min
            validWindowUpper = Int64.min
            activeRows = []
            scrollTarget = nil
        } else if offsetChanged {
            validWindowLower = Int64.min
            validWindowUpper = Int64.min
        }

        syncNow()
        updateDisplayLink()
    }

    public func stop() {
        isVisible = false
        stopDisplayLink()
    }

    public func syncNow() {
        let reportedMs = player?.livePositionMs() ?? 0
        let disc = player?.discontinuityCount ?? 0
        clock.reset(toMs: reportedMs, discontinuity: disc)
        validWindowLower = Int64.min
        validWindowUpper = Int64.min
        evaluate(at: reportedMs + offsetMs)
    }

    private func updateDisplayLink() {
        let shouldRun = isPlaying && isVisible && hasSyncedLines
        if shouldRun {
            if !isSubscribed {
                isSubscribed = true
                LyricDisplayLinkHub.shared.register(self) { [weak self] link in
                    self?.onTick(link)
                }
            }
        } else {
            stopDisplayLink()
        }
    }

    private func stopDisplayLink() {
        if isSubscribed {
            isSubscribed = false
            LyricDisplayLinkHub.shared.unregister(self)
        }
    }

    fileprivate func onTick(_ link: CADisplayLink) {
        guard isPlaying && isVisible else { return }
        let reportedMs = player?.livePositionMs() ?? 0
        let speed = Double(player?.playbackSpeed ?? 1.0)
        let disc = player?.discontinuityCount ?? 0
        let smoothMs = clock.advance(
            frameTimestamp: link.timestamp,
            reportedMs: reportedMs,
            isPlaying: true,
            playbackRate: speed,
            discontinuity: disc
        )
        evaluate(at: smoothMs + offsetMs)
    }

    private func evaluate(at posMs: Int64) {
        guard hasSyncedLines else {
            if !activeRows.isEmpty { activeRows = [] }
            if scrollTarget != nil { scrollTarget = nil }
            return
        }
        if posMs >= validWindowLower && posMs < validWindowUpper {
            return
        }
        let nextActive = Self.activeLyricRows(in: lines, at: posMs)
        let nextScroll = Self.activeLyricRows(in: lines, at: posMs + 380).first ?? nextActive.first
        let window = Self.enclosingWindow(in: eventBoundaries, for: posMs)
        validWindowLower = window.lower
        validWindowUpper = window.upper
        if nextActive != activeRows { activeRows = nextActive }
        if nextScroll != scrollTarget { scrollTarget = nextScroll }
    }

    /// Collects sorted unique timestamps where `activeLyricRows(at: pos)` or `activeLyricRows(at: pos + lookahead)` can change.
    public static func buildEventBoundaries(for lines: [LyricLine], scrollLookaheadMs: Int64 = 380) -> [Int64] {
        guard !lines.isEmpty else { return [] }
        var points: [Int64] = []
        points.reserveCapacity(lines.count * 4)
        for line in lines {
            points.append(line.timeMs)
            points.append(line.timeMs &- scrollLookaheadMs)
            if !line.isGap && (line.hasKnownEnd || line.background?.hasKnownEnd == true) {
                points.append(line.endMs)
                points.append(line.endMs &- scrollLookaheadMs)
            }
        }
        points.sort()
        var uniqueCount = 0
        for value in points {
            if uniqueCount == 0 || points[uniqueCount - 1] != value {
                points[uniqueCount] = value
                uniqueCount += 1
            }
        }
        return Array(points.prefix(uniqueCount))
    }

    /// Binary-searches the half-open window `[lower, upper)` containing `positionMs` in `sortedBoundaries`.
    public static func enclosingWindow(in sortedBoundaries: [Int64], for positionMs: Int64) -> (lower: Int64, upper: Int64) {
        var lo = 0
        var hi = sortedBoundaries.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if sortedBoundaries[mid] <= positionMs {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        let lower = lo > 0 ? sortedBoundaries[lo - 1] : Int64.min
        let upper = lo < sortedBoundaries.count ? sortedBoundaries[lo] : Int64.max
        return (lower, upper)
    }

    /// Ported from `LyricFocus.kt`: keeps every unfinished vocal visible, including overlaps.
    public static func activeLyricRows(in lines: [LyricLine], at positionMs: Int64) -> [Int] {
        guard let latest = lines.lastIndex(where: { $0.timeMs <= positionMs }) else {
            return []
        }
        return (0...latest).filter { idx in
            let line = lines[idx]
            return idx == latest || (!line.isGap &&
                (line.hasKnownEnd || line.background?.hasKnownEnd == true) &&
                line.timeMs <= positionMs && positionMs < line.endMs)
        }
    }
}

// MARK: - SwiftUI Wrapper

public struct SweptLyricCanvasView: UIViewRepresentable {
    public let line: LyricLine
    public weak var player: AudioPlayerEngine?
    public let textColor: Color
    public let accentGlow: Color
    public let alignment: HorizontalAlignment
    public let fontSize: CGFloat
    public let offsetMs: Int64
    public let isActive: Bool
    public let isPast: Bool
    public let isPlaying: Bool
    public let pausedPositionMs: Int64
    public let reduceMotion: Bool
    public let isNearFocus: Bool

    public init(
        line: LyricLine,
        player: AudioPlayerEngine?,
        textColor: Color,
        accentGlow: Color,
        alignment: HorizontalAlignment,
        fontSize: CGFloat,
        offsetMs: Int64,
        isActive: Bool,
        isPast: Bool,
        isPlaying: Bool,
        pausedPositionMs: Int64 = 0,
        reduceMotion: Bool,
        isNearFocus: Bool = true
    ) {
        self.line = line
        self.player = player
        self.textColor = textColor
        self.accentGlow = accentGlow
        self.alignment = alignment
        self.fontSize = fontSize
        self.offsetMs = offsetMs
        self.isActive = isActive
        self.isPast = isPast
        self.isPlaying = isPlaying
        self.pausedPositionMs = pausedPositionMs
        self.reduceMotion = reduceMotion
        self.isNearFocus = isNearFocus
    }

    public func makeUIView(context: Context) -> SweptLyricUIView {
        let view = SweptLyricUIView()
        applyConfiguration(to: view)
        return view
    }

    public func updateUIView(_ uiView: SweptLyricUIView, context: Context) {
        applyConfiguration(to: uiView)
    }

    @available(iOS 16.0, *)
    public func sizeThatFits(_ proposal: ProposedViewSize, uiView: SweptLyricUIView, context: Context) -> CGSize? {
        let fallbackWidth = uiView.window?.windowScene?.screen.bounds.width ?? 360
        let proposedWidth = proposal.width ?? fallbackWidth
        let width = (proposedWidth.isFinite && proposedWidth > 20) ? proposedWidth : fallbackWidth
        return uiView.measuredSize(forTotalWidth: width)
    }

    public static func dismantleUIView(_ uiView: SweptLyricUIView, coordinator: ()) {
        uiView.stopDisplayLink()
    }

    private func applyConfiguration(to uiView: SweptLyricUIView) {
        let textAlignment: NSTextAlignment = (alignment == .trailing) ? .right : .left
        uiView.configure(
            line: line,
            player: player,
            textColor: UIColor(textColor),
            accentGlow: UIColor(accentGlow),
            textAlignment: textAlignment,
            fontSize: fontSize,
            offsetMs: offsetMs,
            isActive: isActive,
            isPast: isPast,
            isPlaying: isPlaying,
            pausedPositionMs: pausedPositionMs,
            reduceMotion: reduceMotion,
            isNearFocus: isNearFocus
        )
    }
}

// MARK: - GPU CALayer-Based 120Hz Karaoke Renderer

@MainActor
private final class DisplayLinkProxy: NSObject {
    weak var owner: SweptLyricUIView?

    init(owner: SweptLyricUIView) {
        self.owner = owner
    }

    @objc func handleTick(_ link: CADisplayLink) {
        owner?.onDisplayLinkTick(link)
    }
}

private struct LyricTextSlice {
    let utf16Range: NSRange
    let wordIndex: Int?
}

private struct WordFragmentLayerSlot {
    let wordIndex: Int
    let fragStartFrac: Double
    let fragEndFrac: Double
    let inkStartNorm: Double
    let inkSpanNorm: Double
    let featherNorm: Double
    let isHeldWord: Bool
    let growingWord: GrowingWord?
    let container: CALayer
    let dimLayer: CALayer
    let litLayer: CALayer
    let glowLayer: CALayer?
    let glowMaskLayer: CAGradientLayer?
    let glowInkStartNorm: Double
    let glowInkSpanNorm: Double
    let glowFeatherNorm: Double
    let maskLayer: CAGradientLayer
}

private struct PunctuationLayerSlot {
    let endUTF16: Int
    let dimLayer: CALayer
    let litLayer: CALayer
}

public final class SweptLyricUIView: UIView {
    private let contentInsets = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
    private let wordPadX: CGFloat = 6
    private let wordPadY: CGFloat = 6
    private let glowPad: CGFloat = 10

    private let dimStorage = NSTextStorage()
    private let dimLayout = NSLayoutManager()
    private let dimContainer = NSTextContainer()

    private let litStorage = NSTextStorage()
    private let litLayout = NSLayoutManager()
    private let litContainer = NSTextContainer()

    private let clock = MonotonicLyricClock()
    private var isDisplayLinkSubscribed = false

    private var line = LyricLine(timeMs: 0, text: "")
    private weak var player: AudioPlayerEngine?
    private var textColor: UIColor = .white
    private var accentGlow: UIColor = .white
    private var textAlignment: NSTextAlignment = .left
    private var fontSize: CGFloat = 33
    private var offsetMs: Int64 = 0
    private var isActive: Bool = false
    private var isPast: Bool = false
    private var isPlaying: Bool = false
    private var pausedPositionMs: Int64 = 0
    private var reduceMotion: Bool = false
    private var isNearFocus: Bool = true

    private var currentPreciseDrawMs: Double = 0
    private var wordRanges: [NSRange] = []
    private var slices: [LyricTextSlice] = []
    private var isRTLText: Bool = false

    private var wordSlots: [WordFragmentLayerSlot] = []
    private var punctuationSlots: [PunctuationLayerSlot] = []
    private var fallbackDimLayer: CALayer?
    private var fallbackLitLayer: CALayer?

    private var lastTextConfigSignature: String = ""
    private var lastBuiltLayerSignature: String = ""
    private var cachedMeasuredWidth: CGFloat = -1
    private var cachedMeasuredSize: CGSize = .zero

    override public init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    deinit {
        let id = ObjectIdentifier(self)
        Task { @MainActor in
            LyricDisplayLinkHub.shared.unregister(identifier: id)
        }
    }

    private func commonInit() {
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        layer.masksToBounds = false

        dimContainer.lineFragmentPadding = 0
        dimContainer.lineBreakMode = .byWordWrapping
        dimLayout.addTextContainer(dimContainer)
        dimStorage.addLayoutManager(dimLayout)

        litContainer.lineFragmentPadding = 0
        litContainer.lineBreakMode = .byWordWrapping
        litLayout.addTextContainer(litContainer)
        litStorage.addLayoutManager(litLayout)
    }

    func stopDisplayLink() {
        if isDisplayLinkSubscribed {
            isDisplayLinkSubscribed = false
            LyricDisplayLinkHub.shared.unregister(self)
        }
    }

    override public func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil && bounds.width > 20 {
            rebuildLayersIfNeeded(forTotalWidth: bounds.width)
        }
        updateDisplayLinkState()
        if window != nil {
            if isActive {
                syncClockImmediately()
            } else {
                currentPreciseDrawMs = isPast ? Double(Int64.max / 2) : 0
            }
            applyCurrentVisualState()
        }
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 20 else { return }
        rebuildLayersIfNeeded(forTotalWidth: bounds.width)
        applyCurrentVisualState()
    }

    func measuredSize(forTotalWidth totalWidth: CGFloat) -> CGSize {
        let usableWidth = max(40, totalWidth - contentInsets.left - contentInsets.right)
        if abs(cachedMeasuredWidth - usableWidth) < 0.5 && cachedMeasuredSize.height > 0 {
            return CGSize(width: totalWidth, height: cachedMeasuredSize.height)
        }
        let targetSize = CGSize(width: usableWidth, height: CGFloat.greatestFiniteMagnitude)
        dimContainer.size = targetSize
        litContainer.size = targetSize
        dimLayout.ensureLayout(for: dimContainer)
        litLayout.ensureLayout(for: litContainer)

        let usedRect = dimLayout.usedRect(for: dimContainer)
        let measured = CGSize(
            width: ceil(totalWidth),
            height: ceil(usedRect.height + contentInsets.top + contentInsets.bottom)
        )
        cachedMeasuredWidth = usableWidth
        cachedMeasuredSize = measured
        return measured
    }

    func configure(
        line: LyricLine,
        player: AudioPlayerEngine?,
        textColor: UIColor,
        accentGlow: UIColor,
        textAlignment: NSTextAlignment,
        fontSize: CGFloat,
        offsetMs: Int64,
        isActive: Bool,
        isPast: Bool,
        isPlaying: Bool,
        pausedPositionMs: Int64,
        reduceMotion: Bool,
        isNearFocus: Bool = true
    ) {
        let lineChanged = self.line != line
        let focusChanged = self.isNearFocus != isNearFocus
        let stateChanged = self.isActive != isActive
            || self.isPast != isPast
            || self.isPlaying != isPlaying
            || self.offsetMs != offsetMs
            || self.reduceMotion != reduceMotion
            || focusChanged
            || (!isPlaying && self.pausedPositionMs != pausedPositionMs)

        self.line = line
        self.player = player
        self.textColor = textColor
        self.accentGlow = accentGlow
        self.textAlignment = textAlignment
        self.fontSize = fontSize
        self.offsetMs = offsetMs
        self.isActive = isActive
        self.isPast = isPast
        self.isPlaying = isPlaying
        self.pausedPositionMs = pausedPositionMs
        self.reduceMotion = reduceMotion
        self.isNearFocus = isNearFocus

        rebuildTextIfNeeded(lineChanged: lineChanged)
        if bounds.width > 20 {
            rebuildLayersIfNeeded(forTotalWidth: bounds.width)
        }
        updateDisplayLinkState()

        if lineChanged || stateChanged {
            if isActive {
                syncClockImmediately()
            } else {
                currentPreciseDrawMs = isPast ? Double(Int64.max / 2) : 0
            }
            applyCurrentVisualState()
        }
    }

    private func colorSignature(_ color: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return "\(Int(r * 255))-\(Int(g * 255))-\(Int(b * 255))-\(Int(a * 255))"
    }

    private func rebuildTextIfNeeded(lineChanged: Bool) {
        let signature = "\(line.text)|\(Int(fontSize * 10))|\(textAlignment.rawValue)|\(colorSignature(textColor))|\(colorSignature(accentGlow))"

        if lineChanged {
            wordRanges = line.wordUTF16Ranges()
            slices = Self.buildSlices(totalUTF16: line.text.utf16.count, wordRanges: wordRanges)
            isRTLText = Self.startsWithStrongRTL(line.text)
            lastBuiltLayerSignature = ""
        }

        guard signature != lastTextConfigSignature else { return }
        lastTextConfigSignature = signature
        lastBuiltLayerSignature = ""
        cachedMeasuredWidth = -1

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = textAlignment
        paragraph.lineSpacing = fontSize >= 28 ? 4 : 3
        paragraph.lineBreakMode = .byWordWrapping

        let font = UIFont.systemFont(ofSize: fontSize, weight: .bold)

        let dimAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor.withAlphaComponent(0.45),
            .paragraphStyle: paragraph
        ]
        let litAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: paragraph
        ]

        dimStorage.beginEditing()
        dimStorage.setAttributedString(NSAttributedString(string: line.text, attributes: dimAttrs))
        dimStorage.endEditing()

        litStorage.beginEditing()
        litStorage.setAttributedString(NSAttributedString(string: line.text, attributes: litAttrs))
        litStorage.endEditing()

        let usableWidth = max(40, (bounds.width > 0 ? bounds.width : 340) - contentInsets.left - contentInsets.right)
        let size = CGSize(width: usableWidth, height: CGFloat.greatestFiniteMagnitude)
        dimContainer.size = size
        litContainer.size = size
        dimLayout.ensureLayout(for: dimContainer)
        litLayout.ensureLayout(for: litContainer)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    private func clearAllSlotLayers() {
        for slot in wordSlots {
            slot.container.removeFromSuperlayer()
        }
        wordSlots.removeAll(keepingCapacity: true)
        for p in punctuationSlots {
            p.dimLayer.removeFromSuperlayer()
            p.litLayer.removeFromSuperlayer()
        }
        punctuationSlots.removeAll(keepingCapacity: true)
        fallbackDimLayer?.removeFromSuperlayer()
        fallbackDimLayer = nil
        fallbackLitLayer?.removeFromSuperlayer()
        fallbackLitLayer = nil
    }

    private func rebuildLayersIfNeeded(forTotalWidth totalWidth: CGFloat) {
        let usableWidth = max(40, totalWidth - contentInsets.left - contentInsets.right)
        let scale = max(window?.screen.scale ?? traitCollection.displayScale, 2.0)
        let buildWordSlots = line.isWordSynced && !slices.isEmpty && (isActive || isNearFocus)
        let buildSig = "\(lastTextConfigSignature)|\(Int(usableWidth.rounded()))|\(Int(scale * 10))|\(buildWordSlots ? 1 : 0)"
        guard buildSig != lastBuiltLayerSignature else { return }
        lastBuiltLayerSignature = buildSig

        let targetSize = CGSize(width: usableWidth, height: CGFloat.greatestFiniteMagnitude)
        dimContainer.size = targetSize
        litContainer.size = targetSize
        dimLayout.ensureLayout(for: dimContainer)
        litLayout.ensureLayout(for: litContainer)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        clearAllSlotLayers()

        let fullGlyphRange = dimLayout.glyphRange(for: dimContainer)
        guard fullGlyphRange.length > 0 else { return }

        let fmt = UIGraphicsImageRendererFormat.default()
        fmt.scale = scale
        fmt.opaque = false

        if !buildWordSlots {
            let used = dimLayout.usedRect(for: dimContainer)
            let renderSize = CGSize(width: ceil(usableWidth + wordPadX * 2), height: ceil(used.height + wordPadY * 2))
            let frame = CGRect(x: contentInsets.left - wordPadX, y: contentInsets.top - wordPadY, width: renderSize.width, height: renderSize.height)
            let drawAt = CGPoint(x: wordPadX, y: wordPadY)

            let dimImg = UIGraphicsImageRenderer(size: renderSize, format: fmt).image { _ in
                dimLayout.drawGlyphs(forGlyphRange: fullGlyphRange, at: drawAt)
            }
            let litImg = UIGraphicsImageRenderer(size: renderSize, format: fmt).image { _ in
                litLayout.drawGlyphs(forGlyphRange: fullGlyphRange, at: drawAt)
            }

            let dLayer = CALayer()
            dLayer.frame = frame
            dLayer.contentsScale = scale
            dLayer.contents = dimImg.cgImage
            layer.addSublayer(dLayer)
            fallbackDimLayer = dLayer

            let lLayer = CALayer()
            lLayer.frame = frame
            lLayer.contentsScale = scale
            lLayer.contents = litImg.cgImage
            layer.addSublayer(lLayer)
            fallbackLitLayer = lLayer
            return
        }

        let nsText = line.text as NSString
        for slice in slices {
            let sliceGlyphRange = dimLayout.glyphRange(forCharacterRange: slice.utf16Range, actualCharacterRange: nil)
            guard sliceGlyphRange.length > 0 else { continue }

            guard let wordIdx = slice.wordIndex, wordIdx < line.words.count else {
                let rawSub = nsText.substring(with: slice.utf16Range)
                if rawSub.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }

                var pRect = CGRect.null
                dimLayout.enumerateEnclosingRects(
                    forGlyphRange: sliceGlyphRange,
                    withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                    in: dimContainer
                ) { rect, _ in
                    pRect = pRect.union(rect)
                }
                guard !pRect.isNull, pRect.width > 0.5, pRect.height > 0.5 else { continue }

                let slotW = ceil(pRect.width + wordPadX * 2)
                let slotH = ceil(pRect.height + wordPadY * 2)
                let slotSize = CGSize(width: slotW, height: slotH)
                let frame = CGRect(
                    x: contentInsets.left + pRect.minX - wordPadX,
                    y: contentInsets.top + pRect.minY - wordPadY,
                    width: slotW,
                    height: slotH
                )
                let drawAt = CGPoint(x: -pRect.minX + wordPadX, y: -pRect.minY + wordPadY)

                let dImg = UIGraphicsImageRenderer(size: slotSize, format: fmt).image { _ in
                    dimLayout.drawGlyphs(forGlyphRange: sliceGlyphRange, at: drawAt)
                }
                let lImg = UIGraphicsImageRenderer(size: slotSize, format: fmt).image { _ in
                    litLayout.drawGlyphs(forGlyphRange: sliceGlyphRange, at: drawAt)
                }

                let dLayer = CALayer()
                dLayer.frame = frame
                dLayer.contentsScale = scale
                dLayer.contents = dImg.cgImage
                layer.addSublayer(dLayer)

                let lLayer = CALayer()
                lLayer.frame = frame
                lLayer.contentsScale = scale
                lLayer.contents = lImg.cgImage
                layer.addSublayer(lLayer)

                punctuationSlots.append(PunctuationLayerSlot(
                    endUTF16: slice.utf16Range.location + slice.utf16Range.length,
                    dimLayer: dLayer,
                    litLayer: lLayer
                ))
                continue
            }

            let word = line.words[wordIdx]
            let growing = GrowingWord(index: wordIdx, word: word)
            let isHeld = (growing != nil) || (word.endMs - word.startMs) >= 750

            var rects: [CGRect] = []
            dimLayout.enumerateEnclosingRects(
                forGlyphRange: sliceGlyphRange,
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: dimContainer
            ) { rect, _ in
                if rect.width > 0.5 && rect.height > 0.5 {
                    rects.append(rect)
                }
            }
            guard !rects.isEmpty else { continue }

            let totalFragWidth = max(1.0, rects.reduce(CGFloat(0)) { $0 + $1.width })
            var cursorWidth: CGFloat = 0

            for fragRect in rects {
                let startFrac = Double(cursorWidth / totalFragWidth)
                cursorWidth += fragRect.width
                let endFrac = Double(cursorWidth / totalFragWidth)

                let fragGlyphRange: NSRange
                if rects.count == 1 {
                    fragGlyphRange = sliceGlyphRange
                } else {
                    let hit = dimLayout.glyphRange(forBoundingRect: fragRect, in: dimContainer)
                    let inter = NSIntersectionRange(sliceGlyphRange, hit)
                    fragGlyphRange = inter.length > 0 ? inter : sliceGlyphRange
                }

                let slotW = ceil(fragRect.width + wordPadX * 2)
                let slotH = ceil(fragRect.height + wordPadY * 2)
                let slotSize = CGSize(width: slotW, height: slotH)
                let slotBounds = CGRect(origin: .zero, size: slotSize)

                let container = CALayer()
                container.frame = CGRect(
                    x: contentInsets.left + fragRect.minX - wordPadX,
                    y: contentInsets.top + fragRect.minY - wordPadY,
                    width: slotW,
                    height: slotH
                )
                container.masksToBounds = false
                layer.addSublayer(container)

                let drawAt = CGPoint(x: -fragRect.minX + wordPadX, y: -fragRect.minY + wordPadY)

                let dimImg = UIGraphicsImageRenderer(size: slotSize, format: fmt).image { _ in
                    dimLayout.drawGlyphs(forGlyphRange: fragGlyphRange, at: drawAt)
                }
                let litImg = UIGraphicsImageRenderer(size: slotSize, format: fmt).image { _ in
                    litLayout.drawGlyphs(forGlyphRange: fragGlyphRange, at: drawAt)
                }

                let featherPx = min(34.0, max(12.0, fragRect.width * 0.34))

                var glowLayer: CALayer?
                var glowMaskLayer: CAGradientLayer?
                var glowInkStartNorm = 0.0
                var glowInkSpanNorm = 0.0
                var glowFeatherNorm = 0.0

                if isHeld {
                    let gSize = CGSize(width: slotW + glowPad * 2, height: slotH + glowPad * 2)
                    let gDrawAt = CGPoint(x: drawAt.x + glowPad, y: drawAt.y + glowPad)
                    // Pure outer luminous halo (inner solid glyphs knocked out via destinationOut so unsung ink never flashes white)
                    let glowColor = UIColor(white: 1.0, alpha: 0.85).cgColor
                    let gImg = UIGraphicsImageRenderer(size: gSize, format: fmt).image { ctx in
                        ctx.cgContext.setShadow(offset: .zero, blur: 11, color: glowColor)
                        litLayout.drawGlyphs(forGlyphRange: fragGlyphRange, at: gDrawAt)
                        ctx.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
                        ctx.cgContext.setBlendMode(.destinationOut)
                        litLayout.drawGlyphs(forGlyphRange: fragGlyphRange, at: gDrawAt)
                    }
                    let gBounds = CGRect(origin: .zero, size: gSize)
                    let gMask = CAGradientLayer()
                    gMask.frame = gBounds
                    gMask.colors = [
                        UIColor.white.cgColor,
                        UIColor.white.cgColor,
                        UIColor.clear.cgColor
                    ]
                    gMask.startPoint = isRTLText ? CGPoint(x: 1, y: 0.5) : CGPoint(x: 0, y: 0.5)
                    gMask.endPoint = isRTLText ? CGPoint(x: 0, y: 0.5) : CGPoint(x: 1, y: 0.5)
                    gMask.locations = [0.0, 0.0, 0.0]

                    let gLayer = CALayer()
                    gLayer.frame = CGRect(x: -glowPad, y: -glowPad, width: gSize.width, height: gSize.height)
                    gLayer.contentsScale = scale
                    gLayer.contents = gImg.cgImage
                    gLayer.mask = gMask
                    gLayer.isHidden = true
                    gLayer.opacity = 0
                    container.addSublayer(gLayer)

                    glowLayer = gLayer
                    glowMaskLayer = gMask
                    glowInkStartNorm = Double((glowPad + wordPadX) / max(1.0, gSize.width))
                    glowInkSpanNorm = Double(fragRect.width / max(1.0, gSize.width))
                    glowFeatherNorm = Double(featherPx / max(1.0, gSize.width))
                }

                let dimLayer = CALayer()
                dimLayer.frame = slotBounds
                dimLayer.contentsScale = scale
                dimLayer.contents = dimImg.cgImage
                container.addSublayer(dimLayer)

                let litLayer = CALayer()
                litLayer.frame = slotBounds
                litLayer.contentsScale = scale
                litLayer.contents = litImg.cgImage
                container.addSublayer(litLayer)

                let maskLayer = CAGradientLayer()
                maskLayer.frame = slotBounds
                maskLayer.colors = [
                    UIColor.white.cgColor,
                    UIColor.white.cgColor,
                    UIColor.clear.cgColor
                ]
                maskLayer.startPoint = isRTLText ? CGPoint(x: 1, y: 0.5) : CGPoint(x: 0, y: 0.5)
                maskLayer.endPoint = isRTLText ? CGPoint(x: 0, y: 0.5) : CGPoint(x: 1, y: 0.5)
                maskLayer.locations = [0.0, 0.0, 0.0]

                wordSlots.append(WordFragmentLayerSlot(
                    wordIndex: wordIdx,
                    fragStartFrac: startFrac,
                    fragEndFrac: endFrac,
                    inkStartNorm: Double(wordPadX / slotW),
                    inkSpanNorm: Double(fragRect.width / slotW),
                    featherNorm: Double(featherPx / slotW),
                    isHeldWord: isHeld,
                    growingWord: growing,
                    container: container,
                    dimLayer: dimLayer,
                    litLayer: litLayer,
                    glowLayer: glowLayer,
                    glowMaskLayer: glowMaskLayer,
                    glowInkStartNorm: glowInkStartNorm,
                    glowInkSpanNorm: glowInkSpanNorm,
                    glowFeatherNorm: glowFeatherNorm,
                    maskLayer: maskLayer
                ))
            }
        }
    }

    public static func glowSweepLocations(
        localProgress: Double,
        inkStartNorm: Double,
        inkSpanNorm: Double,
        featherNorm: Double,
        reduceMotion: Bool
    ) -> (stop1: Double, stop2: Double) {
        if localProgress <= 0.001 {
            return (0.0, 0.0)
        }
        if reduceMotion {
            let edge = min(1.0, max(0.0, inkStartNorm + localProgress * inkSpanNorm))
            return (edge, edge)
        }
        let head = inkStartNorm + localProgress * (inkSpanNorm + featherNorm)
        let tail = max(0.0, head - featherNorm)
        let stop1 = min(max(tail, 0.0), 1.0)
        let stop2 = min(max(head, stop1), 1.0)
        return (stop1, stop2)
    }

    private func updateDisplayLinkState() {
        let shouldRun = isActive && isPlaying && window != nil && line.isWordSynced
        if shouldRun {
            if !isDisplayLinkSubscribed {
                syncClockImmediately()
                isDisplayLinkSubscribed = true
                LyricDisplayLinkHub.shared.register(self) { [weak self] link in
                    self?.onDisplayLinkTick(link)
                }
            }
        } else {
            stopDisplayLink()
        }
    }

    private func syncClockImmediately() {
        let reportedMs = isPlaying
            ? (player?.livePositionMs() ?? pausedPositionMs)
            : pausedPositionMs
        let discontinuity = player?.discontinuityCount ?? 0
        clock.reset(toMs: reportedMs, discontinuity: discontinuity)
        currentPreciseDrawMs = Double(reportedMs + offsetMs)
    }

    fileprivate func onDisplayLinkTick(_ link: CADisplayLink) {
        guard isActive && isPlaying else { return }
        let reportedMs = player?.livePositionMs() ?? pausedPositionMs
        let speed = Double(player?.playbackSpeed ?? 1.0)
        let discontinuity = player?.discontinuityCount ?? 0

        clock.advance(
            frameTimestamp: link.timestamp,
            reportedMs: reportedMs,
            isPlaying: true,
            playbackRate: speed,
            discontinuity: discontinuity
        )
        currentPreciseDrawMs = clock.currentPreciseMs + Double(offsetMs)
        applyCurrentVisualState()
    }

    private func applyCurrentVisualState() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if let fLit = fallbackLitLayer {
            let showLit = isPast || (isActive && Int64(currentPreciseDrawMs) >= line.timeMs)
            fLit.isHidden = !showLit
            return
        }

        if !isActive || !line.isWordSynced {
            let showLit = isPast
            for p in punctuationSlots {
                p.litLayer.isHidden = !showLit
            }
            for slot in wordSlots {
                slot.litLayer.isHidden = !showLit
                slot.litLayer.mask = nil
                slot.container.transform = CATransform3DIdentity
                slot.glowLayer?.isHidden = true
                slot.glowLayer?.opacity = 0
                slot.glowLayer?.mask = nil
            }
            return
        }

        let preciseMs = currentPreciseDrawMs
        let floorMs = Int64(floor(preciseMs))
        let ceilMs = Int64(ceil(preciseMs))
        let frac = max(0.0, min(1.0, preciseMs - Double(floorMs)))

        let revealed = line.revealedUTF16Position(at: floorMs, wordRanges: wordRanges)
        for p in punctuationSlots {
            p.litLayer.isHidden = revealed < Double(p.endUTF16)
        }

        for slot in wordSlots {
            guard slot.wordIndex < line.words.count else { continue }
            let p0 = Double(line.wordProgress(index: slot.wordIndex, positionMs: floorMs))
            let p1 = Double(line.wordProgress(index: slot.wordIndex, positionMs: ceilMs))
            let wordProgress = max(0.0, min(1.0, p0 + (p1 - p0) * frac))

            let l0 = Double(line.wordLift(index: slot.wordIndex, positionMs: floorMs))
            let l1 = Double(line.wordLift(index: slot.wordIndex, positionMs: ceilMs))
            let lift = reduceMotion ? 0.0 : (l0 + (l1 - l0) * frac)

            let fragSpan = max(0.0001, slot.fragEndFrac - slot.fragStartFrac)
            let localProgress = max(0.0, min(1.0, (wordProgress - slot.fragStartFrac) / fragSpan))

            if localProgress <= 0.001 {
                slot.litLayer.isHidden = true
                slot.litLayer.mask = nil
            } else if localProgress >= 0.999 {
                slot.litLayer.isHidden = false
                slot.litLayer.mask = nil
            } else {
                slot.litLayer.isHidden = false
                if reduceMotion {
                    slot.litLayer.mask = slot.maskLayer
                    let edge = min(1.0, slot.inkStartNorm + localProgress * slot.inkSpanNorm)
                    slot.maskLayer.locations = [0.0, NSNumber(value: edge), NSNumber(value: edge)]
                } else {
                    slot.litLayer.mask = slot.maskLayer
                    let head = slot.inkStartNorm + localProgress * (slot.inkSpanNorm + slot.featherNorm)
                    let tail = max(0.0, head - slot.featherNorm)
                    let stop1 = min(max(tail, 0.0), 1.0)
                    let stop2 = min(max(head, stop1), 1.0)
                    slot.maskLayer.locations = [0.0, NSNumber(value: stop1), NSNumber(value: stop2)]
                }
            }

            if let glowLayer = slot.glowLayer {
                if localProgress <= 0.001 {
                    glowLayer.isHidden = true
                    glowLayer.opacity = 0
                    glowLayer.mask = slot.glowMaskLayer
                    slot.glowMaskLayer?.locations = [0.0, 0.0, 0.0]
                } else if localProgress >= 0.999 {
                    glowLayer.isHidden = false
                    glowLayer.mask = nil
                } else {
                    glowLayer.isHidden = false
                    if let gMask = slot.glowMaskLayer {
                        glowLayer.mask = gMask
                        let (s1, s2) = Self.glowSweepLocations(
                            localProgress: localProgress,
                            inkStartNorm: slot.glowInkStartNorm,
                            inkSpanNorm: slot.glowInkSpanNorm,
                            featherNorm: slot.glowFeatherNorm,
                            reduceMotion: reduceMotion
                        )
                        gMask.locations = [0.0, NSNumber(value: s1), NSNumber(value: s2)]
                    }
                }
            }

            if let gw = slot.growingWord, !reduceMotion {
                let activeChar = min(max(0, gw.charCount - 1), max(0, Int(floor(localProgress * Double(gw.charCount)))))
                let growth = gw.sample(charIndex: activeChar, positionMs: floorMs)
                let scale = min(CGFloat(1.065), CGFloat(growth.scale))
                let riseY = CGFloat(-max(Double(growth.rise), lift) * 2.5)
                var tx = CATransform3DMakeTranslation(0, riseY, 0)
                if scale > 1.001 {
                    tx = CATransform3DScale(tx, scale, scale, 1.0)
                }
                slot.container.transform = tx
                if let glowLayer = slot.glowLayer {
                    let sweepEase = Float(min(1.0, localProgress * 1.35))
                    let peakBloom = min(0.56, max(0.0, growth.bloom * 0.54 * sweepEase))
                    glowLayer.opacity = localProgress > 0.001 ? peakBloom : 0
                }
            } else if !reduceMotion && lift > 0.002 {
                var tx = CATransform3DMakeTranslation(0, CGFloat(-lift * 2.4), 0)
                if slot.isHeldWord {
                    let s = min(1.055, 1.0 + CGFloat(lift) * 0.055)
                    tx = CATransform3DScale(tx, s, s, 1.0)
                }
                slot.container.transform = tx
                if let glowLayer = slot.glowLayer {
                    let easeIn = min(1.0, localProgress * 1.4)
                    glowLayer.opacity = localProgress > 0.001 ? Float(min(0.42, lift * easeIn * 0.42)) : 0
                }
            } else {
                slot.container.transform = CATransform3DIdentity
                slot.glowLayer?.opacity = 0
                slot.glowLayer?.isHidden = true
            }
        }
    }

    private static func buildSlices(totalUTF16: Int, wordRanges: [NSRange]) -> [LyricTextSlice] {
        guard totalUTF16 > 0, !wordRanges.isEmpty else { return [] }
        var slices: [LyricTextSlice] = []
        slices.reserveCapacity(wordRanges.count * 2)
        var cursor = 0

        for (idx, rawRange) in wordRanges.enumerated() {
            let loc = max(cursor, min(rawRange.location, totalUTF16))
            let end = max(loc, min(rawRange.location + rawRange.length, totalUTF16))
            if loc > cursor {
                slices.append(LyricTextSlice(utf16Range: NSRange(location: cursor, length: loc - cursor), wordIndex: nil))
            }
            if end > loc {
                slices.append(LyricTextSlice(utf16Range: NSRange(location: loc, length: end - loc), wordIndex: idx))
            }
            cursor = end
        }
        if cursor < totalUTF16 {
            slices.append(LyricTextSlice(utf16Range: NSRange(location: cursor, length: totalUTF16 - cursor), wordIndex: nil))
        }
        return slices
    }

    private static func startsWithStrongRTL(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x0590...0x08FF).contains(v) || (0xFB1D...0xFEFC).contains(v) {
                return true
            }
            if scalar.properties.isAlphabetic {
                return false
            }
        }
        return false
    }
}
