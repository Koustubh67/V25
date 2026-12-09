import Foundation

struct LeaderboardEntry: Identifiable, Codable, Sendable, Equatable {
    /// The player's uid.
    let id: String
    let username: String
    let countryCode: String
    let score: Int
    var rank: Int?

    init(id: String, username: String, countryCode: String, score: Int, rank: Int? = nil) {
        self.id = id
        self.username = username
        self.countryCode = countryCode
        self.score = score
        self.rank = rank
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? "Player"
        countryCode = try c.decodeIfPresent(String.self, forKey: .countryCode) ?? ""
        score = try c.decodeIfPresent(Int.self, forKey: .score) ?? 0
        rank = try c.decodeIfPresent(Int.self, forKey: .rank)
    }
}

enum LeaderboardScope: String, CaseIterable, Identifiable, Sendable {
    case global
    case country
    case weekly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .global: "Global"
        case .country: "Country"
        case .weekly: "Weekly"
        }
    }
}

/// Builds leaderboard ids. The security rules accept only these shapes (`backend/rules/build.mjs`).
///
/// - `S2026-12_GLOBAL` — monthly season, everyone
/// - `S2026-12_IN` — monthly season, one country
/// - `W2026-49_GLOBAL` — ISO week, everyone
enum LeaderboardBoard {
    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    static func seasonKey(for date: Date) -> String {
        let parts = utcCalendar.dateComponents([.year, .month], from: date)
        return String(format: "S%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    static func weekKey(for date: Date) -> String {
        let parts = utcCalendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return String(format: "W%04d-%02d", parts.yearForWeekOfYear ?? 0, parts.weekOfYear ?? 0)
    }

    static func id(for scope: LeaderboardScope, countryCode: String, date: Date = Date()) -> String {
        switch scope {
        case .global: "\(seasonKey(for: date))_GLOBAL"
        case .country: "\(seasonKey(for: date))_\(countryCode.uppercased())"
        case .weekly: "\(weekKey(for: date))_GLOBAL"
        }
    }
}
