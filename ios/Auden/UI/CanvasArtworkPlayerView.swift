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
        private var player: AVPlayer?
        private var statusObservation: NSKeyValueObservation?
        private var readyObservation: NSKeyValueObservation?
        private var endObserver: NSObjectProtocol?
        private var currentURL: URL?
        private var fallbackURL: URL?
        private var triedFallback = false
        private var shouldPlay = false

        func configure(view: CanvasLoopContainerView, primaryURL: URL, fallbackURL: URL?, isPlaying: Bool) {
            self.fallbackURL = fallbackURL
            self.shouldPlay = isPlaying
            load(url: primaryURL, into: view, isPlaying: isPlaying)
        }

        func update(view: CanvasLoopContainerView, primaryURL: URL, fallbackURL: URL?, isPlaying: Bool) {
            self.fallbackURL = fallbackURL
            self.shouldPlay = isPlaying
            if currentURL != primaryURL && (!triedFallback || currentURL != fallbackURL) {
                triedFallback = false
                load(url: primaryURL, into: view, isPlaying: isPlaying)
                return
            }
            if isPlaying {
                player?.play()
            } else {
                player?.pause()
            }
        }

        private func load(url: URL, into view: CanvasLoopContainerView, isPlaying: Bool) {
            teardown()
            currentURL = url

            let headers = [
                "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1",
                "Origin": "https://music.apple.com",
                "Referer": "https://music.apple.com/"
            ]
            let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
            let item = AVPlayerItem(asset: asset)
            item.preferredForwardBufferDuration = 2.0

            let avPlayer = AVPlayer(playerItem: item)
            avPlayer.isMuted = true
            avPlayer.automaticallyWaitsToMinimizeStalling = true
            avPlayer.allowsExternalPlayback = false
            self.player = avPlayer

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            view.playerLayer.opacity = 0
            view.playerLayer.player = avPlayer
            view.playerLayer.videoGravity = .resizeAspectFill
            CATransaction.commit()

            readyObservation = view.playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { layer, _ in
                guard layer.isReadyForDisplay else { return }
                DispatchQueue.main.async {
                    guard layer.opacity < 0.99 else { return }
                    let anim = CABasicAnimation(keyPath: "opacity")
                    anim.fromValue = layer.opacity
                    anim.toValue = Float(1.0)
                    anim.duration = 0.35
                    anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    layer.opacity = 1.0
                    layer.add(anim, forKey: "canvasReadyFade")
                }
            }

            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self, weak avPlayer] _ in
                guard let self, let avPlayer else { return }
                avPlayer.seek(to: .zero) { [weak self, weak avPlayer] _ in
                    if self?.shouldPlay == true {
                        avPlayer?.play()
                    }
                }
            }

            statusObservation = item.observe(\.status, options: [.new]) { [weak self, weak view] observedItem, _ in
                if observedItem.status == .failed,
                   let self,
                   let view,
                   !self.triedFallback,
                   let fb = self.fallbackURL {
                    self.triedFallback = true
                    DispatchQueue.main.async {
                        self.load(url: fb, into: view, isPlaying: self.shouldPlay)
                    }
                }
            }

            if isPlaying {
                avPlayer.play()
            }
        }

        func teardown() {
            statusObservation?.invalidate()
            statusObservation = nil
            readyObservation?.invalidate()
            readyObservation = nil
            if let endObserver {
                NotificationCenter.default.removeObserver(endObserver)
                self.endObserver = nil
            }
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            player = nil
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
