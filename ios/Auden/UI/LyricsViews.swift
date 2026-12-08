// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).
// Word-synced lyrics animation inspired by am-lyrics / BitChord.

import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Word Wrapping Layout (iOS 16+)

private struct FlowLyricLayout: Layout {
    var horizontalAlignment: HorizontalAlignment = .leading
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = computeRows(maxWidth: maxWidth, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(CGFloat(0)) { $0 + $1.height } + CGFloat(max(0, rows.count - 1)) * verticalSpacing
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = computeRows(maxWidth: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            let startX: CGFloat
            switch horizontalAlignment {
            case .trailing:
                startX = bounds.maxX - row.width
            case .center:
                startX = bounds.minX + (bounds.width - row.width) / 2
            default:
                startX = bounds.minX
            }
            var x = startX
            for item in row.items {
                let yPos = y + (row.height - item.size.height) / 2
                item.subview.place(at: CGPoint(x: x, y: yPos), proposal: ProposedViewSize(item.size))
                x += item.size.width + horizontalSpacing
            }
            y += row.height + verticalSpacing
        }
    }

    private struct RowItem {
        let subview: LayoutSubview
        let size: CGSize
    }

    private struct Row {
        var items: [RowItem] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func computeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let needed = current.items.isEmpty ? size.width : (current.width + horizontalSpacing + size.width)
            if !current.items.isEmpty && needed > maxWidth {
                rows.append(current)
                current = Row()
            }
            current.width = current.items.isEmpty ? size.width : (current.width + horizontalSpacing + size.width)
            current.height = max(current.height, size.height)
            current.items.append(RowItem(subview: subview, size: size))
        }
        if !current.items.isEmpty {
            rows.append(current)
        }
        return rows
    }
}

// MARK: - Synced Lyrics Panel

public struct SyncedLyricsPanelView: View {
    @ObservedObject var player: AudioPlayerEngine
    @ObservedObject var lyrics: ActiveLyricsController
    @ObservedObject var preferences: LyricsPreferences
    let palette: ArtworkPalette
    let reduceMotion: Bool

    @State private var showProviders = false
    @State private var showOffset = false
    @State private var showSourcesSettings = false
    @State private var showFileImporter = false
    @State private var userPausedAutoScroll = false
    @State private var lastScrolledLineId: Int?
    @State private var activeRows: [Int] = []
    @State private var scrollTarget: Int?

    @MainActor
    public init(
        player: AudioPlayerEngine? = nil,
        lyrics: ActiveLyricsController? = nil,
        preferences: LyricsPreferences? = nil,
        palette: ArtworkPalette,
        reduceMotion: Bool = false
    ) {
        self.player = player ?? AudioPlayerEngine.shared
        self.lyrics = lyrics ?? ActiveLyricsController.shared
        self.preferences = preferences ?? LyricsPreferences.shared
        self.palette = palette
        self.reduceMotion = reduceMotion
    }

    private var displayLines: [LyricLine] {
        if lyrics.lines.contains(where: { $0.timeMs > 0 }) {
            return lyrics.lines
        }
        let durMs = Int64(max(player.duration, 180) * 1000)
        return lyrics.lines.withEstimatedLineAndWordTimings(trackDurationMs: durMs)
    }

    private var hasSyncedTiming: Bool {
        displayLines.contains { $0.timeMs > 0 }
    }

    public var body: some View {
        VStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                contentBody

                if userPausedAutoScroll && hasSyncedTiming {
                    Button {
                        userPausedAutoScroll = false
                        lastScrolledLineId = nil
                    } label: {
                        Label("Sincronizar", systemImage: "arrow.up.arrow.down.circle.fill")
                            .audenFont(.labelMedium)
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(palette.accent, in: Capsule())
                            .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
                    }
                    .padding(12)
                }
            }

