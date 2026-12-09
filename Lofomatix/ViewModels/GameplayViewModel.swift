import Foundation
import Observation

/// Runs one match: ball clock, answers, streaks, wickets, lifelines and submission.
/// Views only render its state and forward taps.
@MainActor
@Observable
final class GameplayViewModel {
    enum Phase: Equatable {
        case loading
        case countdown(Int)
        case playing
        case revealing
        case submitting
        case finished(MatchResult)
        case submitFailed(String)
        case failed(String)
    }

    enum InningsEnd: Equatable {
        case overComplete
        case allOut
        case timeUp
        case declared
    }

    enum OptionState: Equatable {
        case idle
        case eliminated
        case correct
        case wrong
        case dimmed
    }

    let config: MatchConfig
    let rules: ModeRules

    private(set) var phase: Phase = .loading
    private(set) var currentQuestion: Question?
    private(set) var ballTimeRemaining: Double
    private(set) var matchTimeRemaining: Double?
    private(set) var selectedIndex: Int?
    private(set) var eliminatedOptions: Set<Int> = []
    private(set) var dugoutPoll: [Int]?
    private(set) var isFreeHitActive = false
    private(set) var lastEvaluation: BallEvaluation?
    private(set) var ballLog: [BallOutcome] = []
    private(set) var inventory: LifelineInventory
    private(set) var lifelinesUsed = 0
    private(set) var lifelinesThisBall: Set<LifelineType> = []
    private(set) var scorer: MatchScorer
    private(set) var inningsEnd: InningsEnd?

    @ObservationIgnored private let quiz: QuizRepositoryProtocol
    @ObservationIgnored private let haptics: HapticManager?
    @ObservationIgnored private let sounds: SoundManager?
    @ObservationIgnored private let countdownSteps: Int
    @ObservationIgnored private var session: MatchSession?
    @ObservationIgnored private var cursor = 0
    /// Display order of the current question's options: `optionOrder[i]` is the original index shown at `i`.
    @ObservationIgnored private var optionOrder: [Int] = []
    @ObservationIgnored private var balls: [BallRecord] = []
    @ObservationIgnored private var ballDeadline = ContinuousClock.now
    @ObservationIgnored private var matchDeadline: ContinuousClock.Instant?
    @ObservationIgnored private var clockTask: Task<Void, Never>?
    @ObservationIgnored private var advanceTask: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false

    init(
        config: MatchConfig,
        quiz: QuizRepositoryProtocol,
        inventory: LifelineInventory,
        haptics: HapticManager? = nil,
        sounds: SoundManager? = nil,
        countdownSteps: Int = 3
    ) {
        self.config = config
        self.rules = config.mode.rules
        self.quiz = quiz
        self.inventory = inventory
        self.haptics = haptics
        self.sounds = sounds
        self.countdownSteps = countdownSteps
        self.scorer = MatchScorer(rules: config.mode.rules)
        self.ballTimeRemaining = Double(config.mode.rules.ballTimeLimit)
        self.matchTimeRemaining = config.mode.rules.matchTimeLimit.map(Double.init)
    }

    // MARK: - Derived state for the view

    var score: Int { scorer.score }
    var streak: Int { scorer.streak }
    var wickets: Int { scorer.wickets }
    var nextMultiplier: Int { scorer.nextMultiplier }
    var isPowerplay: Bool { rules.powerplayBalls > 0 && scorer.isPowerplayBall }
    var isSuperOver: Bool { rules.matchTimeLimit != nil }
    var oversText: String { "\(scorer.ballsFaced / 6).\(scorer.ballsFaced % 6)" }
    var ballTimeProgress: Double { ballTimeRemaining / Double(rules.ballTimeLimit) }
    var ballSecondsLeft: Int { Int(ballTimeRemaining.rounded(.up)) }

    var matchTimeProgress: Double? {
        guard let remaining = matchTimeRemaining, let limit = rules.matchTimeLimit else { return nil }
        return remaining / Double(limit)
    }

    var ballCounterText: String {
        let next = min(scorer.ballsFaced + 1, rules.ballLimit ?? .max)
        if let limit = rules.ballLimit { return "Ball \(next) of \(limit)" }
        return "Ball \(next)"
    }

