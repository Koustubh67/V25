import Foundation

@MainActor
protocol LeaderboardRepositoryProtocol: AnyObject {
    /// Top entries of a board, ranked 1…n.
    func topEntries(boardId: String, limit: Int) async throws -> [LeaderboardEntry]

    /// The player's own entry and rank, or `nil` if they haven't scored on this board yet.
    func entry(boardId: String, uid: String) async throws -> LeaderboardEntry?
}
