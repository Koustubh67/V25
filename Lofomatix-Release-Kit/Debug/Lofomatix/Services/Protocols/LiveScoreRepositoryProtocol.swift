import Foundation

/// Live scores and ball-by-ball commentary. Streams emit a fresh value whenever the feed updates.
@MainActor
protocol LiveScoreRepositoryProtocol: AnyObject {
    /// Every match in the feed, sorted live → upcoming → results.
    func matches() -> AsyncThrowingStream<[LiveMatch], Error>
    /// One match; `nil` when it has been removed from the feed.
    func match(id: String) -> AsyncThrowingStream<LiveMatch?, Error>
    /// The latest `limit` commentary entries, newest first.
    func commentary(matchID: String, limit: Int) -> AsyncThrowingStream<[CommentaryEntry], Error>
    /// Full scorecard, one entry per innings (empty until the feed provides one).
    func scorecard(matchID: String) -> AsyncThrowingStream<[InningsScorecard], Error>
    /// Fetch again soon (e.g. after the player changes their teams). Push-based feeds ignore it.
    func refresh()
}