    /// The balls of the current over, as shown in the ball tracker.
    var currentOver: [BallOutcome] {
        var over: [BallOutcome] = []
        var counted = 0
        for outcome in ballLog {
            if counted == 6 {
                over = []
                counted = 0
            }
            over.append(outcome)
            if outcome != .skipped { counted += 1 }
        }
        return over
    }

    func optionState(at index: Int) -> OptionState {
        guard let question = currentQuestion else { return .idle }
        if phase == .revealing {
            if index == question.correctIndex { return .correct }
            if index == selectedIndex { return .wrong }
            return .dimmed
        }
        return eliminatedOptions.contains(index) ? .eliminated : .idle
    }

    func count(of lifeline: LifelineType) -> Int {
        inventory[lifeline]
    }

    func isActive(_ lifeline: LifelineType) -> Bool {
        lifelinesThisBall.contains(lifeline)
    }

    func canUse(_ lifeline: LifelineType) -> Bool {
        guard phase == .playing, let question = currentQuestion else { return false }
        guard inventory[lifeline] > 0,
              lifelinesUsed < ModeRules.maxLifelinesPerMatch,
              !lifelinesThisBall.contains(lifeline) else { return false }
        switch lifeline {
        case .fiftyFifty: return question.options.count > 2
        case .superSub: return cursor + 1 < (session?.questions.count ?? 0)
        case .dugoutPoll, .freeHit: return true
        }
    }

    var revealHeadline: String {
        guard let evaluation = lastEvaluation else { return "" }
        switch evaluation.outcome {
        case .six: return "SIX! +\(evaluation.points)"
        case .four: return "FOUR! +\(evaluation.points)"
        case .wicket: return selectedIndex == nil ? "Timed out — WICKET" : "OUT! Wicket falls"
        case .dot: return selectedIndex == nil ? "Timed out — dot ball" : "Dot ball"
        case .freeHit: return "Free Hit — you survive!"
        case .skipped: return "Super Sub"
        }
    }

    var revealButtonTitle: String {
        checkInningsEnd() == nil ? "Next ball" : "See result"
    }

    // MARK: - Result screen

    var resultTitle: String {
        guard case .finished(let result) = phase else { return "" }
        switch config.mode {
        case .career: return result.passed ? "Over won!" : "Over lost"
        case .superOver: return "Time's up!"
        case .testMatch: return inningsEnd == .declared ? "Innings declared!" : "All out!"
        case .livePulse: return "Challenge complete"
        }
    }

    /// The next Career level, if this match unlocked one.
    var nextConfig: MatchConfig? {
        guard case .finished(let result) = phase,
              config.mode == .career, result.passed,
              let level = config.level, level < CareerChapter.totalLevels else { return nil }
        return .career(level: level + 1)
    }

    // MARK: - Intents

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        phase = .loading

        do {
            let session = try await quiz.startMatch(config)
            guard !session.questions.isEmpty else {
                phase = .failed("No questions are available for this match yet. Please try again later.")
                return
            }
            self.session = session
        } catch {
            phase = .failed(AppError.message(for: error))
            return
        }

        for step in stride(from: countdownSteps, to: 0, by: -1) {
            phase = .countdown(step)
            try? await Task.sleep(for: .milliseconds(700))
            if Task.isCancelled { return }
        }

