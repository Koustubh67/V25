import FirebaseDatabase
import Foundation

/// Matches without server code: the device deals the questions, opens a session, then settles the result
/// in one atomic multi-path update that the security rules check (`backend/rules/build.mjs`).
@MainActor
final class RealtimeQuizRepository: QuizRepositoryProtocol {
    private let root: DatabaseReference
    private let bank: QuestionBank
    private let recent: RecentQuestions
    private let currentUID: () -> String?
    private var sessions: [String: MatchSession] = [:]
    private var challenges: [String: DailyChallenge] = [:]

    init(root: DatabaseReference, bank: QuestionBank, recent: RecentQuestions? = nil, currentUID: @escaping () -> String?) {
        self.root = root
        self.bank = bank
        self.recent = recent ?? RecentQuestions()
        self.currentUID = currentUID
    }

    // MARK: - QuizRepositoryProtocol

    func startMatch(_ config: MatchConfig) async throws -> MatchSession {
        guard let uid = currentUID() else { throw AppError.notSignedIn }
        let questions = try await deal(config)
        guard questions.count >= config.mode.minimumQuestions else {
            throw AppError.server("Not enough questions are available for this match yet.")
        }

        let reference = root.child("sessions").child(uid).childByAutoId()
        guard let id = reference.key else { throw AppError.server("Couldn't start the match.") }
        var data: [String: Any] = [
            "mode": config.mode.rawValue,
            "status": "active",
            "startedAt": ServerValue.timestamp(),
        ]
        if config.mode == .career, let level = config.level { data["level"] = level }
        if config.mode == .livePulse, let challengeId = config.challengeId { data["challengeId"] = challengeId }

        do {
            try await reference.setValue(data)
        } catch {
            throw RealtimeCoding.map(error)
        }
        let session = MatchSession(id: id, config: config, questions: questions)
        sessions[id] = session
        return session
    }

    func submitMatch(_ submission: MatchSubmission) async throws -> MatchResult {
        guard let session = sessions[submission.sessionId] else {
            throw AppError.server("Unknown or already-submitted match.")
        }
        guard let uid = currentUID() else { throw AppError.notSignedIn }

        var firstResult: MatchResult?
        var lastError: Error = AppError.network
        // A stale read (e.g. another device just played) makes the rules reject the update; re-read and retry.
        for _ in 0..<3 {
            let profile: UserProfile
            do {
                let node = try await root.child("users").child(uid).getData().value
                guard let loaded = try RealtimeCoding.profile(uid: uid, from: node) else {
                    throw AppError.server("Your profile is missing. Restart the app to create one.")
                }
                profile = loaded
            } catch {
                throw RealtimeCoding.map(error)
            }

            let settlement = MatchSettlement(session: session, balls: submission.balls, profile: profile)
            firstResult = firstResult ?? settlement.result
            let updates = Self.settlementUpdates(uid: uid, sessionId: session.id, settlement: settlement,
                                                 balls: submission.balls, profile: profile)
            do {
                try await root.updateChildValues(updates)
                finish(session, balls: submission.balls)
                return settlement.result
            } catch {
                lastError = error
                // An earlier attempt may have landed even though its acknowledgement was lost.
                let status = try? await root.child("sessions").child(uid).child(session.id).child("status").getData().value as? String
                if status == "completed" {
                    finish(session, balls: submission.balls)
                    return firstResult ?? settlement.result
                }
            }
        }
        throw RealtimeCoding.map(lastError)
    }

    func fetchActiveChallenges() async throws -> [DailyChallenge] {
        let now = Date()
        let questions = try await bank.questions()
        var list = DailyChallengeGenerator.activeChallenges(at: now, bank: questions)
        if let curated = try? await curatedChallenges(now: now) {
            list += curated
        }
        list.sort { $0.expiresAt < $1.expiresAt }
        challenges = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return list
    }

    // MARK: - Settlement

