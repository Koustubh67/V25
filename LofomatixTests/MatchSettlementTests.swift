import Foundation
import Testing
@testable import Lofomatix

/// Pins the settlement maths that `backend/rules/build.mjs` re-checks. If these change, change the rules too.
@Suite("Match settlement")
struct MatchSettlementTests {
    private static func questions(_ count: Int, difficulty: Int = 1) -> [Question] {
        (0..<count).map {
            Question(id: "q\($0)", prompt: "?", options: ["A", "B", "C", "D"], correctIndex: 2,
                     explanation: "", category: .records, difficulty: difficulty)
        }
    }

    private static func session(_ config: MatchConfig, count: Int = 9) -> MatchSession {
        MatchSession(id: "s1", config: config, questions: questions(count))
    }

    private static func balls(correct: Int, of total: Int, seconds: Int = 15, lifelines: [Int: [LifelineType]] = [:]) -> [BallRecord] {
        (0..<total).map { index in
            BallRecord(questionId: "q\(index)", selectedIndex: index < correct ? 2 : 0,
                       secondsRemaining: seconds, lifelines: lifelines[index] ?? [])
        }
    }

    private static let newPlayer = UserProfile(id: "u1", username: "Tester", countryCode: "IN", coins: 100)

    @Test func perfectFirstOverPaysEverythingAndUnlocksLevelTwo() {
        let settlement = MatchSettlement(session: Self.session(.career(level: 1)), balls: Self.balls(correct: 6, of: 6), profile: Self.newPlayer)
        // Streak multipliers ×1 ×1 ×2 ×2 ×2 ×4 on 250-point balls.
        #expect(settlement.result.score == 250 * (1 + 1 + 2 + 2 + 2 + 4))
        #expect(settlement.result.stars == 3)
        #expect(settlement.result.passed)
        #expect(settlement.result.coinsEarned == 6 * 5 + 20 + 50)
        #expect(settlement.result.xpEarned == settlement.result.score / 10)
        #expect(settlement.result.unlockedLevel == 2)
        #expect(settlement.unlocksNewLevel)
        #expect(settlement.improvedStars == 3)
        #expect(settlement.bestStreakAfter == 6)
    }

    @Test func replayingAClearedLevelSkipsTheFirstClearBonus() {
        var profile = Self.newPlayer
        profile.levelStars["1"] = 1
        profile.unlockedLevel = 2
        let settlement = MatchSettlement(session: Self.session(.career(level: 1)), balls: Self.balls(correct: 5, of: 6), profile: profile)
        #expect(settlement.result.coinsEarned == 5 * 5 + 20)
        #expect(settlement.improvedStars == 2)
        #expect(!settlement.unlocksNewLevel)
    }

    @Test func noStarsAreStoredWhenTheyDontImprove() {
        var profile = Self.newPlayer
        profile.levelStars["1"] = 3
        profile.unlockedLevel = 2
        let settlement = MatchSettlement(session: Self.session(.career(level: 1)), balls: Self.balls(correct: 4, of: 6), profile: profile)
        #expect(settlement.improvedStars == nil)
        #expect(settlement.result.stars == 1)
    }

    @Test func failedOverPaysOnlyPerCorrect() {
        let settlement = MatchSettlement(session: Self.session(.career(level: 1)), balls: Self.balls(correct: 3, of: 6), profile: Self.newPlayer)
        #expect(!settlement.result.passed)
        #expect(settlement.result.stars == 0)
        #expect(settlement.result.coinsEarned == 15)
        #expect(settlement.result.unlockedLevel == 1)
        #expect(settlement.improvedStars == nil)
    }

    @Test func lifelinesAreCountedPerType() {
        let lifelines: [Int: [LifelineType]] = [0: [.fiftyFifty], 2: [.freeHit, .dugoutPoll]]
        let settlement = MatchSettlement(session: Self.session(.superOver, count: 20),
                                         balls: Self.balls(correct: 4, of: 6, seconds: 8, lifelines: lifelines),
                                         profile: Self.newPlayer)
        #expect(settlement.lifelinesUsed == LifelineInventory(fiftyFifty: 1, dugoutPoll: 1, freeHit: 1, superSub: 0))
        #expect(settlement.result.passed)
        #expect(settlement.result.stars == 0)
        #expect(settlement.result.coinsEarned == 20)
        #expect(settlement.level == nil)
    }

