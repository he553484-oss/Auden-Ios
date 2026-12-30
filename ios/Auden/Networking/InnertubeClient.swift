// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import CryptoKit
import Foundation

public enum InnertubeError: LocalizedError, Sendable {
    case invalidURL
    case httpError(statusCode: Int, body: String)
    case invalidJSON
    case missingSession
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "URL de YouTube Music inválida."
        case .httpError(let code, _): return "Error HTTP \(code) de YouTube Music."
        case .invalidJSON: return "Respuesta JSON inválida de YouTube Music."
        case .missingSession: return "Inicia sesión en YouTube Music para realizar esta acción."
        case .emptyResponse: return "YouTube Music devolvió una respuesta vacía."
        }
    }
}

public struct PlayerClientProfile: Sendable {
    public let clientName: String
    public let clientId: String
    public let clientVersion: String
    public let userAgent: String
    public let origin: String?
    public let osName: String?
    public let osVersion: String?
    public let androidSdkVersion: Int?
    public let deviceMake: String?
    public let deviceModel: String?
    public let platform: String?
    public let useMusicEndpoint: Bool
    public let includeUserAgentInContext: Bool
    public let requiresCipher: Bool
    public let requiresPoToken: Bool

    public init(
        clientName: String,
        clientId: String,
        clientVersion: String,
        userAgent: String,
        origin: String?,
        osName: String?,
        osVersion: String?,
        androidSdkVersion: Int?,
        deviceMake: String?,
        deviceModel: String?,
        platform: String? = nil,
        useMusicEndpoint: Bool = false,
        includeUserAgentInContext: Bool = false,
        requiresCipher: Bool = false,
        requiresPoToken: Bool = false
    ) {
        self.clientName = clientName
        self.clientId = clientId
        self.clientVersion = clientVersion
        self.userAgent = userAgent
        self.origin = origin
        self.osName = osName
        self.osVersion = osVersion
        self.androidSdkVersion = androidSdkVersion
        self.deviceMake = deviceMake
        self.deviceModel = deviceModel
        self.platform = platform
        self.useMusicEndpoint = useMusicEndpoint
        self.includeUserAgentInContext = includeUserAgentInContext
        self.requiresCipher = requiresCipher
        self.requiresPoToken = requiresPoToken
    }

    public var referer: String? { origin.map { "\($0)/" } }

    public func mediaHeaders() -> [String: String] {
        var headers = ["User-Agent": userAgent]
        if let origin { headers["Origin"] = origin }
        if let referer { headers["Referer"] = referer }
        return headers
    }

    public static let visionOS = PlayerClientProfile(
        clientName: "VISIONOS",
        clientId: "101",
        clientVersion: "1.02",
        userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
        origin: "https://music.youtube.com",
        osName: "visionOS",
        osVersion: "26.5.23O471",
        androidSdkVersion: nil,
        deviceMake: "Apple",
        deviceModel: "RealityDevice17,1",
        platform: "MOBILE",
        useMusicEndpoint: true
    )

    public static let visionOS103 = PlayerClientProfile(
        clientName: "VISIONOS",
        clientId: "101",
        clientVersion: "1.03",
        userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
        origin: "https://music.youtube.com",
        osName: "visionOS",
        osVersion: "26.5.23O471",
        androidSdkVersion: nil,
        deviceMake: "Apple",
        deviceModel: "RealityDevice17,1",
        platform: "MOBILE",
        useMusicEndpoint: true
    )

    public static let visionOS101 = PlayerClientProfile(
        clientName: "VISIONOS",
        clientId: "101",
        clientVersion: "1.01",
        userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
        origin: "https://music.youtube.com",
        osName: "visionOS",
        osVersion: "26.4.23O400",
        androidSdkVersion: nil,
        deviceMake: "Apple",
        deviceModel: "RealityDevice17,1",
        platform: "MOBILE",
        useMusicEndpoint: true
    )

    public static let visionOS01 = visionOS101

    public static let ios = PlayerClientProfile(
        clientName: "IOS",
        clientId: "5",
        clientVersion: "21.26.4",
        userAgent: "com.google.ios.youtube/21.26.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
        origin: nil,
        osName: "iOS",
        osVersion: "18.3.2.22D82",
        androidSdkVersion: nil,
        deviceMake: "Apple",
        deviceModel: "iPhone16,2"
    )

    public static let iosRecent = PlayerClientProfile(
        clientName: "IOS",
        clientId: "5",
        clientVersion: "21.29.1",
        userAgent: "com.google.ios.youtube/21.29.1 (iPhone16,2; U; CPU iOS 18_5 like Mac OS X;)",
        origin: nil,
        osName: "iOS",
        osVersion: "18.5.0.22F76",
        androidSdkVersion: nil,
        deviceMake: "Apple",
        deviceModel: "iPhone16,2"
    )