        if let limit = rules.matchTimeLimit {
            matchDeadline = .now + .seconds(limit)
            matchTimeRemaining = Double(limit)
        }
        present(at: 0)
        startClock()
    }

    func retry() async {
        hasStarted = false
        await start()
    }

    func select(_ index: Int) {
        guard phase == .playing,
              let question = currentQuestion,
              question.options.indices.contains(index),
              !eliminatedOptions.contains(index) else { return }
        resolveBall(selected: index)
    }

    func use(_ lifeline: LifelineType) {
        guard canUse(lifeline), let question = currentQuestion else { return }
        inventory[lifeline] -= 1
        lifelinesUsed += 1
        lifelinesThisBall.insert(lifeline)
        haptics?.selection()

        switch lifeline {
        case .fiftyFifty:
            let wrong = question.options.indices.filter { $0 != question.correctIndex }
            eliminatedOptions = Set(wrong.shuffled().prefix(question.options.count - 2))
        case .dugoutPoll:
            dugoutPoll = DugoutPoll.percentages(for: question)
        case .freeHit:
            isFreeHitActive = true
        case .superSub:
            let seconds = secondsLeftOnBall()
            let evaluation = scorer.record(selectedIndex: nil, question: question,
                                           secondsRemaining: seconds, lifelines: lifelinesThisBall)
            balls.append(BallRecord(questionId: question.id, selectedIndex: nil,
                                    secondsRemaining: seconds, lifelines: lifelinesThisBall.sorted()))
            ballLog.append(evaluation.outcome)
            present(at: cursor + 1)
        }
    }

    func nextBall() {
        guard phase == .revealing else { return }
        advanceTask?.cancel()
        if let end = checkInningsEnd() {
            endInnings(end)
        } else {
            present(at: cursor + 1)
        }
    }

    func submit() async {
        guard let session else { return }
        phase = .submitting
        do {
            let result = try await quiz.submitMatch(MatchSubmission(sessionId: session.id, balls: balls))
            phase = .finished(result)
            haptics?.matchEnded(passed: result.passed)
        } catch {
            phase = .submitFailed(AppError.message(for: error))
        }
    }

    /// Stops all timers, e.g. when the screen goes away.
    func stop() {
        clockTask?.cancel()
        advanceTask?.cancel()
    }

    // MARK: - Engine

    private func present(at index: Int) {
        guard let session, session.questions.indices.contains(index) else {
            endInnings(.declared)
            return
        }
        cursor = index
        // Shuffle the options so the answer's position in the bank never gives it away.
        let question = session.questions[index]
        optionOrder = Array(question.options.indices).shuffled()
        currentQuestion = question.reordered(optionOrder)
        selectedIndex = nil
        eliminatedOptions = []
        dugoutPoll = nil
        isFreeHitActive = false
        lifelinesThisBall = []
        lastEvaluation = nil
        ballDeadline = .now + .seconds(rules.ballTimeLimit)
        ballTimeRemaining = Double(rules.ballTimeLimit)
        phase = .playing
    }

    private func resolveBall(selected: Int?) {
        guard let question = currentQuestion else { return }
        let seconds = selected == nil ? 0 : secondsLeftOnBall()
        selectedIndex = selected

        let evaluation = scorer.record(selectedIndex: selected, question: question,
                                       secondsRemaining: seconds, lifelines: lifelinesThisBall)
        balls.append(BallRecord(questionId: question.id, selectedIndex: selected.map(originalIndex),
                                secondsRemaining: seconds, lifelines: lifelinesThisBall.sorted()))
        lastEvaluation = evaluation
        ballLog.append(evaluation.outcome)
        haptics?.play(evaluation.outcome)
        sounds?.play(evaluation.outcome)
        phase = .revealing

        // Super Over keeps the tempo up: auto-advance. Other modes wait for "Next ball"
        // so the player can read the explanation.
        if isSuperOver {
            advanceTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(650))
                guard !Task.isCancelled else { return }
                self?.nextBall()
            }
        }
    }

    private func checkInningsEnd() -> InningsEnd? {
        if scorer.isAllOut { return .allOut }
        if scorer.hasReachedBallLimit { return .overComplete }
        if let matchDeadline, matchDeadline <= .now { return .timeUp }
        if cursor + 1 >= (session?.questions.count ?? 0) { return .declared }
        return nil
    }

    private func endInnings(_ reason: InningsEnd) {
        guard inningsEnd == nil else { return }
        inningsEnd = reason
        stop()
        Task { await submit() }
    }

    /// Maps a displayed option index back to the question bank's index (what the settlement scores).
    private func originalIndex(_ displayIndex: Int) -> Int {
        optionOrder.indices.contains(displayIndex) ? optionOrder[displayIndex] : displayIndex
    }

    private func secondsLeftOnBall() -> Int {
        Int(max(0, (ballDeadline - .now).inSeconds).rounded(.down))
    }

    private func startClock() {
        clockTask?.cancel()
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self else { return }
                self.tick()
            }
        }
    }

    private func tick() {
        let now = ContinuousClock.now
        if let matchDeadline {
            let remaining = max(0, (matchDeadline - now).inSeconds)
            matchTimeRemaining = remaining
            if remaining <= 0 {
                if phase == .playing || phase == .revealing { endInnings(.timeUp) }
                return
            }
        }
        guard phase == .playing else { return }
        ballTimeRemaining = max(0, (ballDeadline - now).inSeconds)
        if ballTimeRemaining <= 0 {
            resolveBall(selected: nil)
        }
    }
}

extension Duration {
    var inSeconds: Double {
        let parts = components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}
