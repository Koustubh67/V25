import Foundation
import Testing
@testable import Lofomatix

/// Delete account closes the database listeners first (PLAN.md §P.15): they need a signed-in player, so once the
/// account is gone Firebase would revoke them with `permission_denied`.
@Suite("Account deletion and listeners", .serialized)
@MainActor
struct AccountDeletionTests {
    private struct Rig {
        let auth: MockAuthService
        let users: RecordingUsers
        let scorer: RecordingScores
        let session: SessionViewModel
        let feed: LiveMatchesViewModel
        let profile: ProfileViewModel
        let feedTask: Task<Void, Never>
        let deviceResets: ResetCounter
    }

    @MainActor
    private final class ResetCounter {
        private(set) var count = 0
        func bump() { count += 1 }
    }

    private func rig(failDelete: Bool = false) async throws -> Rig {
        let auth = MockAuthService(signedIn: true)
        let users = RecordingUsers(failDelete: failDelete)
        let scorer = RecordingScores()
        let session = SessionViewModel(auth: auth, users: users)
        // As in the app: the scorer feed (Firebase `/live`) inside the merged feed.
        let feed = LiveMatchesViewModel(repository: MultiSourceLiveScoreRepository(sources: [
            .init(name: "scorer", repository: scorer, owns: { _ in true }),
        ]))
        let deviceResets = ResetCounter()
        let profile = ProfileViewModel(session: session, auth: auth, users: users, haptics: HapticManager(),
                                       sounds: SoundManager(), liveFeed: feed,
                                       resetDeviceData: { deviceResets.bump() })
        session.start()
        let feedTask = Task { await feed.observe() }
        try await waitUntil { session.isListeningToProfile && scorer.openStreams == 1 && feed.isRunning }
        users.onDelete = { [weak feed, weak session] in
            users.listenersOpenAtDelete = (feed?.isRunning ?? false, scorer.openStreams, session?.isListeningToProfile ?? false)
        }
        return Rig(auth: auth, users: users, scorer: scorer, session: session, feed: feed, profile: profile,
                   feedTask: feedTask, deviceResets: deviceResets)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }

    @Test func listenersCloseBeforeTheAccountIsDeleted() async throws {
        let rig = try await rig()
        defer { rig.feedTask.cancel() }

        await rig.profile.deleteAccount()

        let open = try #require(rig.users.listenersOpenAtDelete)
        #expect(open.feedRunning == false, "score feed stopped before deleting")
        #expect(open.scorerStreams == 0, "the /live listener is closed, not left to be revoked")
        #expect(open.profileListening == false, "profile listener closed before deleting")
        #expect(rig.users.deletedUIDs == ["mock-user"])
        #expect(rig.profile.errorMessage == nil)
        // The on-device data (teams, records, the "intro done" flag) is wiped, so the player really starts afresh.
        #expect(rig.deviceResets.count == 1)
        // The fresh guest account comes back and the profile listener reopens for it.
        try await waitUntil { rig.session.user != nil && rig.session.isListeningToProfile }
    }

    @Test func listenersReopenWhenDeletingFails() async throws {
        let rig = try await rig(failDelete: true)
        defer { rig.feedTask.cancel() }
        let generation = rig.feed.generation

        await rig.profile.deleteAccount()

        #expect(rig.profile.errorMessage != nil)
        // The data is still here: deleting failed, so nothing on the device is wiped.
        #expect(rig.deviceResets.count == 0)
        #expect(rig.users.listenersOpenAtDelete?.feedRunning == false)
        #expect(rig.session.isListeningToProfile, "still signed in, so the profile keeps updating")
        #expect(rig.feed.generation == generation + 1, "the home screen restarts the feed")
        // What `.task(id: liveFeed.generation)` does on the home screen:
        let restarted = Task { await rig.feed.observe() }
        defer { restarted.cancel() }
        try await waitUntil { rig.feed.isRunning && rig.scorer.openStreams == 1 }
    }

    @Test func stopClosesTheFeedAndKeepsTheScores() async throws {
        let scorer = RecordingScores()
        let feed = LiveMatchesViewModel(repository: scorer)
        let task = Task { await feed.observe() }
        defer { task.cancel() }
        try await waitUntil { scorer.openStreams == 1 && !feed.allMatches.isEmpty }
        feed.stop()
        #expect(scorer.openStreams == 0)
        #expect(!feed.isRunning)
        #expect(!feed.allMatches.isEmpty, "the last scores stay on screen")
        // A second observer while running returns at once; after stop a new one can start.
        let again = Task { await feed.observe() }
        defer { again.cancel() }
        try await waitUntil { scorer.openStreams == 1 }
    }
}

// MARK: - Test doubles

/// `MockUserRepository` plus a hook when data is deleted, and an optional failure.
@MainActor
private final class RecordingUsers: UserRepositoryProtocol {
    private let base = MockUserRepository()
    private let failDelete: Bool
    var onDelete: (() -> Void)?
    var listenersOpenAtDelete: (feedRunning: Bool, scorerStreams: Int, profileListening: Bool)?
    var deletedUIDs: [String] { base.deletedUIDs }

    init(failDelete: Bool) { self.failDelete = failDelete }

    func ensureProfile(defaultCountryCode: String) async throws -> UserProfile {
        try await base.ensureProfile(defaultCountryCode: defaultCountryCode)
    }
    func profileUpdates(uid: String) -> AsyncThrowingStream<UserProfile, Error> { base.profileUpdates(uid: uid) }
    func updateProfile(uid: String, username: String, countryCode: String) async throws {
        try await base.updateProfile(uid: uid, username: username, countryCode: countryCode)
    }
    func purchaseLifeline(_ type: LifelineType, quantity: Int) async throws {
        try await base.purchaseLifeline(type, quantity: quantity)
    }
    func deleteAllData(uid: String) async throws {
        onDelete?()
        if failDelete { throw AppError.network }
        try await base.deleteAllData(uid: uid)
    }
}

/// A score source that counts its open streams, like a Firebase listener that's attached until the stream ends.
@MainActor
private final class RecordingScores: LiveScoreRepositoryProtocol {
    private let counter = StreamCounter()
    var openStreams: Int { counter.value }

    func matches() -> AsyncThrowingStream<[LiveMatch], Error> {
        let counter = counter
        counter.add(1)
        return AsyncThrowingStream { continuation in
            continuation.yield([LiveDecodingTests.sampleMatch()])
            // Called wherever the consumer is cancelled, like `removeObserver` in the Firebase repository.
            continuation.onTermination = { _ in counter.add(-1) }
        }
    }
    func match(id: String) -> AsyncThrowingStream<LiveMatch?, Error> { AsyncThrowingStream { $0.finish() } }
    func commentary(matchID: String, limit: Int) -> AsyncThrowingStream<[CommentaryEntry], Error> {
        AsyncThrowingStream { $0.finish() }
    }
    func scorecard(matchID: String) -> AsyncThrowingStream<[InningsScorecard], Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

private final class StreamCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func add(_ delta: Int) { lock.withLock { count += delta } }
}
