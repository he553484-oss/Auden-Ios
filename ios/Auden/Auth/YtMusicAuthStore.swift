// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation
import SwiftUI
import WebKit

private struct PersistedAuthSession: Codable {
    var cookie: String
    var account: Account?
    var channels: [AccountChannel]
    var selectedChannel: AccountChannel?
}

/// Manages YouTube Music session cookies and brand-channel selection in App Sandbox
/// (Keychain-free so unsigned LiveContainer sideloads keep sessions reliably).
@MainActor
public final class YtMusicAuthStore: ObservableObject {
    public static let shared = YtMusicAuthStore()

    @Published public private(set) var isSignedIn: Bool = false
    @Published public private(set) var account: Account?
    @Published public private(set) var channels: [AccountChannel] = []
    @Published public private(set) var selectedChannel: AccountChannel?
    @Published public private(set) var isLoading: Bool = false
    @Published public var lastError: String?

    private var cookie: String?
    private let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = base.appendingPathComponent("Auden", isDirectory: true)
                .appendingPathComponent("ytm_session.json")
        }
        loadFromDisk()
    }

    public func applyToClient() async {
        await InnertubeClient.shared.setCookie(cookie, channel: selectedChannel)
    }

    public func saveCapturedSession(cookieHeader: String, pageChannel: AccountChannel? = nil) async {
        self.cookie = cookieHeader
        self.isSignedIn = true
        self.selectedChannel = pageChannel
        self.lastError = nil
        await InnertubeClient.shared.setCookie(cookieHeader, channel: pageChannel)
        await refreshProfile()
    }

    public func selectChannel(_ channel: AccountChannel) async {
        selectedChannel = channel
        await InnertubeClient.shared.selectChannel(channel)
        persistToDisk()
        await refreshProfile()
    }

    public func refreshProfile() async {
        guard cookie != nil else { return }
        isLoading = true
        defer { isLoading = false }
        await InnertubeClient.shared.setCookie(cookie, channel: selectedChannel)
        do {
            async let acct = YtMusicRepository.shared.account()
            async let ch = YtMusicRepository.shared.accountChannels()
            self.account = try await acct
            let fetchedChannels = try await ch
            self.channels = fetchedChannels
            if self.selectedChannel == nil {
                self.selectedChannel = fetchedChannels.first(where: \.activeOnWeb) ?? fetchedChannels.first
            }
            persistToDisk()
        } catch {
            self.lastError = error.localizedDescription
        }
    }

    public func signOut() async {
        cookie = nil
        isSignedIn = false
        account = nil
        channels = []
        selectedChannel = nil
        lastError = nil
        await InnertubeClient.shared.setCookie(nil, channel: nil)
        try? FileManager.default.removeItem(at: fileURL)
        await clearWebViewCookies()
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode(PersistedAuthSession.self, from: data),
              !saved.cookie.isEmpty else {
            return
        }
        self.cookie = saved.cookie
        self.account = saved.account
        self.channels = saved.channels
        self.selectedChannel = saved.selectedChannel
        self.isSignedIn = true
        Task {
            await InnertubeClient.shared.setCookie(saved.cookie, channel: saved.selectedChannel)
        }
    }

    private func persistToDisk() {
        guard let cookie else { return }
        let payload = PersistedAuthSession(
            cookie: cookie,
            account: account,
            channels: channels,
            selectedChannel: selectedChannel
        )
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(payload)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func clearWebViewCookies() async {
        let store = WKWebsiteDataStore.default()
        let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        let googleRecords = records.filter {
            $0.displayName.contains("google") || $0.displayName.contains("youtube")
        }
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: googleRecords)
    }
}

public struct YtMusicLoginSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var canCapture = false
    @State private var currentURLString = ""
    @State private var captureRequested = false
    @State private var isCapturing = false

    public let onCaptured: (String, AccountChannel?) -> Void

    public init(onCaptured: @escaping (String, AccountChannel?) -> Void) {
        self.onCaptured = onCaptured
    }

    public var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                YtMusicWebView(
                    captureRequested: $captureRequested,
                    canCapture: $canCapture,
                    currentURLString: $currentURLString
                ) { cookieHeader, pageChannel in
                    isCapturing = false
                    onCaptured(cookieHeader, pageChannel)
                    dismiss()
                }
                .ignoresSafeArea(edges: .bottom)

                if canCapture {
                    Button {
                        isCapturing = true
                        captureRequested = true
                    } label: {
                        HStack(spacing: 8) {
                            if isCapturing {
                                ProgressView().tint(.white)
                            }
                            Text("Usar esta cuenta en Auden")
                                .font(AppTypography.titleMedium())
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(Color.accentColor, in: Capsule())
                        .shadow(radius: 10)
                    }
                    .padding(.bottom, 18)
                }
            }
            .navigationTitle("Iniciar sesión en YouTube Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancelar") { dismiss() }
                }
            }
        }
    }
}

private struct YtMusicWebView: UIViewRepresentable {
    @Binding var captureRequested: Bool
    @Binding var canCapture: Bool
    @Binding var currentURLString: String
    let onCaptured: (String, AccountChannel?) -> Void

    private static let loginURL = URL(
        string: "https://accounts.google.com/ServiceLogin?ltmpl=music&service=youtube&prompt=select_account&continue=https%3A%2F%2Fmusic.youtube.com%2F"
    )!

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.load(URLRequest(url: Self.loginURL))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if captureRequested {
            DispatchQueue.main.async {
                captureRequested = false
                context.coordinator.captureSession(from: webView)
            }
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let parent: YtMusicWebView

        init(parent: YtMusicWebView) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            let urlStr = webView.url?.absoluteString ?? ""
            DispatchQueue.main.async {
                self.parent.currentURLString = urlStr
            }
            guard urlStr.contains("music.youtube.com") else { return }
            webView.evaluateJavaScript("Boolean(window.ytcfg && window.ytcfg.get && window.ytcfg.get('LOGGED_IN'))") { result, _ in
                let loggedIn = (result as? Bool) ?? false
                DispatchQueue.main.async {
                    self.parent.canCapture = loggedIn
                }
            }
        }

        func captureSession(from webView: WKWebView) {
            let js = """
            (() => {
              if (!window.ytcfg || !window.ytcfg.get) return null;
              return {
                loggedIn: Boolean(window.ytcfg.get('LOGGED_IN')),
                pageId: window.ytcfg.get('DELEGATED_SESSION_ID') || null,
                dataSyncId: window.ytcfg.get('DATASYNC_ID') || null
              };
            })()
            """
            webView.evaluateJavaScript(js) { result, _ in
                let info = result as? [String: Any]
                let pageId = info?["pageId"] as? String
                let rawDsid = info?["dataSyncId"] as? String
                let dsid = DataSyncIdHelper.normalize(rawDsid)

                webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                    let ytCookies = cookies.filter {
                        $0.domain.contains("youtube.com") || $0.domain.contains("google.com")
                    }
                    let header = ytCookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
                    guard InnertubeClient.sapisid(from: header) != nil else { return }
                    let channel: AccountChannel? = (pageId != nil || dsid != nil)
                        ? AccountChannel(
                            name: "Cuenta activa",
                            subtitle: "",
                            thumbnailUrl: nil,
                            pageId: pageId,
                            dataSyncId: dsid,
                            activeOnWeb: true
                        )
                        : nil
                    DispatchQueue.main.async {
                        self.parent.onCaptured(header, channel)
                    }
                }
            }
        }
    }
}
