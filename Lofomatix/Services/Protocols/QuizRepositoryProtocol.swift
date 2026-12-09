import Foundation

/// Match lifecycle: deal questions and open a session (`startMatch`), then settle the result (`submitMatch`).
@MainActor
protocol QuizRepositoryProtocol: AnyObject {
    func startMatch(_ config: MatchConfig) async throws -> MatchSession
    func submitMatch(_ submission: MatchSubmission) async throws -> MatchResult
    /// Live Match Pulse challenges that haven't expired yet, soonest-expiring first.
    func fetchActiveChallenges() async throws -> [DailyChallenge]
}
