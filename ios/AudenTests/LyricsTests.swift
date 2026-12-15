// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import XCTest
@testable import Auden

final class LyricsTests: XCTestCase {

    // MARK: - TTML Parsing

    func testTtmlSyllablesBackgroundAndDuetAlignment() {
        let ttml = """
        <?xml version="1.0" encoding="utf-8"?>
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">
          <head>
            <metadata>
              <ttm:agent xml:id="v1" type="person"/>
              <ttm:agent xml:id="v2" type="person"/>
            </metadata>
          </head>
          <body>
            <div>
              <p begin="27.395" end="29.000" ttm:agent="v1">
                <span begin="27.395" end="27.550">I </span>
                <span begin="27.550" end="27.800">e</span><span begin="27.800" end="28.200">nough</span>
                <span ttm:role="x-bg"><span begin="28.300" end="28.900">(ooh)</span></span>
                <span ttm:role="x-translation" begin="27.395" end="28.200">yo suficiente</span>
              </p>
              <p begin="30.000" end="31.500" ttm:agent="v2">
                <span begin="30.000" end="31.000">Answer</span>
              </p>
            </div>
          </body>
        </tt>
        """
        let lines = TtmlParser.parse(ttml)
        XCTAssertEqual(lines.count, 3) // intro gap >= 4000ms + 2 lines
        XCTAssertTrue(lines[0].isGap)

        let first = lines[1]
        XCTAssertEqual(first.text, "I enough")
        XCTAssertEqual(first.alignment, .start)
        XCTAssertEqual(first.words.count, 2)
        XCTAssertEqual(first.words[1].text, "enough")
        XCTAssertEqual(first.words[1].syllables.count, 2)
        XCTAssertEqual(first.background?.text, "(ooh)")

        let second = lines[2]
        XCTAssertEqual(second.text, "Answer")
        XCTAssertEqual(second.alignment, .end)
    }

    // MARK: - LRC & Enhanced A2 Roundtrip

    func testEnhancedLrcAndHtmlEntityDecode() {
        let raw = """
        [00:10.00]<00:10.00>It&#x27;s <00:10.50>al<00:10.75>right <00:11.20>
        [00:18.00]<00:18.00>Later
        """
        let lines = EnhancedLrcParser.parse(raw)
        XCTAssertFalse(lines.isEmpty)
        let firstSung = lines.first { !$0.isGap }
        XCTAssertEqual(firstSung?.text, "It's alright")
        XCTAssertEqual(firstSung?.words.count, 2)
        XCTAssertEqual(firstSung?.words[1].syllables.count, 2)
        XCTAssertTrue(lines.contains { $0.isGap && $0.timeMs > 0 })
    }

    func testRtlAlignmentRoundtripThroughEnhancedLrc() {
        let word1 = LyricWord(startMs: 5000, endMs: 5500, text: "Hello")
        let word2 = LyricWord(startMs: 5500, endMs: 6200, text: "world")
        let line = LyricLine(timeMs: 5000, text: "Hello world", words: [word1, word2], alignment: .end)

        let encoded = LyricsSerializer.toEnhancedLrc([line])
        XCTAssertTrue(encoded.contains("<R>"))

        let decoded = LrcParser.parse(encoded)
        let restored = decoded.first { !$0.isGap }
        XCTAssertEqual(restored?.alignment, .end)
        XCTAssertEqual(restored?.words.map(\.text), ["Hello", "world"])
    }

    // MARK: - Karaoke & Unwrapper

