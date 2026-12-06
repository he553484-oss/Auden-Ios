// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public enum FilterKind: Sendable {
    case bell
    case lowShelf
    case highShelf
}

public struct FilterSlot: Sendable {
    public let kind: FilterKind
    public let frequencyHz: Float

    public init(kind: FilterKind, frequencyHz: Float) {
        self.kind = kind
        self.frequencyHz = frequencyHz
    }
}

public enum EqualizerPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case flat
    case acoustic
    case bassBoost
    case bassCut
    case vocal
    case trebleBoost
    case trebleCut
    case loudness
    case spokenWord
    case electronic
    case rock
    case hipHop
    case jazz
    case classical
    case smallSpeakers
    case lateNight
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .flat: return "Plano"
        case .acoustic: return "Acústico"
        case .bassBoost: return "Más graves"
        case .bassCut: return "Menos graves"
        case .vocal: return "Vocal"
        case .trebleBoost: return "Más agudos"
        case .trebleCut: return "Menos agudos"
        case .loudness: return "Sonoridad"
        case .spokenWord: return "Voz hablada"
        case .electronic: return "Electrónica"
        case .rock: return "Rock"
        case .hipHop: return "Hip-Hop"
        case .jazz: return "Jazz"
        case .classical: return "Clásica"
        case .smallSpeakers: return "Altavoces pequeños"
        case .lateNight: return "Noche"
        case .custom: return "Personalizado"
        }
    }

    public var bandsDb: [Float] {
        switch self {
        case .flat: return [0, 0, 0, 0, 0, 0, 0]
        case .acoustic: return [3, 1.5, 0, 1.5, 2.5, 2, 1]
        case .bassBoost: return [6, 4, 1.5, 0, 0, 0, 0]
        case .bassCut: return [-6, -4, -1.5, 0, 0, 0, 0]
        case .vocal: return [-3, -1.5, 1, 3.5, 3, 1, -1]
        case .trebleBoost: return [0, 0, 0, 0, 1.5, 3.5, 5]
        case .trebleCut: return [0, 0, 0, 0, -1.5, -3.5, -5]
        case .loudness: return [6, 3.5, 0, -1.5, -1, 2, 5]
        case .spokenWord: return [-5, -2.5, 1.5, 4, 3.5, 1.5, -2]
        case .electronic: return [5, 3, -1, 0, 1, 3, 4]
        case .rock: return [4, 2.5, -1, -1.5, 1, 3, 3.5]
        case .hipHop: return [6, 4, 0.5, -1, 0.5, 2, 2.5]
        case .jazz: return [3, 1.5, 0, 1, 1.5, 2, 2.5]
        case .classical: return [3, 2, 0, 0, 1, 2.5, 3]
        case .smallSpeakers: return [5, 4, 2, 0.5, 0, -1, -2]
        case .lateNight: return [3, 1, 0, 1.5, 1, -1, -3]
        case .custom: return []
        }
    }

    public static func matching(bandsDb: [Float]) -> EqualizerPreset {
        for preset in allCases where preset != .custom {
            let ref = preset.bandsDb
            guard ref.count == bandsDb.count else { continue }
            if zip(ref, bandsDb).allSatisfy({ abs($0 - $1) < 0.05 }) {
                return preset
            }
        }
        return .custom
    }
}

public enum EqLayout {
    public static let manualBandsHz: [Float] = [60, 150, 400, 1_000, 2_500, 6_000, 14_000]
    public static let manualLabels = ["60", "150", "400", "1k", "2.5k", "6k", "14k"]
    public static let manualQ: Float = 1.0
    public static let manualFirst = 0
    public static let manualCount = 7
    public static let toneLow = 7
    public static let toneMid = 8
    public static let toneHigh = 9
    public static let slotsCount = 10
    public static let manualRangeDb: Float = 12.0
    public static let toneSteps = 5
    public static let toneDbPerStep: Float = 1.2