            controlsBar
        }
        .onReceive(player.$currentTime) { time in
            guard hasSyncedTiming else { return }
            let lines = displayLines
            let pos = Int64(time * 1000) + Int64(lyrics.effectiveOffsetMs)
            let nextActive = activeLyricRows(in: lines, at: pos)
            let nextScroll = activeLyricRows(in: lines, at: pos + 350).first ?? nextActive.first
            if nextActive != activeRows { activeRows = nextActive }
            if nextScroll != scrollTarget { scrollTarget = nextScroll }
        }
        .onChange(of: lyrics.lines.count) { _ in
            let lines = displayLines
            let pos = Int64(player.currentTime * 1000) + Int64(lyrics.effectiveOffsetMs)
            activeRows = activeLyricRows(in: lines, at: pos)
            scrollTarget = activeLyricRows(in: lines, at: pos + 350).first ?? activeRows.first
            lastScrolledLineId = nil
        }
        .sheet(isPresented: $showProviders) {
            LyricsProviderSheet(lyrics: lyrics, preferences: preferences)
        }
        .sheet(isPresented: $showOffset) {
            LyricsOffsetSheet(lyrics: lyrics, preferences: preferences)
        }
        .sheet(isPresented: $showSourcesSettings) {
            LyricsSourcesSettingsSheet(preferences: preferences)
        }
        .sheet(isPresented: $showFileImporter) {
            LyricsFilePicker { url in
                lyrics.importLyricsFile(url: url)
            }
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        if lyrics.isLoading && lyrics.lines.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                    .tint(palette.onBackground)
                Text("Buscando letras sincronizadas...")
                    .audenFont(.bodyMedium)
                    .foregroundStyle(palette.onBackgroundVariant)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if lyrics.lines.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "quote.bubble")
                    .font(.system(size: 38))
                    .foregroundStyle(palette.onBackgroundVariant.opacity(0.75))
                Text(lyrics.statusError ?? "Sin letras disponibles")
                    .audenFont(.titleMedium)
                    .foregroundStyle(palette.onBackground)
                    .multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    Button("Elegir proveedor") {
                        showProviders = true
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.accent)

                    Button("Cargar .lrc/.ttml") {
                        showFileImporter = true
                    }
                    .buttonStyle(.bordered)
                    .tint(palette.onBackground)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if hasSyncedTiming {
            let lines = displayLines
            let focusIndex = activeRows.first

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        Color.clear.frame(height: 20)
                        ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                            let isActive = activeRows.contains(idx)
                            let isPast = focusIndex.map { idx < $0 } ?? false
                            let distance = focusIndex.map { abs(idx - $0) } ?? 0

                            syncedLineRow(
                                line: line,
                                allLines: lines,
                                isActive: isActive,
                                isPast: isPast,
                                distance: distance
                            )
                            .id(idx)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                AudenHaptics.light()
                                userPausedAutoScroll = false
                                let targetMs = max(Int64(0), line.timeMs - Int64(lyrics.effectiveOffsetMs))
                                player.seek(to: Double(targetMs) / 1000.0)
                            }
                        }
                        Color.clear.frame(height: 140)
                    }
                    .padding(.horizontal, 2)
                }
                .simultaneousGesture(
                    DragGesture().onChanged { _ in
                        if !userPausedAutoScroll {
                            userPausedAutoScroll = true
                        }
                    }
                )
                .onChange(of: scrollTarget) { target in
                    guard let target, !userPausedAutoScroll, lastScrolledLineId != target else { return }
                    lastScrolledLineId = target
                    withAnimation(reduceMotion ? nil : .timingCurve(0.41, 0, 0.12, 0.99, duration: 0.42)) {
                        proxy.scrollTo(target, anchor: UnitPoint(x: 0.5, y: 0.30))
                    }
                }
                .onAppear {
                    let lines = displayLines
                    let pos = player.livePositionMs() + Int64(lyrics.effectiveOffsetMs)
                    activeRows = activeLyricRows(in: lines, at: pos)
                    let initial = activeLyricRows(in: lines, at: pos + 350).first ?? activeRows.first
                    scrollTarget = initial
                    if let initial {
                        proxy.scrollTo(initial, anchor: UnitPoint(x: 0.5, y: 0.30))
                    }
                }
            }
        } else {
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { _, line in
                        if line.isGap {
                            Color.clear.frame(height: 10)
                        } else if isGeniusSectionHeader(line.text) {
                            Text(line.text)
                                .audenFont(.labelMedium).fontWeight(.bold)
                                .foregroundStyle(palette.accent)
                                .padding(.top, 8)
                        } else {
                            Text(line.text)
                                .font(.system(size: 30, weight: .bold))
                                .lineSpacing(3)
                                .foregroundStyle(palette.onBackground.opacity(0.92))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.vertical, 16)
                .padding(.horizontal, 8)
            }
        }
    }

    private static let falloffAlphaPhone: [Double] = [1.0, 0.74, 0.60, 0.48, 0.40, 0.34]
    private static let falloffBlur: [CGFloat] = [0.0, 3.0, 4.8, 7.0, 9.5]

    @ViewBuilder
    private func syncedLineRow(
        line: LyricLine,
        allLines: [LyricLine],
        isActive: Bool,
        isPast: Bool,
        distance: Int
    ) -> some View {
        let isRight = line.alignment == .end
        let hAlign: HorizontalAlignment = isRight ? .trailing : .leading
        let frameAlign: Alignment = isRight ? .trailing : .leading
        let lyricAnim: Animation? = reduceMotion ? nil : .timingCurve(0.41, 0, 0.12, 0.99, duration: 0.40)

        if line.isGap {
            if isActive {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !player.isPlaying)) { _ in
                    let pos = player.livePositionMs() + Int64(lyrics.effectiveOffsetMs)
                    let nextIdx = (allLines.firstIndex(where: { $0.id == line.id }) ?? 0) + 1
                    let endMs = nextIdx < allLines.count ? allLines[nextIdx].timeMs : (line.timeMs + 4_000)
                    let progress = Float(max(0, pos - line.timeMs)) / Float(max(1, endMs - line.timeMs))
                    InstrumentalDotsView(progress: progress, color: palette.onBackground)
                        .frame(maxWidth: .infinity, alignment: frameAlign)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 8)
                }
            } else {
                Color.clear.frame(height: 6)
            }
        } else {
            let rowAlpha: Double = userPausedAutoScroll
                ? (isActive ? 1.0 : 0.80)
                : Self.falloffAlphaPhone[min(distance, Self.falloffAlphaPhone.count - 1)]
            let rowBlur: CGFloat = (reduceMotion || userPausedAutoScroll || isActive)
                ? 0
                : Self.falloffBlur[min(distance, Self.falloffBlur.count - 1)]
            let rowScale: CGFloat = isActive ? 1.0 : 0.98

            Group {
                if isActive && (line.isWordSynced || line.background?.isWordSynced == true) {
                    TimelineView(.animation(paused: !player.isPlaying)) { _ in
                        let livePos = player.livePositionMs() + Int64(lyrics.effectiveOffsetMs)
                        rowBody(
                            line: line,
                            positionMs: livePos,
                            isActive: true,
                            isPast: isPast,
                            hAlign: hAlign,
                            isRight: isRight
                        )
                    }
                } else {
                    rowBody(
                        line: line,
                        positionMs: isPast ? Int64.max : 0,
                        isActive: isActive,
                        isPast: isPast,
                        hAlign: hAlign,
                        isRight: isRight
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: frameAlign)
            .opacity(rowAlpha)
            .scaleEffect(rowScale, anchor: isRight ? .trailing : .leading)
            .blur(radius: rowBlur)
            .animation(lyricAnim, value: isActive)
            .animation(lyricAnim, value: distance)
        }
    }

    @ViewBuilder
    private func rowBody(
        line: LyricLine,
        positionMs: Int64,
        isActive: Bool,
        isPast: Bool,
        hAlign: HorizontalAlignment,
        isRight: Bool
    ) -> some View {
        VStack(alignment: hAlign, spacing: 6) {
            if line.isWordSynced {
                WordSyncedLineView(
                    line: line,
                    positionMs: positionMs,
                    textColor: palette.onBackground,
                    accentGlow: palette.accent,
                    alignment: hAlign,
                    fontSize: 33,
                    isActive: isActive,
                    isPast: isPast,
                    reduceMotion: reduceMotion
                )
            } else {
                let litAlpha: Double = (isActive || isPast) ? 1.0 : 0.45
                Text(line.text)
                    .font(.system(size: 33, weight: .bold))
                    .lineSpacing(4)
                    .foregroundStyle(palette.onBackground.opacity(litAlpha))
                    .multilineTextAlignment(isRight ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            }

            if let bg = line.background {
                if bg.isWordSynced {
                    WordSyncedLineView(
                        line: bg,
                        positionMs: positionMs,
                        textColor: palette.onBackground.opacity(0.76),
                        accentGlow: palette.accent,
                        alignment: hAlign,
                        fontSize: 22,
                        isActive: isActive,
                        isPast: isPast,
                        reduceMotion: reduceMotion
                    )
                } else {
                    Text(bg.text)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(palette.onBackground.opacity((isActive || isPast) ? 0.72 : 0.42))
                        .multilineTextAlignment(isRight ? .trailing : .leading)
                        .padding(.horizontal, 8)
                }
            }
        }
    }

    /// Ported from `LyricFocus.kt`: keeps every unfinished vocal visible, including overlaps.
    private func activeLyricRows(in lines: [LyricLine], at positionMs: Int64) -> [Int] {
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

    private var controlsBar: some View {
        AudenGlassContainer(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    AudenHaptics.light()
                    showProviders = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "text.bubble")
                        Text(lyrics.currentSource?.label ?? "Proveedor")
                            .lineLimit(1)
                    }
                    .audenFont(.labelMedium)
                    .foregroundStyle(palette.onBackground)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .audenGlass(in: Capsule(), interactive: true, solidFill: palette.elevated)
                }
                .buttonStyle(.plain)

                Button {
                    AudenHaptics.light()
                    showOffset = true
                } label: {
                    let sec = Double(lyrics.effectiveOffsetMs) / 1000.0
                    let label = lyrics.effectiveOffsetMs == 0 ? "Sincronía" : String(format: "%+.1fs", sec)
                    Label(label, systemImage: "timer")
                        .audenFont(.labelMedium).monospacedDigit()
                        .foregroundStyle(lyrics.effectiveOffsetMs != 0 ? palette.accent : palette.onBackground)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .audenGlass(
                            in: Capsule(),
                            interactive: true,
                            tint: lyrics.effectiveOffsetMs != 0 ? palette.accent.opacity(0.25) : nil,
                            solidFill: palette.elevated
                        )
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    AudenHaptics.light()
                    showFileImporter = true
                } label: {
                    Image(systemName: "doc.badge.plus")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.onBackground)
                        .frame(width: 36, height: 36)
                        .audenGlass(in: Circle(), interactive: true, solidFill: palette.elevated)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Importar archivo .lrc o .ttml")

                Button {
                    AudenHaptics.light()
                    showSourcesSettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.onBackground)
                        .frame(width: 36, height: 36)
                        .audenGlass(in: Circle(), interactive: true, solidFill: palette.elevated)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Configurar fuentes de letras")
            }
        }
    }
}

