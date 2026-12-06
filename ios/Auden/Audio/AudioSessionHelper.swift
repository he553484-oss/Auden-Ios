// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import AVFoundation
import Foundation

public enum BackgroundAudioStatus: Equatable, Sendable {
    case activePlayback
    case foregroundOnly(reason: String)

    public var description: String {
        switch self {
        case .activePlayback:
            return "Audio en segundo plano activo (.playback)"
        case .foregroundOnly(let reason):
            return "Solo primer plano (\(reason))"
        }
    }
}

/// Configures AVAudioSession safely for unsigned LiveContainer sideloading:
/// tries `.playback` for background audio and degrades gracefully if restricted.
public enum AudioSessionHelper {
    @discardableResult
    public static func configurePlaybackSession() -> BackgroundAudioStatus {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
            return .activePlayback
        } catch {
            // LiveContainer containers without background audio privileges may reject activation.
            // Retry category without active state so foreground playback remains operational.
            try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            return .foregroundOnly(reason: error.localizedDescription)
        }
    }
}