    public static let slots: [FilterSlot] = {
        var list = manualBandsHz.enumerated().map { idx, hz -> FilterSlot in
            let kind: FilterKind
            if idx == 0 { kind = .lowShelf }
            else if idx == manualBandsHz.count - 1 { kind = .highShelf }
            else { kind = .bell }
            return FilterSlot(kind: kind, frequencyHz: hz)
        }
        list.append(FilterSlot(kind: .lowShelf, frequencyHz: 250))
        list.append(FilterSlot(kind: .bell, frequencyHz: 1_000))
        list.append(FilterSlot(kind: .highShelf, frequencyHz: 4_000))
        return list
    }()
}

public struct EqCurve: Equatable, Sendable {
    public let gainsDb: [Float]
    public let qs: [Float]
    public let preampDb: Float

    private static let makeupFraction: Float = 0.5
    private static let responsePoints = 96

    public static let flat = EqCurve.of(
        gainsDb: Array(repeating: 0, count: EqLayout.slotsCount),
        qs: Array(repeating: 0.707, count: EqLayout.slotsCount)
    )

    public static func of(gainsDb: [Float], qs: [Float]) -> EqCurve {
        EqCurve(gainsDb: gainsDb, qs: qs, preampDb: preampFor(gainsDb: gainsDb, qs: qs))
    }

    public static func manual(bandsDb: [Float]) -> EqCurve {
        var gains = Array(repeating: Float(0), count: EqLayout.slotsCount)
        var qs = Array(repeating: Float(0.707), count: EqLayout.slotsCount)
        for band in 0..<EqLayout.manualCount {
            let value = band < bandsDb.count ? bandsDb[band] : 0
            gains[EqLayout.manualFirst + band] = min(max(value, -EqLayout.manualRangeDb), EqLayout.manualRangeDb)
            qs[EqLayout.manualFirst + band] = EqLayout.manualQ
        }
        return EqCurve.of(gainsDb: gains, qs: qs)
    }

    public static func tone(x: Int, y: Int, focused: Bool) -> EqCurve {
        var gains = Array(repeating: Float(0), count: EqLayout.slotsCount)
        var qs = Array(repeating: Float(0.707), count: EqLayout.slotsCount)
        let steps = EqLayout.toneSteps
        let tilt = Float(min(max(x, -steps), steps)) * EqLayout.toneDbPerStep
        let contour = Float(min(max(y, -steps), steps)) * EqLayout.toneDbPerStep

        gains[EqLayout.toneLow] = -tilt
        gains[EqLayout.toneHigh] = tilt
        gains[EqLayout.toneMid] = contour

        let shelfQ: Float = focused ? 0.9 : 0.5
        let bellQ: Float = focused ? 2.2 : 0.7
        qs[EqLayout.toneLow] = shelfQ
        qs[EqLayout.toneHigh] = shelfQ
        qs[EqLayout.toneMid] = bellQ
        return EqCurve.of(gainsDb: gains, qs: qs)
    }

    private static func preampFor(gainsDb: [Float], qs: [Float]) -> Float {
        var peak: Float = 0
        for point in 0..<responsePoints {
            let fraction = Double(point) / Double(responsePoints - 1)
            let hz = Float(20.0 * pow(1_000.0, fraction))
            var sum: Float = 0
            for slot in 0..<EqLayout.slotsCount {
                sum += sectionGainDb(slot: EqLayout.slots[slot], gainDb: gainsDb[slot], q: qs[slot], hz: hz)
            }
            if sum > peak { peak = sum }
        }
        return -peak * makeupFraction
    }

    public static func sectionGainDb(slot: FilterSlot, gainDb: Float, q: Float, hz: Float) -> Float {
        if abs(gainDb) < 0.01 { return 0 }
        let a = pow(10.0, Double(gainDb) / 40.0)
        let a2 = a * a
        let x = Double(hz / slot.frequencyHz)
        let x2 = x * x
        let qq = Double(q * q)

        let magnitude: Double
        switch slot.kind {
        case .bell:
            let flat = (1 - x2) * (1 - x2)
            magnitude = sqrt((flat + x2 * a2 / qq) / (flat + x2 / (a2 * qq)))
        case .lowShelf:
            let common = x2 * a / qq
            magnitude = a * sqrt(((a - x2) * (a - x2) + common) / ((1 - a * x2) * (1 - a * x2) + common))
        case .highShelf:
            let common = x2 * a / qq
            magnitude = a * sqrt(((1 - a * x2) * (1 - a * x2) + common) / ((a - x2) * (a - x2) + common))
        }
        return Float(20.0 * log10(magnitude))
    }
}

