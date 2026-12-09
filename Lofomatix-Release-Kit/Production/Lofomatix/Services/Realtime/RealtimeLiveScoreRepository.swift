import FirebaseDatabase
import Foundation

/// Listens to `/live/matches`, `/live/commentary` and `/live/scorecards` (read-only for players; see PLAN.md §P.3).
/// Each stream holds one Realtime Database listener and removes it when the consumer stops.
@MainActor
final class RealtimeLiveScoreRepository: LiveScoreRepositoryProtocol {
    private let root: DatabaseReference

    init(root: DatabaseReference) {
        self.root = root
    }

    func matches() -> AsyncThrowingStream<[LiveMatch], Error> {
        observe(root.child("live").child("matches")) { LiveDecoding.matches(from: $0.value) }
    }

    func match(id: String) -> AsyncThrowingStream<LiveMatch?, Error> {
        observe(root.child("live").child("matches").child(id)) { LiveDecoding.match(id: id, from: $0.value) }
    }

    func commentary(matchID: String, limit: Int) -> AsyncThrowingStream<[CommentaryEntry], Error> {
        let query = root.child("live").child("commentary").child(matchID)
            .queryOrderedByKey()
            .queryLimited(toLast: UInt(max(1, limit)))
        return observe(query) { LiveDecoding.commentary(from: $0.value) }
    }

    func scorecard(matchID: String) -> AsyncThrowingStream<[InningsScorecard], Error> {
        observe(root.child("live").child("scorecards").child(matchID)) { LiveDecoding.scorecards(from: $0.value) }
    }

    private func observe<T>(_ query: DatabaseQuery, map: @escaping (DataSnapshot) -> T) -> AsyncThrowingStream<T, Error> {
        AsyncThrowingStream { continuation in
            let handle = query.observe(.value) { snapshot in
                continuation.yield(map(snapshot))
            } withCancel: { error in
                continuation.finish(throwing: RealtimeCoding.map(error))
            }
            continuation.onTermination = { _ in
                query.removeObserver(withHandle: handle)
            }
        }
    }
}
