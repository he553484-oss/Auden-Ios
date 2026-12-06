// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public struct DjVoiceProfile: Equatable, Sendable {
    public let referenceId: String
    public let name: String

    public static let caraEs = DjVoiceProfile(referenceId: "a506459296474c9090339b87d63386dc", name: "Cara")
    public static let wendyEn = DjVoiceProfile(referenceId: "f64488022d234df1af23d31691351475", name: "Wendy")

    public static func forLanguage(_ language: String) -> DjVoiceProfile {
        language.lowercased().hasPrefix("en") ? .wendyEn : .caraEs
    }
}

public enum FishVoiceResult: Sendable {
    case wav(Data, URL?)
    case textOnly(DjSpeechError)
}

public final class FishVoiceService: Sendable {
    public static let shared = FishVoiceService()

    public static let endpoint = URL(string: "https://api.fish.audio/v1/tts")!
    public static let sampleRate: Int = 24_000
    public static let modelId = "s2.1-pro-free"
    public static let userDefaultsKey = "auden.dj.fishApiKey"

    public init() {}

    public func configuredApiKey() -> String? {
        if let saved = UserDefaults.standard.string(forKey: Self.userDefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !saved.isEmpty {
            return saved
        }
        if let infoKey = (Bundle.main.object(forInfoDictionaryKey: "FishAudioAPIKey") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !infoKey.isEmpty,
           !infoKey.hasPrefix("$(") {
            return infoKey
        }
        if let envKey = ProcessInfo.processInfo.environment["FISH_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envKey.isEmpty {
            return envKey
        }
        return nil
    }

    public func setUserApiKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.userDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: Self.userDefaultsKey)
        }
    }

    public func speak(text: String, language: String, saveDirectory: URL? = nil) async -> FishVoiceResult {
        guard let apiKey = configuredApiKey() else {
            return .textOnly(.noKey)
        }
        let voice = DjVoiceProfile.forLanguage(language)
        var req = URLRequest(url: Self.endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 35
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue(Self.modelId, forHTTPHeaderField: "model")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "text": text,
            "reference_id": voice.referenceId,
            "format": "pcm",
            "sample_rate": Self.sampleRate,
            "latency": "balanced"
        ]
        guard let payload = try? JSONSerialization.data(withJSONObject: body) else {
            return .textOnly(.network)
        }
        req.httpBody = payload

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                return .textOnly(.network)
            }
            switch http.statusCode {
            case 200...299:
                guard data.count >= 2 else { return .textOnly(.unavailable) }
                let wav = Self.wrapPcmAsWav(pcm: data, sampleRate: Self.sampleRate, channels: 1, bitsPerSample: 16)
                let savedUrl: URL?
                if let dir = saveDirectory {
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let fileUrl = dir.appendingPathComponent("dj-\(UUID().uuidString).wav")
                    do {
                        try wav.write(to: fileUrl, options: .atomic)
                        savedUrl = fileUrl
                    } catch {
                        savedUrl = nil
                    }
                } else {
                    savedUrl = nil
                }
                return .wav(wav, savedUrl)
            case 401, 403:
                return .textOnly(.keyRejected)
            case 402:
                return .textOnly(.noCredit)
            case 429:
                return .textOnly(.rateLimited)
            default:
                return .textOnly(.unavailable)
            }
        } catch {
            return .textOnly(.network)
        }
    }

    /// Wraps 16-bit little-endian mono PCM into a canonical 44-byte RIFF/WAVE container playable by AVAudioEngine.
    public static func wrapPcmAsWav(pcm: Data, sampleRate: Int, channels: UInt16 = 1, bitsPerSample: UInt16 = 16) -> Data {
        let evenLength = pcm.count - (pcm.count % 2)
        let dataSize = UInt32(evenLength)
        let byteRate = UInt32(sampleRate) * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let chunkSize = 36 + dataSize

        var wav = Data(capacity: 44 + evenLength)
        wav.append(contentsOf: "RIFF".utf8)
        wav.appendLittleEndian(chunkSize)
        wav.append(contentsOf: "WAVE".utf8)
        wav.append(contentsOf: "fmt ".utf8)
        wav.appendLittleEndian(UInt32(16))
        wav.appendLittleEndian(UInt16(1)) // PCM
        wav.appendLittleEndian(channels)
        wav.appendLittleEndian(UInt32(sampleRate))
        wav.appendLittleEndian(byteRate)
        wav.appendLittleEndian(blockAlign)
        wav.appendLittleEndian(bitsPerSample)
        wav.append(contentsOf: "data".utf8)
        wav.appendLittleEndian(dataSize)
        wav.append(pcm.prefix(evenLength))
        return wav
    }
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
