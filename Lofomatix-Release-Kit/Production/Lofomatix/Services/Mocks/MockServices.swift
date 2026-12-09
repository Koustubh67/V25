import Foundation

// In-memory backend for SwiftUI previews, unit tests and `-useMockServices` runs.
// It reuses `MatchSettlement` so results behave exactly like the live backend.

@MainActor
final class MockAuthService: AuthServiceProtocol {
    private(set) var currentUser: AppUser?
    private var continuations: [UUID: AsyncStream<AppUser?>.Continuation] = [:]
    var isGoogleSignInAvailable: Bool { true }

    init(signedIn: Bool = false) {
        if signedIn {
            currentUser = AppUser(uid: "mock-user", isAnonymous: true, displayName: nil, email: nil, providers: [])
        }
    }

    func authStateChanges() -> AsyncStream<AppUser?> {
        AsyncStream { continuation in
            let id = UUID()
            continuations[id] = continuation
            continuation.yield(currentUser)
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor in self?.continuations[id] = nil }
            }
        }
    }

    func signInAnonymously() async throws -> AppUser {
        setUser(AppUser(uid: "mock-user", isAnonymous: true, displayName: nil, email: nil, providers: []))
    }

    func signInWithApple(idToken: String, rawNonce: String, fullName: PersonNameComponents?) async throws -> AppUser {
        setUser(AppUser(uid: currentUser?.uid ?? "mock-user", isAnonymous: false, displayName: "Apple Player", email: nil, providers: [.apple]))
    }

    func signInWithGoogle() async throws -> AppUser {
        setUser(AppUser(uid: currentUser?.uid ?? "mock-user", isAnonymous: false, displayName: "Google Player", email: nil, providers: [.google]))
    }

    func signOut() throws {
        currentUser = nil
        broadcast()
    }

    func prepareAccountDeletion(apple: AppleCredential?) async throws {
        guard currentUser != nil else { throw AppError.notSignedIn }
    }

    func deleteSignInAccount() async throws {
        currentUser = nil
        broadcast()
    }

    private func setUser(_ user: AppUser) -> AppUser {
        let changedIdentity = user.uid != currentUser?.uid
        currentUser = user
        // Like Firebase, linking (same uid) doesn't fire an auth-state event.
        if changedIdentity { broadcast() }
        return user
    }

    private func broadcast() {
        continuations.values.forEach { $0.yield(currentUser) }
    }
}

@MainActor
final class MockUserRepository: UserRepositoryProtocol {
    private(set) var profile: UserProfile
    private var continuations: [UUID: AsyncThrowingStream<UserProfile, Error>.Continuation] = [:]

    init(profile: UserProfile = .preview) {
        self.profile = profile
    }

    func ensureProfile(defaultCountryCode: String) async throws -> UserProfile {
        profile
    }

    func profileUpdates(uid: String) -> AsyncThrowingStream<UserProfile, Error> {
        AsyncThrowingStream { continuation in
            let id = UUID()
            continuations[id] = continuation
            continuation.yield(profile)
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor in self?.continuations[id] = nil }
            }
        }
    }

    func updateProfile(uid: String, username: String, countryCode: String) async throws {
        mutate { $0.username = username; $0.countryCode = countryCode }
    }

    func purchaseLifeline(_ type: LifelineType, quantity: Int) async throws {
        let cost = type.coinCost * quantity
        guard profile.coins >= cost else { throw AppError.server("Not enough coins.") }
        mutate { $0.coins -= cost; $0.inventory[type] += quantity }
    }

    private(set) var deletedUIDs: [String] = []

    func deleteAllData(uid: String) async throws {
        deletedUIDs.append(uid)
        mutate { $0 = UserProfile(id: $0.id, username: $0.username, countryCode: $0.countryCode, coins: RewardRules.startingCoins) }
    }

    func mutate(_ change: (inout UserProfile) -> Void) {
        change(&profile)
        continuations.values.forEach { $0.yield(profile) }
    }
}

