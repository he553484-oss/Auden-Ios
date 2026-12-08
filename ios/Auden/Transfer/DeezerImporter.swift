// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public struct DeezerCollection: Equatable, Sendable {
    public let title: String
    public let tracks: [SpotifyTrackItem]
}

/// Public Deezer playlist/album link importer ported from `DeezerImporter.kt`.
public enum DeezerImporter {
    private static let linkRegex = try! NSRegularExpression(
        pattern: #"deezer\.com/(?:[a-z]{2}(?:-[a-z]{2})?/)?(playlist|album)/(\d+)"#,
        options: [.caseInsensitive]
    )

    public static func parse(input: String) -> (type: String, id: String)? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = linkRegex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let tRange = Range(match.range(at: 1), in: trimmed),
              let iRange = Range(match.range(at: 2), in: trimmed) else {
            return nil
        }
        return (String(trimmed[tRange]).lowercased(), String(trimmed[iRange]))
    }

    public static func fetchCollection(link: String) async throws -> DeezerCollection {
        guard let parsed = parse(input: link) else {
            throw URLError(.badURL)
        }
        let metaURL = URL(string: "https://api.deezer.com/\(parsed.type)/\(parsed.id)")!
        let info = try await getJSON(url: metaURL)
        let name = (info["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Deezer \(parsed.type)"

        var tracks: [SpotifyTrackItem] = []
        var next: String? = "https://api.deezer.com/\(parsed.type)/\(parsed.id)/tracks?limit=100"
        var pages = 0

        while let nextStr = next, pages < 100, let pageURL = URL(string: nextStr) {
            pages += 1
            let page = try await getJSON(url: pageURL)
            if let data = page["data"] as? [[String: Any]] {
                for row in data {
                    guard let title = row["title"] as? String, !title.isEmpty else { continue }
                    let artist = ((row["artist"] as? [String: Any])?["name"] as? String) ?? ""
                    let album = (row["album"] as? [String: Any])?["title"] as? String
                    let durSec = (row["duration"] as? NSNumber)?.intValue
                    tracks.append(SpotifyTrackItem(
                        id: String(describing: row["id"] ?? UUID().uuidString),
                        title: title,
                        artist: artist,
                        album: album,
                        durationMs: durSec.map { $0 * 1000 } ?? 0
                    ))
                }
            }
            if let nxt = page["next"] as? String, nxt.hasPrefix("https://api.deezer.com/") {
                next = nxt
            } else {
                next = nil
            }
        }

        guard !tracks.isEmpty else {
            throw NSError(domain: "DeezerImporter", code: 1, userInfo: [NSLocalizedDescriptionKey: "Esta colección de Deezer no contiene canciones legibles."])
        }
        return DeezerCollection(title: name, tracks: tracks)
    }

    private static func getJSON(url: URL) async throws -> [String: Any] {
        let (data, resp) = try await URLSession.shared.data(from: url)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.badServerResponse)
        }
        if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String {
            throw NSError(domain: "DeezerImporter", code: 2, userInfo: [NSLocalizedDescriptionKey: "Deezer: \(msg)"])
        }
        return obj
    }
}
