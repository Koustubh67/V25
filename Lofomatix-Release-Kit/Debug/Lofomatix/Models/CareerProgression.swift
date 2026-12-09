import Foundation

/// Career Mode chapters. Each has 10 levels, and each level is one Over (6 balls).
enum CareerChapter: Int, CaseIterable, Identifiable, Sendable {
    case club = 1
    case domestic
    case franchise
    case international
    case worldChampion

    static let levelsPerChapter = 10
    static let totalLevels = CareerChapter.allCases.count * levelsPerChapter

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .club: "Club Cricket"
        case .domestic: "Domestic First-Class"
        case .franchise: "T20 Franchise Star"
        case .international: "International Debut"
        case .worldChampion: "World Champion"
        }
    }

    var subtitle: String {
        switch self {
        case .club: "Weekend fixtures and village greens"
        case .domestic: "Four-day grind on the domestic circuit"
        case .franchise: "Bright lights of the global T20 leagues"
        case .international: "Earn your cap on the world stage"
        case .worldChampion: "Only the greats lift the trophy"
        }
    }

    /// Question difficulty (1–5) served for this chapter. Mirrored in `backend/rules/build.mjs`.
    var difficulty: Int { rawValue }

    var levels: ClosedRange<Int> {
        let first = (rawValue - 1) * Self.levelsPerChapter + 1
        return first...(first + Self.levelsPerChapter - 1)
    }

    static func chapter(forLevel level: Int) -> CareerChapter {
        let index = (max(1, min(level, totalLevels)) - 1) / levelsPerChapter + 1
        return CareerChapter(rawValue: index) ?? .club
    }
}

/// How a level looks on the Career map.
struct CareerLevelStatus: Identifiable, Hashable, Sendable {
    let level: Int
    let stars: Int
    let isUnlocked: Bool

    var id: Int { level }
    var isCurrent: Bool { isUnlocked && stars == 0 }
}
