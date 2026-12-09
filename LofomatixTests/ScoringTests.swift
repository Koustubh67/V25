import Foundation
import Testing
@testable import Lofomatix

private let question = Question(
    id: "q1", prompt: "?", options: ["A", "B", "C", "D"], correctIndex: 1,
    explanation: "", category: .records, difficulty: 2
)

@Suite("Scoring rules")
struct ScoringTests {
    @Test("Partnership multiplier tiers", arguments: [
        (1, 1), (2, 1), (3, 2), (5, 2), (6, 4), (9, 4), (10, 6), (25, 6),
    ])
    func partnershipTiers(streak: Int, expected: Int) {
        #expect(PartnershipMultiplier.value(forStreak: streak) == expected)
    }

    @Test func ballPointsFormula() {
        // (100 + 12 × 10) × 2 × 1
        #expect(MatchScorer.ballPoints(secondsRemaining: 12, multiplier: 2, isPowerplay: false) == 440)
        // Powerplay doubles it.
        #expect(MatchScorer.ballPoints(secondsRemaining: 12, multiplier: 2, isPowerplay: true) == 880)
    }

    @Test func fastCorrectAnswerIsASix() {
        var scorer = MatchScorer(rules: GameMode.career.rules)
        let evaluation = scorer.record(selectedIndex: 1, question: question, secondsRemaining: 10, lifelines: [])
        #expect(evaluation.outcome == .six)
        #expect(evaluation.points == 200)
        #expect(scorer.score == 200)
        #expect(scorer.streak == 1)
    }

    @Test func slowCorrectAnswerIsAFour() {
        var scorer = MatchScorer(rules: GameMode.career.rules)
        let evaluation = scorer.record(selectedIndex: 1, question: question, secondsRemaining: 3, lifelines: [])
        #expect(evaluation.outcome == .four)
    }

    @Test func secondsAreClampedToTheBallClock() {
        var scorer = MatchScorer(rules: GameMode.career.rules)
        scorer.record(selectedIndex: 1, question: question, secondsRemaining: 999, lifelines: [])
        #expect(scorer.score == 100 + 15 * 10)
    }

    @Test func wrongAnswerCostsAWicketAndResetsStreak() {
        var scorer = MatchScorer(rules: GameMode.testMatch.rules)
        scorer.record(selectedIndex: 1, question: question, secondsRemaining: 5, lifelines: [])
        let evaluation = scorer.record(selectedIndex: 0, question: question, secondsRemaining: 5, lifelines: [])
        #expect(evaluation.outcome == .wicket)
        #expect(scorer.wickets == 1)
        #expect(scorer.streak == 0)
    }

    @Test func freeHitSavesWicketAndStreak() {
        var scorer = MatchScorer(rules: GameMode.testMatch.rules)
        scorer.record(selectedIndex: 1, question: question, secondsRemaining: 5, lifelines: [])
        let evaluation = scorer.record(selectedIndex: 0, question: question, secondsRemaining: 5, lifelines: [.freeHit])
        #expect(evaluation.outcome == .freeHit)
        #expect(scorer.wickets == 0)
        #expect(scorer.streak == 1)
    }

    @Test func superSubSkipsWithoutCountingTheBall() {
        var scorer = MatchScorer(rules: GameMode.career.rules)
        scorer.record(selectedIndex: 1, question: question, secondsRemaining: 5, lifelines: [])
        let evaluation = scorer.record(selectedIndex: nil, question: question, secondsRemaining: 5, lifelines: [.superSub])
        #expect(evaluation.outcome == .skipped)
        #expect(scorer.ballsFaced == 1)
        #expect(scorer.streak == 1)
    }

    @Test func wrongAnswerIsADotBallWhenModeHasNoWickets() {
        var scorer = MatchScorer(rules: GameMode.livePulse.rules)
        let evaluation = scorer.record(selectedIndex: 0, question: question, secondsRemaining: 5, lifelines: [])
        #expect(evaluation.outcome == .dot)
        #expect(scorer.wickets == 0)
    }

