// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import AVFoundation
import Foundation
import os

public struct AudioEnergySnapshot: Equatable, Sendable {
    public let bass: Float
    public let mid: Float
    public let treble: Float
    public let energy: Float
    public let beatPulse: Float
    public let isLiveSignal: Bool

    public init(
        bass: Float,
        mid: Float,
        treble: Float,
        energy: Float,
        beatPulse: Float,
        isLiveSignal: Bool
    ) {
        self.bass = bass
        self.mid = mid
        self.treble = treble
        self.energy = energy
        self.beatPulse = beatPulse
        self.isLiveSignal = isLiveSignal
    }

    public static let idle = AudioEnergySnapshot(
        bass: 0,
        mid: 0,
        treble: 0,
        energy: 0,
        beatPulse: 0,
        isLiveSignal: false
    )
}

/// Thread-safe multi-band audio energy & beat pulse monitor driving Apple Music's
/// optional audio-reactive backdrop and halos. Supports zero-allocation real-time PCM taps
/// from `AVAudioEngine` and falls back to pre-extracted `VocalEnvelope` curves for streaming decks.
public final class AudioReactivityMonitor: @unchecked Sendable {
    public static let shared = AudioReactivityMonitor()

    private struct State {
        var enabledPreference: Bool = true
        var lowState: Float = 0
        var midState: Float = 0
        var smoothBass: Float = 0
        var smoothMid: Float = 0
        var smoothTreble: Float = 0
        var runningBassPeak: Float = 0.08
        var runningMidPeak: Float = 0.08
        var runningTreblePeak: Float = 0.05
        var prevNormBass: Float = 0
        var beatPulse: Float = 0
        var lastLiveUptime: TimeInterval = 0
        var snapshot: AudioEnergySnapshot = .idle
        var activeVideoId: String?
        var activeEnvelope: VocalEnvelope?
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())

    public init() {}

    public func setEnabledPreference(_ enabled: Bool) {
        lock.withLock { state in
            state.enabledPreference = enabled
            if !enabled {
                state.beatPulse = 0
                state.smoothBass = 0
                state.smoothMid = 0
                state.smoothTreble = 0
                state.snapshot = .idle
            }
        }
    }

    /// Pure DSP 3-band splitter (~180 Hz LPF / 180–2600 Hz BPF / >2600 Hz HPF).
    public nonisolated static func analyzePCMFrames(
        _ samples: UnsafePointer<Float>,
        count: Int,
        sampleRate: Double,
        lowState: inout Float,
        midState: inout Float
    ) -> (bass: Float, mid: Float, treble: Float) {
        guard count > 0 else { return (0, 0, 0) }
        let sr = max(8_000.0, sampleRate)
        let alphaLow = Float(min(0.95, (2.0 * Double.pi * 180.0) / sr))
        let alphaMid = Float(min(0.95, (2.0 * Double.pi * 2_600.0) / sr))

        var sumBass: Float = 0
        var sumMid: Float = 0
        var sumTreble: Float = 0
        var low = lowState
        var lowMid = midState

        for i in 0..<count {
            let x = samples[i]
            low += alphaLow * (x - low)
            lowMid += alphaMid * (x - lowMid)
            let midVal = lowMid - low
            let trebleVal = x - lowMid

            sumBass += low * low
            sumMid += midVal * midVal
            sumTreble += trebleVal * trebleVal
        }

        lowState = low
        midState = lowMid
        let invN = 1.0 / Float(count)
        return (
            bass: sqrt(sumBass * invN),
            mid: sqrt(sumMid * invN),
            treble: sqrt(sumTreble * invN)
        )
    }

    /// Ingests an `AVAudioPCMBuffer` on the audio render thread without allocating memory.
    public func ingestAudioBuffer(_ buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData else { return }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return }
        let sr = buffer.format.sampleRate > 0 ? buffer.format.sampleRate : 44_100.0
        let chCount = Int(buffer.format.channelCount)
        let now = ProcessInfo.processInfo.systemUptime

