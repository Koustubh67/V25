import Foundation
import Observation

@MainActor
@Observable
final class HomeViewModel {
    private(set) var challenges: [DailyChallenge] = []
    private(set) var challengeState: ViewState = .idle

    @ObservationIgnored private let quiz: QuizRepositoryProtocol

    init(quiz: QuizRepositoryProtocol) {
        self.quiz = quiz
    }

    func loadChallenges() async {
        if challenges.isEmpty { challengeState = .loading }
        do {
            challenges = try await quiz.fetchActiveChallenges()
            challengeState = .loaded
        } catch {
            challengeState = .error(AppError.message(for: error))
        }
    }

    func timeRemainingText(for challenge: DailyChallenge, now: Date = Date()) -> String {
        let seconds = Int(challenge.expiresAt.timeIntervalSince(now))
        guard seconds > 0 else { return "Ended" }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        return hours > 0 ? "Ends in \(hours)h \(minutes)m" : "Ends in \(minutes)m"
    }

    func careerSubtitle(for profile: UserProfile?) -> String {
        guard let profile else { return GameMode.career.tagline }
        let level = min(profile.unlockedLevel, CareerChapter.totalLevels)
        let chapter = CareerChapter.chapter(forLevel: level)
        return "\(chapter.title) · Over \(level) · \(profile.totalStars)★"
    }
}
