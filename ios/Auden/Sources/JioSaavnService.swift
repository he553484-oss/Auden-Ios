// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import CommonCrypto
import Foundation

public struct SaavnStream: Equatable, Sendable {
    public let url: URL
    public let kbps: Int?
}

public struct SaavnTrack: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let album: String?
    public let durationSeconds: Int?
    public let artworkUrl: String?
    public let isExplicit: Bool
    public let encryptedMediaUrl: String
    public let supports320: Bool

    public func toSong(sourceId: String) -> Song {
        let durationText: String? = durationSeconds.map { secs in
            String(format: "%d:%02d", secs / 60, secs % 60)
        }
        return Song(
            videoId: "src:\(sourceId):\(id)",
            title: title,
            artist: artist,
            thumbnailUrl: artworkUrl,
            durationText: durationText,
            albumName: album,
            isExplicit: isExplicit
        )
    }
}

/// Native Swift port of `JioSaavnService.kt` + `JioSaavnSource.kt`.
public actor JioSaavnService {
    public static let shared = JioSaavnService()

    private static let baseURL = "https://www.jiosaavn.com/api.php"
    private static let desKeyBytes = Array("38346591".utf8)
    private static let minUsableKbps = 160

    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 6
            cfg.timeoutIntervalForResource = 8
            self.session = URLSession(configuration: cfg)
        }
    }

    public func searchSongs(query: String, limit: Int = 10) async -> [SaavnTrack] {
        guard var comps = URLComponents(string: Self.baseURL) else { return [] }
        comps.queryItems = [
            URLQueryItem(name: "__call", value: "search.getResults"),
            URLQueryItem(name: "_format", value: "json"),
            URLQueryItem(name: "_marker", value: "0"),
            URLQueryItem(name: "api_version", value: "4"),
            URLQueryItem(name: "ctx", value: "android"),
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "p", value: "1"),
            URLQueryItem(name: "n", value: String(max(1, limit)))
        ]
        guard let url = comps.url,
              let data = try? await get(url: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            return []
        }

        let parsed = results.compactMap(Self.parseRawSong)
        // Prioritize explicit recordings over clean duplicates, matching `prioritizeExplicit`
        return parsed.sorted { ($0.isExplicit ? 1 : 0) > ($1.isExplicit ? 1 : 0) }
    }

    public func streamURL(trackId: String) async -> SaavnStream? {
        guard var comps = URLComponents(string: Self.baseURL) else { return nil }
        comps.queryItems = [
            URLQueryItem(name: "__call", value: "song.getDetails"),
            URLQueryItem(name: "_format", value: "json"),
            URLQueryItem(name: "_marker", value: "0"),
            URLQueryItem(name: "api_version", value: "4"),
            URLQueryItem(name: "ctx", value: "android"),
            URLQueryItem(name: "pids", value: trackId)
        ]
        guard let url = comps.url,
              let data = try? await get(url: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let songObj: [String: Any]? = (root["songs"] as? [[String: Any]])?.first
            ?? root.values.compactMap { $0 as? [String: Any] }.first
        guard let songObj, let track = Self.parseRawSong(songObj) else { return nil }
        guard let stream = Self.bestStream(encryptedUrl: track.encryptedMediaUrl, supports320: track.supports320) else {
            return nil
        }
        if let kbps = stream.kbps, kbps <= Self.minUsableKbps {
            return nil
        }
        return stream
    }

    private func get(url: URL) async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        req.setValue("49.36.0.1", forHTTPHeaderField: "X-Forwarded-For")
        req.setValue("49.36.0.1", forHTTPHeaderField: "X-Real-IP")
        req.setValue("en-IN,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        req.setValue("explicit_content=1", forHTTPHeaderField: "Cookie")
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    // MARK: - Pure Helpers (unit-tested)

    public nonisolated static func decryptMediaURL(_ encrypted: String) -> String {
        guard !encrypted.isEmpty,
              let cipherData = Data(base64Encoded: encrypted, options: .ignoreUnknownCharacters),
              !cipherData.isEmpty else {
            return ""
        }
        let outLength = cipherData.count + kCCBlockSizeDES
        var outBytes = [UInt8](repeating: 0, count: outLength)
        var numBytesDecrypted: size_t = 0

        let status = cipherData.withUnsafeBytes { dataPtr in
            desKeyBytes.withUnsafeBytes { keyPtr in
                CCCrypt(
                    CCOperation(kCCDecrypt),
                    CCAlgorithm(kCCAlgorithmDES),
                    CCOptions(kCCOptionECBMode | kCCOptionPKCS7Padding),
                    keyPtr.baseAddress,
                    kCCKeySizeDES,
                    nil,
                    dataPtr.baseAddress,
                    cipherData.count,
                    &outBytes,
                    outLength,
                    &numBytesDecrypted
                )
            }
        }
        guard status == kCCSuccess else { return "" }
        return String(bytes: outBytes.prefix(numBytesDecrypted), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    public nonisolated static func selectBestSaavnStream(decryptedUrl: String, supports320: Bool) -> SaavnStream? {
        guard !decryptedUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let pattern = #"_(48|96|160|320)\.(mp4|aac|mp3)(?=[?#]|$)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: decryptedUrl, range: NSRange(decryptedUrl.startIndex..., in: decryptedUrl)),
              let fullRange = Range(match.range, in: decryptedUrl),
              let kbpsRange = Range(match.range(at: 1), in: decryptedUrl),
              let extRange = Range(match.range(at: 2), in: decryptedUrl) else {
            return URL(string: decryptedUrl).map { SaavnStream(url: $0, kbps: nil) }
        }

        let offered = Int(decryptedUrl[kbpsRange])
        if !supports320 {
            return URL(string: decryptedUrl).map { SaavnStream(url: $0, kbps: offered) }
        }
        let ext = String(decryptedUrl[extRange])
        var upgraded = decryptedUrl
        upgraded.replaceSubrange(fullRange, with: "_320.\(ext)")
        return URL(string: upgraded).map { SaavnStream(url: $0, kbps: 320) }
    }

    public nonisolated static func bestStream(encryptedUrl: String, supports320: Bool) -> SaavnStream? {
        let decrypted = decryptMediaURL(encryptedUrl)
        return selectBestSaavnStream(decryptedUrl: decrypted, supports320: supports320)
    }

    private nonisolated static func parseRawSong(_ obj: [String: Any]) -> SaavnTrack? {
        guard let id = obj["id"] as? String, !id.isEmpty,
              let title = obj["title"] as? String, !title.isEmpty else { return nil }
        let more = obj["more_info"] as? [String: Any] ?? [:]
        let artistMap = more["artistMap"] as? [String: Any] ?? [:]
        let primary = (artistMap["primary_artists"] as? [[String: Any]] ?? [])
            .compactMap { $0["name"] as? String }
            .filter { !$0.isEmpty }
        let artist = primary.isEmpty ? "Unknown Artist" : primary.joined(separator: ", ")
        let rawImage = (obj["image"] as? String ?? "")
            .replacingOccurrences(of: "150x150", with: "500x500")
            .replacingOccurrences(of: "50x50", with: "500x500")
            .replacingOccurrences(of: "http://", with: "https://")
        let explicitRaw = String(describing: obj["explicit_content"] ?? "")
        let isExplicit = explicitRaw == "1" || explicitRaw.caseInsensitiveCompare("true") == .orderedSame
        let durationSec = Int(String(describing: more["duration"] ?? ""))
        let enc = more["encrypted_media_url"] as? String ?? ""
        let supports320 = String(describing: more["320kbps"] ?? "").caseInsensitiveCompare("true") == .orderedSame
        let album = (more["album"] as? String).flatMap { $0.isEmpty ? nil : $0 }

        return SaavnTrack(
            id: id,
            title: title,
            artist: artist,
            album: album,
            durationSeconds: durationSec,
            artworkUrl: rawImage.isEmpty ? nil : rawImage,
            isExplicit: isExplicit,
            encryptedMediaUrl: enc,
            supports320: supports320
        )
    }
}
