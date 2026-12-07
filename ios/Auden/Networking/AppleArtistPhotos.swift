// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

/// Resolves high-resolution Apple Music artist portraits (`mzstatic.com`) from iTunes Search + `og:image`.
/// Ported from `AppleArtistPhotos.kt`.
public actor AppleArtistPhotos {
    public static let shared = AppleArtistPhotos()

    private var cache: [String: String] = [:]
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 6
            self.session = URLSession(configuration: cfg)
        }
    }

    public func photoURL(for artistName: String, px: Int = 512) async -> String? {
        let norm = artistName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !norm.isEmpty else { return nil }
        if let cached = cache[norm] {
            return cached.isEmpty ? nil : Self.sizedURL(cached, px: px)
        }

        guard var comps = URLComponents(string: "https://itunes.apple.com/search") else { return nil }
        comps.queryItems = [
            URLQueryItem(name: "term", value: artistName),
            URLQueryItem(name: "entity", value: "musicArtist"),
            URLQueryItem(name: "limit", value: "5")
        ]
        guard let url = comps.url,
              let (data, _) = try? await session.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let match = results.first(where: {
                  ($0["artistName"] as? String)?.caseInsensitiveCompare(artistName) == .orderedSame
              }),
              let pageLink = match["artistLinkUrl"] as? String,
              let pageURL = URL(string: pageLink) else {
            cache[norm] = ""
            return nil
        }

        var req = URLRequest(url: pageURL)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        req.setValue("bytes=0-65535", forHTTPHeaderField: "Range")

        guard let (htmlData, _) = try? await session.data(for: req),
              let html = String(data: htmlData, encoding: .utf8),
              let og = Self.extractOgImage(from: html) else {
            cache[norm] = ""
            return nil
        }
        cache[norm] = og
        return Self.sizedURL(og, px: px)
    }

    public nonisolated static func extractOgImage(from html: String) -> String? {
        let pattern = #"<meta[^>]+property=["']og:image["'][^>]+content=["']([^"']+)["']"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 1), in: html) else {
            return nil
        }
        return String(html[range])
    }

    public nonisolated static func sizedURL(_ template: String, px: Int) -> String {
        let pattern = #"/\d+x\d+[^/]*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return template }
        let range = NSRange(template.startIndex..., in: template)
        return regex.stringByReplacingMatches(in: template, range: range, withTemplate: "/\(px)x\(px)bb.jpg")
    }
}
