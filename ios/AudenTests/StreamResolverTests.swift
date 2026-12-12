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

    func testZemerCipherParsePlayerConfigsAndHashExtraction() throws {
        let json = """
        {
          "6ec13a02": {
            "sig": "$h",
            "n": "new _yt_player.Zh(\\"url\\", true).get(\\"n\\")",
            "nClass": "Zh",
            "sts": 20361,
            "aliases": ["oldhash1", "oldhash2"]
          }
        }
        """
        let configs = ZemerCipherService.parsePlayerConfigs(Data(json.utf8))
        let primary = try XCTUnwrap(configs["6ec13a02"])
        XCTAssertEqual(primary.hash, "6ec13a02")
        XCTAssertEqual(primary.sigExpression, "$h")
        XCTAssertEqual(primary.nClass, "Zh")
        XCTAssertEqual(primary.signatureTimestamp, 20361)
        XCTAssertEqual(configs["oldhash1"]?.hash, "6ec13a02")
        XCTAssertEqual(configs["oldhash2"]?.signatureTimestamp, 20361)

        XCTAssertEqual(
            ZemerCipherService.extractPlayerHash(from: "https://www.youtube.com/s/player/6ec13a02/player_ias.vflset/en_US/base.js"),
            "6ec13a02"
        )
        XCTAssertEqual(
            ZemerCipherService.extractPlayerHash(from: #"{"jsUrl":"\/s\/player\/ab12CD34\/base.js"}"#),
            "ab12CD34"
        )
        XCTAssertNil(ZemerCipherService.extractPlayerHash(from: "https://example.com/no-player.js"))
    }

    func testBotGuardPoTokenHelpersAndChallengeParsing() throws {
        let plain = "[\"msg1\",[\"console.log(1)\"],null,\"hash9\",\"prog\",\"bg\",\"b\", \"blob123\"]"
        let scrambledRaw = Data(plain.utf8.map { $0 &- 97 })
        let scrambledB64 = BotGuardPoTokenService.u8ToBase64(scrambledRaw)
        XCTAssertEqual(BotGuardPoTokenService.descramble(scrambledB64), plain)

        XCTAssertEqual(BotGuardPoTokenService.u8CommaStringToBase64("251, 255, 0"), "-_8A")
        XCTAssertNil(BotGuardPoTokenService.u8CommaStringToBase64("256, 1"))

        let payload: [Any] = ["ignored", scrambledB64]
        let payloadData = try JSONSerialization.data(withJSONObject: payload)
        let challenge = try XCTUnwrap(BotGuardPoTokenService.parseChallengeData(payloadData))
        XCTAssertEqual(challenge.messageId, "msg1")
        XCTAssertEqual(challenge.safeScript, "console.log(1)")
        XCTAssertNil(challenge.trustedResourceURL)
        XCTAssertEqual(challenge.interpreterHash, "hash9")
        XCTAssertEqual(challenge.program, "prog")
        XCTAssertEqual(challenge.globalName, "bg")
        XCTAssertEqual(challenge.clientExperimentsStateBlob, "blob123")

        let challengeJson = try XCTUnwrap(challenge.toChallengeJSON())
        let parsedJson = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(challengeJson.utf8)) as? [String: Any]
        )
        let jsObj = try XCTUnwrap(parsedJson["interpreterJavascript"] as? [String: Any])
        XCTAssertTrue(jsObj["privateDoNotAccessOrElseTrustedResourceUrlWrappedValue"] is NSNull)
        XCTAssertEqual(
            jsObj["privateDoNotAccessOrElseSafeScriptWrappedValue"] as? String,
            "console.log(1)"
        )

        let tokenB64 = BotGuardPoTokenService.u8ToBase64(Data([10, 20, 30, 40]))
        let integrityData = try JSONSerialization.data(withJSONObject: [tokenB64, 43200])
        let integrity = try XCTUnwrap(BotGuardPoTokenService.parseIntegrityTokenData(integrityData))
        XCTAssertEqual(integrity.tokenBytes, [10, 20, 30, 40])
        XCTAssertEqual(integrity.expiresSeconds, 43200, accuracy: 0.01)
    }

    func testStreamResolverExtractAudioPlaylistURL() throws {
        let masterManifest = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio-lo",NAME="English",DEFAULT=NO,AUTOSELECT=YES,URI="playlist/audio_139.m3u8"
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio-hi",NAME="English",DEFAULT=YES,AUTOSELECT=YES,URI="itag/234/playlist.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=128000,AUDIO="audio-hi"
        video/main.m3u8
        """
        let baseURL = try XCTUnwrap(URL(string: "https://manifest.googlevideo.com/api/manifest/hls_variant/id/abc/"))
        let audioURL = try XCTUnwrap(
            StreamResolver.extractAudioPlaylistURL(from: masterManifest, baseURL: baseURL)
        )
        XCTAssertEqual(
            audioURL.absoluteString,
            "https://manifest.googlevideo.com/api/manifest/hls_variant/id/abc/itag/234/playlist.m3u8"
        )
    }

    func testStreamResolverRefusalTracking() async {
        let resolver = StreamResolver()
        let videoId = "refusal-test-\(UUID().uuidString)"
        let initiallyRefused = await resolver.isRefused(videoId: videoId, clientName: "ANDROID_VR")
        XCTAssertFalse(initiallyRefused)

        await resolver.markRefused(videoId: videoId, clientName: "ANDROID_VR")
        let immediateRefusal = await resolver.isRefused(videoId: videoId, clientName: "ANDROID_VR", now: Date())
        XCTAssertTrue(immediateRefusal)

        let expiredCheck = await resolver.isRefused(
            videoId: videoId,
            clientName: "ANDROID_VR",
            now: Date().addingTimeInterval(650)
        )
        XCTAssertFalse(expiredCheck)
    }
}