    /// The atomic multi-path update for a finished match. Mirrored by `settlement()` in `backend/test/rules.test.mjs`.
    nonisolated static func settlementUpdates(
        uid: String,
        sessionId: String,
        settlement: MatchSettlement,
        balls: [BallRecord],
        profile: UserProfile,
        now: Date = Date()
    ) -> [String: Any] {
        let session = "sessions/\(uid)/\(sessionId)"
        let wallet = "users/\(uid)/wallet"
        let result = settlement.result

        var updates: [String: Any] = [
            "\(session)/status": "completed",
            "\(session)/completedAt": ServerValue.timestamp(),
            "\(session)/result": [
                "score": result.score,
                "correct": result.correctCount,
                "ballsFaced": result.ballsFaced,
                "wicketsLost": result.wicketsLost,
                "bestStreak": result.bestStreak,
                "stars": result.stars,
                "passed": result.passed,
                "coins": result.coinsEarned,
                "xp": result.xpEarned,
                "lifelines": Dictionary(uniqueKeysWithValues: LifelineType.allCases.map {
                    ($0.rawValue, settlement.lifelinesUsed[$0])
                }),
            ] as [String: Any],
            "\(session)/balls": balls.prefix(999).map(ballLogEntry),
            "\(wallet)/lastSession": sessionId,
            "\(wallet)/coins": RealtimeCoding.increment(result.coinsEarned),
            "\(wallet)/xp": RealtimeCoding.increment(result.xpEarned),
            "\(wallet)/stats/matchesPlayed": RealtimeCoding.increment(1),
            "\(wallet)/stats/correctAnswers": RealtimeCoding.increment(result.correctCount),
            "\(wallet)/stats/totalScore": RealtimeCoding.increment(result.score),
        ]
        for type in LifelineType.allCases where settlement.lifelinesUsed[type] > 0 {
            updates["\(wallet)/inventory/\(type.rawValue)"] = RealtimeCoding.increment(-settlement.lifelinesUsed[type])
        }
        if settlement.bestStreakAfter != profile.stats.bestStreak {
            updates["\(wallet)/stats/bestStreak"] = settlement.bestStreakAfter
        }
        if settlement.unlocksNewLevel {
            updates["\(wallet)/unlockedLevel"] = result.unlockedLevel
        }
        if let level = settlement.level, let stars = settlement.improvedStars {
            updates["\(wallet)/levelStars/L\(level)"] = stars
        }
        if result.score > 0 {
            for scope in LeaderboardScope.allCases {
                let board = LeaderboardBoard.id(for: scope, countryCode: profile.countryCode, date: now)
                let entry = "leaderboards/\(board)/\(uid)"
                updates["\(entry)/score"] = RealtimeCoding.increment(result.score)
                updates["\(entry)/username"] = profile.username
                updates["\(entry)/countryCode"] = profile.countryCode
                updates["\(entry)/lastSession"] = sessionId
                updates["\(entry)/updatedAt"] = ServerValue.timestamp()
                updates["users/\(uid)/boards/\(board)"] = true
            }
        }
        return updates
    }

    /// Compact audit log entry: q = question, a = chosen option, s = seconds left, l = lifelines.
    private nonisolated static func ballLogEntry(_ ball: BallRecord) -> [String: Any] {
        var entry: [String: Any] = ["q": ball.questionId, "s": min(max(ball.secondsRemaining, 0), 15)]
        if let answer = ball.selectedIndex, (0...3).contains(answer) {
            entry["a"] = answer
        }
        if !ball.lifelines.isEmpty {
            entry["l"] = Dictionary(Set(ball.lifelines).map { ($0.rawValue, true) }, uniquingKeysWith: { first, _ in first })
        }
        return entry
    }

    // MARK: - Private

    private func deal(_ config: MatchConfig) async throws -> [Question] {
        let questions = try await bank.questions()
        let picker = QuestionPicker(bank: questions, recent: recent.all)
        var rng = SystemRandomNumberGenerator()
        switch config.mode {
        case .career:
            return picker.career(level: config.level ?? 1, using: &rng)
        case .superOver:
            return picker.superOver(using: &rng)
        case .testMatch:
            return picker.testMatch(using: &rng)
        case .livePulse:
            guard let id = config.challengeId, let challenge = try await challenge(id: id) else {
                throw AppError.server("That challenge isn't available any more.")
            }
            guard !challenge.isExpired() else { throw AppError.server("That challenge has ended.") }
            return picker.livePulse(challenge, using: &rng)
        }
    }

    private func challenge(id: String) async throws -> DailyChallenge? {
        if let cached = challenges[id] { return cached }
        _ = try await fetchActiveChallenges()
        return challenges[id]
    }

    private func curatedChallenges(now: Date) async throws -> [DailyChallenge] {
        let nowMs = (now.timeIntervalSince1970 * 1000).rounded()
        let snapshot = try await root.child("dailyChallenges")
            .queryOrdered(byChild: "expiresAt")
            .queryStarting(atValue: nowMs)
            .queryLimited(toFirst: 5)
            .getData()
        return snapshot.children.compactMap { child -> DailyChallenge? in
            guard let child = child as? DataSnapshot,
                  let node = child.value as? [String: Any],
                  let title = node["title"] as? String,
                  let expiresAt = node["expiresAt"] as? Double,
                  let questionIds = node["questionIds"] as? [String] else { return nil }
            return DailyChallenge(
                id: child.key,
                title: title,
                league: node["league"] as? String ?? "International",
                subtitle: node["subtitle"] as? String,
                expiresAt: Date(timeIntervalSince1970: expiresAt / 1000),
                questionIds: questionIds
            )
        }
    }

    private func finish(_ session: MatchSession, balls: [BallRecord]) {
        sessions[session.id] = nil
        recent.record(balls.map(\.questionId))

        // Best effort "Ask the Dugout" stats: one vote per answered ball.
        var votes: [String: Any] = [:]
        for ball in balls where !ball.lifelines.contains(.superSub) {
            if let answer = ball.selectedIndex, (0...3).contains(answer) {
                votes["questionStats/\(ball.questionId)/o\(answer)"] = RealtimeCoding.increment(1)
            }
        }
        guard !votes.isEmpty else { return }
        let root = self.root
        Task { try? await root.updateChildValues(votes) }
    }
}
