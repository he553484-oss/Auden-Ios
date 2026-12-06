// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import XCTest
@testable import Auden

final class InnertubeParserTests: XCTestCase {
    func testArtworkAtRewritesGoogleAndYouTubeThumbnails() {
        let gg = "https://lh3.googleusercontent.com/abc=w120-h120-l90-rj"
        XCTAssertEqual(ArtworkURLHelper.artworkAt(gg, px: 1200), "https://lh3.googleusercontent.com/abc=w1200-h1200-l90-rj")

        let yt = "https://i.ytimg.com/vi/xyz/hqdefault.jpg?sqp=-oaymw"
        XCTAssertEqual(ArtworkURLHelper.artworkAt(yt, px: 480), "https://i.ytimg.com/vi/xyz/maxresdefault.jpg")
    }

    func testNormalizeDataSyncIdExtractsDelegatedPart() {
        XCTAssertNil(DataSyncIdHelper.normalize(nil))
        XCTAssertEqual(DataSyncIdHelper.normalize("12345||67890"), "67890")
        XCTAssertEqual(DataSyncIdHelper.normalize("onlyone||"), "onlyone")
        XCTAssertEqual(DataSyncIdHelper.normalize("plain"), "plain")
    }

    func testParseHomeAndContinuationToken() throws {
        let json: [String: Any] = [
            "contents": [
                "singleColumnBrowseResultsRenderer": [
                    "tabs": [
                        [
                            "tabRenderer": [
                                "content": [
                                    "sectionListRenderer": [
                                        "contents": [
                                            [
                                                "musicCarouselShelfRenderer": [
                                                    "header": [
                                                        "musicCarouselShelfBasicHeaderRenderer": [
                                                            "title": ["runs": [["text": "Quick picks"]]]
                                                        ]
                                                    ],
                                                    "contents": [
                                                        [
                                                            "musicTwoRowItemRenderer": [
                                                                "title": ["runs": [["text": "Midnight City"]]],
                                                                "subtitle": ["runs": [["text": "Song • M83"]]],
                                                                "navigationEndpoint": [
                                                                    "watchEndpoint": ["videoId": "dX3k_QDnzHE"]
                                                                ],
                                                                "thumbnailRenderer": [
                                                                    "musicThumbnailRenderer": [
                                                                        "thumbnail": [
                                                                            "thumbnails": [["url": "https://lh3.googleusercontent.com/x=w120-h120"]]
                                                                        ]
                                                                    ]
                                                                ]
                                                            ]
                                                        ]
                                                    ]
                                                ]
                                            ],
                                            [
                                                "continuationItemRenderer": [
                                                    "continuationEndpoint": [
                                                        "continuationCommand": ["token": "NEXT_HOME_TOKEN"]
                                                    ]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]

        let shelves = InnertubeParser.parseHome(json)
        XCTAssertEqual(shelves.count, 1)
        XCTAssertEqual(shelves[0].title, "Quick picks")
        XCTAssertEqual(shelves[0].items.first?.videoId, "dX3k_QDnzHE")
        XCTAssertEqual(InnertubeParser.continuationToken(in: json), "NEXT_HOME_TOKEN")
    }

    func testParseSearchFiltersVideosFromAllTab() {
        let json: [String: Any] = [
            "contents": [
                "musicResponsiveListItemRenderer": [
                    "playlistItemData": ["videoId": "song123"],
                    "flexColumns": [
                        ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [["text": "Real Song"]]]]],
                        ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [["text": "Song • Artist • 3:21"]]]]]
                    ]
                ]
            ],
            "extra": [
                "musicResponsiveListItemRenderer": [
                    "playlistItemData": ["videoId": "vid456"],
                    "flexColumns": [
                        ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [["text": "Official Video"]]]]],
                        ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [["text": "Video • Artist • 4:00"]]]]]
                    ]
                ]
            ]
        ]

        let allResults = InnertubeParser.parseSearchPage(json, includeVideos: false).rows
        XCTAssertEqual(allResults.count, 1)
        if case .track(let song) = allResults[0] {
            XCTAssertEqual(song.videoId, "song123")
            XCTAssertEqual(song.durationText, "3:21")
        } else {
            XCTFail("Expected track")
        }

        let videoResults = InnertubeParser.parseSearchPage(json, includeVideos: true).rows
        XCTAssertEqual(videoResults.count, 1)
        if case .track(let video) = videoResults[0] {
            XCTAssertEqual(video.videoId, "vid456")
            XCTAssertTrue(video.isVideo)
        } else {
            XCTFail("Expected video track")
        }
    }

    func testParseAccountAndChannels() {
        let accountJson: [String: Any] = [
            "activeAccountHeaderRenderer": [
                "accountName": ["runs": [["text": "Yahel"]]],
                "email": ["runs": [["text": "yahel@example.com"]]],
                "accountPhoto": ["thumbnails": [["url": "https://example.com/a.jpg"]]]
            ]
        ]
        let account = InnertubeParser.parseAccount(accountJson)
        XCTAssertEqual(account?.name, "Yahel")
        XCTAssertEqual(account?.email, "yahel@example.com")

        let channelsJson: [String: Any] = [
            "items": [
                [
                    "accountItem": [
                        "accountName": ["runs": [["text": "Brand Music"]]],
                        "channelHandle": ["runs": [["text": "@brand"]]],
                        "isSelected": true,
                        "supportedTokens": [
                            ["pageIdToken": ["pageId": "10987654321"]],
                            ["datasyncIdToken": ["datasyncIdToken": "111||222"]]
                        ]
                    ]
                ]
            ]
        ]
        let channels = InnertubeParser.parseAccountChannels(channelsJson)
        XCTAssertEqual(channels.count, 1)
        XCTAssertEqual(channels[0].pageId, "10987654321")
        XCTAssertEqual(channels[0].dataSyncId, "222")
        XCTAssertTrue(channels[0].activeOnWeb)
    }
}
