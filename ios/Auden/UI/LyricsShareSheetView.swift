// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import SwiftUI
import UIKit

/// Apple Music iOS 26 lyrics selection & share sheet (`IMG_1378`) ported conceptually from `LyricsShare.kt` & `LyricsShareCard.kt`.
public struct LyricsShareSheetView: View {
    public let song: Song
    public let lines: [LyricLine]
    public let initialLineIndex: Int?
    public let palette: ArtworkPalette
    public let artworkImage: UIImage?
    public let blurredImage: UIImage?

    @Environment(\.dismiss) private var dismiss

    @State private var selectedIndices: Set<Int>
    @State private var shareActivityItems: [Any] = []
    @State private var showActivitySheet = false

    private static let maxShareChars = 250

    private var singableIndices: [Int] {
        lines.indices.filter { idx in
            let t = lines[idx].text.trimmingCharacters(in: .whitespacesAndNewlines)
            return !lines[idx].isGap && !t.isEmpty && !isGeniusSectionHeader(t)
        }
    }

    public init(
        song: Song,
        lines: [LyricLine],
        initialLineIndex: Int? = nil,
        palette: ArtworkPalette = .fallback(isDark: true, accent: .white),
        artworkImage: UIImage? = nil,
        blurredImage: UIImage? = nil
    ) {
        self.song = song
        self.lines = lines
        self.initialLineIndex = initialLineIndex
        self.palette = palette
        self.artworkImage = artworkImage
        self.blurredImage = blurredImage

        var initialSet = Set<Int>()
        if let initialLineIndex,
           lines.indices.contains(initialLineIndex),
           !lines[initialLineIndex].isGap,
           lines[initialLineIndex].text.count <= Self.maxShareChars {
            initialSet.insert(initialLineIndex)
        } else if let first = lines.indices.first(where: { !lines[$0].isGap && !lines[$0].text.isEmpty }) {
            initialSet.insert(first)
        }
        _selectedIndices = State(initialValue: initialSet)
    }

    private var orderedSelection: [Int] {
        selectedIndices.sorted()
    }

    private var totalSelectedChars: Int {
        let joined = orderedSelection.compactMap { idx -> String? in
            guard lines.indices.contains(idx) else { return nil }
            return lines[idx].text.trimmingCharacters(in: .whitespacesAndNewlines)
        }.joined(separator: "\n")
        return joined.count
    }

    private var selectedLinesCountLabel: String {
        let count = orderedSelection.count
        return count == 1 ? "1 línea seleccionada" : "\(count) líneas seleccionadas"
    }

    public var body: some View {
        ZStack {
            FullCoverBlurredBackdrop(
                image: artworkImage,
                blurredImage: blurredImage,
                appleMusicImage: nil,
                palette: palette,
                seed: nil,
                topBandLuminance: nil,
                isDark: true,
                reduceAnimation: true,
                isPlaying: false,
                style: .appleMusic
            )
            .overlay(Color.black.opacity(0.32))
            .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 14)

                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 10) {
                            ForEach(Array(singableIndices.enumerated()), id: \.element) { order, idx in
                                let line = lines[idx]
                                let selected = selectedIndices.contains(idx)
                                lyricSelectableRow(index: idx, line: line, isSelected: selected)
                                    .audenStaggeredAppear(index: order, offsetY: 10)
                                    .id(idx)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 16)
                    }
                    .onAppear {
                        if let initialLineIndex {
                            proxy.scrollTo(initialLineIndex, anchor: .center)
                        }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    bottomActionBar
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showActivitySheet) {
            LyricsActivityShareSheet(items: shareActivityItems)
                .audenSheetStyle()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            artworkThumbnail(size: 46)

            VStack(alignment: .leading, spacing: 2) {
                if #available(iOS 17, *) {
                    Text(selectedLinesCountLabel)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                    Text("\(totalSelectedChars) de \(Self.maxShareChars) caracteres")
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(totalSelectedChars >= Self.maxShareChars ? .orange : .white.opacity(0.66))
                        .contentTransition(.numericText())
                } else {
                    Text(selectedLinesCountLabel)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                    Text("\(totalSelectedChars) de \(Self.maxShareChars) caracteres")
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(totalSelectedChars >= Self.maxShareChars ? .orange : .white.opacity(0.66))
                }
            }

            Spacer()

