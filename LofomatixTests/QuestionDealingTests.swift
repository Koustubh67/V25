import Foundation
import Testing
@testable import Lofomatix

private func bank(perDifficulty: Int = 10) -> [Question] {
    (1...5).flatMap { difficulty in
        (0..<perDifficulty).map { index in
            Question(id: "q_d\(difficulty)_\(String(format: "%03d", index))", prompt: "?", options: ["A", "B", "C", "D"],
                     correctIndex: index % 4, explanation: "", category: .records, difficulty: difficulty)
        }
    }
}

@Suite("Question picker")
struct QuestionPickerTests {
    @Test func careerDealsTheChapterDifficultyFirst() {
        var rng = SeededGenerator(seed: 1)
        let picked = QuestionPicker(bank: bank()).career(level: 23, using: &rng) // chapter 3
        #expect(picked.count == GameMode.career.servedQuestions)
        #expect(picked.allSatisfy { $0.difficulty == 3 })
        #expect(Set(picked.map(\.id)).count == picked.count)
    }

    @Test func careerTopsUpFromTheNearestDifficulty() {
        var rng = SeededGenerator(seed: 2)
        let picked = QuestionPicker(bank: bank(perDifficulty: 5)).career(level: 1, using: &rng)
        #expect(picked.count == 9)
        #expect(picked.filter { $0.difficulty == 1 }.count == 5)
        #expect(picked.filter { $0.difficulty == 2 }.count == 4)
    }

    @Test func recentlySeenQuestionsAreDealtLast() {
        let all = bank()
        let recent = Set(all.filter { $0.difficulty == 1 }.prefix(5).map(\.id))
        var rng = SeededGenerator(seed: 3)
        let picked = QuestionPicker(bank: all, recent: recent).career(level: 1, using: &rng)
        // 10 at difficulty 1, 5 of them recent: all 5 fresh ones must be in, plus 4 of the recent ones.
        #expect(picked.filter { !recent.contains($0.id) }.count == 5)
    }

    @Test func testMatchGoesFromEasyToHard() {
        var rng = SeededGenerator(seed: 4)
        let picked = QuestionPicker(bank: bank(perDifficulty: 20)).testMatch(using: &rng)
        #expect(picked.count == GameMode.testMatch.servedQuestions)
        #expect(picked.map(\.difficulty) == picked.map(\.difficulty).sorted())
    }

    @Test func superOverUsesEveryDifficulty() {
        var rng = SeededGenerator(seed: 5)
        let picked = QuestionPicker(bank: bank()).superOver(using: &rng)
        #expect(picked.count == GameMode.superOver.servedQuestions)
        #expect(Set(picked.map(\.difficulty)) == [1, 2, 3, 4, 5])
    }

    @Test func livePulseKeepsTheChallengeOrderThenAddsSpares() throws {
        let all = bank()
        let challenge = try #require(DailyChallengeGenerator.challenge(for: Date(), bank: all))
        var rng = SeededGenerator(seed: 6)
        let picked = QuestionPicker(bank: all).livePulse(challenge, using: &rng)
        #expect(Array(picked.prefix(10).map(\.id)) == challenge.questionIds)
        #expect(picked.count == GameMode.livePulse.servedQuestions)
        #expect(Set(picked.map(\.id)).count == picked.count)
    }
}

@Suite("Daily challenge generator")
struct DailyChallengeGeneratorTests {
    private let date = Date(timeIntervalSince1970: 1_796_640_000) // 7 Dec 2026, 10:40 UTC

    @Test func sameDaySameChallengeOnEveryDevice() throws {
        let first = try #require(DailyChallengeGenerator.challenge(for: date, bank: bank()))
        // A different bank order and a later time on the same UTC day give the same picks.
        let second = try #require(DailyChallengeGenerator.challenge(for: date.addingTimeInterval(3 * 3600), bank: bank().reversed()))
        #expect(first == second)
        #expect(first.id == "2026-12-07_daily")
        #expect(first.title == "Daily Nets — 7 Dec")
    }

    @Test func followsTheDifficultyCurve() throws {
        let all = bank()
        let challenge = try #require(DailyChallengeGenerator.challenge(for: date, bank: all))
        let byId = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        #expect(challenge.questionIds.compactMap { byId[$0]?.difficulty } == DailyChallengeGenerator.curve)
    }

