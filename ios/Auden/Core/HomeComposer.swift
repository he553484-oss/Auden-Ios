// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public enum LocalShelfKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case recentlyAdded = "RECENTLY_ADDED"
    case heavyRotation = "HEAVY_ROTATION"
    case localArtists = "LOCAL_ARTISTS"
    case localPlaylists = "LOCAL_PLAYLISTS"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .recentlyAdded: return "Añadido recientemente"
        case .heavyRotation: return "Más escuchado"
        case .localArtists: return "Artistas locales"
        case .localPlaylists: return "Playlists locales"
        }
    }
}

public struct LocalShelf: Identifiable, Hashable, Sendable {
    public var id: String { "\(kind.rawValue)::\(title)" }
    public let kind: LocalShelfKind
    public let title: String
    public let subtitle: String
    public let items: [ShelfItem]

    public init(kind: LocalShelfKind, title: String, subtitle: String = "", items: [ShelfItem]) {
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.items = items
    }
}

public struct HomeSettings: Equatable, Codable, Sendable {
    public var enabled: Set<LocalShelfKind>
    /// 0 = 100% YouTube Music, 100 = local shelves first, 45 = balanced hybrid.
    public var localWeight: Int

    public static let defaultWeight = 45

    public init(
        enabled: Set<LocalShelfKind> = Set(LocalShelfKind.allCases),
        localWeight: Int = HomeSettings.defaultWeight
    ) {
        self.enabled = enabled
        self.localWeight = min(max(localWeight, 0), 100)
    }
}

/// Merges YouTube Music shelves with device-local shelves by `localWeight`.
/// Ported from `app/.../dev/auden/home/HomeComposer.kt`.
public enum HomeComposer {
    private static let localFirstWeight = 75

    public static func compose(
        remote: [HomeShelf],
        local: [LocalShelf],
        settings: HomeSettings,
        online: Bool
    ) -> [HomeShelf] {
        let locals = local
            .filter { settings.enabled.contains($0.kind) && !$0.items.isEmpty }
            .map { HomeShelf(title: $0.title, items: $0.items, subtitle: $0.subtitle) }
        let remotes = online ? remote.filter { !$0.items.isEmpty } : []

        if locals.isEmpty { return remotes }
        if remotes.isEmpty { return locals }

        let weight = min(max(settings.localWeight, 0), 100)
        if weight == 0 { return remotes }
        if weight == 100 { return locals + remotes }

        var out: [HomeShelf] = []
        out.reserveCapacity(locals.count + remotes.count)

        var rIndex = 0
        var lIndex = 0

        if weight < localFirstWeight, rIndex < remotes.count {
            out.append(remotes[rIndex])
            rIndex += 1
        }

        var balance = weight >= localFirstWeight ? (100 - weight) : 0
        while rIndex < remotes.count || lIndex < locals.count {
            balance += weight
            let takeLocal = lIndex < locals.count && (balance >= 100 || rIndex >= remotes.count)
            if takeLocal {
                balance -= 100
                out.append(locals[lIndex])
                lIndex += 1
            } else if rIndex < remotes.count {
                out.append(remotes[rIndex])
                rIndex += 1
            } else {
                out.append(locals[lIndex])
                lIndex += 1
            }
        }
        return out
    }
}