// MARK: - Word-by-word Animated Line (Feathered Sweep + Glow Room)

private struct WordSyncedLineView: View {
    let line: LyricLine
    let positionMs: Int64
    let textColor: Color
    let accentGlow: Color
    let alignment: HorizontalAlignment
    let fontSize: CGFloat
    let isActive: Bool
    let isPast: Bool
    let reduceMotion: Bool

    var body: some View {
        FlowLyricLayout(
            horizontalAlignment: alignment,
            horizontalSpacing: (fontSize * 0.25).rounded(),
            verticalSpacing: (fontSize * 0.14).rounded()
        ) {
            ForEach(Array(line.words.enumerated()), id: \.offset) { idx, word in
                let progress: CGFloat = isPast && !isActive
                    ? 1.0
                    : CGFloat(line.wordProgress(index: idx, positionMs: positionMs))
                let lift: CGFloat = (!isActive || reduceMotion)
                    ? 0
                    : CGFloat(line.wordLift(index: idx, positionMs: positionMs))
                let isActiveWord = isActive && progress > 0 && progress < 1
                let isHeld = isActiveWord && (word.endMs - word.startMs) >= 950

                wordView(word: word, progress: progress, lift: lift, isHeld: isHeld)
            }
        }
        // GLOW_ROOM + lift headroom so shadows and lifted glyphs never clip at row edges
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func wordView(word: LyricWord, progress: CGFloat, lift: CGFloat, isHeld: Bool) -> some View {
        let baseText = Text(word.text)
            .font(.system(size: fontSize, weight: .bold))

        baseText
            .foregroundStyle(textColor.opacity(0.45))
            .overlay {
                if progress >= 0.999 {
                    baseText
                        .foregroundStyle(textColor)
                        .shadow(
                            color: isHeld ? accentGlow.opacity(0.62) : .clear,
                            radius: isHeld ? 6 : 0
                        )
                } else if progress > 0.001 {
                    let featherRatio: CGFloat = isActive ? 0.28 : 0.0
                    let head = progress * (1.0 + featherRatio)
                    baseText
                        .foregroundStyle(textColor)
                        .shadow(
                            color: isHeld ? accentGlow.opacity(0.62) : .clear,
                            radius: isHeld ? 6 : 0
                        )
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .white, location: max(0, head - featherRatio)),
                                    .init(color: .clear, location: min(1, head))
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                }
            }
            .offset(y: reduceMotion ? 0 : -lift * 2.2)
            .scaleEffect(reduceMotion ? 1.0 : (1.0 + lift * (isHeld ? 0.05 : 0.025)))
    }
}

