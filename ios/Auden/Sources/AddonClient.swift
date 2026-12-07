// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public struct AddonManifest: Codable, Equatable, Sendable {
    public let id: String
    public let name: String?
    public let version: String?
    public let resources: [String]
    public let allowDownloads: Bool?

    public var isPlayable: Bool {
        let lower = Set(resources.map { $0.lowercased() })
        return lower.contains("search") && lower.contains("stream")
    }
}

public struct AddonTrack: Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let artist: String?
    public let album: String?
    public let durationMs: Int64?
    public let duration: Int?
    public let artwork: String?

    public var resolvedDurationSeconds: Int? {
        if let durationMs, durationMs > 0 { return Int(durationMs / 1000) }
        if let duration, duration > 0 { return duration }
        return nil
    }
}

public struct AddonStream: Codable, Equatable, Sendable {
    public let url: String
    public let headers: [String: String]?
    public let codec: String?
    public let bitrateKbps: Int?
}

/// HTTP Addon client ported from `AddonClient.kt` (`/manifest.json`, `/search`, `/stream/{id}`).
public actor AddonClient {
    public let baseUrl: String
    private let session: URLSession

    public init(rawBaseUrl: String, session: URLSession? = nil) {
        self.baseUrl = Self.normalizeBase(rawBaseUrl)
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 10
            cfg.timeoutIntervalForResource = 15
            self.session = URLSession(configuration: cfg)
        }
    }

    public nonisolated static func normalizeBase(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        if trimmed.lowercased().hasSuffix("/manifest.json") {
            trimmed = String(trimmed.dropLast("/manifest.json".count))
        }
        return trimmed
    }

    public func manifest() async throws -> AddonManifest {
        guard let url = URL(string: "\(baseUrl)/manifest.json") else {
            throw URLError(.badURL)
        }
        let (data, resp) = try await session.data(from: url)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let manifest = try JSONDecoder().decode(AddonManifest.self, from: data)
        guard !manifest.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              manifest.isPlayable else {
            throw URLError(.cannotParseResponse)
        }
        return manifest
    }

    public func search(query: String, title: String = "", artist: String = "") async throws -> [AddonTrack] {
        guard var comps = URLComponents(string: "\(baseUrl)/search") else {
            throw URLError(.badURL)
        }
        var items = [URLQueryItem(name: "q", value: query)]
        if !title.isEmpty { items.append(URLQueryItem(name: "title", value: title)) }
        if !artist.isEmpty { items.append(URLQueryItem(name: "artist", value: artist)) }
        comps.queryItems = items
        guard let url = comps.url else { throw URLError(.badURL) }

        let (data, resp) = try await session.data(from: url)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        struct SearchEnvelope: Codable {
            let tracks: [AddonTrack]?
            let results: [AddonTrack]?
        }
        let env = try JSONDecoder().decode(SearchEnvelope.self, from: data)
        return env.tracks ?? env.results ?? []
    }

    public func stream(trackId: String) async throws -> AddonStream {
        let encoded = trackId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? trackId
        guard let url = URL(string: "\(baseUrl)/stream/\(encoded)") else {
            throw URLError(.badURL)
        }
        let (data, resp) = try await session.data(from: url)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(AddonStream.self, from: data)
    }
}