    func testKaraokeLrcAndJsonEnvelope() {
        let payload = """
        {"ok": true, "ttml": "[1000,1500](1000,500)Hel(1500,1000)lo (2500,400)you"}
        """
        let parsed = ProviderLyricsParser.parse(payload)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.first?.text, "Hello you")
        XCTAssertEqual(parsed?.first?.words.count, 2)
    }

    // MARK: - Background Vocals Split

    func testTrailingBracketBackgroundVocalSplit() {
        let lines = [
            LyricLine(
                timeMs: 1000,
                text: "Hold on (hold on)",
                words: [
                    LyricWord(startMs: 1000, endMs: 1300, text: "Hold"),
                    LyricWord(startMs: 1300, endMs: 1600, text: "on"),
                    LyricWord(startMs: 1700, endMs: 2000, text: "(hold"),
                    LyricWord(startMs: 2000, endMs: 2400, text: "on)")
                ]
            )
        ].withBackgroundVocals()

        XCTAssertEqual(lines[0].text, "Hold on")
        XCTAssertEqual(lines[0].words.map(\.text), ["Hold", "on"])
        XCTAssertEqual(lines[0].background?.text, "(hold on)")
        XCTAssertEqual(lines[0].background?.words.map(\.text), ["(hold", "on)"])
    }

    // MARK: - Search Query Cleaning & LrcRed Matcher

    func testQueryCleaning() {
        XCTAssertEqual("Dracula (feat. JENNIE) [Official Video]".forLyricsSearch(), "Dracula")
        XCTAssertEqual("Night Dancer (Sped Up)".forLyricsSearch(), "Night Dancer (Sped Up)")
        XCTAssertEqual("Tame Impala - Topic".artistForLyricsSearch(), "Tame Impala")
    }

    func testLrcRedVersionAndDurationMatcher() {
        let hits = [
            LrcRedProvider.Hit(isrc: "GBUM71105678", title: "Track (Remix)", artist: "Artist", duration: 200.0),
            LrcRedProvider.Hit(isrc: "USUG12400001", title: "Track (2011 Remaster)", artist: "Artist", duration: 201.0)
        ]
        let best = LrcRedProvider.best(hits: hits, title: "Track", artist: "Artist", durationMs: 200_000)
        XCTAssertEqual(best?.isrc, "USUG12400001")
    }

    // MARK: - Embedded Container Tag Readers

    func testId3UsltParsing() {
        let lyricBytes = Array("[00:01.00]Hola mundo".utf8)
        // Frame: USLT, size = 1(enc UTF-8) + 3(lang) + 1(null desc) + lyrics
        let frameBody: [UInt8] = [3, 0x65, 0x6E, 0x67, 0] + lyricBytes
        let fSize = UInt32(frameBody.count)
        let frameHeader: [UInt8] = Array("USLT".utf8) + [
            UInt8((fSize >> 24) & 0xFF),
            UInt8((fSize >> 16) & 0xFF),
            UInt8((fSize >> 8) & 0xFF),
            UInt8(fSize & 0xFF),
            0, 0
        ]
        let tagSize = frameHeader.count + frameBody.count
        let id3Header: [UInt8] = Array("ID3".utf8) + [
            3, 0, 0, // v2.3
            0, 0, 0, UInt8(tagSize & 0x7F)
        ]
        let data = Data(id3Header + frameHeader + frameBody)
        XCTAssertEqual(EmbeddedLyricsReader.fromBytes(data), "[00:01.00]Hola mundo")
    }

    func testMp4MoovLyricsAtomParsing() {
        let lyrics = Array("[00:05.00]Test MP4".utf8)
        let dataBoxSize = UInt32(16 + lyrics.count)
        var dataBox: [UInt8] = [
            UInt8((dataBoxSize >> 24) & 0xFF), UInt8((dataBoxSize >> 16) & 0xFF),
            UInt8((dataBoxSize >> 8) & 0xFF), UInt8(dataBoxSize & 0xFF)
        ]
        dataBox += Array("data".utf8)
        dataBox += [0, 0, 0, 1] // UTF-8 type flag
        dataBox += [0, 0, 0, 0] // locale
        dataBox += lyrics

        let lyrAtom: [UInt8] = [0, 0, 0, UInt8(8 + dataBox.count), 0xA9, 0x6C, 0x79, 0x72] + dataBox
        let moovSize = UInt32(8 + lyrAtom.count)
        let moov: [UInt8] = [
            UInt8((moovSize >> 24) & 0xFF), UInt8((moovSize >> 16) & 0xFF),
            UInt8((moovSize >> 8) & 0xFF), UInt8(moovSize & 0xFF)
        ] + Array("moov".utf8) + lyrAtom

        let ftyp: [UInt8] = [0, 0, 0, 16] + Array("ftyp".utf8) + Array("M4A ".utf8) + [0, 0, 0, 0]
        let blob = Data(ftyp + moov)
        XCTAssertEqual(EmbeddedLyricsReader.fromBytes(blob), "[00:05.00]Test MP4")
    }

    // MARK: - GRDB Persistence

    func testLyricsStoreVariantsAndPerSongOffset() throws {
        let db = try AudenDb.inMemory()
        let store = LyricsStore(db: db)
        let lines = [LyricLine(timeMs: 1000, text: "Line one")]
        let artifact = LyricsArtifact(source: .lrclib, format: .lrc, content: "[00:01.00]Line one", lines: lines)

        try store.save(songKey: "song-1", artifact: artifact, makeActive: true)
        try store.setOffset(songKey: "song-1", offsetMs: -300)

        let variants = try store.variants(songKey: "song-1")
        XCTAssertEqual(variants.count, 1)
        XCTAssertEqual(try store.activeProvider(songKey: "song-1"), .lrclib)
        XCTAssertEqual(try store.offset(songKey: "song-1"), -300)

        try store.delete(songKey: "song-1", provider: .lrclib)
        XCTAssertTrue(try store.variants(songKey: "song-1").isEmpty)
        XCTAssertNil(try store.activeProvider(songKey: "song-1"))
    }

    func testSynthesizeWordTimingsForLineSyncedLyrics() {
        let nativeWord = LyricWord(startMs: 5000, endMs: 5600, text: "Native")
        let input = [
            LyricLine(timeMs: 1000, text: "Hola mundo maravilloso"),
            LyricLine(timeMs: 4000, text: "Segunda línea"),
            LyricLine(timeMs: 5000, text: "Native", words: [nativeWord])
        ]
        let out = input.withSynthesizedWordTimings()
        XCTAssertEqual(out[0].words.count, 3)
        XCTAssertEqual(out[0].words.first?.startMs, 1025)
        XCTAssertLessThan(out[0].words[0].endMs, out[0].words[2].endMs)
        XCTAssertLessThanOrEqual(out[0].words[2].endMs, 3880)
        XCTAssertEqual(out[1].words.count, 2)
        XCTAssertEqual(out[2].words, [nativeWord])
    }

    func testEstimateLineAndWordTimingsForUntimedLyrics() {
        let plain = [
            LyricLine(timeMs: 0, text: "[Verse 1]"),
            LyricLine(timeMs: 0, text: "First line of the song"),
            LyricLine(timeMs: 0, text: "Second line with more syllables"),
            LyricLine(timeMs: 0, text: "[Chorus]"),
            LyricLine(timeMs: 0, text: "Catchy chorus here")
        ]
        let synced = plain.withEstimatedLineAndWordTimings(trackDurationMs: 180_000)
        XCTAssertTrue(synced.contains { $0.timeMs > 0 })
        let singable = synced.filter { !isGeniusSectionHeader($0.text) }
        XCTAssertEqual(singable.count, 3)
        XCTAssertGreaterThan(singable[0].timeMs, 3_000)
        XCTAssertLessThan(singable[0].timeMs, singable[1].timeMs)
        XCTAssertLessThan(singable[1].timeMs, singable[2].timeMs)
        XCTAssertTrue(singable.allSatisfy { !$0.words.isEmpty })
    }

    // MARK: - 120Hz Clock, Native Sync Provenance & UTF-16 Math

    func testMonotonicLyricClockAdvanceSlewAndSeek() {
        let clock = MonotonicLyricClock()
        XCTAssertEqual(clock.advance(frameTimestamp: 1.0, reportedMs: 1000, isPlaying: true, playbackRate: 1.0, discontinuity: 0), 1000)

        let next1x = clock.advance(frameTimestamp: 1.016, reportedMs: 1010, isPlaying: true, playbackRate: 1.0, discontinuity: 0)
        XCTAssertEqual(next1x, 1016)

        let nextSpeed = clock.advance(frameTimestamp: 1.036, reportedMs: 1046, isPlaying: true, playbackRate: 1.5, discontinuity: 0)
        XCTAssertGreaterThanOrEqual(nextSpeed, 1045)

        let beforeJitter = clock.currentMs
        let afterJitter = clock.advance(frameTimestamp: 1.052, reportedMs: beforeJitter - 45, isPlaying: true, playbackRate: 1.0, discontinuity: 0)
        XCTAssertGreaterThanOrEqual(afterJitter, beforeJitter)

        let snapped = clock.advance(frameTimestamp: 1.068, reportedMs: 5000, isPlaying: true, playbackRate: 1.0, discontinuity: 0)
        XCTAssertEqual(snapped, 5000)

        let sought = clock.advance(frameTimestamp: 1.084, reportedMs: 1200, isPlaying: true, playbackRate: 1.0, discontinuity: 1)
        XCTAssertEqual(sought, 1200)
    }

    func testLyricsRepositoryFinalizePreservesNativeWordSyncStatus() throws {
        let lrcLines = [
            LyricLine(timeMs: 1000, text: "Uno dos tres"),
            LyricLine(timeMs: 4000, text: "Cuatro cinco")
        ]
        let lrcArtifact = LyricsArtifact(source: .lrclib, format: .lrc, content: "[00:01.00]Uno dos tres", lines: lrcLines)
        let finalizedLrc = try XCTUnwrap(LyricsRepository.finalize(source: .lrclib, artifact: lrcArtifact))
        XCTAssertFalse(finalizedLrc.isWordSynced)
        XCTAssertFalse(finalizedLrc.isNativeWordSynced)
        XCTAssertFalse(finalizedLrc.isAutoEstimated)

        let displayLrc = LyricsRepository.enrichForDisplay(finalizedLrc, trackDurationMs: 180_000)
        XCTAssertTrue(displayLrc.isWordSynced)
        XCTAssertFalse(displayLrc.isNativeWordSynced)
        XCTAssertFalse(displayLrc.isAutoEstimated)

        let plainArtifact = LyricsArtifact(
            source: .genius,
            format: .lrc,
            content: "Plain line one\nPlain line two",
            lines: [LyricLine(timeMs: 0, text: "Plain line one"), LyricLine(timeMs: 0, text: "Plain line two")]
        )
        let finalizedPlain = try XCTUnwrap(LyricsRepository.finalize(source: .genius, artifact: plainArtifact))
        let estimatedPlain = LyricsRepository.enrichForDisplay(finalizedPlain, trackDurationMs: 180_000)
        XCTAssertTrue(estimatedPlain.isSynced)
        XCTAssertTrue(estimatedPlain.isWordSynced)
        XCTAssertFalse(estimatedPlain.isNativeWordSynced)
        XCTAssertTrue(estimatedPlain.isAutoEstimated)

        let nativeWord = LyricWord(startMs: 1000, endMs: 1500, text: "Hello")
        let ttmlArtifact = LyricsArtifact(
            source: .betterLyrics,
            format: .ttml,
            content: "<tt/>",
            lines: [LyricLine(timeMs: 1000, text: "Hello", words: [nativeWord])]
        )
        let finalizedTtml = try XCTUnwrap(LyricsRepository.finalize(source: .betterLyrics, artifact: ttmlArtifact))
        XCTAssertTrue(finalizedTtml.isWordSynced)
        XCTAssertTrue(finalizedTtml.isNativeWordSynced)
        XCTAssertFalse(finalizedTtml.isAutoEstimated)
    }

    func testRevealedUTF16PositionMath() {
        let line = LyricLine(
            timeMs: 1000,
            text: "Canción 👋 solo",
            words: [
                LyricWord(startMs: 1000, endMs: 2000, text: "Canción"),
                LyricWord(startMs: 2000, endMs: 2400, text: "👋"),
                LyricWord(startMs: 2600, endMs: 3200, text: "solo")
            ]
        )
        let ranges = line.wordUTF16Ranges()
        XCTAssertEqual(ranges.count, 3)
        XCTAssertEqual(ranges[0], NSRange(location: 0, length: 7))
        XCTAssertEqual(ranges[1], NSRange(location: 8, length: 2))
        XCTAssertEqual(ranges[2], NSRange(location: 11, length: 4))

        XCTAssertEqual(line.revealedUTF16Position(at: 800, wordRanges: ranges), 0.0, accuracy: 0.001)
        XCTAssertEqual(line.revealedUTF16Position(at: 1500, wordRanges: ranges), 3.5, accuracy: 0.001)
        XCTAssertEqual(line.revealedUTF16Position(at: 2200, wordRanges: ranges), 9.0, accuracy: 0.001)
        XCTAssertEqual(line.revealedUTF16Position(at: 2500, wordRanges: ranges), 10.5, accuracy: 0.001)
        XCTAssertEqual(line.revealedUTF16Position(at: 3500, wordRanges: ranges), Double("Canción 👋 solo".utf16.count), accuracy: 0.001)
    }

    @MainActor
    func testFavoriteSongsStoreToggleAndPersistence() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AudenFavTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let jsonURL = dir.appendingPathComponent("favorites.json")
        let suiteName = "AudenFavTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let song = Song(videoId: "fav-01", title: "Estrella", artist: "Auden")
        let store = FavoriteSongsStore(fileURL: jsonURL, defaults: defaults)
        XCTAssertFalse(store.contains("fav-01"))

        XCTAssertTrue(store.toggle(song))
        XCTAssertTrue(store.contains("fav-01"))
        XCTAssertEqual(store.songs.count, 1)

        let reloaded = FavoriteSongsStore(fileURL: jsonURL, defaults: defaults)
        XCTAssertTrue(reloaded.contains("fav-01"))
        XCTAssertEqual(reloaded.songs.first?.title, "Estrella")

        let synced = Song(videoId: "fav-02", title: "Remota", artist: "YTM")
        reloaded.mergeSyncedLikes([synced])
        XCTAssertEqual(reloaded.songs.count, 2)
        XCTAssertTrue(reloaded.contains("fav-02"))

        XCTAssertFalse(reloaded.toggle(song))
        XCTAssertFalse(reloaded.contains("fav-01"))

        let finalReload = FavoriteSongsStore(fileURL: jsonURL, defaults: defaults)
        XCTAssertFalse(finalReload.contains("fav-01"))
        XCTAssertTrue(finalReload.contains("fav-02"))
    }

    func testSpanishAndEnglishSyllableSplitter() {
        XCTAssertEqual(LyricsTimingSynthesizer.syllableCount(of: "corazón"), 3)
        XCTAssertEqual(LyricsTimingSynthesizer.syllableCount(of: "canción"), 2)
        XCTAssertEqual(LyricsTimingSynthesizer.syllableCount(of: "poeta"), 3)
        XCTAssertEqual(LyricsTimingSynthesizer.syllableCount(of: "beautiful"), 3)

        let parts = LyricsTimingSynthesizer.splitIntoSyllables("corazón")
        XCTAssertEqual(parts.joined(), "corazón")
        XCTAssertEqual(parts.count, 3)
    }

    func testSynthesizeWordsPopulatesMonotonicSyllables() throws {
        let words = LyricsTimingSynthesizer.synthesizeWords(
            text: "Mi corazón canta",
            startMs: 1_000,
            sungUntilMs: 4_000,
            nextLineTimeMs: 4_500
        )
        XCTAssertEqual(words.count, 3)

        for word in words {
            XCTAssertGreaterThan(word.endMs, word.startMs)
            XCTAssertFalse(word.syllables.isEmpty)
            var prevEnd = word.startMs
            for syl in word.syllables {
                XCTAssertGreaterThanOrEqual(syl.startMs, prevEnd)
                XCTAssertGreaterThan(syl.endMs, syl.startMs)
                prevEnd = syl.endMs
            }
            XCTAssertEqual(word.syllables.last?.endMs, word.endMs)
        }
    }

    func testGrowingWordHeldNoteCurve() {
        let shortWord = LyricWord(startMs: 1_000, endMs: 1_220, text: "yo")
        XCTAssertFalse(GrowingWord.shouldGrowWord(shortWord))
        XCTAssertNil(GrowingWord(word: shortWord))

        let heldWord = LyricWord(startMs: 1_000, endMs: 2_800, text: "Mí")
        XCTAssertTrue(GrowingWord.shouldGrowWord(heldWord))
        XCTAssertNotNil(GrowingWord(word: heldWord))

        let midGrowth = GrowingWord.computeCharGrowth(word: heldWord, charIndex: 1, currentTimeMs: 1_750)
        XCTAssertGreaterThan(midGrowth.scale, 1.0)
        XCTAssertGreaterThan(midGrowth.bloom, 0.0)
    }

    func testAudioLyricsAlignerAlignsPlainAndLineSyncedLyrics() throws {
        let frames = 1_000 // 20s @ 50fps
        var energy = [Float](repeating: 0.01, count: frames)
        var onsets = [Float](repeating: 0.0, count: frames)

        // Island 1: 2.0s..7.0s (frames 100..<350), onset at frame 100
        for f in 100..<350 { energy[f] = 0.85 }
        onsets[100] = 1.0

        // Island 2: 10.0s..16.0s (frames 500..<800), onset at frame 500 and word onset at frame 620
        for f in 500..<800 { energy[f] = 0.88 }
        onsets[500] = 1.0
        onsets[620] = 0.9

        let envelope = VocalEnvelope(
            frameRate: 50.0,
            durationMs: 20_000,
            vocalEnergy: energy,
            onsetStrength: onsets
        )

        let plainLines = [
            LyricLine(id: 0, timeMs: 0, text: "Primera frase cantada"),
            LyricLine(id: 1, timeMs: 0, text: "Segunda frase aquí")
        ]
        let alignedPlain = AudioLyricsAligner.alignPlainLyrics(plainLines, envelope: envelope)
        XCTAssertEqual(alignedPlain.count, 2)
        XCTAssertGreaterThanOrEqual(alignedPlain[0].timeMs, 1_500)
        XCTAssertLessThan(alignedPlain[0].timeMs, alignedPlain[1].timeMs)
        XCTAssertGreaterThanOrEqual(alignedPlain[1].timeMs, 8_500)
        XCTAssertTrue(alignedPlain.allSatisfy { !$0.words.isEmpty })

        let lineSynced = [
            LyricLine(id: 0, timeMs: 10_000, text: "Segunda frase aquí"),
            LyricLine(id: 1, timeMs: 17_000, text: "Final")
        ]
        let alignedWords = AudioLyricsAligner.alignLineWords(lineSynced, envelope: envelope)
        let firstWords = try XCTUnwrap(alignedWords.first?.words)
        XCTAssertEqual(firstWords.count, 3)
        var prevEnd = alignedWords[0].timeMs
        for w in firstWords {
            XCTAssertGreaterThanOrEqual(w.startMs, prevEnd)
            XCTAssertGreaterThan(w.endMs, w.startMs)
            prevEnd = w.endMs
        }
    }

    func testGlowSweepLocationsNeverIlluminateUnsungText() {
        let zero = SweptLyricUIView.glowSweepLocations(
            localProgress: 0.0,
            inkStartNorm: 0.1,
            inkSpanNorm: 0.8,
            featherNorm: 0.15,
            reduceMotion: false
        )
        XCTAssertEqual(zero.stop1, 0.0, accuracy: 0.0001)
        XCTAssertEqual(zero.stop2, 0.0, accuracy: 0.0001)

        let quarter = SweptLyricUIView.glowSweepLocations(
            localProgress: 0.25,
            inkStartNorm: 0.1,
            inkSpanNorm: 0.8,
            featherNorm: 0.15,
            reduceMotion: false
        )
        XCTAssertGreaterThanOrEqual(quarter.stop1, 0.0)
        XCTAssertLessThanOrEqual(quarter.stop1, quarter.stop2)
        XCTAssertLessThan(quarter.stop2, 0.45)

        let half = SweptLyricUIView.glowSweepLocations(
            localProgress: 0.5,
            inkStartNorm: 0.1,
            inkSpanNorm: 0.8,
            featherNorm: 0.15,
            reduceMotion: false
        )
        XCTAssertGreaterThan(half.stop2, quarter.stop2)
        XCTAssertLessThan(half.stop2, 0.70)

        let full = SweptLyricUIView.glowSweepLocations(
            localProgress: 1.0,
            inkStartNorm: 0.1,
            inkSpanNorm: 0.8,
            featherNorm: 0.15,
            reduceMotion: false
        )
        XCTAssertGreaterThanOrEqual(full.stop2, 0.99)

        let reduced = SweptLyricUIView.glowSweepLocations(
            localProgress: 0.5,
            inkStartNorm: 0.1,
            inkSpanNorm: 0.8,
            featherNorm: 0.15,
            reduceMotion: true
        )
        XCTAssertEqual(reduced.stop1, reduced.stop2, accuracy: 0.0001)
        XCTAssertEqual(reduced.stop1, 0.5, accuracy: 0.0001)
    }

    func testStanzaAwarePlainAlignerPlacesChorusAfterInstrumentalBreak() {
        let fps = 50.0
        let totalFrames = 24 * 50
        var energy = [Float](repeating: 0.02, count: totalFrames)
        var onsets = [Float](repeating: 0.02, count: totalFrames)
        // Island 0 (Verse 1): 1.5s .. 6.5s
        for f in 75..<325 { energy[f] = 0.78 }
        onsets[75] = 0.9; onsets[195] = 0.85
        // Long instrumental solo 6.5s .. 13.0s
        // Island 1 (Chorus): 13.0s .. 21.0s
        for f in 650..<1050 { energy[f] = 0.88 }
        onsets[650] = 0.95; onsets[850] = 0.90

        let envelope = VocalEnvelope(
            frameRate: fps,
            durationMs: 24_000,
            vocalEnergy: energy,
            onsetStrength: onsets,
            vocalConfidence: [Float](repeating: 0.9, count: totalFrames),
            adaptiveThreshold: 0.18
        )

        let plainLines = [
            LyricLine(id: 0, timeMs: 0, text: "Primer verso suave"),
            LyricLine(id: 1, timeMs: 0, text: "Segundo verso largo"),
            LyricLine(id: 2, timeMs: 0, text: ""),
            LyricLine(id: 3, timeMs: 0, text: "Coro fuerte que entra después"),
            LyricLine(id: 4, timeMs: 0, text: "Final del coro cantado")
        ]
        let aligned = AudioLyricsAligner.alignPlainLyrics(plainLines, envelope: envelope).filter { !$0.isGap }
        XCTAssertEqual(aligned.count, 4)
        XCTAssertLessThan(aligned[1].timeMs, 7_000)
        XCTAssertGreaterThanOrEqual(aligned[2].timeMs, 12_500)
        XCTAssertLessThan(aligned[2].timeMs, aligned[3].timeMs)
    }

    func testMonotonicDPWordAlignerSnapsAcrossSyncopatedPause() {
        let fps = 50.0
        let totalFrames = 10 * 50
        var energy = [Float](repeating: 0.04, count: totalFrames)
        var onsets = [Float](repeating: 0.02, count: totalFrames)
        // Line from 1000ms to 4200ms: words "Espera", "silencio", "y", "canta"
        for f in 50..<95 { energy[f] = 0.85 }      // word 0
        for f in 100..<140 { energy[f] = 0.82 }    // word 1 at 2000ms
        onsets[100] = 0.95
        // Dip/pause at 2800..3100ms, then strong vocal attack at 3200ms (frame 160) for words 2+3
        for f in 141..<159 { energy[f] = 0.05 }
        for f in 160..<205 { energy[f] = 0.92 }
        onsets[160] = 0.98
        onsets[178] = 0.88

        let envelope = VocalEnvelope(
            frameRate: fps,
            durationMs: 10_000,
            vocalEnergy: energy,
            onsetStrength: onsets,
            vocalConfidence: [Float](repeating: 0.92, count: totalFrames),
            adaptiveThreshold: 0.16
        )

        let synced = [
            LyricLine(id: 0, timeMs: 1_000, text: "Espera silencio ya canta"),
            LyricLine(id: 1, timeMs: 5_000, text: "Otra línea")
        ]
        let aligned = AudioLyricsAligner.alignLineWords(synced, envelope: envelope)
        let words = aligned[0].words
        XCTAssertEqual(words.count, 4)
        // Strictly monotonic & multi-syllable words retain valid syllable subdivisions
        for i in 1..<words.count {
            XCTAssertGreaterThanOrEqual(words[i].startMs, words[i - 1].startMs + 70)
            XCTAssertGreaterThan(words[i].endMs, words[i].startMs)
        }
        XCTAssertGreaterThanOrEqual(words[0].syllables.count, 2)
    }

    func testComputeEnvelopeFromPCMIsolatesCenterVocalVsWideStereoSide() {
        let sr = 16_000.0
        let totalSamples = Int(sr * 3.0) // 3 seconds
        var mid = [Float](repeating: 0, count: totalSamples)
        var side = [Float](repeating: 0, count: totalSamples)

        // First 1.2s: wide stereo side synth (high side energy, lower mid) -> suppressed vocal score
        // 1.5s .. 2.7s: strong center 1.1 kHz vocal tone in mid only (side ~ 0) -> high vocal score
        for i in 0..<totalSamples {
            let t = Double(i) / sr
            if t < 1.2 {
                let sVal = Float(0.75 * sin(2.0 * Double.pi * 1100.0 * t))
                side[i] = sVal
                mid[i] = sVal * 0.25
            } else if t >= 1.5 && t <= 2.7 {
                mid[i] = Float(0.80 * sin(2.0 * Double.pi * 1100.0 * t))
                side[i] = 0.0
            }
        }

        let env = AudioLyricsAligner.computeEnvelopeFromPCM(mid: mid, side: side)
        XCTAssertNotNil(env)
        guard let env else { return }
        let wideFrame = env.frameIndex(forMs: 600)
        let centerFrame = env.frameIndex(forMs: 2_100)
        XCTAssertGreaterThan(env.vocalEnergy[centerFrame], env.vocalEnergy[wideFrame] * 1.4)
        XCTAssertGreaterThan(env.confidence(at: centerFrame), env.confidence(at: wideFrame))
    }

    func testGeniusParseHtmlStripsNestedExcludedHeaderAndBoilerplate() {
        let html = """
        <div data-lyrics-container="true" class="Lyrics__Container">
            <div class="LyricsHeader__Container">
                <div class="LyricsHeader__Title">My Test Track</div>
                <span>ContributorsTranslations</span>
            </div>
            <div data-exclude-from-selection="true">
                <div class="Contrib__Wrap"><span>12 Contributors</span></div>
                <div class="Trans__Wrap"><span>Español</span></div>
                <span>Read More</span>
            </div>
            My Test Track Lyrics<br>
            [Verse 1]<br>
            Caminando bajo luces de neón<br>
            Siento el pulso dentro del corazón<br>
            <div data-exclude-from-selection="true"><span>Get tickets as low as $45</span></div>
            <br>
            [Chorus]<br>
            Todo vibra fuerte alrededor<br>
            You might also like<br>
            Sigue cantando sin temor
        </div>
        """

        let parsed = GeniusProvider.parseHtml(html)
        XCTAssertNotNil(parsed)
        let texts = (parsed ?? []).map(\.text)
        XCTAssertFalse(texts.contains(where: { $0.localizedCaseInsensitiveContains("Contributors") }))
        XCTAssertFalse(texts.contains(where: { $0.localizedCaseInsensitiveContains("Get tickets") }))
        XCTAssertFalse(texts.contains(where: { $0.localizedCaseInsensitiveContains("You might also like") }))
        XCTAssertFalse(texts.contains("My Test Track Lyrics"))
        XCTAssertTrue(texts.contains("Caminando bajo luces de neón"))
        XCTAssertTrue(texts.contains("Sigue cantando sin temor"))
    }

    func testFullSongSkipCapablePlainAlignerHandlesIntroSolosQuietVersesAndOutro() {
        let fps = 50.0
        let totalSec = 180
        let totalFrames = totalSec * 50
        var energy = [Float](repeating: 0.02, count: totalFrames)
        var onsets = [Float](repeating: 0.02, count: totalFrames)

        // Quiet acoustic Verse 1 (15s .. 48s)
        for f in (15 * 50)..<(48 * 50) { energy[f] = 0.34 }
        for sec in stride(from: 15, to: 47, by: 8) { onsets[sec * 50] = 0.88 }

        // Loud Chorus 1 (50s .. 74s)
        for f in (50 * 50)..<(74 * 50) { energy[f] = 0.88 }
        for sec in stride(from: 50, to: 73, by: 7) { onsets[sec * 50] = 0.95 }

        // Guitar Solo (74s .. 96s -> silent vocal energy 0.02)

        // Verse 2 (96s .. 128s)
        for f in (96 * 50)..<(128 * 50) { energy[f] = 0.44 }
        for sec in stride(from: 96, to: 127, by: 8) { onsets[sec * 50] = 0.90 }

        // Final Chorus (130s .. 160s)
        for f in (130 * 50)..<(160 * 50) { energy[f] = 0.92 }
        for sec in stride(from: 130, to: 159, by: 9) { onsets[sec * 50] = 0.96 }

        let envelope = VocalEnvelope(
            frameRate: fps,
            durationMs: Int64(totalSec) * 1_000,
            vocalEnergy: energy,
            onsetStrength: onsets,
            vocalConfidence: [Float](repeating: 0.92, count: totalFrames),
            adaptiveThreshold: 0.16
        )

        let plainLines = [
            LyricLine(id: 0, timeMs: 0, text: "[Verse 1]"),
            LyricLine(id: 1, timeMs: 0, text: "Primer verso acústico bajo la lluvia"),
            LyricLine(id: 2, timeMs: 0, text: "Segundo verso lento en la habitación"),
            LyricLine(id: 3, timeMs: 0, text: "Tercer verso guardando la calma"),
            LyricLine(id: 4, timeMs: 0, text: "Cuarto verso mirando el reloj"),
            LyricLine(id: 5, timeMs: 0, text: ""),
            LyricLine(id: 6, timeMs: 0, text: "[Chorus]"),
            LyricLine(id: 7, timeMs: 0, text: "Sube el volumen hasta romper la noche"),
            LyricLine(id: 8, timeMs: 0, text: "Corre la música por toda la ciudad"),
            LyricLine(id: 9, timeMs: 0, text: "Nada nos detiene cuando empieza a sonar"),
            LyricLine(id: 10, timeMs: 0, text: ""),
            LyricLine(id: 11, timeMs: 0, text: "[Verse 2]"),
            LyricLine(id: 12, timeMs: 0, text: "Después del solo vuelve nuestra voz"),
            LyricLine(id: 13, timeMs: 0, text: "Cada palabra cae justo en su lugar"),
            LyricLine(id: 14, timeMs: 0, text: "Sigue latiendo el ritmo en la pista"),
            LyricLine(id: 15, timeMs: 0, text: "Antes de llegar al último compás"),
            LyricLine(id: 16, timeMs: 0, text: ""),
            LyricLine(id: 17, timeMs: 0, text: "[Chorus]"),
            LyricLine(id: 18, timeMs: 0, text: "Sube el volumen hasta romper la noche"),
            LyricLine(id: 19, timeMs: 0, text: "Corre la música por toda la ciudad"),
            LyricLine(id: 20, timeMs: 0, text: "Nada nos detiene cuando empieza a sonar")
        ]

        let aligned = AudioLyricsAligner.alignPlainLyrics(plainLines, envelope: envelope)
            .filter { !$0.isGap }
        XCTAssertEqual(aligned.count, 18)
        let headers = aligned.filter { isGeniusSectionHeader($0.text) }
        let singable = aligned.filter { !isGeniusSectionHeader($0.text) }
        XCTAssertEqual(headers.count, 4)
        XCTAssertEqual(singable.count, 14)

        // Must skip 15s intro, skip 74-96s guitar solo (Verse 2 line 7), and reach final chorus cleanly (> 125s)
        XCTAssertGreaterThanOrEqual(singable.first?.timeMs ?? 0, 14_000)
        XCTAssertGreaterThanOrEqual(singable[7].timeMs, 94_000)
        XCTAssertGreaterThanOrEqual(singable.last?.timeMs ?? 0, 125_000)

        for i in 1..<aligned.count {
            XCTAssertGreaterThan(aligned[i].timeMs, aligned[i - 1].timeMs)
        }
        XCTAssertTrue(singable.allSatisfy { !$0.words.isEmpty })
        XCTAssertTrue(headers.allSatisfy { $0.words.isEmpty })
    }

    func testWordAlignerRespectsOnsetMicroRefinementAndMidLineBreathPause() {
        let fps = 50.0
        let totalFrames = 12 * 50
        var energy = [Float](repeating: 0.03, count: totalFrames)
        var onsets = [Float](repeating: 0.02, count: totalFrames)

        // Line starts nominally at 2000ms, real vocal attack hits slightly later at 2120ms (frame 106)
        for f in 106..<155 { energy[f] = 0.84 }
        onsets[106] = 0.96
        // Clear mid-line breath pause from 3100ms (f 155) to 3800ms (f 190)
        for f in 190..<250 { energy[f] = 0.88 }
        onsets[190] = 0.94

        let envelope = VocalEnvelope(
            frameRate: fps,
            durationMs: 12_000,
            vocalEnergy: energy,
            onsetStrength: onsets,
            vocalConfidence: [Float](repeating: 0.95, count: totalFrames),
            adaptiveThreshold: 0.16
        )

        let lines = [
            LyricLine(id: 0, timeMs: 2_000, text: "Canta conmigo ahora mismo"),
            LyricLine(id: 1, timeMs: 6_000, text: "Siguiente línea")
        ]
        let aligned = AudioLyricsAligner.alignLineWords(lines, envelope: envelope)
        let words = aligned[0].words
        XCTAssertEqual(words.count, 4)
        XCTAssertGreaterThanOrEqual(words[0].startMs, 2_060)
        XCTAssertLessThanOrEqual(words[0].startMs, 2_250)
        for i in 1..<words.count {
            XCTAssertGreaterThanOrEqual(words[i].startMs, words[i - 1].startMs + 70)
            XCTAssertGreaterThan(words[i].endMs, words[i].startMs)
        }
    }

    func testComputeEnvelopeFromPCMPopulatesBassTrebleAndBeatGrid() {
        let sr = 16_000.0
        let durationSec = 7.0
        let totalSamples = Int(sr * durationSec)
        var mid = [Float](repeating: 0, count: totalSamples)
        let side = [Float](repeating: 0, count: totalSamples)

        // 120 BPM kick pulse (every 0.5s) in bass + vocal 950Hz + gentle treble 5.2kHz
        for i in 0..<totalSamples {
            let t = Double(i) / sr
            let phaseInBeat = t.truncatingRemainder(dividingBy: 0.5)
            let kickEnv = exp(-phaseInBeat * 14.0)
            let kick = Float(0.75 * kickEnv * sin(2.0 * Double.pi * 80.0 * t))
            let vocal = Float(0.35 * sin(2.0 * Double.pi * 950.0 * t))
            let treble = Float(0.18 * sin(2.0 * Double.pi * 5_200.0 * t))
            mid[i] = kick + vocal + treble
        }

        let env = AudioLyricsAligner.computeEnvelopeFromPCM(mid: mid, side: side)
        XCTAssertNotNil(env)
        guard let env else { return }
        XCTAssertEqual(env.bassEnergy.count, env.vocalEnergy.count)
        XCTAssertEqual(env.trebleEnergy.count, env.vocalEnergy.count)
        XCTAssertFalse(env.beatTimesMs.isEmpty)
    }
}
