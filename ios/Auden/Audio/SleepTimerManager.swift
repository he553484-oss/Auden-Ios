// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

/// Monotonic deadline-based sleep timer with 30-second fade-out.
/// Ported from `app/.../playback/SleepTimer.kt`.
@MainActor
public final class SleepTimerManager: ObservableObject {
    public static let presetsMinutes = [15, 30, 45, 60]
    public static let stepMinutes = 5
    public static let maxMinutes = 720
    public static let fadeOutDurationSeconds: TimeInterval = 30.0

    @Published public private(set) var deadlineUptime: TimeInterval?
    @Published public private(set) var selectedMinutes: Int?
    @Published public private(set) var afterTrack: Bool = false
    @Published public private(set) var remainingSecondsDisplay: TimeInterval?

    public var isRunning: Bool { deadlineUptime != nil || afterTrack }

    public init() {}

    public func start(minutes: Int) {
        afterTrack = false
        selectedMinutes = minutes
        let uptime = ProcessInfo.processInfo.systemUptime
        deadlineUptime = uptime + TimeInterval(minutes) * 60.0
        remainingSecondsDisplay = TimeInterval(minutes) * 60.0
    }

    public func startAfterTrack() {
        selectedMinutes = nil
        deadlineUptime = nil
        remainingSecondsDisplay = nil
        afterTrack = true
    }

    public func cancel() {
        selectedMinutes = nil
        deadlineUptime = nil
        remainingSecondsDisplay = nil
        afterTrack = false
    }

    public func remainingSeconds(nowUptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TimeInterval? {
        guard let deadlineUptime else { return nil }
        return max(0, deadlineUptime - nowUptime)
    }

    public func tick(nowUptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> (expired: Bool, volumeScale: Float) {
        guard let remaining = remainingSeconds(nowUptime: nowUptime) else {
            remainingSecondsDisplay = nil
            return (false, 1.0)
        }
        remainingSecondsDisplay = remaining
        let scale = Self.calculateFadeVolume(remainingSeconds: remaining)
        return (remaining <= 0, scale)
    }

    nonisolated public static func calculateFadeVolume(
        remainingSeconds: TimeInterval,
        fadeDuration: TimeInterval = fadeOutDurationSeconds,
        fadeOutEnabled: Bool = true
    ) -> Float {
        guard fadeOutEnabled, remainingSeconds < fadeDuration else { return 1.0 }
        guard remainingSeconds > 0, fadeDuration > 0 else { return 0.0 }
        return Float(min(max(remainingSeconds / fadeDuration, 0), 1))
    }

    nonisolated public static func minutes(atFraction fraction: Double) -> Int {
        let clamped = min(max(fraction, 0), 1)
        let raw = Double(stepMinutes) + clamped * Double(maxMinutes - stepMinutes)
        return Int((raw / Double(stepMinutes)).rounded()) * stepMinutes
    }

    nonisolated public static func fraction(ofMinutes minutes: Int) -> Double {
        Double(minutes - stepMinutes) / Double(maxMinutes - stepMinutes)
    }
}
