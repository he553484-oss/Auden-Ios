// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation
import WebKit

public struct BotGuardTokens: Equatable, Sendable {
    public let playerRequestPoToken: String
    public let streamingDataPoToken: String

    public init(playerRequestPoToken: String, streamingDataPoToken: String) {
        self.playerRequestPoToken = playerRequestPoToken
        self.streamingDataPoToken = streamingDataPoToken
    }
}

public struct BotGuardChallenge: Equatable, Sendable {
    public let messageId: String
    public let safeScript: String?
    public let trustedResourceURL: String?
    public let interpreterHash: String
    public let program: String
    public let globalName: String
    public let clientExperimentsStateBlob: String

    public func toChallengeJSON() -> String? {
        let obj: [String: Any] = [
            "messageId": messageId,
            "interpreterJavascript": [
                "privateDoNotAccessOrElseSafeScriptWrappedValue": safeScript as Any? ?? NSNull(),
                "privateDoNotAccessOrElseTrustedResourceUrlWrappedValue": trustedResourceURL as Any? ?? NSNull()
            ],
            "interpreterHash": interpreterHash,
            "program": program,
            "globalName": globalName,
            "clientExperimentsStateBlob": clientExperimentsStateBlob
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// Off-screen WKWebView BotGuard PoToken minter ported 1:1 from Auden's `PoTokenWebView.kt`
/// + `PoTokenPage.kt` + `JavaScriptUtil.kt` + `PoTokenGenerator.kt`.
public actor BotGuardPoTokenService {
    public static let shared = BotGuardPoTokenService()

    public nonisolated static let googleApiKey = "AIzaSyDyT5W0Jh49F30Pqqtyfdf7pDLFKLJoAnw"
    public nonisolated static let requestKey = "O43z0dpjhgX20SCx4KAo"
    private static let createURL = URL(string: "https://www.youtube.com/api/jnn/v1/Create")!
    private static let generateITURL = URL(string: "https://www.youtube.com/api/jnn/v1/GenerateIT")!
    private static let webUserAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"

    private let session: URLSession
    private var activeMinter: WebViewBotGuardMinter?
    private var sessionId: String?
    private var sessionStreamingPot: String?
    private var tokenCache: [String: (tokens: BotGuardTokens, expiresAt: Date)] = [:]

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 10
            cfg.timeoutIntervalForResource = 15
            self.session = URLSession(configuration: cfg)
        }
    }

    // MARK: - Public API

    /// Mints session-bound (`playerRequestPoToken` bound to `visitorData`) and per-video
    /// (`streamingDataPoToken` bound to `videoId`) BotGuard tokens with strict 8s timeout.
    public func mintTokens(visitorData: String, videoId: String) async -> BotGuardTokens? {
        guard !visitorData.isEmpty, !videoId.isEmpty else { return nil }
        let cacheKey = "\(visitorData)|\(videoId)"
        if let cached = tokenCache[cacheKey], cached.expiresAt > Date() {
            return cached.tokens
        }

        return await withTimeoutOrNil(seconds: 8.0) { [self] in
            if let minted = await self.mintTokensInternal(visitorData: visitorData, videoId: videoId, forceRecreate: false) {
                self.tokenCache[cacheKey] = (minted, Date().addingTimeInterval(300))
                return minted
            }
            return nil
        }
    }

    public func reset() async {
        tokenCache.removeAll()
        if let minter = activeMinter {
            await minter.close()
        }
        activeMinter = nil
        sessionId = nil
        sessionStreamingPot = nil
    }

    // MARK: - Pure Testable Helpers (JavaScriptUtil.kt port)

    public nonisolated static func descramble(_ scrambled: String) -> String? {
        guard let raw = decodeYouTubeBase64(scrambled) else { return nil }
        var out = Data(count: raw.count)
        for i in 0..<raw.count {
            out[i] = raw[i] &+ 97
        }
        return String(data: out, encoding: .utf8)
    }

    public nonisolated static func u8ToBase64(_ bytes: Data) -> String {
        bytes.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
    }

    public nonisolated static func u8CommaStringToBase64(_ commaList: String) -> String? {
        let parts = commaList.split(separator: ",")
        var data = Data(capacity: parts.count)
        for p in parts {
            let trimmed = p.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let byte = UInt8(trimmed) else { return nil }
            data.append(byte)
        }
        return u8ToBase64(data)
    }

    public nonisolated static func decodeYouTubeBase64(_ b64: String) -> Data? {
        var mod = b64
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .replacingOccurrences(of: ".", with: "=")
        let rem = mod.count % 4
        if rem > 0 {
            mod += String(repeating: "=", count: 4 - rem)
        }
        return Data(base64Encoded: mod)
    }

    public nonisolated static func parseChallengeData(_ jsonData: Data) -> BotGuardChallenge? {
        guard let root = try? JSONSerialization.jsonObject(with: jsonData) as? [Any] else {
            return nil
        }
        let challengeArr: [Any]
        if root.count > 1, let scrambled = root[1] as? String,
           let descrambled = descramble(scrambled),
           let descrambledData = descrambled.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: descrambledData) as? [Any] {
            challengeArr = arr
        } else if let arr = root.first as? [Any] {
            challengeArr = arr
        } else {
            return nil
        }

        guard challengeArr.count >= 8,
              let messageId = challengeArr[0] as? String,
              let interpreterHash = challengeArr[3] as? String,
              let program = challengeArr[4] as? String,
              let globalName = challengeArr[5] as? String,
              let clientBlob = challengeArr[7] as? String else {
            return nil
        }

        let safeScript = (challengeArr[1] as? [Any])?.compactMap { $0 as? String }.first
        let trustedURL = (challengeArr[2] as? [Any])?.compactMap { $0 as? String }.first

        return BotGuardChallenge(
            messageId: messageId,
            safeScript: safeScript,
            trustedResourceURL: trustedURL,
            interpreterHash: interpreterHash,
            program: program,
            globalName: globalName,
            clientExperimentsStateBlob: clientBlob
        )
    }