@MainActor
final class MockQuizRepository: QuizRepositoryProtocol {
    private let questions: [Question]
    private let users: MockUserRepository?
    private var sessions: [String: MatchSession] = [:]
    var shuffles = true

    init(questions: [Question] = SampleQuestions.all, users: MockUserRepository? = nil) {
        self.questions = questions
        self.users = users
    }

    func startMatch(_ config: MatchConfig) async throws -> MatchSession {
        let count: Int
        switch config.mode {
        case .career: count = 9
        case .livePulse: count = 13
        case .superOver, .testMatch: count = questions.count
        }
        var pool = questions
        if config.mode == .career, let level = config.level {
            let difficulty = CareerChapter.chapter(forLevel: level).difficulty
            let matching = pool.filter { $0.difficulty == difficulty }.shuffledIf(shuffles)
            pool = matching + pool.filter { $0.difficulty != difficulty }.shuffledIf(shuffles)
        } else {
            pool = pool.shuffledIf(shuffles)
        }
        let session = MatchSession(id: UUID().uuidString, config: config, questions: Array(pool.prefix(count)))
        sessions[session.id] = session
        return session
    }

    func submitMatch(_ submission: MatchSubmission) async throws -> MatchResult {
        guard let session = sessions.removeValue(forKey: submission.sessionId) else {
            throw AppError.server("Unknown or already-submitted match.")
        }
        // Same settlement maths as the live backend (RealtimeQuizRepository).
        let profile = users?.profile ?? UserProfile(id: "mock-user", username: "Player", countryCode: "IN")
        let settlement = MatchSettlement(session: session, balls: submission.balls, profile: profile)
        users?.mutate { settlement.apply(to: &$0) }
        return settlement.result
    }

    func fetchActiveChallenges() async throws -> [DailyChallenge] {
        [DailyChallenge(
            id: "mock_daily",
            title: "IND vs AUS — Daily Nets",
            league: "International",
            subtitle: "10 balls on today's big rivalry",
            expiresAt: Date().addingTimeInterval(6 * 3600),
            questionIds: questions.prefix(10).map(\.id)
        )]
    }
}

@MainActor
final class MockLeaderboardRepository: LeaderboardRepositoryProtocol {
    func topEntries(boardId: String, limit: Int) async throws -> [LeaderboardEntry] {
        let names = ["StraightDrive", "YorkerKing", "GooglyGuru", "SquareCut", "DoosraDan", "SlipCordon",
                     "PaddleSweep", "InswingIvy", "LegSlipLeo", "ReverseRamp"]
        let countries = ["IN", "AU", "GB", "PK", "ZA", "NZ", "LK", "BD", "AF", "IN"]
        return names.enumerated().prefix(limit).map { index, name in
            LeaderboardEntry(id: "u\(index)", username: name, countryCode: countries[index],
                             score: 25_000 - index * 1_850, rank: index + 1)
        }
    }

    func entry(boardId: String, uid: String) async throws -> LeaderboardEntry? {
        LeaderboardEntry(id: uid, username: UserProfile.preview.username, countryCode: "IN", score: 6_420, rank: 42)
    }
}

extension UserProfile {
    static let preview = UserProfile(
        id: "mock-user",
        username: "CoverDrive99",
        countryCode: "IN",
        coins: 450,
        xp: 3_200,
        unlockedLevel: 4,
        levelStars: ["1": 3, "2": 2, "3": 1],
        inventory: LifelineInventory(fiftyFifty: 3, dugoutPoll: 1, freeHit: 2, superSub: 2),
        stats: PlayerStats(matchesPlayed: 42, correctAnswers: 210, bestStreak: 18, totalScore: 48_500)
    )
}

private extension Array {
    func shuffledIf(_ condition: Bool) -> [Element] {
        condition ? shuffled() : self
    }
}