    public static let android = PlayerClientProfile(
        clientName: "ANDROID",
        clientId: "3",
        clientVersion: "21.26.364",
        userAgent: "com.google.android.youtube/21.26.364 (Linux; U; Android 15; en_US; Pixel 9 Pro; Build/AP4A.250205.002; Cronet/132.0.6834.79) gzip",
        origin: nil,
        osName: "Android",
        osVersion: "15",
        androidSdkVersion: 35,
        deviceMake: "Google",
        deviceModel: "Pixel 9 Pro"
    )

    public static let androidVR161 = PlayerClientProfile(
        clientName: "ANDROID_VR",
        clientId: "28",
        clientVersion: "1.61.48",
        userAgent: "com.google.android.apps.youtube.vr.oculus/1.61.48 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
        origin: nil,
        osName: "Android",
        osVersion: "12L",
        androidSdkVersion: 32,
        deviceMake: "Oculus",
        deviceModel: "Quest 3",
        useMusicEndpoint: true,
        includeUserAgentInContext: true
    )

    public static let androidVR = PlayerClientProfile(
        clientName: "ANDROID_VR",
        clientId: "28",
        clientVersion: "1.65.10",
        userAgent: "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
        origin: nil,
        osName: "Android",
        osVersion: "12L",
        androidSdkVersion: 32,
        deviceMake: "Oculus",
        deviceModel: "Quest 3",
        useMusicEndpoint: true,
        includeUserAgentInContext: true
    )

    public static let androidVRLegacy = PlayerClientProfile(
        clientName: "ANDROID_VR",
        clientId: "28",
        clientVersion: "1.43.32",
        userAgent: "com.google.android.apps.youtube.vr.oculus/1.43.32 (Linux; U; Android 12; en_US; Quest 3; Build/SQ3A.220605.009.A1; Cronet/107.0.5284.2)",
        origin: nil,
        osName: "Android",
        osVersion: "12",
        androidSdkVersion: 32,
        deviceMake: "Oculus",
        deviceModel: "Quest 3",
        useMusicEndpoint: true,
        includeUserAgentInContext: true
    )

    public static let androidMusic = PlayerClientProfile(
        clientName: "ANDROID_MUSIC",
        clientId: "21",
        clientVersion: "8.39.42",
        userAgent: "com.google.android.apps.youtube.music/8.39.42 (Linux; U; Android 15; en_US; Pixel 9 Pro; Build/AP4A.250205.002) gzip",
        origin: nil,
        osName: "Android",
        osVersion: "15",
        androidSdkVersion: 35,
        deviceMake: "Google",
        deviceModel: "Pixel 9 Pro",
        useMusicEndpoint: true
    )

    public static let webRemix = PlayerClientProfile(
        clientName: "WEB_REMIX",
        clientId: "67",
        clientVersion: "1.20260707.12.00",
        userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36",
        origin: "https://music.youtube.com",
        osName: nil,
        osVersion: nil,
        androidSdkVersion: nil,
        deviceMake: nil,
        deviceModel: nil,
        useMusicEndpoint: true,
        requiresCipher: true,
        requiresPoToken: true
    )

    public static let tvHTML5Simply = PlayerClientProfile(
        clientName: "TVHTML5_SIMPLY",
        clientId: "75",
        clientVersion: "1.0",
        userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36",
        origin: "https://music.youtube.com",
        osName: nil,
        osVersion: nil,
        androidSdkVersion: nil,
        deviceMake: nil,
        deviceModel: nil,
        useMusicEndpoint: true,
        requiresCipher: true,
        requiresPoToken: true
    )

    public static let tvHTML5Downgraded = PlayerClientProfile(
        clientName: "TVHTML5",
        clientId: "7",
        clientVersion: "5.20260707",
        userAgent: "Mozilla/5.0 (Linux; Android 12) Cobalt/Version",
        origin: "https://www.youtube.com",
        osName: nil,
        osVersion: nil,
        androidSdkVersion: nil,
        deviceMake: nil,
        deviceModel: nil,
        requiresCipher: true,
        requiresPoToken: true
    )

    public static let tvHTML5 = PlayerClientProfile(
        clientName: "TVHTML5",
        clientId: "7",
        clientVersion: "7.20260707.07.00",
        userAgent: "Mozilla/5.0(SMART-TV; Linux; Tizen 4.0.0.2) AppleWebKit/605.1.15 (KHTML, like Gecko) SamsungBrowser/9.2 TV Safari/605.1.15",
        origin: "https://www.youtube.com",
        osName: nil,
        osVersion: nil,
        androidSdkVersion: nil,
        deviceMake: nil,
        deviceModel: nil,
        requiresCipher: true,
        requiresPoToken: true
    )

