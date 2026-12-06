// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import Foundation

public enum AppTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case home
    case explore
    case library
    case search

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .home: return "Inicio"
        case .explore: return "Explorar"
        case .library: return "Biblioteca"
        case .search: return "Buscar"
        }
    }

    public var systemImage: String {
        switch self {
        case .home: return "house"
        case .explore: return "square.grid.2x2"
        case .library: return "music.note.list"
        case .search: return "magnifyingglass"
        }
    }

    public var selectedSystemImage: String {
        switch self {
        case .home: return "house.fill"
        case .explore: return "square.grid.2x2.fill"
        case .library: return "music.note.list"
        case .search: return "magnifyingglass"
        }
    }
}
