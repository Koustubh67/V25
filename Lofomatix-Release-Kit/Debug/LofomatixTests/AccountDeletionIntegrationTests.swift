import FirebaseAuth
import FirebaseDatabase
import Foundation
import Testing
@testable import Lofomatix

/// Delete account against the real Firebase SDK and the real security rules (PLAN.md §P.15). Emulator only:
///
///     firebase emulators:exec --only auth,database \
///       "npm --prefix backend run seed:emulator && TEST_RUNNER_RTDB_EMULATOR=1 xcodebuild test -scheme Lofomatix \
///        -destination 'platform=iOS Simulator,name=iPhone 16 Pro' \
///        -only-testing:LofomatixTests/RealtimeIntegrationTests"
extension RealtimeIntegrationTests {
    /// The cause: a `/live` listener left open while the account is deleted is revoked with `permission_denied`.
    @Test(.enabled(if: IntegrationTarget.current == .emulator))
    func openListenersAreRevokedWhenTheAccountGoes() async throws {
        FirebaseBootstrap.configure(useEmulators: true)
        try? FirebaseBootstrap.auth.signOut()
        defer { try? FirebaseBootstrap.auth.signOut() }
        let uid = try await FirebaseBootstrap.auth.signInAnonymously().user.uid
        let root = FirebaseBootstrap.database.reference()
        let users = RealtimeUserRepository(root: root, currentUID: { FirebaseBootstrap.auth.currentUser?.uid })
        _ = try await users.ensureProfile(defaultCountryCode: "IN")

        let scores = ListenerRecorder(RealtimeLiveScoreRepository(root: root))
        let listening = Task { await scores.listen() }
        defer { listening.cancel() }
        try await waitFor { scores.values > 0 }
        #expect(scores.errors.isEmpty, "signed-in players can read /live")

        // The old order: delete with the listener still open.
        try await users.deleteAllData(uid: uid)
        try await FirebaseAuthService().deleteSignInAccount()
        try await waitFor { !scores.errors.isEmpty }
        #expect(!scores.errors.isEmpty, "Firebase revokes the /live listener once nobody is signed in")
    }

    /// The fix: the app closes its listeners, deletes, and the fresh guest reads `/live` again. No permission errors.
    @Test(.enabled(if: IntegrationTarget.current == .emulator))
    func deletingTheAccountClosesListenersFirst() async throws {
        FirebaseBootstrap.configure(useEmulators: true)
        try? FirebaseBootstrap.auth.signOut()
        let root = FirebaseBootstrap.database.reference()
        let auth = FirebaseAuthService()
        let users = RealtimeUserRepository(root: root, currentUID: { FirebaseBootstrap.auth.currentUser?.uid })
        let profiles = ProfileRecorder(users)
        let session = SessionViewModel(auth: auth, users: profiles)
        // The session signs a guest back in whenever nobody is signed in, so stop it before the last sign-out:
        // a test must never leave a sign-in on the device (PLAN.md §P.16).
        defer {
            session.stop()
            try? FirebaseBootstrap.auth.signOut()
        }
        let scores = ListenerRecorder(RealtimeLiveScoreRepository(root: root))
        let feed = LiveMatchesViewModel(repository: MultiSourceLiveScoreRepository(sources: [
            .init(name: "scorer", repository: scores, owns: { _ in true }),
        ]))
        let profile = ProfileViewModel(session: session, auth: auth, users: profiles, haptics: HapticManager(),
                                       sounds: SoundManager(), liveFeed: feed)

        session.start() // signs in a guest, creates the profile, opens the profile listener
        try await waitFor { session.profile != nil && session.isListeningToProfile }
        let firstUID = try #require(session.user?.uid)
        let running = Task { await feed.observe() }
        defer { running.cancel() }
        try await waitFor { scores.values > 0 }

        await profile.deleteAccount()
        #expect(profile.errorMessage == nil)
        // A fresh guest is signed in automatically.
        try await waitFor { session.user != nil && session.user?.uid != firstUID && session.profile != nil }
        try await Task.sleep(for: .seconds(1)) // time for any revocation to arrive
        #expect(scores.errors.isEmpty, "no permission_denied on /live")
        #expect(profiles.errors.isEmpty, "no permission_denied on the profile")

        // The home screen restarts the feed for the new account, and /live reads fine.
        let before = scores.values
        let again = Task { await feed.observe() }
        defer { again.cancel() }
        try await waitFor { scores.values > before }
        #expect(scores.errors.isEmpty)
        session.stop()
        try? await FirebaseAuthService().deleteSignInAccount()
        #expect(FirebaseBootstrap.auth.currentUser == nil)
    }

    private func waitFor(_ condition: @MainActor () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<150 where !condition() {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(condition(), "timed out", sourceLocation: sourceLocation)
    }
}

/// Forwards a score source and records what its `/live` listener delivers or fails with.
@MainActor
private final class ListenerRecorder: LiveScoreRepositoryProtocol {
    private let base: LiveScoreRepositoryProtocol
    private(set) var values = 0
    private(set) var errors: [Error] = []

    init(_ base: LiveScoreRepositoryProtocol) { self.base = base }

    /// Listens until cancelled or the listener fails.
    func listen() async {
        do {
            for try await _ in base.matches() { values += 1 }
        } catch {
            errors.append(error)
        }
    }

    func matches() -> AsyncThrowingStream<[LiveMatch], Error> {
        let stream = base.matches()
        return AsyncThrowingStream { continuation in
            let task = Task { @MainActor [weak self] in
                do {
                    for try await list in stream {
                        self?.values += 1
                        continuation.yield(list)
                    }
                    continuation.finish()
                } catch {
                    self?.errors.append(error)
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    func match(id: String) -> AsyncThrowingStream<LiveMatch?, Error> { base.match(id: id) }
    func commentary(matchID: String, limit: Int) -> AsyncThrowingStream<[CommentaryEntry], Error> {
        base.commentary(matchID: matchID, limit: limit)
    }
    func scorecard(matchID: String) -> AsyncThrowingStream<[InningsScorecard], Error> { base.scorecard(matchID: matchID) }
}

/// Forwards the user repository and records profile-listener failures.
@MainActor
private final class ProfileRecorder: UserRepositoryProtocol {
    private let base: UserRepositoryProtocol
    private(set) var errors: [Error] = []

    init(_ base: UserRepositoryProtocol) { self.base = base }

    func ensureProfile(defaultCountryCode: String) async throws -> UserProfile {
        try await base.ensureProfile(defaultCountryCode: defaultCountryCode)
    }
    func profileUpdates(uid: String) -> AsyncThrowingStream<UserProfile, Error> {
        let stream = base.profileUpdates(uid: uid)
        return AsyncThrowingStream { continuation in
            let task = Task { @MainActor [weak self] in
                do {
                    for try await profile in stream { continuation.yield(profile) }
                    continuation.finish()
                } catch {
                    self?.errors.append(error)
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    func updateProfile(uid: String, username: String, countryCode: String) async throws {
        try await base.updateProfile(uid: uid, username: username, countryCode: countryCode)
    }
    func purchaseLifeline(_ type: LifelineType, quantity: Int) async throws {
        try await base.purchaseLifeline(type, quantity: quantity)
    }
    func deleteAllData(uid: String) async throws { try await base.deleteAllData(uid: uid) }
}
