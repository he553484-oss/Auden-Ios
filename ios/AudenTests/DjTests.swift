// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import XCTest
@testable import Auden

final class DjTests: XCTestCase {
    private func samplePool() -> [DjTrack] {
        [
            DjTrack(id: "1", title: "Black Hole Sun", artist: "Soundgarden", album: "Superunknown", plays: 10, plays30: 4, genre: "rock", year: 1994),
            DjTrack(id: "2", title: "Creep", artist: "Radiohead", album: "Pablo Honey", plays: 8, plays30: 2, genre: "rock", year: 1993),
            DjTrack(id: "3", title: "Zombie", artist: "The Cranberries", album: "No Need to Argue", plays: 6, plays30: 1, genre: "rock", year: 1994),
            DjTrack(id: "4", title: "Smells Like Teen Spirit", artist: "Nirvana", album: "Nevermind", plays: 12, plays30: 5, genre: "rock", year: 1991),
            DjTrack(id: "5", title: "Safaera", artist: "Bad Bunny", album: "YHLQMDLG", plays: 9, plays30: 3, genre: "reggaeton", year: 2020),
            DjTrack(id: "6", title: "La Canción", artist: "J Balvin & Bad Bunny", album: "Oasis", plays: 7, plays30: 2, genre: "reggaeton", year: 2019),
            DjTrack(id: "7", title: "Clair de Lune", artist: "Debussy", album: "Suite bergamasque", plays: 5, genre: "classical", year: 1905),
            DjTrack(id: "8", title: "Midnight City", artist: "M83", album: "Hurry Up", plays: 4, plays30: 2, genre: "electronic", year: 2011)
        ]
    }

    func testSpanishAndEnglishRequestParsing() {
        let pool = samplePool()
        let req1 = DjRequestParser.parse("ponme rock de los 90 sin Bad Bunny", pool: pool)
        XCTAssertEqual(req1.genre, "rock")
        XCTAssertEqual(req1.allDecades, [1990])
        XCTAssertTrue(req1.excludeArtists.contains { $0.caseInsensitiveCompare("Bad Bunny") == .orderedSame })

        let req2 = DjRequestParser.parse("play something chill to focus", pool: pool)
        XCTAssertNotNil(req2.mood)
    }

    func testPlannerRespectsExclusionsAndDecade() {
        let pool = samplePool()
        let planner = DjPlanner(pool: pool, blockSize: 4)
        let req = DjRequestParser.parse("rock de los 90 sin Bad Bunny", pool: pool)
        let block = planner.nextBlock(request: req)
        XCTAssertNotNil(block)
        XCTAssertEqual(block?.tracks.count, 4)
        XCTAssertFalse(block?.tracks.contains(where: { $0.leadArtist == "Bad Bunny" }) ?? true)
        XCTAssertTrue(block?.tracks.allSatisfy { $0.decade == 1990 } ?? false)
    }

    func testWriterAndPronunciationLexicon() {
        let lexicon = DjPronunciationLexicon.parse("NSQK\tnescuic\tN S Q K\nAC/DC\tei si di si\tA C D C\n")
        let prepped = lexicon.prepare(line: "Ahora seguimos con NSQK y MGMT.", language: "es", names: ["NSQK", "MGMT"])
        XCTAssertTrue(prepped.contains("nescuic"))
        XCTAssertTrue(prepped.contains("eme ge eme te"))

        let block = DjBlock(theme: .byGenre("rock"), tracks: Array(samplePool().prefix(4)))
        let writer = DjWriter(language: "es", hour: 20, lexicon: lexicon)
        let intro = writer.writeIntro(for: block)
        XCTAssertFalse(intro.isEmpty)
        XCTAssertTrue(intro.contains("Soundgarden") || intro.contains("Black Hole Sun"))
    }

    func testFishWavHeaderWrapping() {
        let pcm = Data(repeating: 0x01, count: 100)
        let wav = FishVoiceService.wrapPcmAsWav(pcm: pcm, sampleRate: 24_000)
        XCTAssertEqual(wav.count, 144)
        XCTAssertEqual(String(data: wav.subdata(in: 0..<4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: wav.subdata(in: 8..<12), encoding: .ascii), "WAVE")
    }
}