        lock.withLock { state in
            guard state.enabledPreference else { return }
            let raw: (bass: Float, mid: Float, treble: Float)
            if chCount >= 2 {
                // Fold L/R lightly with stride-safe summation using channel 0 & channel 1 inline
                let ch0 = channels[0]
                let ch1 = channels[1]
                let srClamped = max(8_000.0, sr)
                let alphaLow = Float(min(0.95, (2.0 * Double.pi * 180.0) / srClamped))
                let alphaMid = Float(min(0.95, (2.0 * Double.pi * 2_600.0) / srClamped))
                var low = state.lowState
                var lowMid = state.midState
                var sumB: Float = 0
                var sumM: Float = 0
                var sumT: Float = 0
                for i in 0..<frames {
                    let x = 0.5 * (ch0[i] + ch1[i])
                    low += alphaLow * (x - low)
                    lowMid += alphaMid * (x - lowMid)
                    let m = lowMid - low
                    let t = x - lowMid
                    sumB += low * low
                    sumM += m * m
                    sumT += t * t
                }
                state.lowState = low
                state.midState = lowMid
                let invN = 1.0 / Float(frames)
                raw = (sqrt(sumB * invN), sqrt(sumM * invN), sqrt(sumT * invN))
            } else {
                raw = Self.analyzePCMFrames(
                    channels[0],
                    count: frames,
                    sampleRate: sr,
                    lowState: &state.lowState,
                    midState: &state.midState
                )
            }

            state.runningBassPeak = max(raw.bass, max(0.015, state.runningBassPeak * 0.996))
            state.runningMidPeak = max(raw.mid, max(0.015, state.runningMidPeak * 0.996))
            state.runningTreblePeak = max(raw.treble, max(0.010, state.runningTreblePeak * 0.996))

            let nBass = min(1.0, max(0.0, raw.bass / state.runningBassPeak))
            let nMid = min(1.0, max(0.0, raw.mid / state.runningMidPeak))
            let nTreble = min(1.0, max(0.0, raw.treble / state.runningTreblePeak))

            state.smoothBass += (nBass > state.smoothBass ? Float(0.46) : Float(0.14)) * (nBass - state.smoothBass)
            state.smoothMid += (nMid > state.smoothMid ? Float(0.42) : Float(0.16)) * (nMid - state.smoothMid)
            state.smoothTreble += (nTreble > state.smoothTreble ? Float(0.44) : Float(0.18)) * (nTreble - state.smoothTreble)

            let deltaBass = nBass - state.prevNormBass
            if deltaBass > 0.13 && nBass > 0.40 {
                let trigger = min(1.0, deltaBass * 2.8 + 0.35)
                state.beatPulse = max(state.beatPulse, trigger)
            } else {
                state.beatPulse *= 0.84
            }
            state.prevNormBass = nBass
            state.lastLiveUptime = now

            let energy = min(1.0, state.smoothBass * 0.45 + state.smoothMid * 0.38 + state.smoothTreble * 0.17)
            state.snapshot = AudioEnergySnapshot(
                bass: state.smoothBass,
                mid: state.smoothMid,
                treble: state.smoothTreble,
                energy: energy,
                beatPulse: state.beatPulse,
                isLiveSignal: true
            )
        }
    }

    public func setTrackEnvelope(videoId: String?, envelope: VocalEnvelope?) {
        lock.withLock { state in
            if state.activeVideoId != videoId {
                state.beatPulse = 0
                state.smoothBass = 0
                state.smoothMid = 0
                state.smoothTreble = 0
                state.prevNormBass = 0
            }
            state.activeVideoId = videoId
            state.activeEnvelope = envelope
        }
    }

    public func resetLivePulse(forVideoId videoId: String? = nil) {
        lock.withLock { state in
            state.beatPulse = 0
            state.smoothBass = 0
            state.smoothMid = 0
            state.smoothTreble = 0
            state.prevNormBass = 0
            state.lowState = 0
            state.midState = 0
            state.lastLiveUptime = 0
            state.snapshot = .idle
            if let videoId, state.activeVideoId != videoId {
                state.activeVideoId = videoId
                state.activeEnvelope = nil
            }
        }
    }

    /// Returns the instantaneous energy snapshot from the live PCM tap, cached track envelope,
    /// or gentle harmonic breathing when streaming before envelope readiness.
    public func sample(
        videoId: String?,
        atSeconds seconds: TimeInterval,
        isPlaying: Bool,
        enabled: Bool,
        nowUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> AudioEnergySnapshot {
        guard enabled, isPlaying else { return .idle }

        return lock.withLock { state in
            if (nowUptime - state.lastLiveUptime) < 0.22,
               state.snapshot.energy > 0.001,
               (videoId == nil || state.activeVideoId == nil || state.activeVideoId == videoId) {
                return state.snapshot
            }

            if let env = state.activeEnvelope,
               (videoId == nil || state.activeVideoId == nil || state.activeVideoId == videoId),
               !env.vocalEnergy.isEmpty {
                let posMs = Int64(max(0, seconds * 1000.0))
                let f = env.frameIndex(forMs: posMs)
                let mid = env.vocalEnergy[f]
                let bass = env.bassEnergy.indices.contains(f) ? env.bassEnergy[f] : min(1.0, mid * 0.85)
                let treble = env.trebleEnergy.indices.contains(f) ? env.trebleEnergy[f] : min(1.0, mid * 0.72)
                let onset = env.onsetStrength.indices.contains(f) ? env.onsetStrength[f] : 0

                let beatDecay = Self.beatDecayPulse(atMs: posMs, beatsMs: env.beatTimesMs)
                let pulse = min(1.0, max(beatDecay, onset * 0.72))
                let energy = min(1.0, bass * 0.45 + mid * 0.38 + treble * 0.17)
                return AudioEnergySnapshot(
                    bass: bass,
                    mid: mid,
                    treble: treble,
                    energy: energy,
                    beatPulse: pulse,
                    isLiveSignal: false
                )
            }

            // Organic breathing fallback when stream hasn't extracted envelope yet
            let t = max(0, seconds)
            let bass = Float(0.26 + 0.12 * sin(t * 2.15))
            let mid = Float(0.24 + 0.10 * cos(t * 1.45))
            let treble = Float(0.18 + 0.08 * sin(t * 3.10))
            let pulse = Float(max(0.0, pow(0.5 + 0.5 * sin(t * 2.1 * .pi), 3.0)) * 0.34)
            return AudioEnergySnapshot(
                bass: bass,
                mid: mid,
                treble: treble,
                energy: (bass + mid + treble) / 3.0,
                beatPulse: pulse,
                isLiveSignal: false
            )
        }
    }

    private nonisolated static func beatDecayPulse(atMs ms: Int64, beatsMs: [Int64]) -> Float {
        guard !beatsMs.isEmpty else { return 0 }
        var lo = 0
        var hi = beatsMs.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if beatsMs[mid] <= ms {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        let nearest = beatsMs[lo]
        guard nearest <= ms else { return 0 }
        let dt = Double(ms - nearest)
        guard dt < 420 else { return 0 }
        return Float(exp(-dt / 155.0))
    }
}
