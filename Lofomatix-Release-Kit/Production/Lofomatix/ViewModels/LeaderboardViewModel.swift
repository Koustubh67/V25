import Foundation
import Observation

@MainActor
@Observable
final class LeaderboardViewModel {
    var scope: LeaderboardScope = .global
    private(set) var entries: [LeaderboardEntry] = []
    private(set) var myEntry: LeaderboardEntry?
    private(set) var state: ViewState = .idle

    static let pageSize = 100

    @ObservationIgnored private let repository: LeaderboardRepositoryProtocol
    @ObservationIgnored private let session: SessionViewModel

    init(repository: LeaderboardRepositoryProtocol, session: SessionViewModel) {
        self.repository = repository
        self.session = session
    }

    var boardSubtitle: String {
        let now = Date()
        switch scope {
        case .global:
            return "Season \(now.formatted(.dateTime.month(.wide).year())) · Everyone"
        case .country:
            let code = session.profile?.countryCode ?? Countries.deviceRegionCode
            return "Season \(now.formatted(.dateTime.month(.wide).year())) · \(Countries.flag(for: code)) \(Countries.name(for: code))"
        case .weekly:
            return "This week · Resets Monday 00:00 UTC"
        }
    }

    /// Whether the player's own row should be pinned below the list.
    var showsPinnedEntry: Bool {
        guard let myEntry else { return false }
        return !entries.contains { $0.id == myEntry.id }
    }

    func isCurrentPlayer(_ entry: LeaderboardEntry) -> Bool {
        entry.id == session.profile?.id
    }

    func load() async {
        guard let profile = session.profile else { return }
        let boardId = LeaderboardBoard.id(for: scope, countryCode: profile.countryCode)
        if entries.isEmpty { state = .loading }
        do {
            entries = try await repository.topEntries(boardId: boardId, limit: Self.pageSize)
            myEntry = try await repository.entry(boardId: boardId, uid: profile.id)
            state = .loaded
        } catch {
            state = .error(AppError.message(for: error))
        }
    }
}
