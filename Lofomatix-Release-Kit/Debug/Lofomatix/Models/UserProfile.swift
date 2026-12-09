import Foundation

struct PlayerStats: Codable, Sendable, Equatable {
    var matchesPlayed: Int
    var correctAnswers: Int
    var bestStreak: Int
    var totalScore: Int

    init(matchesPlayed: Int = 0, correctAnswers: Int = 0, bestStreak: Int = 0, totalScore: Int = 0) {
        self.matchesPlayed = matchesPlayed
        self.correctAnswers = correctAnswers
        self.bestStreak = bestStreak
        self.totalScore = totalScore
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        matchesPlayed = try c.decodeIfPresent(Int.self, forKey: .matchesPlayed) ?? 0
        correctAnswers = try c.decodeIfPresent(Int.self, forKey: .correctAnswers) ?? 0
        bestStreak = try c.decodeIfPresent(Int.self, forKey: .bestStreak) ?? 0
        totalScore = try c.decodeIfPresent(Int.self, forKey: .totalScore) ?? 0
    }
}

/// `/users/{uid}` (profile + wallet). Wallet changes are checked by the security rules.
struct UserProfile: Identifiable, Codable, Sendable, Equatable {
    let id: String
    var username: String
    var countryCode: String
    var coins: Int
    var xp: Int
    var unlockedLevel: Int
    /// Best star rating per Career level. Keys are level numbers as strings (stored as `L{n}`).
    var levelStars: [String: Int]
    var inventory: LifelineInventory
    var stats: PlayerStats

    init(
        id: String,
        username: String,
        countryCode: String,
        coins: Int = 0,
        xp: Int = 0,
        unlockedLevel: Int = 1,
        levelStars: [String: Int] = [:],
        inventory: LifelineInventory = .starter,
        stats: PlayerStats = PlayerStats()
    ) {
        self.id = id
        self.username = username
        self.countryCode = countryCode
        self.coins = coins
        self.xp = xp
        self.unlockedLevel = unlockedLevel
        self.levelStars = levelStars
        self.inventory = inventory
        self.stats = stats
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? "Player"
        countryCode = try c.decodeIfPresent(String.self, forKey: .countryCode) ?? "IN"
        coins = try c.decodeIfPresent(Int.self, forKey: .coins) ?? 0
        xp = try c.decodeIfPresent(Int.self, forKey: .xp) ?? 0
        unlockedLevel = try c.decodeIfPresent(Int.self, forKey: .unlockedLevel) ?? 1
        levelStars = try c.decodeIfPresent([String: Int].self, forKey: .levelStars) ?? [:]
        inventory = try c.decodeIfPresent(LifelineInventory.self, forKey: .inventory) ?? LifelineInventory()
        stats = try c.decodeIfPresent(PlayerStats.self, forKey: .stats) ?? PlayerStats()
    }

    func stars(forLevel level: Int) -> Int {
        levelStars[String(level)] ?? 0
    }

    var totalStars: Int {
        levelStars.values.reduce(0, +)
    }

    var rank: PlayerRank {
        PlayerRank(xp: xp)
    }
}

/// XP-based player tier.
enum PlayerRank: Int, CaseIterable, Sendable {
    case clubCricketer, countyPro, franchiseStar, testCap, legend

    init(xp: Int) {
        self = PlayerRank.allCases.last { xp >= $0.minimumXP } ?? .clubCricketer
    }

    var title: String {
        switch self {
        case .clubCricketer: "Club Cricketer"
        case .countyPro: "County Pro"
        case .franchiseStar: "Franchise Star"
        case .testCap: "Test Cap"
        case .legend: "Legend"
        }
    }

    var minimumXP: Int {
        switch self {
        case .clubCricketer: 0
        case .countyPro: 2_000
        case .franchiseStar: 8_000
        case .testCap: 20_000
        case .legend: 50_000
        }
    }

    var next: PlayerRank? {
        PlayerRank(rawValue: rawValue + 1)
    }

    /// 0…1 progress from this rank toward the next one.
    func progress(xp: Int) -> Double {
        guard let next else { return 1 }
        let span = Double(next.minimumXP - minimumXP)
        return min(1, max(0, Double(xp - minimumXP) / span))
    }
}