    public nonisolated static func parseIntegrityTokenData(_ jsonData: Data) -> (tokenBytes: [UInt8], expiresSeconds: TimeInterval)? {
        guard let arr = try? JSONSerialization.jsonObject(with: jsonData) as? [Any],
              arr.count >= 2,
              let b64 = arr[0] as? String,
              let bytes = decodeYouTubeBase64(b64) else {
            return nil
        }
        let ttl: TimeInterval
        if let num = arr[1] as? NSNumber {
            ttl = num.doubleValue
        } else if let str = arr[1] as? String, let parsed = Double(str) {
            ttl = parsed
        } else {
            ttl = 3600
        }
        return (Array(bytes), ttl)
    }

    // MARK: - Mint Orchestration

    private func mintTokensInternal(visitorData: String, videoId: String, forceRecreate: Bool) async -> BotGuardTokens? {
        let shouldRecreate: Bool
        if forceRecreate || activeMinter == nil || sessionId != visitorData || sessionStreamingPot == nil {
            shouldRecreate = true
        } else if let minter = activeMinter {
            let dead = await minter.isExpiredOrDead()
            shouldRecreate = dead
        } else {
            shouldRecreate = true
        }

        var reloaded = false
        if shouldRecreate {
            reloaded = true
            if let old = activeMinter {
                await old.close()
            }
            activeMinter = nil
            sessionId = nil
            sessionStreamingPot = nil

            guard let newMinter = await createInitializedMinter() else {
                return nil
            }
            guard let streamingPot = await newMinter.obtainPoToken(identifier: visitorData) else {
                await newMinter.close()
                return nil
            }
            activeMinter = newMinter
            sessionId = visitorData
            sessionStreamingPot = streamingPot
        }

        guard let minter = activeMinter, let streamingPot = sessionStreamingPot else {
            return nil
        }

        if let playerPot = await minter.obtainPoToken(identifier: videoId) {
            return BotGuardTokens(playerRequestPoToken: streamingPot, streamingDataPoToken: playerPot)
        }

        if !reloaded {
            return await mintTokensInternal(visitorData: visitorData, videoId: videoId, forceRecreate: true)
        }
        return nil
    }