// MARK: - Instrumental Break Indicator

private struct InstrumentalDotsView: View {
    let progress: Float
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<3, id: \.self) { idx in
                let phase = max(0, min(1, (progress * 3) - Float(idx) * 0.45))
                let pulse = 0.35 + 0.65 * sin(Double(phase) * .pi)
                Circle()
                    .fill(color.opacity(pulse))
                    .frame(width: 10, height: 10)
                    .scaleEffect(0.85 + CGFloat(pulse) * 0.35)
            }
        }
    }
}

// MARK: - Provider Chooser Sheet

public struct LyricsProviderSheet: View {
    @ObservedObject var lyrics: ActiveLyricsController
    @ObservedObject var preferences: LyricsPreferences
    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        NavigationStack {
            List {
                ForEach(LyricsSource.ordered(preferences.sourceOrder)) { source in
                    let state = lyrics.providerStates[source] ?? .notFetched
                    let isCurrent = lyrics.currentSource == source
                    let isStored = lyrics.storedProviders.contains(source)
                    let isDownloading = lyrics.downloadingProviders.contains(source)

                    HStack(spacing: 12) {
                        Button {
                            AudenHaptics.selection()
                            lyrics.selectProvider(source)
                            if state == .found { dismiss() }
                        } label: {
                            HStack(spacing: 12) {
                                stateBadge(state: state, isCurrent: isCurrent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(source.label)
                                        .audenFont(.titleMedium)
                                        .foregroundStyle(.primary)
                                    Text(source.detail)
                                        .audenFont(.labelSmall)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)

                        if isDownloading {
                            ProgressView()
                                .frame(width: 28, height: 28)
                        } else if isStored {
                            Button(role: .destructive) {
                                AudenHaptics.light()
                                lyrics.removeStoredProvider(source)
                            } label: {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                    .font(.title3)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Eliminar letra guardada de \(source.label)")
                        } else {
                            Button {
                                AudenHaptics.light()
                                lyrics.downloadProvider(source)
                            } label: {
                                Image(systemName: "arrow.down.circle")
                                    .foregroundStyle(.secondary)
                                    .font(.title3)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Guardar letra de \(source.label)")
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Proveedor de letras")
            .navigationBarTitleDisplayMode(.inline)
            .audenSoftScrollEdge()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Recargar") {
                        lyrics.refresh(forceNetwork: true)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Listo") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func stateBadge(state: LyricsProviderState, isCurrent: Bool) -> some View {
        if isCurrent {
            Image(systemName: "checkmark")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.tint)
                .frame(width: 24)
        } else {
            switch state {
            case .fetching:
                ProgressView()
                    .frame(width: 24)
            case .found:
                Image(systemName: "waveform")
                    .font(.system(size: 14))
                    .foregroundStyle(.green)
                    .frame(width: 24)
            case .notFound:
                Image(systemName: "xmark")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary.opacity(0.6))
                    .frame(width: 24)
            case .notFetched:
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
            }
        }
    }
}

// MARK: - Offset Sheet

public struct LyricsOffsetSheet: View {
    @ObservedObject var lyrics: ActiveLyricsController
    @ObservedObject var preferences: LyricsPreferences
    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 14) {
                        let offsetSec = Double(lyrics.effectiveOffsetMs) / 1000.0
                        Text(String(format: "%+.1f s (%d ms)", offsetSec, lyrics.effectiveOffsetMs))
                            .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                            .frame(maxWidth: .infinity)

                        HStack(spacing: 10) {
                            stepButton(delta: -500, label: "-0.5s")
                            stepButton(delta: -100, label: "-0.1s")
                            Button("0") { lyrics.setOffset(0) }
                                .buttonStyle(.bordered)
                            stepButton(delta: 100, label: "+0.1s")
                            stepButton(delta: 500, label: "+0.5s")
                        }
                        .frame(maxWidth: .infinity)

                        Slider(
                            value: Binding(
                                get: { Double(lyrics.effectiveOffsetMs) },
                                set: { lyrics.setOffset(Int(($0 / 100.0).rounded() * 100)) }
                            ),
                            in: -5000...5000,
                            step: 100
                        )
                    }
                    .padding(.vertical, 6)
                } header: {
                    Text("Desfase de tiempo")
                } footer: {
                    Text("Usa valores positivos si la letra aparece tarde, o negativos si se adelanta.")
                }

                Section {
                    Toggle(
                        "Solo para esta canción",
                        isOn: Binding(
                            get: { lyrics.isPerSongMode },
                            set: { lyrics.setPerSongOffsetMode($0) }
                        )
                    )
                } footer: {
                    Text("Si se desactiva, el desfase se aplica globalmente a toda tu biblioteca.")
                }
            }
            .navigationTitle("Sincronización de letras")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Listo") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func stepButton(delta: Int, label: String) -> some View {
        Button(label) {
            lyrics.setOffset(max(-10_000, min(10_000, lyrics.effectiveOffsetMs + delta)))
        }
        .buttonStyle(.bordered)
        .audenFont(.labelMedium).monospacedDigit()
    }
}

// MARK: - Sources Priority & Preferences Sheet

public struct LyricsSourcesSettingsSheet: View {
    @ObservedObject var preferences: LyricsPreferences
    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Priorizar sincronización por palabra", isOn: $preferences.prioritizeSyllableSync)
                } footer: {
                    Text("Espera a proveedores con sílabas/palabras en vez de aceptar primero una letra línea por línea.")
                }

                Section {
                    ForEach(preferences.sourceOrder) { source in
                        HStack(spacing: 12) {
                            Button {
                                preferences.toggleSource(source)
                            } label: {
                                Image(systemName: preferences.enabledSources.contains(source) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(preferences.enabledSources.contains(source) ? Color.accentColor : Color.secondary)
                                    .font(.title3)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(
                                preferences.enabledSources.contains(source)
                                    ? "Desactivar fuente \(source.label)"
                                    : "Activar fuente \(source.label)"
                            )

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(source.label)
                                        .audenFont(.titleMedium)
                                    if source.wordSynced {
                                        Text("Palabra")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.accentColor.opacity(0.18), in: Capsule())
                                    }
                                }
                                Text(source.detail)
                                    .audenFont(.labelSmall)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onMove { indices, destination in
                        preferences.moveSources(from: indices, to: destination)
                    }
                } header: {
                    Text("Fuentes y prioridad")
                } footer: {
                    Text("Arrastra para reordenar la prioridad. Toca el círculo para activar o desactivar.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Fuentes de letras")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Listo") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Batch Progress Banner

public struct LyricsBatchProgressBanner: View {
    @ObservedObject var batch: LyricsBatchManager

    @MainActor
    public init(batch: LyricsBatchManager? = nil) {
        self.batch = batch ?? LyricsBatchManager.shared
    }

    public var body: some View {
        if batch.isRunning {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "text.quote")
                    Text("Buscando letras: \(batch.batchTitle)")
                        .audenFont(.labelMedium).fontWeight(.semibold)
                        .lineLimit(1)
                    Spacer()
                    Text("\(batch.completedCount)/\(batch.totalCount) · \(batch.foundCount) enc.")
                        .audenFont(.labelSmall).monospacedDigit()
                        .foregroundStyle(.secondary)
                    Button("Cancelar") {
                        batch.cancel()
                    }
                    .audenFont(.labelSmall)
                    .accessibilityLabel("Cancelar búsqueda de letras en lote")
                }
                ProgressView(value: Double(batch.completedCount), total: Double(max(1, batch.totalCount)))
            }
            .padding(12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16)
        }
    }
}

// MARK: - .lrc / .ttml Document Picker

public struct LyricsFilePicker: UIViewControllerRepresentable {
    public let onPick: (URL) -> Void

    public init(onPick: @escaping (URL) -> Void) {
        self.onPick = onPick
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    public func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        var types: [UTType] = [.plainText, .text, .xml]
        if let lrcType = UTType(filenameExtension: "lrc") { types.append(lrcType) }
        if let ttmlType = UTType(filenameExtension: "ttml") { types.append(ttmlType) }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    public func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    public final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }

        public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first {
                onPick(first)
            }
        }
    }
}