            Button {
                AudenHaptics.light()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 38, height: 38)
                    .audenGlass(in: Circle(), interactive: true, solidFill: Color.white.opacity(0.18))
            }
            .buttonStyle(AudenIconBounceButtonStyle())
            .accessibilityLabel("Cerrar")
        }
    }

    @ViewBuilder
    private func lyricSelectableRow(index: Int, line: LyricLine, isSelected: Bool) -> some View {
        let canAdd = isSelected || wouldFitWithinLimit(adding: index)

        Button {
            AudenHaptics.light()
            toggleSelection(index: index)
        } label: {
            Text(line.text)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(isSelected ? Color.white : Color.white.opacity(canAdd ? 0.56 : 0.28))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(isSelected ? Color.white.opacity(0.24) : Color.white.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(isSelected ? Color.white.opacity(0.38) : Color.white.opacity(0.08), lineWidth: 1)
                )
        }
        .buttonStyle(AudenCardPressStyle())
        .scaleEffect(isSelected ? 1.015 : 1.0)
        .disabled(!canAdd && !isSelected)
        .animation(.audenBouncySpring, value: isSelected)
    }

    private var bottomActionBar: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [.clear, .black.opacity(0.65)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 16)

            HStack(spacing: 12) {
                Button {
                    AudenHaptics.medium()
                    shareSelectedCard()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 16, weight: .semibold))
                        Text("Compartir letra")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(Color.white.opacity(selectedIndices.isEmpty ? 0.4 : 0.96), in: Capsule())
                }
                .buttonStyle(AudenCardPressStyle())
                .disabled(selectedIndices.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .background(Color.black.opacity(0.65))
        }
    }

    @ViewBuilder
    private func artworkThumbnail(size: CGFloat) -> some View {
        Group {
            if let img = artworkImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else if let urlStr = song.artworkAt(300) ?? song.thumbnailUrl,
                      let url = URL(string: urlStr) {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        Rectangle()
                            .fill(palette.elevated)
                            .overlay(Image(systemName: "music.note").foregroundStyle(.white.opacity(0.6)))
                    }
                }
            } else {
                Rectangle()
                    .fill(palette.elevated)
                    .overlay(Image(systemName: "music.note").foregroundStyle(.white.opacity(0.6)))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func wouldFitWithinLimit(adding index: Int) -> Bool {
        var next = selectedIndices
        next.insert(index)
        let text = next.sorted().compactMap { idx -> String? in
            guard lines.indices.contains(idx) else { return nil }
            return lines[idx].text.trimmingCharacters(in: .whitespacesAndNewlines)
        }.joined(separator: "\n")
        return text.count <= Self.maxShareChars
    }

    private func toggleSelection(index: Int) {
        if selectedIndices.contains(index) {
            selectedIndices.remove(index)
        } else if wouldFitWithinLimit(adding: index) {
            selectedIndices.insert(index)
        }
    }

    @MainActor
    private func shareSelectedCard() {
        let chosenLines = orderedSelection.compactMap { idx -> String? in
            guard lines.indices.contains(idx) else { return nil }
            return lines[idx].text
        }
        guard !chosenLines.isEmpty else { return }

        let cardView = LyricShareCardRenderView(
            song: song,
            lines: chosenLines,
            artworkImage: artworkImage,
            palette: palette
        )
        let renderer = ImageRenderer(content: cardView)
        renderer.scale = 3.0

        let plainText = chosenLines.joined(separator: "\n") + "\n— \(song.title) · \(song.artist)"
        if let rendered = renderer.uiImage {
            shareActivityItems = [rendered, plainText]
        } else {
            shareActivityItems = [plainText]
        }
        showActivitySheet = true
    }
}

private struct LyricShareCardRenderView: View {
    let song: Song
    let lines: [String]
    let artworkImage: UIImage?
    let palette: ArtworkPalette

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [palette.background.opacity(0.95), palette.elevated, .black],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            if let artworkImage {
                Image(uiImage: artworkImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 360, height: 460)
                    .blur(radius: 42)
                    .opacity(0.45)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    if let artworkImage {
                        Image(uiImage: artworkImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(song.artist)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1)
                    }
                    Spacer()
                }

                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, text in
                        Text(text)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.white)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)

                HStack {
                    Image(systemName: "waveform")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Auden")
                        .font(.system(size: 13, weight: .bold))
                }
                .foregroundStyle(.white.opacity(0.68))
            }
            .padding(24)
        }
        .frame(width: 360)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

private struct LyricsActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
