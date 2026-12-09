import Foundation

/// How a ball shows up in the ball tracker.
enum BallOutcome: String, Codable, Sendable, Equatable {
    /// Correct, with at least half the ball clock left.
    case six
    /// Correct, but slower.
    case four
    /// Wrong or timed out in a mode without wickets.
    case dot
    /// Wrong or timed out in a mode that counts wickets.
    case wicket
    /// Wrong or timed out, but protected by Free Hit.
    case freeHit
    /// Swapped out with Super Sub.
    case skipped

    var symbol: String {
        switch self {
        case .six: "6"
        case .four: "4"
        case .dot: "•"
        case .wicket: "W"
        case .freeHit: "FH"
        case .skipped: "SS"
        }
    }

    var isCorrect: Bool { self == .six || self == .four }
}

enum PartnershipMultiplier {
    /// Multiplier for a streak that *includes* the current correct ball.
    /// 1–2 → 1×, 3–5 → 2×, 6–9 → 4×, 10+ → 6×. Mirrored in `backend/rules/build.mjs`.
    static func value(forStreak streak: Int) -> Int {
        switch streak {
        case ..<3: 1
        case 3...5: 2
        case 6...9: 4
        default: 6
        }
    }
}

struct BallEvaluation: Sendable, Equatable {
    let outcome: BallOutcome
    let points: Int
    let multiplier: Int
    let isPowerplay: Bool
    let streakAfter: Int
}

/// Pure scoring engine. Drives the live UI and `MatchSettlement`; the security rules
/// (`backend/rules/build.mjs`) cap what it may claim per mode.
struct MatchScorer: Sendable, Equatable {
    let rules: ModeRules

    private(set) var score = 0
    private(set) var streak = 0
    private(set) var bestStreak = 0
    private(set) var wickets = 0
    private(set) var correctCount = 0
    /// Counted balls (Super Sub skips excluded).
    private(set) var ballsFaced = 0

    init(rules: ModeRules) {
        self.rules = rules
    }

    /// Whether the *next* counted ball is inside the Powerplay.
    var isPowerplayBall: Bool {
        ballsFaced < rules.powerplayBalls
    }

    /// The multiplier the next correct answer would earn.
    var nextMultiplier: Int {
        PartnershipMultiplier.value(forStreak: streak + 1)
    }

    var isAllOut: Bool {
        guard let limit = rules.wicketLimit else { return false }
        return wickets >= limit
    }

    var hasReachedBallLimit: Bool {
        guard let limit = rules.ballLimit else { return false }
        return ballsFaced >= limit
    }

    var isInningsComplete: Bool {
        isAllOut || hasReachedBallLimit
    }

    var passed: Bool {
        guard let mark = rules.passMark else { return true }
        return correctCount >= mark
    }

    var stars: Int {
        Self.stars(correct: correctCount, passMark: rules.passMark)
    }

    /// Records one ball.
    /// - Parameters:
    ///   - selectedIndex: the chosen option, or `nil` for a timeout.
    ///   - question: the question that was bowled.
    ///   - secondsRemaining: whole seconds left on the ball clock (clamped to the rules).
    ///   - lifelines: lifelines used on this ball.
    @discardableResult
    mutating func record(
        selectedIndex: Int?,
        question: Question,
        secondsRemaining: Int,
        lifelines: Set<LifelineType>
    ) -> BallEvaluation {
        let seconds = min(max(secondsRemaining, 0), rules.ballTimeLimit)

        if lifelines.contains(.superSub) {
            return BallEvaluation(outcome: .skipped, points: 0, multiplier: 1, isPowerplay: false, streakAfter: streak)
        }

        let isPowerplay = isPowerplayBall
        ballsFaced += 1

        if question.isCorrect(selectedIndex) {
            streak += 1
            bestStreak = max(bestStreak, streak)
            correctCount += 1
            let multiplier = PartnershipMultiplier.value(forStreak: streak)
            let points = Self.ballPoints(secondsRemaining: seconds, multiplier: multiplier, isPowerplay: isPowerplay)
            score += points
            let outcome: BallOutcome = seconds * 2 >= rules.ballTimeLimit ? .six : .four
            return BallEvaluation(outcome: outcome, points: points, multiplier: multiplier, isPowerplay: isPowerplay, streakAfter: streak)
        }

        if lifelines.contains(.freeHit) {
            return BallEvaluation(outcome: .freeHit, points: 0, multiplier: 1, isPowerplay: isPowerplay, streakAfter: streak)
        }

        streak = 0
        if rules.wicketLimit != nil {
            wickets += 1
            return BallEvaluation(outcome: .wicket, points: 0, multiplier: 1, isPowerplay: isPowerplay, streakAfter: 0)
        }
        return BallEvaluation(outcome: .dot, points: 0, multiplier: 1, isPowerplay: isPowerplay, streakAfter: 0)
    }

    /// `(100 + seconds × 10) × partnership × powerplay`
    static func ballPoints(secondsRemaining: Int, multiplier: Int, isPowerplay: Bool) -> Int {
        (100 + secondsRemaining * 10) * multiplier * (isPowerplay ? ModeRules.powerplayMultiplier : 1)
    }

    /// Career stars: pass mark → ★, +1 → ★★, +2 or more → ★★★.
    static func stars(correct: Int, passMark: Int?) -> Int {
        guard let passMark, correct >= passMark else { return 0 }
        return min(3, correct - passMark + 1)
    }
}

/// Coin and XP rewards. Mirrored in `backend/rules/build.mjs`.
enum RewardRules {
    static let coinsPerCorrect = 5
    static let careerPassBonus = 20
    static let firstClearBonus = 50
    static let startingCoins = 100

    static func coins(correct: Int, mode: GameMode, passed: Bool, firstClear: Bool) -> Int {
        var coins = correct * coinsPerCorrect
        if mode == .career && passed { coins += careerPassBonus }
        if firstClear { coins += firstClearBonus }
        return coins
    }

    static func xp(score: Int) -> Int {
        score / 10
    }
}
