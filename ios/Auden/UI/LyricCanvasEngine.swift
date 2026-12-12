// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).
// Monotonic 120Hz lyric clock and TextKit/CoreGraphics karaoke renderer inspired by am-lyrics / BitChord.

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
        reduceMotion: Bool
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
            reduceMotion: reduceMotion
        )
    }
}

// MARK: - CoreGraphics + TextKit 120Hz View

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

public final class SweptLyricUIView: UIView {
    private let contentInsets = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)

    private let dimStorage = NSTextStorage()
    private let dimLayout = NSLayoutManager()
    private let dimContainer = NSTextContainer()

    private let litStorage = NSTextStorage()
    private let litLayout = NSLayoutManager()
    private let litContainer = NSTextContainer()

    private let clock = MonotonicLyricClock()
    private var displayLink: CADisplayLink?
    private var displayLinkProxy: DisplayLinkProxy?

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

    private var currentPreciseDrawMs: Double = 0
    private var lastAppliedDiscontinuity: Int = -1
    private var wordRanges: [NSRange] = []
    private var slices: [LyricTextSlice] = []
    private var isRTLText: Bool = false

    private var lastTextConfigSignature: String = ""
    private var cachedMeasuredWidth: CGFloat = -1
    private var cachedMeasuredSize: CGSize = .zero

    private static let featherGradient: CGGradient? = {
        let space = CGColorSpaceCreateDeviceRGB()
        let colors: [CGColor] = [
            UIColor.white.cgColor,
            UIColor.white.withAlphaComponent(0.0).cgColor
        ]
        return CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0.0, 1.0])
    }()

    override public init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    deinit {
        stopDisplayLink()
    }

    private func commonInit() {
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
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
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
    }

    override public func didMoveToWindow() {
        super.didMoveToWindow()
        updateDisplayLinkState()
        if window != nil && isActive {
            syncClockImmediately()
            setNeedsDisplay()
        }
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        let usableWidth = max(40, bounds.width - contentInsets.left - contentInsets.right)
        if abs(dimContainer.size.width - usableWidth) > 0.5 {
            let size = CGSize(width: usableWidth, height: CGFloat.greatestFiniteMagnitude)
            dimContainer.size = size
            litContainer.size = size
            dimLayout.ensureLayout(for: dimContainer)
            litLayout.ensureLayout(for: litContainer)
            setNeedsDisplay()
        }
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
        reduceMotion: Bool
    ) {
        let lineChanged = self.line != line
        let stateChanged = self.isActive != isActive
            || self.isPast != isPast
            || self.isPlaying != isPlaying
            || self.offsetMs != offsetMs
            || self.reduceMotion != reduceMotion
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

        rebuildTextIfNeeded(lineChanged: lineChanged)
        updateDisplayLinkState()

        if lineChanged || stateChanged {
            if isActive {
                syncClockImmediately()
            } else {
                currentPreciseDrawMs = isPast ? Double(Int64.max / 2) : 0
            }
            setNeedsDisplay()
        }
    }

    private func rebuildTextIfNeeded(lineChanged: Bool) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        textColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        let colorKey = "\(Int(r * 255))-\(Int(g * 255))-\(Int(b * 255))-\(Int(a * 255))"
        let signature = "\(line.text)|\(Int(fontSize * 10))|\(textAlignment.rawValue)|\(colorKey)"

        if lineChanged {
            wordRanges = line.wordUTF16Ranges()
            slices = Self.buildSlices(totalUTF16: line.text.utf16.count, wordRanges: wordRanges)
            isRTLText = Self.startsWithStrongRTL(line.text)
        }

        guard signature != lastTextConfigSignature else { return }
        lastTextConfigSignature = signature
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
    }

    private func updateDisplayLinkState() {
        let shouldRun = isActive && isPlaying && window != nil && line.isWordSynced
        if shouldRun {
            if displayLink == nil {
                syncClockImmediately()
                let proxy = DisplayLinkProxy(owner: self)
                let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.handleTick(_:)))
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
                link.add(to: .main, forMode: .common)
                displayLinkProxy = proxy
                displayLink = link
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
        lastAppliedDiscontinuity = discontinuity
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
        setNeedsDisplay()
    }

    override public func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let origin = CGPoint(x: contentInsets.left, y: contentInsets.top)
        let fullGlyphRange = dimLayout.glyphRange(for: dimContainer)
        guard fullGlyphRange.length > 0 else { return }

        if !isActive || !line.isWordSynced || slices.isEmpty {
            if isPast || (isActive && Int64(currentPreciseDrawMs) >= line.timeMs) {
                litLayout.drawGlyphs(forGlyphRange: fullGlyphRange, at: origin)
            } else {
                dimLayout.drawGlyphs(forGlyphRange: fullGlyphRange, at: origin)
            }
            return
        }

        let preciseMs = currentPreciseDrawMs
        let floorMs = Int64(floor(preciseMs))
        let ceilMs = Int64(ceil(preciseMs))
        let frac = max(0.0, min(1.0, preciseMs - Double(floorMs)))

        for slice in slices {
            let glyphRange = dimLayout.glyphRange(forCharacterRange: slice.utf16Range, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { continue }

            guard let wordIdx = slice.wordIndex, wordIdx < line.words.count else {
                let sliceEnd = slice.utf16Range.location + slice.utf16Range.length
                let litDone = line.revealedUTF16Position(at: floorMs, wordRanges: wordRanges) >= Double(sliceEnd)
                if litDone {
                    litLayout.drawGlyphs(forGlyphRange: glyphRange, at: origin)
                } else {
                    dimLayout.drawGlyphs(forGlyphRange: glyphRange, at: origin)
                }
                continue
            }

            let word = line.words[wordIdx]
            let p0 = Double(line.wordProgress(index: wordIdx, positionMs: floorMs))
            let p1 = Double(line.wordProgress(index: wordIdx, positionMs: ceilMs))
            let progress = CGFloat(p0 + (p1 - p0) * frac)

            let l0 = Double(line.wordLift(index: wordIdx, positionMs: floorMs))
            let l1 = Double(line.wordLift(index: wordIdx, positionMs: ceilMs))
            let lift = reduceMotion ? 0 : CGFloat(l0 + (l1 - l0) * frac)
            let yShift = -lift * 2.2
            let wordOrigin = CGPoint(x: origin.x, y: origin.y + yShift)

            if progress <= 0.001 {
                dimLayout.drawGlyphs(forGlyphRange: glyphRange, at: wordOrigin)
                continue
            }

            if progress >= 0.999 {
                let isPostHeld = lift > 0.05 && (word.endMs - word.startMs) >= 950
                if isPostHeld {
                    ctx.saveGState()
                    ctx.setShadow(offset: .zero, blur: 6 * lift, color: accentGlow.withAlphaComponent(0.55).cgColor)
                    litLayout.drawGlyphs(forGlyphRange: glyphRange, at: wordOrigin)
                    ctx.restoreGState()
                } else {
                    litLayout.drawGlyphs(forGlyphRange: glyphRange, at: wordOrigin)
                }
                continue
            }

            // Active partially-sung word: draw dim base first, then swept lit overlay with feather + held glow.
            dimLayout.drawGlyphs(forGlyphRange: glyphRange, at: wordOrigin)

            var enclosingRects: [CGRect] = []
            dimLayout.enumerateEnclosingRects(
                forGlyphRange: glyphRange,
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: dimContainer
            ) { fragmentRect, _ in
                var shifted = fragmentRect.offsetBy(dx: wordOrigin.x, dy: wordOrigin.y)
                shifted = shifted.insetBy(dx: -4, dy: -6)
                enclosingRects.append(shifted)
            }
            guard !enclosingRects.isEmpty else {
                litLayout.drawGlyphs(forGlyphRange: glyphRange, at: wordOrigin)
                continue
            }

            let isHeld = (word.endMs - word.startMs) >= 950
            for fragRect in enclosingRects {
                let layerRect = fragRect.insetBy(dx: -10, dy: -10)
                ctx.saveGState()
                ctx.clip(to: layerRect)
                ctx.beginTransparencyLayer(in: layerRect, auxiliaryInfo: nil)

                if isHeld {
                    ctx.setShadow(offset: .zero, blur: 6, color: accentGlow.withAlphaComponent(0.62).cgColor)
                }
                litLayout.drawGlyphs(forGlyphRange: glyphRange, at: wordOrigin)

                let spanW = max(1, fragRect.width - 8)
                let sweepStart = fragRect.minX + 4
                let sweepEnd = fragRect.maxX - 4
                let feather: CGFloat = reduceMotion ? 0 : min(30, max(10, spanW * 0.28))

                if feather < 1 || Self.featherGradient == nil {
                    let clipW = spanW * progress
                    let clipX = isRTLText ? (sweepEnd - clipW) : sweepStart
                    ctx.setBlendMode(.destinationIn)
                    ctx.setFillColor(UIColor.white.cgColor)
                    ctx.fill(CGRect(x: clipX, y: layerRect.minY, width: clipW, height: layerRect.height))
                } else if let gradient = Self.featherGradient {
                    ctx.setBlendMode(.destinationIn)
                    if isRTLText {
                        let headX = sweepEnd - progress * (spanW + feather)
                        let tailX = headX + feather
                        ctx.drawLinearGradient(
                            gradient,
                            start: CGPoint(x: tailX, y: layerRect.midY),
                            end: CGPoint(x: headX, y: layerRect.midY),
                            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                        )
                    } else {
                        let headX = sweepStart + progress * (spanW + feather)
                        let tailX = headX - feather
                        ctx.drawLinearGradient(
                            gradient,
                            start: CGPoint(x: tailX, y: layerRect.midY),
                            end: CGPoint(x: headX, y: layerRect.midY),
                            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                        )
                    }
                }

                ctx.endTransparencyLayer()
                ctx.restoreGState()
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