    @Test func applyMatchesWhatTheDatabaseEndsUpWith() {
        var profile = Self.newPlayer
        let lifelines: [Int: [LifelineType]] = [1: [.superSub]]
        let settlement = MatchSettlement(session: Self.session(.career(level: 1)),
                                         balls: Self.balls(correct: 6, of: 7, lifelines: lifelines), profile: profile)
        settlement.apply(to: &profile)
        #expect(profile.coins == 100 + settlement.result.coinsEarned)
        #expect(profile.inventory.superSub == LifelineInventory.starter.superSub - 1)
        #expect(profile.unlockedLevel == 2)
        #expect(profile.stats.matchesPlayed == 1)
    }

    @Test func resultsStayWithinTheSecurityRuleCaps() {
        // Max points per ball enforced by the rules: Career 1,000 · Super Over 1,200 · Test/Live 2,000.
        let caps: [GameMode: Int] = [.career: 1_000, .superOver: 1_200, .testMatch: 2_000, .livePulse: 2_000]
        for (mode, cap) in caps {
            let config = mode == .career ? MatchConfig.career(level: 1) : MatchConfig(mode: mode)
            let total = mode.rules.ballLimit ?? 40
            let settlement = MatchSettlement(session: Self.session(config, count: total), balls: Self.balls(correct: total, of: total),
                                             profile: Self.newPlayer)
            #expect(settlement.result.score <= settlement.result.correctCount * cap, "\(mode)")
        }
    }

    @Test func settlementUpdateHasTheShapeTheRulesExpect() {
        let profile = Self.newPlayer
        let balls = Self.balls(correct: 6, of: 6, lifelines: [0: [.freeHit]])
        let settlement = MatchSettlement(session: Self.session(.career(level: 1)), balls: balls, profile: profile)
        let date = Date(timeIntervalSince1970: 1_796_601_600) // 7 Dec 2026, UTC
        let updates = RealtimeQuizRepository.settlementUpdates(uid: "u1", sessionId: "s1", settlement: settlement,
                                                               balls: balls, profile: profile, now: date)

        for key in ["sessions/u1/s1/status", "sessions/u1/s1/completedAt", "sessions/u1/s1/result", "sessions/u1/s1/balls",
                    "users/u1/wallet/lastSession", "users/u1/wallet/coins", "users/u1/wallet/inventory/freeHit",
                    "users/u1/wallet/unlockedLevel", "users/u1/wallet/levelStars/L1", "users/u1/wallet/stats/bestStreak",
                    "leaderboards/S2026-12_GLOBAL/u1/score", "leaderboards/S2026-12_IN/u1/score",
                    "leaderboards/W2026-50_GLOBAL/u1/score", "users/u1/boards/S2026-12_IN"] {
            #expect(updates[key] != nil, "missing \(key)")
        }
        #expect(updates["users/u1/wallet/inventory/superSub"] == nil)
        let result = updates["sessions/u1/s1/result"] as? [String: Any]
        #expect(result?["coins"] as? Int == settlement.result.coinsEarned)
        #expect((result?["lifelines"] as? [String: Int])?["freeHit"] == 1)
        let log = updates["sessions/u1/s1/balls"] as? [[String: Any]]
        #expect(log?.count == 6)
        #expect(log?.first?["a"] as? Int == 2)
    }

    @Test func zeroScoreSkipsTheLeaderboards() {
        let balls = Self.balls(correct: 0, of: 6)
        let settlement = MatchSettlement(session: Self.session(.career(level: 1)), balls: balls, profile: Self.newPlayer)
        let updates = RealtimeQuizRepository.settlementUpdates(uid: "u1", sessionId: "s1", settlement: settlement,
                                                               balls: balls, profile: Self.newPlayer)
        #expect(!updates.keys.contains { $0.hasPrefix("leaderboards/") })
    }
}
