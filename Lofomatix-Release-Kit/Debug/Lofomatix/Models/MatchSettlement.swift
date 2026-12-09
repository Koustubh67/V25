import Foundation

/// Everything a finished match changes, computed on the device by replaying the ball log through `MatchScorer`.
///
/// There is no server code: the Realtime Database security rules re-check these numbers when they are written
/// (`backend/rules/build.mjs`), so the formulas here and there must stay in sync.
struct MatchSettlement: Sendable, Equatable {
    let mode: GameMode
    /// Career level, or `nil` for other modes.
    let level: Int?
    let result: MatchResult
    /// Lifelines used, per type. Each is deducted from the player's inventory.
    let lifelinesUsed: LifelineInventory
    /// The player's best streak after this match (only ever goes up).
    let bestStreakAfter: Int
    /// Stars to store for the Career level, or `nil` when this match doesn't improve them.
    let improvedStars: Int?

    /// Whether the stored unlocked level changes.
    let unlocksNewLevel: Bool

    init(session: MatchSession, balls: [BallRecord], profile: UserProfile) {
        let config = session.config
        let byId = Dictionary(session.questions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var scorer = MatchScorer(rules: config.mode.rules)
        var used = LifelineInventory()
        for ball in balls {
            guard let question = byId[ball.questionId] else { continue }
            let lifelines = Set(ball.lifelines)
            scorer.record(selectedIndex: ball.selectedIndex, question: question,
                          secondsRemaining: ball.secondsRemaining, lifelines: lifelines)
            lifelines.forEach { used[$0] += 1 }
        }

        let isCareer = config.mode == .career
        let level = isCareer ? config.level : nil
        let previousStars = level.map { profile.stars(forLevel: $0) } ?? 0
        let stars = isCareer ? scorer.stars : 0
        let firstClear = isCareer && scorer.passed && previousStars == 0

        let currentUnlocked = profile.unlockedLevel
        var unlocked = currentUnlocked
        if let level, scorer.passed {
            unlocked = max(currentUnlocked, min(level + 1, CareerChapter.totalLevels))
        }

        self.mode = config.mode
        self.level = level
        self.lifelinesUsed = used
        self.bestStreakAfter = max(profile.stats.bestStreak, scorer.bestStreak)
        self.improvedStars = (level != nil && stars > previousStars) ? stars : nil
        self.unlocksNewLevel = unlocked != currentUnlocked
        self.result = MatchResult(
            score: scorer.score,
            correctCount: scorer.correctCount,
            ballsFaced: scorer.ballsFaced,
            wicketsLost: scorer.wickets,
            bestStreak: scorer.bestStreak,
            stars: stars,
            passed: scorer.passed,
            coinsEarned: RewardRules.coins(correct: scorer.correctCount, mode: config.mode,
                                           passed: scorer.passed, firstClear: firstClear),
            xpEarned: RewardRules.xp(score: scorer.score),
            unlockedLevel: unlocked
        )
    }

    /// Applies the settlement to a local copy of the profile (mock backend, optimistic UI).
    func apply(to profile: inout UserProfile) {
        profile.coins += result.coinsEarned
        profile.xp += result.xpEarned
        profile.unlockedLevel = result.unlockedLevel
        if let level, let improvedStars {
            profile.levelStars[String(level)] = improvedStars
        }
        for type in LifelineType.allCases {
            profile.inventory[type] = max(0, profile.inventory[type] - lifelinesUsed[type])
        }
        profile.stats.matchesPlayed += 1
        profile.stats.correctAnswers += result.correctCount
        profile.stats.bestStreak = bestStreakAfter
        profile.stats.totalScore += result.score
    }
}
