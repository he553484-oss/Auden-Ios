// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import AVFoundation
import SwiftUI
import UIKit

/// Looping muted video layer for animated cover art (Apple Music motion artwork / Canvas).
public struct CanvasArtworkPlayerView: UIViewRepresentable {
    public let primaryURL: URL
    public let fallbackURL: URL?
    public let isPlaying: Bool

    public init(primaryURL: URL, fallbackURL: URL? = nil, isPlaying: Bool) {
        self.primaryURL = primaryURL
        self.fallbackURL = fallbackURL
        self.isPlaying = isPlaying
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeUIView(context: Context) -> CanvasLoopContainerView {
        let view = CanvasLoopContainerView()
        context.coordinator.configure(view: view, primaryURL: primaryURL, fallbackURL: fallbackURL, isPlaying: isPlaying)
        return view
    }

    public func updateUIView(_ uiView: CanvasLoopContainerView, context: Context) {
        context.coordinator.update(view: uiView, primaryURL: primaryURL, fallbackURL: fallbackURL, isPlaying: isPlaying)
    }

    public static func dismantleUIView(_ uiView: CanvasLoopContainerView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    public final class Coordinator: NSObject {
        private var queuePlayer: AVQueuePlayer?
        private var looper: AVPlayerLooper?
        private var statusObservation: NSKeyValueObservation?
        private var currentURL: URL?
        private var fallbackURL: URL?
        private var triedFallback = false

        func configure(view: CanvasLoopContainerView, primaryURL: URL, fallbackURL: URL?, isPlaying: Bool) {
            self.fallbackURL = fallbackURL
            load(url: primaryURL, into: view, isPlaying: isPlaying)
        }

        func update(view: CanvasLoopContainerView, primaryURL: URL, fallbackURL: URL?, isPlaying: Bool) {
            self.fallbackURL = fallbackURL
            if currentURL != primaryURL && (!triedFallback || currentURL != fallbackURL) {
                triedFallback = false
                load(url: primaryURL, into: view, isPlaying: isPlaying)
                return
            }
            if isPlaying {
                queuePlayer?.play()
            } else {
                queuePlayer?.pause()
            }
        }

        private func load(url: URL, into view: CanvasLoopContainerView, isPlaying: Bool) {
            teardown()
            currentURL = url

            let headers = [
                "Origin": "https://music.apple.com",
                "Referer": "https://music.apple.com/"
            ]
            let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
            let item = AVPlayerItem(asset: asset)
            let player = AVQueuePlayer()
            player.isMuted = true
            player.automaticallyWaitsToMinimizeStalling = false
            player.allowsExternalPlayback = false

            let loop = AVPlayerLooper(player: player, templateItem: item)
            self.queuePlayer = player
            self.looper = loop

            view.playerLayer.player = player
            view.playerLayer.videoGravity = .resizeAspectFill

            statusObservation = item.observe(\.status, options: [.new]) { [weak self, weak view] observedItem, _ in
                if observedItem.status == .failed,
                   let self,
                   let view,
                   !self.triedFallback,
                   let fb = self.fallbackURL {
                    self.triedFallback = true
                    DispatchQueue.main.async {
                        self.load(url: fb, into: view, isPlaying: isPlaying)
                    }
                }
            }

            if isPlaying {
                player.play()
            }
        }

        func teardown() {
            statusObservation?.invalidate()
            statusObservation = nil
            queuePlayer?.pause()
            looper?.disableLooping()
            looper = nil
            queuePlayer = nil
        }
    }
}

public final class CanvasLoopContainerView: UIView {
    public override static var layerClass: AnyClass { AVPlayerLayer.self }
    public var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