    @Test func testMatchEndsAfterThreeWickets() {
        var scorer = MatchScorer(rules: GameMode.testMatch.rules)
        for _ in 0..<3 {
            scorer.record(selectedIndex: nil, question: question, secondsRemaining: 0, lifelines: [])
        }
        #expect(scorer.isAllOut)
        #expect(scorer.isInningsComplete)
    }

    @Test func powerplayAppliesToFirstSixBallsOnly() {
        var scorer = MatchScorer(rules: GameMode.testMatch.rules)
        for _ in 0..<6 {
            #expect(scorer.isPowerplayBall)
            scorer.record(selectedIndex: 1, question: question, secondsRemaining: 0, lifelines: [])
        }
        #expect(!scorer.isPowerplayBall)
    }

    @Test("Career stars", arguments: [(3, 0), (4, 1), (5, 2), (6, 3)])
    func careerStars(correct: Int, stars: Int) {
        #expect(MatchScorer.stars(correct: correct, passMark: 4) == stars)
    }

    @Test func rewards() {
        #expect(RewardRules.coins(correct: 5, mode: .career, passed: true, firstClear: true) == 25 + 20 + 50)
        #expect(RewardRules.coins(correct: 5, mode: .superOver, passed: true, firstClear: false) == 25)
        #expect(RewardRules.xp(score: 1_234) == 123)
    }
}

@Suite("Lifelines & boards")
struct LifelineAndBoardTests {
    @Test func dugoutPollSumsTo100AndFavoursCorrectAnswer() {
        let percentages = DugoutPoll.percentages(for: question)
        #expect(percentages.count == 4)
        #expect(percentages.reduce(0, +) == 100)
        #expect(percentages[question.correctIndex] == percentages.max())
    }

    @Test func dugoutPollUsesHistoricalCountsWhenAvailable() {
        let withHistory = Question(
            id: "q2", prompt: "?", options: ["A", "B", "C", "D"], correctIndex: 0,
            explanation: "", category: .records, difficulty: 3, answerCounts: [10, 30, 5, 5]
        )
        #expect(DugoutPoll.percentages(for: withHistory) == [20, 60, 10, 10])
    }

    @Test func reorderingOptionsKeepsTheAnswerAndStats() {
        let withHistory = Question(
            id: "q3", prompt: "?", options: ["A", "B", "C", "D"], correctIndex: 1,
            explanation: "", category: .records, difficulty: 3, answerCounts: [1, 2, 3, 4]
        )
        let shuffled = withHistory.reordered([3, 1, 0, 2])
        #expect(shuffled.options == ["D", "B", "A", "C"])
        #expect(shuffled.options[shuffled.correctIndex] == "B")
        #expect(shuffled.answerCounts == [4, 2, 1, 3])
        // Invalid permutations are ignored.
        #expect(withHistory.reordered([0, 0, 1, 2]) == withHistory)
    }

    @Test func leaderboardIdsMatchServerFormat() throws {
        // 2026-12-07 is in ISO week 50.
        let date = try #require(ISO8601DateFormatter().date(from: "2026-12-07T10:00:00Z"))
        #expect(LeaderboardBoard.id(for: .global, countryCode: "IN", date: date) == "S2026-12_GLOBAL")
        #expect(LeaderboardBoard.id(for: .country, countryCode: "in", date: date) == "S2026-12_IN")
        #expect(LeaderboardBoard.id(for: .weekly, countryCode: "IN", date: date) == "W2026-50_GLOBAL")
    }

    @Test func careerChapterMapping() {
        #expect(CareerChapter.chapter(forLevel: 1) == .club)
        #expect(CareerChapter.chapter(forLevel: 10) == .club)
        #expect(CareerChapter.chapter(forLevel: 11) == .domestic)
        #expect(CareerChapter.chapter(forLevel: 50) == .worldChampion)
        #expect(CareerChapter.totalLevels == 50)
    }
}