    @Test func differentDaysDifferentChallenges() throws {
        let today = try #require(DailyChallengeGenerator.challenge(for: date, bank: bank()))
        let tomorrow = try #require(DailyChallengeGenerator.challenge(for: date.addingTimeInterval(86_400), bank: bank()))
        #expect(today.questionIds != tomorrow.questionIds)
    }

    @Test func closesAtSixUTCNextDayAndOverlapsTheNextOne() throws {
        let challenge = try #require(DailyChallengeGenerator.challenge(for: date, bank: bank()))
        #expect(challenge.expiresAt == Date(timeIntervalSince1970: 1_796_709_600)) // 8 Dec 2026, 06:00 UTC

        let earlyNextDay = Date(timeIntervalSince1970: 1_796_698_800) // 8 Dec, 03:00 UTC
        let active = DailyChallengeGenerator.activeChallenges(at: earlyNextDay, bank: bank())
        #expect(active.map(\.id) == ["2026-12-07_daily", "2026-12-08_daily"])
    }

    @Test func tooSmallABankGivesNoChallenge() {
        #expect(DailyChallengeGenerator.challenge(for: date, bank: Array(bank().prefix(5))) == nil)
    }
}

@Suite("Realtime Database decoding")
struct RealtimeDecodingTests {
    @Test func profileMergesProfileAndWallet() throws {
        let node: [String: Any] = [
            "profile": ["username": "CoverDrive99", "countryCode": "AU", "createdAt": 1_796_640_000_000],
            "wallet": [
                "coins": 240, "xp": 512, "unlockedLevel": 3,
                "levelStars": ["L1": 3, "L2": 1],
                "inventory": ["fiftyFifty": 2, "dugoutPoll": 0, "freeHit": 1, "superSub": 4],
                "stats": ["matchesPlayed": 5, "correctAnswers": 22, "bestStreak": 7, "totalScore": 9_100],
                "lastSession": "s9",
            ],
        ]
        let profile = try #require(try RealtimeCoding.profile(uid: "u1", from: node))
        #expect(profile.id == "u1")
        #expect(profile.username == "CoverDrive99")
        #expect(profile.countryCode == "AU")
        #expect(profile.coins == 240)
        #expect(profile.levelStars == ["1": 3, "2": 1])
        #expect(profile.inventory.superSub == 4)
        #expect(profile.stats.bestStreak == 7)
    }

    @Test func profileIsNilUntilBothHalvesExist() throws {
        #expect(try RealtimeCoding.profile(uid: "u1", from: nil) == nil)
        #expect(try RealtimeCoding.profile(uid: "u1", from: ["profile": ["username": "x"]]) == nil)
    }

    @Test func starterWalletMatchesTheModels() {
        let wallet = RealtimeCoding.starterWallet
        #expect(wallet["coins"] as? Int == RewardRules.startingCoins)
        #expect((wallet["inventory"] as? [String: Int])?.values.allSatisfy { $0 == 1 } == true)
    }

    @Test func questionBankSkipsInactiveAndMapsDugoutCounts() {
        let questions: [String: Any] = [
            "q_b": ["prompt": "B?", "options": ["1", "2", "3", "4"], "correctIndex": 1, "explanation": "",
                    "category": "ICC", "difficulty": 2],
            "q_a": ["prompt": "A?", "options": ["1", "2", "3", "4"], "correctIndex": 0, "explanation": "",
                    "category": "Brand New Category", "difficulty": 1, "countryTags": ["IND"]],
            "q_off": ["prompt": "Off?", "options": ["1", "2", "3", "4"], "correctIndex": 0, "explanation": "",
                      "category": "ICC", "difficulty": 1, "active": false],
            "q_broken": ["prompt": "No options"],
        ]
        let stats: [String: Any] = ["q_b": ["o1": 30, "o3": 2]]
        let parsed = QuestionBank.parse(questions: questions, stats: stats)
        #expect(parsed.map(\.id) == ["q_a", "q_b"])
        #expect(parsed[0].category == .unknown)
        #expect(parsed[0].countryTags == ["IND"])
        #expect(parsed[1].answerCounts == [0, 30, 0, 2])
    }
}
