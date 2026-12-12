// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import XCTest
@testable import Auden

final class StreamResolverTests: XCTestCase {
    func testSapisidExtractionAndHashFormat() {
        let cookie = "PREF=1; __Secure-3PAPISID=secret123; SID=abc"
        XCTAssertEqual(InnertubeClient.sapisid(from: cookie), "secret123")
        let hash = InnertubeClient.sapisidHash(sapisid: "secret123", origin: "https://music.youtube.com", timestamp: 1700000000)
        XCTAssertTrue(hash.hasPrefix("SAPISIDHASH 1700000000_"))
        XCTAssertEqual(hash.count, "SAPISIDHASH 1700000000_".count + 40)
    }

    func testExtractStreamPrefersM4aWithinBitrateCeiling() {
        let response: [String: Any] = [
            "playabilityStatus": ["status": "OK"],
            "playerConfig": ["audioConfig": ["loudnessDb": -4.2]],
            "streamingData": [
                "expiresInSeconds": "3600",
                "adaptiveFormats": [
                    [
                        "itag": 251,
                        "mimeType": "audio/webm; codecs=\"opus\"",
                        "bitrate": 160000,
                        "url": "https://example.com/opus.webm"
                    ],
                    [
                        "itag": 140,
                        "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                        "bitrate": 128000,
                        "url": "https://example.com/aac128.m4a"
                    ],
                    [
                        "itag": 141,
                        "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                        "bitrate": 256000,
                        "url": "https://example.com/aac256.m4a"
                    ]
                ]
            ]
        ]

        let capped = StreamResolver.extractStream(
            from: response,
            videoId: "abc",
            profile: .ios,
            maxKbps: 160,
            requireM4a: true
        )
        XCTAssertEqual(capped?.url.absoluteString, "https://example.com/aac128.m4a")
        XCTAssertEqual(capped?.kbps, 128)
        XCTAssertEqual(capped?.loudnessDb, -4.2)

        let best = StreamResolver.extractStream(
            from: response,
            videoId: "abc",
            profile: .ios,
            maxKbps: 320,
            requireM4a: true
        )
        XCTAssertEqual(best?.url.absoluteString, "https://example.com/aac256.m4a")
    }

    func testExtractStreamRejectsWebmOnlyAndFallsBackToHls() {
        let withHls: [String: Any] = [
            "playabilityStatus": ["status": "OK"],
            "streamingData": [
                "expiresInSeconds": "3600",
                "hlsManifestUrl": "https://example.com/hls.m3u8",
                "adaptiveFormats": [
                    [
                        "itag": 251,
                        "mimeType": "audio/webm; codecs=\"opus\"",
                        "bitrate": 160000,
                        "url": "https://example.com/opus.webm"
                    ]
                ]
            ]
        ]

        let resolvedStrict = StreamResolver.extractStream(from: withHls, videoId: "xyz", profile: .webRemix, requireM4a: true)
        XCTAssertEqual(resolvedStrict?.url.absoluteString, "https://example.com/hls.m3u8")

        let resolvedRelaxed = StreamResolver.extractStream(from: withHls, videoId: "xyz", profile: .webRemix, requireM4a: false)
        XCTAssertEqual(resolvedRelaxed?.url.absoluteString, "https://example.com/hls.m3u8")

        let webmOnly: [String: Any] = [
            "playabilityStatus": ["status": "OK"],
            "streamingData": [
                "expiresInSeconds": "3600",
                "adaptiveFormats": [
                    [
                        "itag": 251,
                        "mimeType": "audio/webm; codecs=\"opus\"",
                        "bitrate": 160000,
                        "url": "https://example.com/opus.webm"
                    ]
                ]
            ]
        ]
        XCTAssertNil(StreamResolver.extractStream(from: webmOnly, videoId: "xyz", profile: .webRemix, requireM4a: false))
    }

    func testRecommendedChunkBytesRespectsClientLimits() {
        XCTAssertEqual(
            StreamResolver.recommendedChunkBytes(for: URL(string: "https://rr1---sn.googlevideo.com/videoplayback?c=ANDROID_VR")!),
            512 * 1024
        )
        XCTAssertEqual(
            StreamResolver.recommendedChunkBytes(for: URL(string: "https://rr1---sn.googlevideo.com/videoplayback?c=TVHTML5_SIMPLY")!),
            512 * 1024
        )
        XCTAssertEqual(
            StreamResolver.recommendedChunkBytes(for: URL(string: "https://rr1---sn.googlevideo.com/videoplayback?c=IOS")!),
            1024 * 1024
        )
        XCTAssertEqual(
            StreamResolver.recommendedChunkBytes(for: URL(string: "https://cdn.example.com/track.m4a")!),
            2 * 1024 * 1024
        )
    }
}
