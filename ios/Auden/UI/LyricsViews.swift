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

    private var hasSyncedTiming: Bool {
        lyrics.lines.contains { $0.timeMs > 0 }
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
            TimelineView(.animation(minimumInterval: 1.0 / 45.0, paused: !player.isPlaying)) { _ in
                let positionMs = Int64(player.currentTime * 1000) + Int64(lyrics.effectiveOffsetMs)
                let activeIndex = activeLineIndex(at: positionMs)

                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 20) {
                            Color.clear.frame(height: 28)
                            ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { idx, line in
                                let isActive = idx == activeIndex
                                let isPast = activeIndex.map { idx < $0 } ?? false
                                let distance = activeIndex.map { abs(idx - $0) } ?? 0

                                syncedLineRow(
                                    line: line,
                                    positionMs: positionMs,
                                    isActive: isActive,
                                    isPast: isPast,
                                    distance: distance
                                )
                                .id(idx)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    userPausedAutoScroll = false
                                    let targetMs = max(Int64(0), line.timeMs - Int64(lyrics.effectiveOffsetMs))
                                    player.seek(to: Double(targetMs) / 1000.0)
                                }
                            }
                            Color.clear.frame(height: 110)
                        }
                        .padding(.horizontal, 6)
                    }
                    .simultaneousGesture(
                        DragGesture().onChanged { _ in
                            if !userPausedAutoScroll {
                                userPausedAutoScroll = true
                            }
                        }
                    )
                    .onChange(of: activeIndex) { target in
                        guard let target, !userPausedAutoScroll, lastScrolledLineId != target else { return }
                        lastScrolledLineId = target
                        withAnimation(reduceMotion ? nil : .audenLyric) {
                            proxy.scrollTo(target, anchor: .center)
                        }
                    }
                    .onAppear {
                        if let activeIndex {
                            proxy.scrollTo(activeIndex, anchor: .center)
                        }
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

    @ViewBuilder
    private func syncedLineRow(
        line: LyricLine,
        positionMs: Int64,
        isActive: Bool,
        isPast: Bool,
        distance: Int
    ) -> some View {
        let isRight = line.alignment == .end
        let hAlign: HorizontalAlignment = isRight ? .trailing : .leading
        let frameAlign: Alignment = isRight ? .trailing : .leading

        if line.isGap {
            if isActive {
                let nextIdx = (lyrics.lines.firstIndex(where: { $0.id == line.id }) ?? 0) + 1
                let endMs = nextIdx < lyrics.lines.count ? lyrics.lines[nextIdx].timeMs : (line.timeMs + 4_000)
                let progress = Float(max(0, positionMs - line.timeMs)) / Float(max(1, endMs - line.timeMs))
                InstrumentalDotsView(progress: progress, color: palette.onBackground)
                    .frame(maxWidth: .infinity, alignment: frameAlign)
                    .padding(.vertical, 8)
            } else {
                Color.clear.frame(height: 6)
            }
        } else if isActive && line.isWordSynced {
            VStack(alignment: hAlign, spacing: 6) {
                WordSyncedLineView(
                    line: line,
                    positionMs: positionMs,
                    textColor: palette.onBackground,
                    accentGlow: palette.accent,
                    alignment: hAlign,
                    fontSize: 34,
                    reduceMotion: reduceMotion
                )

                if let bg = line.background {
                    if bg.isWordSynced {
                        WordSyncedLineView(
                            line: bg,
                            positionMs: positionMs,
                            textColor: palette.onBackground.opacity(0.84),
                            accentGlow: palette.accent,
                            alignment: hAlign,
                            fontSize: 23,
                            reduceMotion: reduceMotion
                        )
                    } else {
                        Text(bg.text)
                            .font(.system(size: 23, weight: .medium))
                            .foregroundStyle(palette.onBackground.opacity(0.76))
                            .multilineTextAlignment(isRight ? .trailing : .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: frameAlign)
            .padding(.vertical, 2)
        } else {
            let blurRadius: CGFloat = reduceMotion ? 0 : (isActive ? 0 : min(2.4, CGFloat(max(0, distance - 1)) * 0.6))
            let opacity: Double = isActive ? 1.0 : 0.45
            let scale: CGFloat = isActive ? 1.0 : 0.98

            VStack(alignment: hAlign, spacing: 4) {
                Text(line.text)
                    .font(.system(size: 34, weight: .bold))
                    .lineSpacing(3)
                    .foregroundStyle(palette.onBackground.opacity(opacity))
                    .multilineTextAlignment(isRight ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)

                if let bg = line.background {
                    Text(bg.text)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(palette.onBackground.opacity(opacity * 0.85))
                        .multilineTextAlignment(isRight ? .trailing : .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: frameAlign)
            .scaleEffect(scale, anchor: isRight ? .trailing : .leading)
            .blur(radius: blurRadius)
            .animation(reduceMotion ? nil : .audenLyric, value: isActive)
        }
    }

    private func activeLineIndex(at positionMs: Int64) -> Int? {
        let leadPos = positionMs + 160
        var active: Int?
        for (idx, line) in lyrics.lines.enumerated() {
            if line.timeMs <= leadPos {
                active = idx
            } else {
                break
            }
        }
        return active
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

// MARK: - Word-by-word Animated Line

private struct WordSyncedLineView: View {
    let line: LyricLine
    let positionMs: Int64
    let textColor: Color
    let accentGlow: Color
    let alignment: HorizontalAlignment
    let fontSize: CGFloat
    let reduceMotion: Bool

    var body: some View {
        FlowLyricLayout(horizontalAlignment: alignment, horizontalSpacing: 6, verticalSpacing: 4) {
            ForEach(Array(line.words.enumerated()), id: \.offset) { idx, word in
                let progress = CGFloat(line.wordProgress(index: idx, positionMs: positionMs))
                let lift = CGFloat(line.wordLift(index: idx, positionMs: positionMs))
                let isActiveWord = progress > 0 && progress < 1
                let isHeld = isActiveWord && (word.endMs - word.startMs) >= 950

                wordView(word: word, progress: progress, lift: lift, isHeld: isHeld)
            }
        }
    }

    @ViewBuilder
    private func wordView(word: LyricWord, progress: CGFloat, lift: CGFloat, isHeld: Bool) -> some View {
        let baseText = Text(word.text)
            .font(.system(size: fontSize, weight: .bold))

        baseText
            .foregroundStyle(textColor.opacity(0.45))
            .overlay(alignment: .leading) {
                baseText
                    .foregroundStyle(textColor)
                    .shadow(
                        color: isHeld ? accentGlow.opacity(0.62) : .white.opacity(lift > 0.15 ? 0.35 : 0),
                        radius: isHeld ? 6 : 3
                    )
                    .mask(alignment: .leading) {
                        GeometryReader { geo in
                            Rectangle()
                                .frame(width: geo.size.width * min(1, max(0, progress)))
                        }
                    }
            }
            .offset(y: reduceMotion ? 0 : -lift * 2.0)
            .scaleEffect(reduceMotion ? 1.0 : (1.0 + lift * (isHeld ? 0.065 : 0.032)))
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
