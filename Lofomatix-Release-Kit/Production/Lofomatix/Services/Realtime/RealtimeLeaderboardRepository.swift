import FirebaseDatabase
import Foundation

/// Reads `/leaderboards/{boardId}/{uid}` (indexed on `score`). Entries are written only when a match settles.
@MainActor
final class RealtimeLeaderboardRepository: LeaderboardRepositoryProtocol {
    /// Ranks beyond this many players ahead are shown as "—" to keep the query small.
    static let maxRankLookup: UInt = 1_000

    private let root: DatabaseReference

    init(root: DatabaseReference) {
        self.root = root
    }

    func topEntries(boardId: String, limit: Int) async throws -> [LeaderboardEntry] {
        do {
            let snapshot = try await root.child("leaderboards").child(boardId)
                .queryOrdered(byChild: "score")
                .queryLimited(toLast: UInt(max(1, limit)))
                .getData()
            let entries = snapshot.children.compactMap { Self.entry(from: $0 as? DataSnapshot) }
                .sorted { ($0.score, $1.username) > ($1.score, $0.username) }
            return entries.enumerated().map { index, entry in
                var ranked = entry
                ranked.rank = index + 1
                return ranked
            }
        } catch {
            throw RealtimeCoding.map(error)
        }
    }

    func entry(boardId: String, uid: String) async throws -> LeaderboardEntry? {
        do {
            let board = root.child("leaderboards").child(boardId)
            guard var entry = Self.entry(from: try await board.child(uid).getData()) else { return nil }
            let ahead = try await board
                .queryOrdered(byChild: "score")
                .queryStarting(afterValue: entry.score)
                .queryLimited(toFirst: Self.maxRankLookup)
                .getData()
            entry.rank = ahead.childrenCount < Self.maxRankLookup ? Int(ahead.childrenCount) + 1 : nil
            return entry
        } catch {
            throw RealtimeCoding.map(error)
        }
    }

    private static func entry(from snapshot: DataSnapshot?) -> LeaderboardEntry? {
        guard let snapshot, snapshot.exists(), let node = snapshot.value as? [String: Any] else { return nil }
        return LeaderboardEntry(
            id: snapshot.key,
            username: node["username"] as? String ?? "Player",
            countryCode: node["countryCode"] as? String ?? "",
            score: node["score"] as? Int ?? 0
        )
    }
}
