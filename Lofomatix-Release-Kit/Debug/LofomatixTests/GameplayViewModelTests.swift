import Foundation
import Testing
@testable import Lofomatix

@MainActor
@Suite("GameplayViewModel")
struct GameplayViewModelTests {
    private func makeViewModel(
        mode: MatchConfig = .career(level: 1),
        inventory: LifelineInventory = .starter
    ) -> (GameplayViewModel, MockUserRepository) {
        let users = MockUserRepository(profile: UserProfile(id: "u1", username: "Tester", countryCode: "IN", coins: 100))
        let quiz = MockQuizRepository(users: users)
        quiz.shuffles = false
        let viewModel = GameplayViewModel(config: mode, quiz: quiz, inventory: inventory, countdownSteps: 0)
        return (viewModel, users)
    }

    @Test func startsAndServesFirstQuestion() async {
        let (viewModel, _) = makeViewModel()
        await viewModel.start()
        #expect(viewModel.phase == .playing)
        #expect(viewModel.currentQuestion != nil)
        #expect(viewModel.ballCounterText == "Ball 1 of 6")
        viewModel.stop()
    }

    @Test func correctAnswerScoresAndReveals() async throws {
        let (viewModel, _) = makeViewModel()
        await viewModel.start()
        let question = try #require(viewModel.currentQuestion)
        viewModel.select(question.correctIndex)
        #expect(viewModel.phase == .revealing)
        #expect(viewModel.score > 0)
        #expect(viewModel.optionState(at: question.correctIndex) == .correct)
        #expect(viewModel.lastEvaluation?.outcome.isCorrect == true)
        viewModel.stop()
    }

    @Test func fiftyFiftyEliminatesTwoWrongOptions() async throws {
        let (viewModel, _) = makeViewModel()
        await viewModel.start()
        let question = try #require(viewModel.currentQuestion)
        viewModel.use(.fiftyFifty)
        #expect(viewModel.eliminatedOptions.count == 2)
        #expect(!viewModel.eliminatedOptions.contains(question.correctIndex))
        #expect(viewModel.count(of: .fiftyFifty) == 0)
        #expect(!viewModel.canUse(.fiftyFifty))
        viewModel.stop()
    }

    @Test func superSubSwapsTheQuestion() async throws {
        let (viewModel, _) = makeViewModel()
        await viewModel.start()
        let first = try #require(viewModel.currentQuestion)
        viewModel.use(.superSub)
        let second = try #require(viewModel.currentQuestion)
        #expect(first.id != second.id)
        #expect(viewModel.ballLog == [.skipped])
        #expect(viewModel.ballCounterText == "Ball 1 of 6")
        viewModel.stop()
    }

    @Test func lifelinesAreCappedPerMatch() async {
        let (viewModel, _) = makeViewModel(inventory: LifelineInventory(fiftyFifty: 5, dugoutPoll: 5, freeHit: 5, superSub: 5))
        await viewModel.start()
        viewModel.use(.fiftyFifty)
        viewModel.use(.dugoutPoll)
        viewModel.use(.freeHit)
        #expect(viewModel.lifelinesUsed == 3)
        #expect(!viewModel.canUse(.superSub))
        viewModel.stop()
    }

    @Test func perfectOverWinsThreeStarsAndUnlocksNextLevel() async throws {
        let (viewModel, users) = makeViewModel()
        await viewModel.start()

        for _ in 0..<6 {
            let question = try #require(viewModel.currentQuestion)
            viewModel.select(question.correctIndex)
            viewModel.nextBall()
        }
        // `nextBall` after the 6th ball ends the innings and submits asynchronously.
        for _ in 0..<50 where !isFinished(viewModel.phase) {
            try await Task.sleep(for: .milliseconds(20))
        }

        guard case .finished(let result) = viewModel.phase else {
            Issue.record("Expected finished, got \(viewModel.phase)")
            return
        }
        #expect(result.passed)
        #expect(result.stars == 3)
        #expect(result.correctCount == 6)
        #expect(result.unlockedLevel == 2)
        #expect(users.profile.unlockedLevel == 2)
        #expect(users.profile.stars(forLevel: 1) == 3)
        #expect(viewModel.nextConfig?.level == 2)
    }

    private func isFinished(_ phase: GameplayViewModel.Phase) -> Bool {
        if case .finished = phase { return true }
        return false
    }
}