    private func createInitializedMinter() async -> WebViewBotGuardMinter? {
        guard let createData = await postBotguard(url: Self.createURL, bodyJSON: "[\"\(Self.requestKey)\"]"),
              let challenge = Self.parseChallengeData(createData),
              let challengeJSON = challenge.toChallengeJSON() else {
            return nil
        }

        let minter = await WebViewBotGuardMinter.create()
        guard let bgResponse = await minter.runBotGuard(challengeJSON: challengeJSON) else {
            await minter.close()
            return nil
        }

        guard let encodedRespData = try? JSONSerialization.data(withJSONObject: [Self.requestKey, bgResponse]),
              let encodedResp = String(data: encodedRespData, encoding: .utf8),
              let itData = await postBotguard(url: Self.generateITURL, bodyJSON: encodedResp),
              let (tokenBytes, expiresSeconds) = Self.parseIntegrityTokenData(itData) else {
            await minter.close()
            return nil
        }

        let ok = await minter.initializeMinter(integrityTokenBytes: tokenBytes, expiresSeconds: expiresSeconds)
        guard ok else {
            await minter.close()
            return nil
        }
        return minter
    }

    private func postBotguard(url: URL, bodyJSON: String) async -> Data? {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = Data(bodyJSON.utf8)
        req.setValue(Self.webUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json+protobuf", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.googleApiKey, forHTTPHeaderField: "x-goog-api-key")
        req.setValue("grpc-web-javascript/0.1", forHTTPHeaderField: "x-user-agent")
        req.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        req.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")

        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              http.statusCode == 200,
              !data.isEmpty else {
            return nil
        }
        return data
    }

    private func withTimeoutOrNil<T: Sendable>(seconds: TimeInterval, operation: @escaping @Sendable () async -> T?) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask {
                await operation()
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}

// MARK: - MainActor WKWebView Driver

@MainActor
private final class WebViewBotGuardMinter: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private var webView: WKWebView?
    private var pageLoaded = false
    private var loadContinuation: CheckedContinuation<Bool, Never>?
    private var botguardContinuation: CheckedContinuation<String?, Never>?
    private var minterInitContinuation: CheckedContinuation<Bool, Never>?
    private var tokenContinuations: [String: CheckedContinuation<String?, Never>] = [:]
    private var requestCounter = 0
    private var isDead = false
    private var expiresAt = Date.distantFuture

    private init(webView: WKWebView) {
        self.webView = webView
        super.init()
    }

    static func create() async -> WebViewBotGuardMinter {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let contentController = config.userContentController
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
        wv.customUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"

        let instance = WebViewBotGuardMinter(webView: wv)
        contentController.add(WeakScriptMessageHandler(target: instance), name: "botguard")
        wv.navigationDelegate = instance
        await instance.loadBasePage()
        return instance
    }

    private func loadBasePage() async {
        guard let webView, !Task.isCancelled else { return }
        _ = await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                self.loadContinuation = cont
                webView.loadHTMLString(Self.poTokenHTML, baseURL: URL(string: "https://www.youtube.com/"))
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.failAllPending()
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageLoaded = true
        loadContinuation?.resume(returning: true)
        loadContinuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isDead = true
        loadContinuation?.resume(returning: false)
        loadContinuation = nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isDead = true
        failAllPending()
    }

    func isExpiredOrDead() -> Bool {
        isDead || Date() >= expiresAt
    }

    func runBotGuard(challengeJSON: String) async -> String? {
        guard pageLoaded, !isDead, !Task.isCancelled, let webView else { return nil }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                self.botguardContinuation = cont
                let js = """
                (function() {
                    try {
                        var data = \(challengeJSON);
                        runBotGuard(data).then(function(res) {
                            window.webPoSignalOutput = res.webPoSignalOutput;
                            window.webkit.messageHandlers.botguard.postMessage({ type: "bgResult", value: res.botguardResponse });
                        }).catch(function(err) {
                            window.webkit.messageHandlers.botguard.postMessage({ type: "bgError", error: String(err) });
                        });
                    } catch (e) {
                        window.webkit.messageHandlers.botguard.postMessage({ type: "bgError", error: String(e) });
                    }
                })();
                """
                webView.evaluateJavaScript(js, completionHandler: nil)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.failAllPending()
            }
        }
    }

    func initializeMinter(integrityTokenBytes: [UInt8], expiresSeconds: TimeInterval) async -> Bool {
        guard pageLoaded, !isDead, !Task.isCancelled, let webView else { return false }
        let margin = max(60.0, expiresSeconds - 600.0)
        self.expiresAt = Date().addingTimeInterval(margin)
        let bytesArrayLiteral = integrityTokenBytes.map(String.init).joined(separator: ",")
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                self.minterInitContinuation = cont
                let js = """
                (function() {
                    try {
                        var it = new Uint8Array([\(bytesArrayLiteral)]);
                        createPoTokenMinter(window.webPoSignalOutput, it).then(function() {
                            window.webkit.messageHandlers.botguard.postMessage({ type: "minterReady", ok: true });
                        }).catch(function(err) {
                            window.webkit.messageHandlers.botguard.postMessage({ type: "minterReady", ok: false });
                        });
                    } catch (e) {
                        window.webkit.messageHandlers.botguard.postMessage({ type: "minterReady", ok: false });
                    }
                })();
                """
                webView.evaluateJavaScript(js, completionHandler: nil)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.failAllPending()
            }
        }
    }

    func obtainPoToken(identifier: String) async -> String? {
        guard pageLoaded, !isDead, !Task.isCancelled, let webView else { return nil }
        requestCounter += 1
        let reqKey = "\(requestCounter)"
        let bytesLiteral = Array(identifier.utf8).map(String.init).joined(separator: ",")
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                self.tokenContinuations[reqKey] = cont
                let js = """
                (function() {
                    var key = "\(reqKey)";
                    try {
                        var idBytes = new Uint8Array([\(bytesLiteral)]);
                        obtainPoToken(idBytes).then(function(u8) {
                            window.webkit.messageHandlers.botguard.postMessage({ type: "pot", key: key, csv: Array.from(u8).join(",") });
                        }).catch(function(err) {
                            window.webkit.messageHandlers.botguard.postMessage({ type: "pot", key: key, csv: null });
                        });
                    } catch (e) {
                        window.webkit.messageHandlers.botguard.postMessage({ type: "pot", key: key, csv: null });
                    }
                })();
                """
                webView.evaluateJavaScript(js, completionHandler: nil)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.failTokenContinuation(key: reqKey)
            }
        }
    }

    private func failTokenContinuation(key: String) {
        let cont = tokenContinuations.removeValue(forKey: key)
        cont?.resume(returning: nil)
    }

    func close() {
        isDead = true
        failAllPending()
        webView?.stopLoading()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "botguard")
        webView?.navigationDelegate = nil
        webView = nil
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }
        switch type {
        case "bgResult":
            let val = body["value"] as? String
            botguardContinuation?.resume(returning: val)
            botguardContinuation = nil
        case "bgError":
            isDead = true
            botguardContinuation?.resume(returning: nil)
            botguardContinuation = nil
        case "minterReady":
            let ok = (body["ok"] as? Bool) ?? false
            if !ok { isDead = true }
            minterInitContinuation?.resume(returning: ok)
            minterInitContinuation = nil
        case "pot":
            guard let key = body["key"] as? String else { return }
            let csv = body["csv"] as? String
            let token = csv.flatMap { BotGuardPoTokenService.u8CommaStringToBase64($0) }
            let cont = tokenContinuations.removeValue(forKey: key)
            cont?.resume(returning: token)
        default:
            break
        }
    }

    private func failAllPending() {
        loadContinuation?.resume(returning: false)
        loadContinuation = nil
        botguardContinuation?.resume(returning: nil)
        botguardContinuation = nil
        minterInitContinuation?.resume(returning: false)
        minterInitContinuation = nil
        let pending = tokenContinuations
        tokenContinuations.removeAll()
        for (_, cont) in pending {
            cont.resume(returning: nil)
        }
    }

    private static let poTokenHTML = """
    <!DOCTYPE html>
    <html lang="en"><head><title></title><script>
    var bgVmFunctions = null;
    var bgVm = null;
    var bgProgram = null;
    var poTokenMinter = null;

    function loadBotGuard(challengeData) {
      bgVm = window[challengeData.globalName];
      bgProgram = challengeData.program;
      bgVmFunctions = null;
      if (!bgVm || !bgVm.a) throw new Error('[BotGuardClient]: VM not ready');
      var vmFunctionsCallback = function(asyncSnapshotFunction, shutdownFunction, passEventFunction, checkCameraFunction) {
        bgVmFunctions = {
          asyncSnapshotFunction: asyncSnapshotFunction,
          shutdownFunction: shutdownFunction,
          passEventFunction: passEventFunction,
          checkCameraFunction: checkCameraFunction
        };
      };
      bgVm.a(bgProgram, vmFunctionsCallback, true, undefined, function() {}, [[], []]);
      return new Promise(function(resolve, reject) {
        var attempts = 0;
        var checkInterval = setInterval(function() {
          if (bgVmFunctions && bgVmFunctions.asyncSnapshotFunction) {
            clearInterval(checkInterval);
            resolve({ vmFunctions: bgVmFunctions, vm: bgVm, program: bgProgram });
          } else if (attempts >= 6000) {
            clearInterval(checkInterval);
            reject(new Error('[BotGuardClient]: Timeout waiting for asyncSnapshotFunction'));
          }
          attempts++;
        }, 1);
      });
    }

    function snapshot(botguard, args) {
      return new Promise(function(resolve, reject) {
        botguard.vmFunctions.asyncSnapshotFunction(
          function(response) { resolve(response); },
          [args.contentBinding, args.signedTimestamp, args.webPoSignalOutput, args.skipPrivacyBuffer]
        );
      });
    }

    function runBotGuard(challengeData) {
      var interpreterJavascript = challengeData.interpreterJavascript.privateDoNotAccessOrElseSafeScriptWrappedValue;
      if (!interpreterJavascript) throw new Error('[BotGuardClient]: No interpreter JS');
      new Function(interpreterJavascript)();
      var webPoSignalOutput = [];
      return loadBotGuard({ globalName: challengeData.globalName, program: challengeData.program })
        .then(function(botguard) { return snapshot(botguard, { webPoSignalOutput: webPoSignalOutput }); })
        .then(function(botguardResponse) { return { webPoSignalOutput: webPoSignalOutput, botguardResponse: botguardResponse }; });
    }

    async function createPoTokenMinter(webPoSignalOutput, integrityToken) {
      var getMinter = webPoSignalOutput[0];
      if (typeof getMinter !== 'function') throw new Error('PMD:NotFunction');
      var minterResult = getMinter(integrityToken);
      var mintCallback = (minterResult && typeof minterResult.then === 'function') ? await minterResult : minterResult;
      if (typeof mintCallback !== 'function') throw new Error('APF:NotFunction');
      poTokenMinter = mintCallback;
    }

    async function obtainPoToken(identifier) {
      if (!poTokenMinter) throw new Error('MNT:NotInit');
      var mintResult = poTokenMinter(identifier);
      var result = (mintResult && typeof mintResult.then === 'function') ? await mintResult : mintResult;
      if (!(result instanceof Uint8Array)) throw new Error('ODM:Invalid');
      return result;
    }
    </script></head><body></body></html>
    """
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}