public final class PeakLimiter {
    public static let ceiling: Float = 0.985
    private static let releaseSeconds: Double = 0.1

    private var releaseCoef: Float = 1.0
    private var reduction: Float = 1.0

    public init() {}

    public func configure(sampleRate: Int) {
        if sampleRate <= 0 {
            releaseCoef = 1.0
        } else {
            releaseCoef = Float(1.0 - exp(-1.0 / (Self.releaseSeconds * Double(sampleRate))))
        }
        reduction = 1.0
    }

    public func reset() {
        reduction = 1.0
    }

    public func gainFor(peak: Float) -> Float {
        let wanted = peak > Self.ceiling ? Self.ceiling / peak : 1.0
        reduction = wanted < reduction ? wanted : reduction + (wanted - reduction) * releaseCoef
        return reduction
    }
}

public enum EqualizerTabMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case manual
    case tone

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .manual: return "Manual"
        case .tone: return "Tono"
        }
    }
}

@MainActor
public final class EqualizerSettings: ObservableObject {
    @Published public var enabled: Bool { didSet { save() } }
    @Published public var tabMode: EqualizerTabMode { didSet { save() } }
    @Published public var bandsDb: [Float] { didSet { save() } }
    @Published public var toneX: Int { didSet { save() } }
    @Published public var toneY: Int { didSet { save() } }
    @Published public var toneFocused: Bool { didSet { save() } }
    @Published public var balance: Float { didSet { save() } }

    private let defaults: UserDefaults
    private enum Keys {
        static let enabled = "auden.eq.enabled"
        static let tabMode = "auden.eq.tabMode"
        static let bands = "auden.eq.bands"
        static let toneX = "auden.eq.toneX"
        static let toneY = "auden.eq.toneY"
        static let toneFocused = "auden.eq.toneFocused"
        static let balance = "auden.eq.balance"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.enabled = defaults.bool(forKey: Keys.enabled)
        self.tabMode = EqualizerTabMode(rawValue: defaults.string(forKey: Keys.tabMode) ?? "") ?? .manual
        if let storedBands = defaults.array(forKey: Keys.bands) as? [Double], storedBands.count == EqLayout.manualCount {
            self.bandsDb = storedBands.map(Float.init)
        } else {
            self.bandsDb = EqualizerPreset.flat.bandsDb
        }
        self.toneX = defaults.integer(forKey: Keys.toneX)
        self.toneY = defaults.integer(forKey: Keys.toneY)
        self.toneFocused = defaults.bool(forKey: Keys.toneFocused)
        self.balance = defaults.float(forKey: Keys.balance)
    }

    public var matchingPreset: EqualizerPreset {
        EqualizerPreset.matching(bandsDb: bandsDb)
    }

    public var activeCurve: EqCurve {
        guard enabled else { return .flat }
        switch tabMode {
        case .manual:
            return EqCurve.manual(bandsDb: bandsDb)
        case .tone:
            return EqCurve.tone(x: toneX, y: toneY, focused: toneFocused)
        }
    }

    public func applyPreset(_ preset: EqualizerPreset) {
        guard preset != .custom else { return }
        tabMode = .manual
        bandsDb = preset.bandsDb
        enabled = preset != .flat || enabled
    }

    private func save() {
        defaults.set(enabled, forKey: Keys.enabled)
        defaults.set(tabMode.rawValue, forKey: Keys.tabMode)
        defaults.set(bandsDb.map(Double.init), forKey: Keys.bands)
        defaults.set(toneX, forKey: Keys.toneX)
        defaults.set(toneY, forKey: Keys.toneY)
        defaults.set(toneFocused, forKey: Keys.toneFocused)
        defaults.set(balance, forKey: Keys.balance)
    }
}