    public static let webCreator = PlayerClientProfile(
        clientName: "WEB_CREATOR",
        clientId: "62",
        clientVersion: "1.20260707.07.00",
        userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36",
        origin: "https://studio.youtube.com",
        osName: nil,
        osVersion: nil,
        androidSdkVersion: nil,
        deviceMake: nil,
        deviceModel: nil,
        requiresCipher: true,
        requiresPoToken: true
    )
}

public enum DataSyncIdHelper {
    /// YouTube exposes `DATASYNC_ID` as `account||delegated`; the active identity is the second half.
    public static func normalize(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        guard value.contains("||") else { return value }
        let parts = value.components(separatedBy: "||")
        if let second = parts.dropFirst().first, !second.isEmpty {
            return second
        }
        return parts.first.flatMap { $0.isEmpty ? nil : $0 }
    }
}

public actor InnertubeClient {
    public static let shared = InnertubeClient()

    private static let musicBase = "https://music.youtube.com/youtubei/v1"
    public static let musicOrigin = "https://music.youtube.com"
    private static let youtubeOrigin = "https://www.youtube.com"
    private static let defaultWebRemixVersion = "1.20250101.01.00"
    private static let webRemixClientId = "67"
    private static let androidMusicClientId = "21"
    private static let androidMusicVersion = "8.39.42"
    private static let webUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"
    private static let sapisidNames = ["SAPISID", "__Secure-3PAPISID", "__Secure-1PAPISID"]

    public struct SessionScope: Sendable {
        public let dataSyncId: String?
        public let pageId: String?
        public let authUser: String
        public let clientVersion: String?
    }

    private let session: URLSession
    private var cookie: String?
    private var channelOverride: AccountChannel?
    private var scope: SessionScope?
    private var visitorData: String?
    private var visitorDataIsSessionBound = false
    private var anonymousVisitorData: String?
    private var offlineMode = false
    private var languageOverride: String?

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.httpMaximumConnectionsPerHost = 10
            config.timeoutIntervalForRequest = 14
            config.timeoutIntervalForResource = 25
            config.waitsForConnectivity = false
            config.httpShouldSetCookies = false
            self.session = URLSession(configuration: config)
        }
    }

    public func setOffline(_ offline: Bool) {
        self.offlineMode = offline
    }

    public func setLanguageOverride(_ tag: String?) {
        self.languageOverride = tag
    }

    public func setCookie(_ newCookie: String?, channel: AccountChannel? = nil) {
        if self.cookie != newCookie {
            self.scope = nil
            self.visitorData = nil
            self.visitorDataIsSessionBound = false
            self.channelOverride = channel
        } else if let channel {
            self.channelOverride = channel
        }
        self.cookie = newCookie?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    public func selectChannel(_ channel: AccountChannel?) {
        self.channelOverride = channel
    }

    public func isSignedIn() -> Bool {
        cookie != nil
    }

    public func currentCookie() -> String? {
        cookie
    }

    // MARK: - Locale

    public nonisolated static func currentLocale(override: String? = nil) -> (hl: String, gl: String, acceptLanguage: String) {
        let locale = override.flatMap { Locale(identifier: $0) } ?? Locale.current
        let lang = locale.language.languageCode?.identifier ?? "en"
        let region = locale.region?.identifier ?? "US"
        let hl = lang
        let gl = region
        return (hl, gl, "\(lang)-\(region),\(lang);q=0.9,en;q=0.8")
    }

    // MARK: - Signing & Cookies

    public static func sapisid(from cookieHeader: String) -> String? {
        var jar: [String: String] = [:]
        for entry in cookieHeader.split(separator: ";") {
            let pair = entry.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            let name = pair[0].trimmingCharacters(in: .whitespaces)
            let value = pair[1].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty && !value.isEmpty {
                jar[name] = value
            }
        }
        for name in sapisidNames {
            if let value = jar[name] { return value }
        }
        return nil
    }

    public static func sapisidHash(sapisid: String, origin: String = musicOrigin, timestamp: Int64 = Int64(Date().timeIntervalSince1970)) -> String {
        let input = "\(timestamp) \(sapisid) \(origin)"
        let digest = Insecure.SHA1.hash(data: Data(input.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "SAPISIDHASH \(timestamp)_\(hex)"
    }

    // MARK: - Visitor Data & Session Scope

    public func currentVisitorData(anonymous: Bool = false) async -> String? {
        if anonymous {
            if let anon = anonymousVisitor() { return anon }
        }
        return await ensureVisitorData()
    }

    public func ensureVisitorData(refresh: Bool = false) async -> String? {
        if !refresh, let visitorData { return visitorData }
        if let fetched = try? await fetchVisitorData() {
            if refresh || !visitorDataIsSessionBound {
                visitorData = fetched
                visitorDataIsSessionBound = false
            }
            if anonymousVisitorData == nil {
                anonymousVisitorData = fetched
            }
        }
        return visitorData
    }

    private func fetchVisitorData() async throws -> String? {
        // Primary: official music.youtube.com/youtubei/v1/visitor_id endpoint
        if let visitorURL = URL(string: "\(Self.musicBase)/visitor_id?prettyPrint=false") {
            let locale = Self.currentLocale(override: languageOverride)
            var vReq = URLRequest(url: visitorURL)
            vReq.httpMethod = "POST"
            vReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            vReq.setValue(Self.webUserAgent, forHTTPHeaderField: "User-Agent")
            vReq.setValue(Self.musicOrigin, forHTTPHeaderField: "Origin")
            vReq.setValue("\(Self.musicOrigin)/", forHTTPHeaderField: "Referer")
            vReq.setValue(Self.webRemixClientId, forHTTPHeaderField: "X-YouTube-Client-Name")
            vReq.setValue(Self.defaultWebRemixVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
            let body: [String: Any] = [
                "context": [
                    "client": [
                        "clientName": "WEB_REMIX",
                        "clientVersion": Self.defaultWebRemixVersion,
                        "hl": locale.hl,
                        "gl": locale.gl
                    ]
                ]
            ]
            vReq.httpBody = try? JSONSerialization.data(withJSONObject: body)
            if let (data, resp) = try? await session.data(for: vReq),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let vData = (json["responseContext"] as? [String: Any])?["visitorData"] as? String,
               !vData.isEmpty {
                return vData
            }
        }

        // Fallback: /sw.js_data
        guard let url = URL(string: "\(Self.youtubeOrigin)/sw.js_data") else { return nil }
        var req = URLRequest(url: url)
        req.setValue(Self.webUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await session.data(for: req)
        let text = String(data: data, encoding: .utf8) ?? ""
        let trimmed: String
        if let newlineIdx = text.firstIndex(of: "\n") {
            trimmed = String(text[text.index(after: newlineIdx)...])
        } else {
            trimmed = String(text.dropFirst(5))
        }
        guard let jsonData = trimmed.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: jsonData) else {
            return nil
        }
        return findVisitorData(in: parsed)
    }

    private func findVisitorData(in node: Any) -> String? {
        if let str = node as? String {
            if str.hasPrefix("Cg") && str.count >= 16 && str.count <= 200 {
                return str
            }
            return nil
        }
        if let arr = node as? [Any] {
            for item in arr {
                if let hit = findVisitorData(in: item) { return hit }
            }
        } else if let dict = node as? [String: Any] {
            for value in dict.values {
                if let hit = findVisitorData(in: value) { return hit }
            }
        }
        return nil
    }

    public func ensureSessionScope() async {
        guard let currentCookie = cookie else { return }
        if scope != nil { return }
        guard let fetched = try? await fetchSessionScope(sessionCookie: currentCookie) else { return }
        guard cookie == currentCookie else { return }
        scope = fetched
    }

    public func refreshSessionScope() async {
        guard cookie != nil else { return }
        scope = nil
        await ensureSessionScope()
    }

    private func fetchSessionScope(sessionCookie: String) async throws -> SessionScope? {
        guard let url = URL(string: "\(Self.musicOrigin)/") else { return nil }
        let locale = Self.currentLocale(override: languageOverride)
        var req = URLRequest(url: url)
        req.setValue(Self.webUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(locale.acceptLanguage, forHTTPHeaderField: "Accept-Language")
        req.setValue(sessionCookie, forHTTPHeaderField: "Cookie")
        if let sap = Self.sapisid(from: sessionCookie) {
            req.setValue(Self.sapisidHash(sapisid: sap), forHTTPHeaderField: "Authorization")
        }
        let (data, _) = try await session.data(for: req)
        let html = String(data: data, encoding: .utf8) ?? ""
        let loggedIn = firstMatch(pattern: #""LOGGED_IN"\s*:\s*(true|false)"#, in: html) == "true"
        let clientVersion = firstMatch(pattern: #""INNERTUBE_CLIENT_VERSION"\s*:\s*"([^"]+)""#, in: html)
        if !loggedIn {
            return clientVersion.map { SessionScope(dataSyncId: nil, pageId: nil, authUser: "0", clientVersion: $0) }
        }
        let pageId = firstMatch(pattern: #""DELEGATED_SESSION_ID"\s*:\s*"([^"]+)""#, in: html)?.nilIfEmpty
        let dataSyncId = pageId ?? DataSyncIdHelper.normalize(
            firstMatch(pattern: #""DATASYNC_ID"\s*:\s*"([^"]+)""#, in: html)
        )
        let authUser = firstMatch(pattern: #""SESSION_INDEX"\s*:\s*"?(\d+)"#, in: html)?.nilIfEmpty ?? "0"
        if let vData = firstMatch(pattern: #""VISITOR_DATA"\s*:\s*"([^"]+)""#, in: html)?.nilIfEmpty {
            visitorData = vData
            visitorDataIsSessionBound = true
        }
        return SessionScope(dataSyncId: dataSyncId, pageId: pageId, authUser: authUser, clientVersion: clientVersion)
    }

    private func firstMatch(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range), match.numberOfRanges > 1,
              let swiftRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[swiftRange])
    }

    // MARK: - Public Endpoints

    public func browse(
        browseId: String,
        params: String? = nil,
        anonymous: Bool = false,
        language: String? = nil
    ) async throws -> [String: Any] {
        var extras: [String: Any] = ["browseId": browseId]
        if let params { extras["params"] = params }
        return try await postMusic(endpoint: "browse", anonymous: anonymous, language: language, extras: extras)
    }

    public func browseMobile(browseId: String, params: String? = nil) async throws -> [String: Any] {
        var extras: [String: Any] = ["browseId": browseId]
        if let params { extras["params"] = params }
        return try await postMusic(
            endpoint: "browse",
            anonymous: true,
            clientId: Self.androidMusicClientId,
            clientName: "ANDROID_MUSIC",
            extras: extras
        )
    }

    public func browseContinuation(token: String, anonymous: Bool = false) async throws -> [String: Any] {
        try await postMusic(
            endpoint: "browse",
            query: ["ctoken": token, "continuation": token, "type": "next"],
            anonymous: anonymous,
            extras: ["continuation": token]
        )
    }

    public func accountMenu() async throws -> [String: Any] {
        try await postMusic(endpoint: "account/account_menu", anonymous: false, extras: [:])
    }

    public func accountsList() async throws -> [String: Any] {
        try await postMusic(endpoint: "account/accounts_list", anonymous: false, extras: [:])
    }

    public func accountSwitcher() async throws -> [String: Any] {
        guard let currentCookie = cookie else { throw InnertubeError.missingSession }
        await ensureSessionScope()
        guard let url = URL(string: "\(Self.youtubeOrigin)/getAccountSwitcherEndpoint") else {
            throw InnertubeError.invalidURL
        }
        let locale = Self.currentLocale(override: languageOverride)
        var req = URLRequest(url: url)
        req.setValue(Self.webUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(locale.acceptLanguage, forHTTPHeaderField: "Accept-Language")
        req.setValue(Self.youtubeOrigin, forHTTPHeaderField: "X-Origin")
        req.setValue("\(Self.youtubeOrigin)/", forHTTPHeaderField: "Referer")
        req.setValue(currentCookie, forHTTPHeaderField: "Cookie")
        req.setValue(scope?.authUser ?? "0", forHTTPHeaderField: "X-Goog-AuthUser")
        if let sap = Self.sapisid(from: currentCookie) {
            req.setValue(Self.sapisidHash(sapisid: sap, origin: Self.youtubeOrigin), forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await performWithRetry(req)
        try validateHTTP(response, data: data)
        let text = String(data: data, encoding: .utf8) ?? ""
        let body = text.components(separatedBy: ")]}'").last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? text
        guard let bodyData = body.data(using: .utf8),
              let json = try JSONSerialization.jsonObject(with: bodyData) as? [String: Any] else {
            throw InnertubeError.invalidJSON
        }
        return json
    }

    public func next(videoId: String, anonymous: Bool = false) async throws -> [String: Any] {
        try await postMusic(
            endpoint: "next",
            anonymous: anonymous,
            extras: [
                "videoId": videoId,
                "playlistId": "RDAMVM\(videoId)",
                "isAudioOnly": true
            ]
        )
    }

    public func nextPlaylist(playlistId: String, videoId: String? = nil, params: String? = nil) async throws -> [String: Any] {
        var extras: [String: Any] = [
            "playlistId": playlistId,
            "isAudioOnly": true
        ]
        if let videoId { extras["videoId"] = videoId }
        if let params { extras["params"] = params }
        return try await postMusic(endpoint: "next", anonymous: true, extras: extras)
    }

    public func transcript(videoId: String) async throws -> [String: Any] {
        let vidBytes = Array(videoId.utf8)
        let protoBytes = Data([10, UInt8(vidBytes.count)] + vidBytes)
        return try await postMusic(
            endpoint: "get_transcript",
            anonymous: true,
            extras: ["params": protoBytes.base64EncodedString()]
        )
    }

    public func search(query: String, params: String? = nil, anonymous: Bool = true) async throws -> [String: Any] {
        var extras: [String: Any] = ["query": query]
        if let params { extras["params"] = params }
        return try await postMusic(endpoint: "search", anonymous: anonymous, extras: extras)
    }

    public func searchContinuation(token: String, anonymous: Bool = true) async throws -> [String: Any] {
        try await postMusic(
            endpoint: "search",
            query: ["ctoken": token, "continuation": token, "type": "next"],
            anonymous: anonymous,
            extras: ["continuation": token]
        )
    }

    public func searchSuggestions(input: String) async throws -> [String: Any] {
        try await postMusic(
            endpoint: "music/get_search_suggestions",
            anonymous: true,
            extras: ["input": input]
        )
    }

    public func searchTypeahead(query: String) async throws -> [String: Any] {
        try await postMusic(endpoint: "search", anonymous: true, extras: ["query": query])
    }

    public func rate(videoId: String, status: LikeStatus) async throws {
        guard cookie != nil else { throw InnertubeError.missingSession }
        let endpoint: String
        switch status {
        case .like: endpoint = "like/like"
        case .dislike: endpoint = "like/dislike"
        case .indifferent: endpoint = "like/removelike"
        }
        let response = try await postMusic(
            endpoint: endpoint,
            anonymous: false,
            extras: ["target": ["videoId": videoId]]
        )
        if let err = response["error"] as? [String: Any] {
            let code = (err["code"] as? Int) ?? 400
            let msg = (err["message"] as? String) ?? "No se pudo actualizar Me gusta en YouTube Music."
            throw InnertubeError.httpError(statusCode: code, body: msg)
        }
    }

    public func ratePlaylist(playlistId: String, saved: Bool) async throws {
        guard cookie != nil else { throw InnertubeError.missingSession }
        let endpoint = saved ? "like/like" : "like/removelike"
        let response = try await postMusic(
            endpoint: endpoint,
            anonymous: false,
            extras: ["target": ["playlistId": playlistId]]
        )
        if let err = response["error"] as? [String: Any] {
            let code = (err["code"] as? Int) ?? 400
            let msg = (err["message"] as? String) ?? "No se pudo actualizar la playlist en YouTube Music."
            throw InnertubeError.httpError(statusCode: code, body: msg)
        }
    }

    public func setSubscribed(channelId: String, subscribed: Bool) async throws {
        guard cookie != nil else { throw InnertubeError.missingSession }
        let endpoint = subscribed ? "subscription/subscribe" : "subscription/unsubscribe"
        _ = try await postMusic(
            endpoint: endpoint,
            anonymous: false,
            extras: ["channelIds": [channelId]]
        )
    }

    public func sendFeedback(token: String) async throws {
        guard cookie != nil else { throw InnertubeError.missingSession }
        _ = try await postMusic(
            endpoint: "feedback",
            anonymous: false,
            extras: ["feedbackTokens": [token]]
        )
    }

    public func createPlaylist(title: String, privacy: PlaylistPrivacy, videoIds: [String] = []) async throws -> String {
        guard cookie != nil else { throw InnertubeError.missingSession }
        var extras: [String: Any] = [
            "title": title,
            "privacyStatus": privacy.rawValue
        ]
        if !videoIds.isEmpty {
            extras["videoIds"] = videoIds
        }
        let response = try await postMusic(endpoint: "playlist/create", anonymous: false, extras: extras)
        guard let playlistId = response["playlistId"] as? String else {
            throw InnertubeError.emptyResponse
        }
        return playlistId
    }

    public func deletePlaylist(playlistId: String) async throws {
        guard cookie != nil else { throw InnertubeError.missingSession }
        let rawId = playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId
        _ = try await postMusic(endpoint: "playlist/delete", anonymous: false, extras: ["playlistId": rawId])
    }

    public func addToPlaylist(playlistId: String, videoIds: [String]) async throws {
        guard cookie != nil else { throw InnertubeError.missingSession }
        let rawId = playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId
        let actions = videoIds.map { ["action": "ACTION_ADD_VIDEO", "addedVideoId": $0] }
        _ = try await postMusic(
            endpoint: "browse/edit_playlist",
            anonymous: false,
            extras: ["playlistId": rawId, "actions": actions]
        )
    }

    public func removeFromPlaylist(playlistId: String, videoId: String, setVideoId: String) async throws {
        guard cookie != nil else { throw InnertubeError.missingSession }
        let rawId = playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId
        let actions = [["action": "ACTION_REMOVE_VIDEO", "removedVideoId": videoId, "setVideoId": setVideoId]]
        _ = try await postMusic(
            endpoint: "browse/edit_playlist",
            anonymous: false,
            extras: ["playlistId": rawId, "actions": actions]
        )
    }

    public func renamePlaylist(playlistId: String, title: String) async throws {
        guard cookie != nil else { throw InnertubeError.missingSession }
        let rawId = playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId
        let actions = [["action": "ACTION_SET_PLAYLIST_NAME", "playlistName": title]]
        _ = try await postMusic(
            endpoint: "browse/edit_playlist",
            anonymous: false,
            extras: ["playlistId": rawId, "actions": actions]
        )
    }

    public func player(
        videoId: String,
        profile: PlayerClientProfile,
        anonymous: Bool = true,
        signatureTimestamp: Int? = nil,
        poToken: String? = nil
    ) async throws -> [String: Any] {
        let locale = Self.currentLocale(override: languageOverride)
        let account = anonymous ? nil : cookie
        if account != nil { await ensureSessionScope() }
        var vData = anonymous ? anonymousVisitor() : (await ensureVisitorData())
        if vData == nil {
            vData = await ensureVisitorData()
        }

        let useMusic = profile.useMusicEndpoint || profile.clientName == "WEB_REMIX" || profile.clientName == "ANDROID_MUSIC"
        let baseOrigin = useMusic ? Self.musicBase : "\(Self.youtubeOrigin)/youtubei/v1"
        var components = URLComponents(string: "\(baseOrigin)/player")!
        components.queryItems = [URLQueryItem(name: "prettyPrint", value: "false")]
        guard let url = components.url else { throw InnertubeError.invalidURL }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(profile.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(profile.clientId, forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue(profile.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        req.setValue(locale.acceptLanguage, forHTTPHeaderField: "Accept-Language")
        if let origin = profile.origin {
            req.setValue(origin, forHTTPHeaderField: "Origin")
            req.setValue(origin, forHTTPHeaderField: "X-Origin")
            req.setValue("\(origin)/", forHTTPHeaderField: "Referer")
        }
        if let vData {
            req.setValue(vData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }
        if let account {
            req.setValue(account, forHTTPHeaderField: "Cookie")
            req.setValue(scope?.authUser ?? "0", forHTTPHeaderField: "X-Goog-AuthUser")
            if let pageId = channelOverride?.pageId ?? scope?.pageId {
                req.setValue(pageId, forHTTPHeaderField: "X-Goog-PageId")
            }
            if let sap = Self.sapisid(from: account) {
                req.setValue(Self.sapisidHash(sapisid: sap), forHTTPHeaderField: "Authorization")
            }
        }

        var clientObj: [String: Any] = [
            "clientName": profile.clientName,
            "clientVersion": profile.clientVersion,
            "hl": locale.hl,
            "gl": locale.gl
        ]
        if profile.includeUserAgentInContext {
            clientObj["userAgent"] = profile.userAgent
        }
        if let platform = profile.platform { clientObj["platform"] = platform }
        if let osName = profile.osName { clientObj["osName"] = osName }
        if let osVersion = profile.osVersion { clientObj["osVersion"] = osVersion }
        if let sdk = profile.androidSdkVersion { clientObj["androidSdkVersion"] = sdk }
        if let deviceMake = profile.deviceMake { clientObj["deviceMake"] = deviceMake }
        if let deviceModel = profile.deviceModel { clientObj["deviceModel"] = deviceModel }
        if let vData { clientObj["visitorData"] = vData }

        var userObj: [String: Any] = ["lockedSafetyMode": false]
        if account != nil, let dsid = channelOverride?.dataSyncId ?? scope?.dataSyncId {
            userObj["onBehalfOfUser"] = dsid
        }

        let cpnChars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"
        let cpn = String((0..<16).compactMap { _ in cpnChars.randomElement() })

        var payload: [String: Any] = [
            "context": [
                "client": clientObj,
                "user": userObj,
                "request": ["useSsl": true]
            ],
            "videoId": videoId,
            "cpn": cpn,
            "contentCheckOk": true,
            "racyCheckOk": true
        ]
        if let signatureTimestamp {
            payload["playbackContext"] = [
                "contentPlaybackContext": [
                    "signatureTimestamp": signatureTimestamp
                ]
            ]
        }
        if let poToken, !poToken.isEmpty {
            payload["serviceIntegrityDimensions"] = [
                "poToken": poToken
            ]
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await performWithRetry(req)
        try validateHTTP(response, data: data)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InnertubeError.invalidJSON
        }
        return json
    }

    // MARK: - Core Post

    private func postMusic(
        endpoint: String,
        query: [String: String] = [:],
        anonymous: Bool = false,
        clientId: String = webRemixClientId,
        clientName: String = "WEB_REMIX",
        language: String? = nil,
        extras: [String: Any]
    ) async throws -> [String: Any] {
        let locale = Self.currentLocale(override: languageOverride)
        let hl = language ?? locale.hl
        let account = anonymous ? nil : cookie
        if account != nil {
            await ensureSessionScope()
        }
        let currentScope = account != nil ? scope : nil
        let isAndroidMusic = (clientId == Self.androidMusicClientId)
        let clientVersion = isAndroidMusic
            ? Self.androidMusicVersion
            : (currentScope?.clientVersion ?? Self.defaultWebRemixVersion)

        var components = URLComponents(string: "\(Self.musicBase)/\(endpoint)")!
        var queryItems = [
            URLQueryItem(name: "prettyPrint", value: "false"),
            URLQueryItem(name: "hl", value: hl)
        ]
        for (k, v) in query {
            queryItems.append(URLQueryItem(name: k, value: v))
        }
        components.queryItems = queryItems
        guard let url = components.url else { throw InnertubeError.invalidURL }

        let visitor = anonymous ? anonymousVisitor() : visitorData

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(language ?? locale.acceptLanguage, forHTTPHeaderField: "Accept-Language")
        req.setValue(
            isAndroidMusic ? PlayerClientProfile.androidMusic.userAgent : Self.webUserAgent,
            forHTTPHeaderField: "User-Agent"
        )
        if !isAndroidMusic {
            req.setValue(Self.musicOrigin, forHTTPHeaderField: "X-Origin")
            req.setValue(Self.musicOrigin, forHTTPHeaderField: "Origin")
            req.setValue("\(Self.musicOrigin)/", forHTTPHeaderField: "Referer")
        }
        req.setValue(clientId, forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue(clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        if let visitor {
            req.setValue(visitor, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }
        if let account {
            req.setValue(account, forHTTPHeaderField: "Cookie")
            req.setValue(currentScope?.authUser ?? "0", forHTTPHeaderField: "X-Goog-AuthUser")
            if let pageId = channelOverride?.pageId ?? currentScope?.pageId {
                req.setValue(pageId, forHTTPHeaderField: "X-Goog-PageId")
            }
            if let sap = Self.sapisid(from: account) {
                req.setValue(Self.sapisidHash(sapisid: sap), forHTTPHeaderField: "Authorization")
            }
        }

        var clientObj: [String: Any] = [
            "clientName": clientName,
            "clientVersion": clientVersion,
            "hl": hl,
            "gl": locale.gl
        ]
        if isAndroidMusic {
            if let osName = PlayerClientProfile.androidMusic.osName { clientObj["osName"] = osName }
            if let osVersion = PlayerClientProfile.androidMusic.osVersion { clientObj["osVersion"] = osVersion }
            if let sdk = PlayerClientProfile.androidMusic.androidSdkVersion { clientObj["androidSdkVersion"] = sdk }
            if let deviceMake = PlayerClientProfile.androidMusic.deviceMake { clientObj["deviceMake"] = deviceMake }
            if let deviceModel = PlayerClientProfile.androidMusic.deviceModel { clientObj["deviceModel"] = deviceModel }
        }
        if let visitor { clientObj["visitorData"] = visitor }

        var userObj: [String: Any] = ["lockedSafetyMode": false]
        if account != nil, let dsid = channelOverride?.dataSyncId ?? currentScope?.dataSyncId {
            userObj["onBehalfOfUser"] = dsid
        }

        var body: [String: Any] = [
            "context": [
                "client": clientObj,
                "user": userObj,
                "request": ["useSsl": true]
            ]
        ]
        for (k, v) in extras {
            body[k] = v
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await performWithRetry(req)
        try validateHTTP(response, data: data)

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InnertubeError.invalidJSON
        }

        if let returnedVisitor = (json["responseContext"] as? [String: Any])?["visitorData"] as? String {
            if anonymous {
                if anonymousVisitorData == nil { anonymousVisitorData = returnedVisitor }
                if cookie == nil && visitorData == nil { visitorData = returnedVisitor }
            } else if visitorData == nil {
                visitorData = returnedVisitor
            }
        }

        return json
    }

    private func anonymousVisitor() -> String? {
        if cookie == nil && !visitorDataIsSessionBound {
            return visitorData ?? anonymousVisitorData
        }
        return anonymousVisitorData
    }

    private func performWithRetry(_ request: URLRequest, attempts: Int = 3) async throws -> (Data, URLResponse) {
        if offlineMode {
            throw URLError(.notConnectedToInternet)
        }
        var backoffNs: UInt64 = 400_000_000
        var lastError: Error?
        for attempt in 0..<attempts {
            try Task.checkCancellation()
            do {
                return try await session.data(for: request)
            } catch let urlError as URLError where urlError.code == .timedOut || urlError.code == .cancelled {
                throw urlError
            } catch {
                lastError = error
                if attempt < attempts - 1 {
                    try await Task.sleep(nanoseconds: backoffNs)
                    backoffNs *= 2
                }
            }
        }
        throw lastError ?? URLError(.unknown)
    }

    private func validateHTTP(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw InnertubeError.httpError(statusCode: http.statusCode, body: body)
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
