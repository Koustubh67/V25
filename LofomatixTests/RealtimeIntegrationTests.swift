import FirebaseAuth
import FirebaseDatabase
import Foundation
import Testing
@testable import Lofomatix

/// The real repositories with the real security rules, end to end. Skipped unless a target is chosen:
///
///  • Emulator (`RTDB_EMULATOR=1`):
///
///        firebase emulators:exec --only auth,database \
///          "npm --prefix backend run seed:emulator && TEST_RUNNER_RTDB_EMULATOR=1 xcodebuild test \
///           -scheme Lofomatix -destination 'platform=iOS Simulator,name=iPhone 16' \
///           -only-testing:LofomatixTests/RealtimeIntegrationTests"
///
///  • Production smoke test (`RTDB_PRODUCTION=1`): same command without the emulator. It plays as a throwaway
///    guest and deletes that guest's data and sign-in account at the end.
@Suite("Realtime Database (integration)", .enabled(if: IntegrationTarget.current != nil), .serialized)
@MainActor
struct RealtimeIntegrationTests {
    @Test func guestPlaysSettlesShopsAndDeletesTheirAccount() async throws {
        FirebaseBootstrap.configure(useEmulators: IntegrationTarget.current == .emulator)
        let auth = FirebaseBootstrap.auth
        try? auth.signOut()
        defer { try? FirebaseBootstrap.auth.signOut() } // never leave a test sign-in on the device (PLAN.md §P.16)
        let uid = try await auth.signInAnonymously().user.uid
        let root = FirebaseBootstrap.database.reference()
        let currentUID = { FirebaseBootstrap.auth.currentUser?.uid }
        let defaults = try #require(UserDefaults(suiteName: "integration-\(UUID().uuidString)"))
        let users = RealtimeUserRepository(root: root, currentUID: currentUID)
        let quiz = RealtimeQuizRepository(root: root, bank: QuestionBank(root: root),
                                          recent: RecentQuestions(defaults: defaults), currentUID: currentUID)
        let boards = RealtimeLeaderboardRepository(root: root)

        // 1. First sign-in creates the profile and starter wallet; a second call returns the same profile.
        let profile = try await users.ensureProfile(defaultCountryCode: "au")
        #expect(profile.coins == RewardRules.startingCoins)
        #expect(profile.countryCode == "AU")
        #expect(profile.inventory == .starter)
        #expect(try await users.ensureProfile(defaultCountryCode: "IN").username == profile.username)

        // 2. A perfect Career over (Free Hit used on the first ball).
        let session = try await quiz.startMatch(.career(level: 1))
        #expect(session.questions.count == GameMode.career.servedQuestions)
        let balls = session.questions.prefix(6).enumerated().map { index, question in
            BallRecord(questionId: question.id, selectedIndex: question.correctIndex, secondsRemaining: 12,
                       lifelines: index == 0 ? [.freeHit] : [])
        }
        try await Task.sleep(for: .milliseconds(4_500)) // the rules require at least 0.7 s per ball
        let result = try await quiz.submitMatch(MatchSubmission(sessionId: session.id, balls: balls))
        #expect(result.passed)
        #expect(result.stars == 3)
        #expect(result.coinsEarned == 6 * 5 + 20 + 50)
        #expect(result.unlockedLevel == 2)

        // 3. The database holds the settled wallet.
        var stored = try #require(try RealtimeCoding.profile(uid: uid, from: try await root.child("users").child(uid).getData().value))
        #expect(stored.coins == 200)
        #expect(stored.xp == result.xpEarned)
        #expect(stored.unlockedLevel == 2)
        #expect(stored.levelStars["1"] == 3)
        #expect(stored.inventory.freeHit == 0)
        #expect(stored.stats.matchesPlayed == 1)

        // 4. The same match can't be paid out twice, and the wallet can't be edited directly.
        await #expect(throws: (any Error).self) {
            try await quiz.submitMatch(MatchSubmission(sessionId: session.id, balls: balls))
        }
        await #expect(throws: (any Error).self) {
            try await root.child("users").child(uid).child("wallet/coins").setValue(1_000_000)
        }

        // 5. Leaderboards: the score is on the country board with a rank.
        let boardId = LeaderboardBoard.id(for: .country, countryCode: "AU")
        let top = try await boards.topEntries(boardId: boardId, limit: 10)
        #expect(top.contains { $0.id == uid && $0.score == result.score })
        let mine = try #require(try await boards.entry(boardId: boardId, uid: uid))
        #expect(mine.rank != nil)
        #expect(mine.score == result.score)

        // 6. Lifeline shop and profile edits.
        try await users.purchaseLifeline(.dugoutPoll, quantity: 2)
        try await users.updateProfile(uid: uid, username: "Emulator_Tester", countryCode: "AU")
        stored = try #require(try RealtimeCoding.profile(uid: uid, from: try await root.child("users").child(uid).getData().value))
        #expect(stored.coins == 200 - 60)
        #expect(stored.inventory.dugoutPoll == 3)
        #expect(stored.username == "Emulator_Tester")
        await #expect(throws: (any Error).self) {
            try await users.purchaseLifeline(.superSub, quantity: 10)
        }

        // 7. Daily challenge → Live Match Pulse, settled with a couple of wrong answers.
        let challenges = try await quiz.fetchActiveChallenges()
        let challenge = try #require(challenges.first)
        let live = try await quiz.startMatch(.live(challenge))
        #expect(Array(live.questions.prefix(10).map(\.id)) == challenge.questionIds)
        let liveBalls = live.questions.prefix(10).enumerated().map { index, question in
            BallRecord(questionId: question.id, selectedIndex: index < 8 ? question.correctIndex : (question.correctIndex + 1) % 4,
                       secondsRemaining: 9, lifelines: [])
        }
        try await Task.sleep(for: .milliseconds(7_300))
        let liveResult = try await quiz.submitMatch(MatchSubmission(sessionId: live.id, balls: liveBalls))
        #expect(liveResult.correctCount == 8)
        #expect(liveResult.coinsEarned == 40)

        // 8. Account deletion removes everything, then the sign-in account.
        try await users.deleteAllData(uid: uid)
        #expect(!(try await root.child("users").child(uid).getData().exists()))
        #expect(!(try await root.child("sessions").child(uid).getData().exists()))
        #expect(!(try await root.child("leaderboards").child(boardId).child(uid).getData().exists()))
        try await FirebaseAuthService().deleteSignInAccount()
        #expect(FirebaseBootstrap.auth.currentUser == nil)
    }
}

enum IntegrationTarget {
    case emulator
    case production

    static var current: IntegrationTarget? {
        let environment = ProcessInfo.processInfo.environment
        if environment["RTDB_EMULATOR"] == "1" { return .emulator }
        if environment["RTDB_PRODUCTION"] == "1" { return .production }
        return nil
    }
}
