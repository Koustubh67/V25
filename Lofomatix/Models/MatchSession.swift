import Foundation

enum GameMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case career
    case superOver
    case testMatch
    case livePulse

    var id: String { rawValue }

    var title: String {
        switch self {
        case .career: "Career"
        case .superOver: "Super Over"
        case .testMatch: "Test Match"
        case .livePulse: "Live Match Pulse"
        }
    }

    var tagline: String {
        switch self {
        case .career: "Climb from club cricket to world champion, one over at a time."
        case .superOver: "60 seconds. Build partnerships for up to 6× multipliers."
        case .testMatch: "Endless innings. Three wickets and you're all out."
        case .livePulse: "Daily challenge built around today's fixtures."
        }
    }

    /// Rules for each mode. Mirrored in `backend/rules/build.mjs` (security rules). Keep them in sync.
    var rules: ModeRules {
        switch self {
        case .career:
            ModeRules(ballLimit: 6, ballTimeLimit: 15, matchTimeLimit: nil, wicketLimit: 3, powerplayBalls: 0, passMark: 4)
        case .superOver:
            ModeRules(ballLimit: nil, ballTimeLimit: 10, matchTimeLimit: 60, wicketLimit: nil, powerplayBalls: 0, passMark: nil)
        case .testMatch:
            ModeRules(ballLimit: nil, ballTimeLimit: 15, matchTimeLimit: nil, wicketLimit: 3, powerplayBalls: 6, passMark: nil)
        case .livePulse:
            ModeRules(ballLimit: 10, ballTimeLimit: 15, matchTimeLimit: nil, wicketLimit: nil, powerplayBalls: 6, passMark: nil)
        }
    }
}

struct ModeRules: Sendable, Equatable {
    /// Number of counted balls (skips excluded) before the innings ends. `nil` = unlimited.
    let ballLimit: Int?
    /// Seconds on the per-ball clock. In Super Over this is the "fast answer" bonus window.
    let ballTimeLimit: Int
    /// Overall match clock (Super Over only).
    let matchTimeLimit: Int?
    /// Wickets until "All Out". `nil` = wrong answers are dot balls, not wickets.
    let wicketLimit: Int?
    /// Number of opening balls that get the Powerplay multiplier.
    let powerplayBalls: Int
    /// Correct answers needed to pass (Career only).
    let passMark: Int?

    static let maxLifelinesPerMatch = 3
    static let powerplayMultiplier = 2
}

/// What the player chose to play. Drives `startMatch`.
struct MatchConfig: Hashable, Identifiable, Sendable {
    let mode: GameMode
    var level: Int?
    var challengeId: String?
    var title: String?
    /// Makes every attempt unique, so "Play again" presents a fresh match.
    var attempt = UUID()

    var id: String { "\(mode.rawValue)-\(level ?? 0)-\(challengeId ?? "-")-\(attempt.uuidString)" }

    var displayTitle: String { title ?? mode.title }

    /// The same match, as a new attempt.
    func replay() -> MatchConfig {
        var copy = self
        copy.attempt = UUID()
        return copy
    }

    static func career(level: Int) -> MatchConfig {
        MatchConfig(mode: .career, level: level, title: "Over \(level)")
    }

    static func live(_ challenge: DailyChallenge) -> MatchConfig {
        MatchConfig(mode: .livePulse, challengeId: challenge.id, title: challenge.title)
    }

    static var superOver: MatchConfig { MatchConfig(mode: .superOver) }
    static var testMatch: MatchConfig { MatchConfig(mode: .testMatch) }
}

/// An open match: the questions dealt, in the order they are bowled.
struct MatchSession: Sendable, Equatable {
    let id: String
    let config: MatchConfig
    let questions: [Question]
}

/// Ball-by-ball record. The result is computed from these and stored as the match's audit log.
struct BallRecord: Codable, Sendable, Equatable {
    let questionId: String
    /// `nil` = timed out, or skipped with Super Sub.
    let selectedIndex: Int?
    /// Whole seconds left on the ball clock when answered.
    let secondsRemaining: Int
    /// Lifelines used on this ball.
    let lifelines: [LifelineType]
}

struct MatchSubmission: Codable, Sendable, Equatable {
    let sessionId: String
    let balls: [BallRecord]
}

/// Outcome of a match, as settled in the database.
struct MatchResult: Codable, Sendable, Equatable {
    let score: Int
    let correctCount: Int
    let ballsFaced: Int
    let wicketsLost: Int
    let bestStreak: Int
    let stars: Int
    let passed: Bool
    let coinsEarned: Int
    let xpEarned: Int
    let unlockedLevel: Int
}
