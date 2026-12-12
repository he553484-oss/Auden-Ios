// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation
import JavaScriptCore

public struct ZemerPlayerConfig: Equatable, Sendable {
    public let hash: String
    public let sigExpression: String?
    public let nExpression: String?
    public let nClass: String?
    public let signatureTimestamp: Int?
    public let aliases: [String]

    public init(
        hash: String,
        sigExpression: String?,
        nExpression: String?,
        nClass: String?,
        signatureTimestamp: Int?,
        aliases: [String] = []
    ) {
        self.hash = hash
        self.sigExpression = sigExpression
        self.nExpression = nExpression
        self.nClass = nClass
        self.signatureTimestamp = signatureTimestamp
        self.aliases = aliases
    }
}

/// Solves YouTube `signatureCipher` (`sig`) and throttling parameter (`n`) using ZemerCipher's
/// remote player configs (`player_configs.json`) + `base.js` evaluated safely in `JavaScriptCore`.
/// No JIT entitlements required (JSC runs cleanly under LiveContainer interpreter mode).
public actor ZemerCipherService {
    public static let shared = ZemerCipherService()

    private static let configsURL = URL(
        string: "https://raw.githubusercontent.com/ZemerTeam/zemer-cipher/master/library/src/main/assets/player_configs.json"
    )!
    private static let youtubeIframeAPIURL = URL(string: "https://www.youtube.com/iframe_api")!
    private static let youtubeMusicWebURL = URL(string: "https://music.youtube.com/")!
    private static let webUserAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"

    private let session: URLSession
    private let cacheDirectory: URL

    private var cachedConfigs: [String: ZemerPlayerConfig] = [:]
    private var lastConfigFetch: Date?
    private var loadedSolver: LoadedSolver?
    private var prepareTask: Task<LoadedSolver?, Never>?

    private struct LoadedSolver {
        let playerHash: String
        let config: ZemerPlayerConfig
        let context: JSContext
        let loadedAt: Date
    }

    public init(session: URLSession? = nil, cacheDirectory: URL? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 15
            cfg.timeoutIntervalForResource = 20
            self.session = URLSession(configuration: cfg)
        }
        if let cacheDirectory {
            self.cacheDirectory = cacheDirectory
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.cacheDirectory = caches.appendingPathComponent("Auden/zemer", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.cacheDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Public API

    public func signatureTimestamp() async -> Int? {
        guard let solver = await ensureSolver() else { return nil }
        return solver.config.signatureTimestamp
    }

    /// Deobfuscates a format's URL (whether direct `url=` with `n=` or encrypted `signatureCipher`).
    public func deobfuscate(url: URL?, signatureCipher: String?) async -> URL? {
        guard let solver = await ensureSolver() else {
            return url
        }

        var workingURL = url
        if workingURL == nil, let cipher = signatureCipher, !cipher.isEmpty {
            workingURL = decodeSignatureCipher(cipher, solver: solver)
        }
        guard let resolvedURL = workingURL else { return nil }
        return transformNParam(in: resolvedURL, solver: solver)
    }

    public func transformN(_ value: String) async -> String? {
        guard !value.isEmpty, let solver = await ensureSolver() else { return nil }
        let synthetic = "https://rr1---sn-4g5ednsz.googlevideo.com/videoplayback?n=\(value)"
        return evaluateNSolver(rawN: value, fullURL: synthetic, context: solver.context)
    }

    // MARK: - Pure Config Parsing (Testable)

    public nonisolated static func parsePlayerConfigs(_ data: Data) -> [String: ZemerPlayerConfig] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        var result: [String: ZemerPlayerConfig] = [:]
        for (key, value) in root {
            guard let obj = value as? [String: Any] else { continue }
            let sig = obj["sig"] as? String
            let nExpr = obj["n"] as? String
            let nClass = obj["nClass"] as? String
            let sts: Int? = (obj["sts"] as? NSNumber)?.intValue
                ?? (obj["sts"] as? String).flatMap(Int.init)
            let aliases = obj["aliases"] as? [String] ?? []
            let cfg = ZemerPlayerConfig(
                hash: key,
                sigExpression: sig,
                nExpression: nExpr,
                nClass: nClass,
                signatureTimestamp: sts,
                aliases: aliases
            )
            result[key] = cfg
            for alias in aliases where !alias.isEmpty && result[alias] == nil {
                result[alias] = cfg
            }
        }
        return result
    }

    public nonisolated static func extractPlayerHash(from text: String) -> String? {
        let patterns = [
            #"/s/player/([a-zA-Z0-9_-]{6,16})/"#,
            #"player\\?/([a-zA-Z0-9_-]{6,16})\\?/"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            if let match = regex.firstMatch(in: text, range: range),
               match.numberOfRanges > 1,
               let swiftRange = Range(match.range(at: 1), in: text) {
                return String(text[swiftRange])
            }
        }
        return nil
    }

    // MARK: - Loading & Caching

    private func ensureSolver() async -> LoadedSolver? {
        if let loadedSolver, Date().timeIntervalSince(loadedSolver.loadedAt) < 1800 {
            return loadedSolver
        }
        if let prepareTask {
            return await prepareTask.value
        }
        let task = Task<LoadedSolver?, Never> { [weak self] in
            guard let self else { return nil }
            return await self.buildSolver()
        }
        prepareTask = task
        let solver = await task.value
        prepareTask = nil
        if let solver {
            self.loadedSolver = solver
        }
        return solver
    }

    private func buildSolver() async -> LoadedSolver? {
        let configs = await loadConfigs()
        guard !configs.isEmpty else { return nil }

        guard let target = await resolveActivePlayerHashAndURL(configs: configs),
              let config = configs[target.hash],
              let baseJS = await fetchOrLoadBaseJS(hash: target.hash, scriptURL: target.scriptURL) else {
            return nil
        }

        guard let context = Self.buildJSContext(baseJS: baseJS, config: config) else {
            return nil
        }

        // Self-probe n transform on known challenge string to ensure solver is functional.
        let testN = "KdrqFlzJXl9EcCwlmEy"
        let syntheticURL = "https://rr1---sn-4g5ednsz.googlevideo.com/videoplayback?n=\(testN)"
        guard let probed = evaluateNSolver(rawN: testN, fullURL: syntheticURL, context: context),
              !probed.isEmpty,
              probed != testN else {
            return nil
        }

        return LoadedSolver(
            playerHash: target.hash,
            config: config,
            context: context,
            loadedAt: Date()
        )
    }

    private func loadConfigs() async -> [String: ZemerPlayerConfig] {
        if !cachedConfigs.isEmpty,
           let lastConfigFetch,
           Date().timeIntervalSince(lastConfigFetch) < 1800 {
            return cachedConfigs
        }

        let cacheURL = cacheDirectory.appendingPathComponent("player_configs.json")
        var req = URLRequest(url: Self.configsURL)
        req.setValue("Auden-iOS/2.1", forHTTPHeaderField: "User-Agent")
        if let (data, resp) = try? await session.data(for: req),
           let http = resp as? HTTPURLResponse,
           (200...299).contains(http.statusCode) {
            let parsed = Self.parsePlayerConfigs(data)
            if !parsed.isEmpty {
                try? data.write(to: cacheURL, options: .atomic)
                cachedConfigs = parsed
                lastConfigFetch = Date()
                return parsed
            }
        }

        if let diskData = try? Data(contentsOf: cacheURL) {
            let parsed = Self.parsePlayerConfigs(diskData)
            if !parsed.isEmpty {
                cachedConfigs = parsed
                lastConfigFetch = Date()
                return parsed
            }
        }
        return cachedConfigs
    }

    private func resolveActivePlayerHashAndURL(configs: [String: ZemerPlayerConfig]) async -> (hash: String, scriptURL: URL)? {
        // 1. Live YouTube iframe_api usually points directly to active player hash.
        var req = URLRequest(url: Self.youtubeIframeAPIURL)
        req.setValue(Self.webUserAgent, forHTTPHeaderField: "User-Agent")
        if let (data, _) = try? await session.data(for: req),
           let body = String(data: data, encoding: .utf8),
           let hash = Self.extractPlayerHash(from: body),
           configs[hash] != nil,
           let url = URL(string: "https://www.youtube.com/s/player/\(hash)/player_ias.vflset/en_US/base.js") {
            return (hash, url)
        }

        // 2. Fallback: parse script URL from music.youtube.com HTML
        var mReq = URLRequest(url: Self.youtubeMusicWebURL)
        mReq.setValue(Self.webUserAgent, forHTTPHeaderField: "User-Agent")
        if let (data, _) = try? await session.data(for: mReq),
           let html = String(data: data, encoding: .utf8),
           let hash = Self.extractPlayerHash(from: html),
           configs[hash] != nil,
           let url = URL(string: "https://www.youtube.com/s/player/\(hash)/player_ias.vflset/en_US/base.js") {
            return (hash, url)
        }

        // 3. Fallback: pick most recent hash cached on disk or highest sts in configs
        if let best = configs.values.max(by: { ($0.signatureTimestamp ?? 0) < ($1.signatureTimestamp ?? 0) }),
           let url = URL(string: "https://www.youtube.com/s/player/\(best.hash)/player_ias.vflset/en_US/base.js") {
            return (best.hash, url)
        }
        return nil
    }

    private func fetchOrLoadBaseJS(hash: String, scriptURL: URL) async -> String? {
        let localJS = cacheDirectory.appendingPathComponent("\(hash).base.js")
        if let cached = try? String(contentsOf: localJS, encoding: .utf8), cached.count > 10_000 {
            return cached
        }
        var req = URLRequest(url: scriptURL)
        req.setValue(Self.webUserAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let js = String(data: data, encoding: .utf8),
              js.count > 10_000 else {
            return nil
        }
        try? data.write(to: localJS, options: .atomic)
        return js
    }

    // MARK: - JavaScriptCore Execution

    private nonisolated static func buildJSContext(baseJS: String, config: ZemerPlayerConfig) -> JSContext? {
        guard let ctx = JSContext() else { return nil }

        // Minimal DOM / Browser / XHR polyfills required by YouTube player base.js
        let polyfill = """
        var window = this;
        var self = this;
        var globalThis = this;
        var _yt_player = {};
        var navigator = { userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36", language: "en-US", platform: "Win32" };
        var location = { href: "https://www.youtube.com/", hostname: "www.youtube.com", host: "www.youtube.com", protocol: "https:", origin: "https://www.youtube.com", search: "", pathname: "/" };
        var document = {
            cookie: "",
            URL: "https://www.youtube.com/",
            domain: "www.youtube.com",
            createElement: function() { return { style: {}, setAttribute: function(){}, appendChild: function(){}, addEventListener: function(){} }; },
            getElementById: function() { return null; },
            getElementsByTagName: function() { return []; },
            querySelector: function() { return null; },
            addEventListener: function() {},
            removeEventListener: function() {},
            head: { appendChild: function(){} },
            body: { appendChild: function(){} }
        };
        function XMLHttpRequest() {}
        XMLHttpRequest.prototype.open = function(){};
        XMLHttpRequest.prototype.send = function(){};
        XMLHttpRequest.prototype.setRequestHeader = function(){};
        XMLHttpRequest.prototype.addEventListener = function(){};
        function URLSearchParams(init) {
            this._map = {};
            if (typeof init === "string") {
                var s = init.charAt(0) === "?" ? init.slice(1) : init;
                if (s) {
                    var pairs = s.split("&");
                    for (var i = 0; i < pairs.length; i++) {
                        var idx = pairs[i].indexOf("=");
                        var k = idx >= 0 ? decodeURIComponent(pairs[i].slice(0, idx).replace(/\\+/g, " ")) : decodeURIComponent(pairs[i].replace(/\\+/g, " "));
                        var v = idx >= 0 ? decodeURIComponent(pairs[i].slice(idx + 1).replace(/\\+/g, " ")) : "";
                        this._map[k] = v;
                    }
                }
            }
        }
        URLSearchParams.prototype.get = function(k) { return Object.prototype.hasOwnProperty.call(this._map, k) ? this._map[k] : null; };
        URLSearchParams.prototype.set = function(k, v) { this._map[k] = String(v); };
        URLSearchParams.prototype.has = function(k) { return Object.prototype.hasOwnProperty.call(this._map, k); };
        URLSearchParams.prototype.delete = function(k) { delete this._map[k]; };
        URLSearchParams.prototype.toString = function() {
            var out = [];
            for (var k in this._map) {
                if (Object.prototype.hasOwnProperty.call(this._map, k)) {
                    out.push(encodeURIComponent(k) + "=" + encodeURIComponent(this._map[k]));
                }
            }
            return out.join("&");
        };
        function URL(u) {
            this.href = String(u);
            var q = this.href.indexOf("?");
            this.search = q >= 0 ? this.href.slice(q) : "";
            this.searchParams = new URLSearchParams(this.search);
        }
        var performance = { now: function() { return Date.now(); } };
        function setTimeout() { return 0; }
        function clearTimeout() {}
        function setInterval() { return 0; }
        function clearInterval() {}
        function addEventListener() {}
        function removeEventListener() {}
        function matchMedia() { return { matches: false, addListener: function(){}, removeListener: function(){} }; }
        """
        ctx.evaluateScript(polyfill)

        // Pure JS atob/btoa fallback if not provided
        let atobFn: @convention(block) (String) -> String = { input in
            guard let data = Data(base64Encoded: input) else { return "" }
            return String(data: data, encoding: .isoLatin1) ?? ""
        }
        let btoaFn: @convention(block) (String) -> String = { input in
            guard let data = input.data(using: .isoLatin1) else { return "" }
            return data.base64EncodedString()
        }
        ctx.setObject(atobFn, forKeyedSubscript: "atob" as NSString)
        ctx.setObject(btoaFn, forKeyedSubscript: "btoa" as NSString)

        // Inject exports at the end of YouTube's IIFE `(function(g){...})(_yt_player);`
        var solverExports = ""
        if let sigExpr = config.sigExpression, !sigExpr.isEmpty {
            solverExports += ";g.__audenSig=function(INPUT){return \(sigExpr);};"
        }
        if let nExpr = config.nExpression, !nExpr.isEmpty {
            solverExports += ";g.__audenSolveN=function(INPUT){return \(nExpr);};"
        } else if let nClass = config.nClass, !nClass.isEmpty {
            solverExports += """
            ;g.__audenSolveNUrl=function(urlStr){
                var C = g["\(nClass)"];
                if (!C) return null;
                var inst = new C(urlStr, true);
                return inst.get("n");
            };
            """
        }

        let patchedScript: String
        if let range = baseJS.range(of: "})(_yt_player);", options: .backwards) {
            patchedScript = baseJS.replacingCharacters(in: range, with: "\(solverExports)})(_yt_player);")
        } else {
            patchedScript = baseJS + "\n(function(g){\(solverExports)})(_yt_player);"
        }

        var hadException = false
        ctx.exceptionHandler = { _, _ in
            hadException = true
        }
        ctx.evaluateScript(patchedScript)
        if hadException {
            return nil
        }
        return ctx
    }

    private func decodeSignatureCipher(_ cipher: String, solver: LoadedSolver) -> URL? {
        var components = URLComponents()
        components.percentEncodedQuery = cipher
        let items = components.queryItems ?? []
        guard let rawUrlStr = items.first(where: { $0.name == "url" })?.value else {
            return nil
        }
        let sp = items.first(where: { $0.name == "sp" })?.value ?? "signature"
        guard let encryptedSig = items.first(where: { $0.name == "s" })?.value else {
            return URL(string: rawUrlStr)
        }

        guard let fn = solver.context
            .objectForKeyedSubscript("_yt_player")?
            .objectForKeyedSubscript("__audenSig"),
              !fn.isUndefined,
              let decodedSig = fn.call(withArguments: [encryptedSig])?.toString(),
              !decodedSig.isEmpty,
              decodedSig != "undefined" else {
            return nil
        }

        guard var urlComps = URLComponents(string: rawUrlStr) else {
            return nil
        }
        var qItems = urlComps.queryItems ?? []
        qItems.removeAll { $0.name == sp }
        qItems.append(URLQueryItem(name: sp, value: decodedSig))
        urlComps.queryItems = qItems
        return urlComps.url
    }

    private func transformNParam(in url: URL, solver: LoadedSolver) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              var qItems = comps.queryItems,
              let idx = qItems.firstIndex(where: { $0.name == "n" }),
              let rawN = qItems[idx].value,
              !rawN.isEmpty else {
            return url
        }
        guard let solvedN = evaluateNSolver(rawN: rawN, fullURL: url.absoluteString, context: solver.context),
              !solvedN.isEmpty else {
            return url
        }
        qItems[idx].value = solvedN
        comps.queryItems = qItems
        return comps.url ?? url
    }

    private func evaluateNSolver(rawN: String, fullURL: String, context: JSContext) -> String? {
        guard let playerObj = context.objectForKeyedSubscript("_yt_player") else { return nil }
        if let nFn = playerObj.objectForKeyedSubscript("__audenSolveN"), !nFn.isUndefined {
            if let out = nFn.call(withArguments: [rawN])?.toString(),
               !out.isEmpty,
               out != "undefined",
               out != "null" {
                return out
            }
        }
        if let nUrlFn = playerObj.objectForKeyedSubscript("__audenSolveNUrl"), !nUrlFn.isUndefined {
            if let out = nUrlFn.call(withArguments: [fullURL])?.toString(),
               !out.isEmpty,
               out != "undefined",
               out != "null" {
                return out
            }
        }
        return nil
    }
}
