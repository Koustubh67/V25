import Foundation
import Observation

/// Personal bests for the cricket game, kept on this device.
struct GameRecords: Codable, Equatable, Sendable {
    var played = 0
    var won = 0
    var sixes = 0
    var fours = 0
    var currentStreak = 0
    var bestStreak = 0
    /// Best score in one of the player's batting innings.
    var highestScore = 0
    /// Wickets taken while bowling, all games.
    var wickets = 0

    init() {}

    /// Lenient: records saved by older builds (before bowling) still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        played = try c.decodeIfPresent(Int.self, forKey: .played) ?? 0
        won = try c.decodeIfPresent(Int.self, forKey: .won) ?? 0
        sixes = try c.decodeIfPresent(Int.self, forKey: .sixes) ?? 0
        fours = try c.decodeIfPresent(Int.self, forKey: .fours) ?? 0
        currentStreak = try c.decodeIfPresent(Int.self, forKey: .currentStreak) ?? 0
        bestStreak = try c.decodeIfPresent(Int.self, forKey: .bestStreak) ?? 0
        highestScore = try c.decodeIfPresent(Int.self, forKey: .highestScore) ?? 0
        wickets = try c.decodeIfPresent(Int.self, forKey: .wickets) ?? 0
    }
}

@MainActor
@Observable
final class GameRecordStore {
    static let storageKey = "game.records.v1"

    private(set) var records: GameRecords
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode(GameRecords.self, from: data) {
            records = saved
        } else {
            records = GameRecords()
        }
    }

    /// Adds a finished game. Returns true when the player's batting set a new highest score.
    @discardableResult
    func add(_ match: MatchGameState) -> Bool {
        guard let result = match.result else { return false }
        var updated = records
        updated.played += 1
        if let batting = match.userBatting {
            updated.sixes += batting.sixes
            updated.fours += batting.fours
        }
        if let bowling = match.userBowling {
            updated.wickets += bowling.wickets
        }
        if result.outcome == .won {
            updated.won += 1
            updated.currentStreak += 1
            updated.bestStreak = max(updated.bestStreak, updated.currentStreak)
        } else {
            updated.currentStreak = 0
        }
        let runs = match.userBatting?.runs ?? 0
        let isBest = runs > updated.highestScore
        updated.highestScore = max(updated.highestScore, runs)
        records = updated
        if let data = try? JSONEncoder().encode(updated) {
            defaults.set(data, forKey: Self.storageKey)
        }
        return isBest
    }

    func reset() {
        records = GameRecords()
        defaults.removeObject(forKey: Self.storageKey)
    }
}

/// What the pitch is doing right now. The view draws from this and the timestamps in it.
enum PlayPhase: Equatable {
    /// Between balls.
    case waiting
    /// The player is about to bowl: the accuracy meter is running.
    case aiming(start: Date)
    /// The bowler is running in.
    case runUp(start: Date)
    /// The ball is on its way.
    case inFlight(release: Date)
    /// The ball has been played; `contact` is when the bat met it (or when it reached the stumps).
    case result(BallEvent, release: Date, contact: Date)
}

/// Runs one game: the toss, both innings (the player bats in one and bowls in the other), the innings break and the
/// result. A live-match chase skips the toss and is a single batting innings. Game logic lives in `BattingEngine`,
/// `BowlingEngine` and `MatchGameState`; this class only keeps time.
@MainActor
@Observable
final class CricketGameViewModel {
    enum Stage: Equatable {
        case toss
        case playing
        case inningsBreak
        case finished
    }

    enum TossStep: Equatable {
        case call
        case flipping
        /// The coin has landed (`toss` is set unless the player won and still has to choose).
        case landed
    }

    /// A short message over the pitch ("Too early — wait for the ball!").
    struct Notice: Equatable {
        let text: String
        let at: Date
        var isWarning = true
    }

    nonisolated static let runUpDuration = 1.0
    static let resultDuration = 2.0
    static let betweenBalls = 0.5
    /// Before every ball the player faces: the bowler waits, the ball's line is marked, the player slides into line.
    /// With the result banner, balls the player faces are `resultDuration + getSetDuration` apart.
    static let getSetDuration = 4.0
    static let endOfOverPause = 1.1
    static let coinFlipDuration = 1.3
    static let noticeDuration = 1.3

    let setup: GameSetup
    private(set) var stage: Stage
    private(set) var match: MatchGameState?
    private(set) var tossStep: TossStep = .call
    private(set) var tossCall: TossCall?
    private(set) var tossLanded: TossCall?
    /// Set once the toss is decided (the computer's choice, or the player's after `elect`).
    private(set) var toss: TossOutcome?
    private(set) var phase: PlayPhase = .waiting
    private(set) var delivery: Delivery?
    /// When the batter (player or computer) swung at the current ball — drives the bat animation.
    private(set) var swingAt: Date?
    private(set) var swingShot: ShotType?
    /// The current innings' deliveries, newest first.
    private(set) var commentary: [BallEvent] = []
    private(set) var notice: Notice?
    /// The player's last delivery as it came out (bowling innings).
    private(set) var lastBowled: BowledBall?
    private(set) var isNewHighScore = false
    private(set) var isOverBreak = false
    /// Where the player's batter stands across the crease (pitch half-widths from guard, + = off side). Back to guard
    /// at the start of every ball; set during "get set", locked once the bowler runs in.
    private(set) var stance = 0.0
    /// While the player is getting set for the next ball: when the bowler starts his run-up.
    private(set) var getSetUntil: Date?
    /// The player's bowling plan; kept from ball to ball.
    var plan: BowlingPlan = .yorker
    var line: DeliveryLine = .stumps

    @ObservationIgnored private var batting: BattingEngine
    @ObservationIgnored private var bowling: BowlingEngine
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var pendingAccuracy: Double?
    @ObservationIgnored private var lockedUntil: Date?
    @ObservationIgnored private let haptics: HapticManager?
    @ObservationIgnored private let sounds: SoundManager?
    @ObservationIgnored private let records: GameRecordStore?
    @ObservationIgnored private let clock: () -> Date

    init(
        setup: GameSetup,
        haptics: HapticManager? = nil,
        sounds: SoundManager? = nil,
        records: GameRecordStore? = nil,
        clock: @escaping () -> Date = Date.init
    ) {
        self.setup = setup
        self.batting = BattingEngine(difficulty: setup.difficulty, seed: setup.seed)
        self.bowling = BowlingEngine(difficulty: setup.difficulty, seed: setup.seed)
        self.haptics = haptics
        self.sounds = sounds
        self.records = records
        self.clock = clock
        if setup.isMatch {
            stage = .toss
        } else {
            stage = .playing
            match = MatchGameState(chase: setup)
        }
    }

    // MARK: - State for the view

    var innings: InningsState? { match?.current }
    /// True when the player is batting (or before the toss).
    var userIsBatting: Bool { innings?.userIsBatting ?? true }
    var isFinished: Bool { stage == .finished }
    var result: GameResult? { match?.result }
    var userWonToss: Bool { tossCall != nil && tossCall == tossLanded }

    /// The batting and bowling sides on the pitch right now.
    var battingSide: CricketNation { innings?.batting ?? setup.team }
    var bowlingSide: CricketNation { innings?.bowling ?? setup.opponent }

    /// True while a swing would count.
    var canSwing: Bool {
        guard stage == .playing, userIsBatting, swingAt == nil, case .inFlight = phase else { return false }
        return true
    }

    /// True while the player can let the ball go (bowling innings, meter running).
    var canBowl: Bool {
        guard stage == .playing, !userIsBatting, pendingAccuracy == nil, case .aiming = phase else { return false }
        return true
    }

    /// The shot buttons are live from the run-up on, so an early press gets told it's early instead of vanishing.
    var shotButtonsActive: Bool {
        guard stage == .playing, userIsBatting, swingAt == nil else { return false }
        switch phase {
        case .runUp, .inFlight: return true
        default: return false
        }
    }

    /// Accuracy-meter position 0…1 (0.5 = centre) while aiming.
    func meterPosition(at date: Date) -> Double? {
        guard case .aiming(let start) = phase else { return nil }
        return BowlingEngine.meterPosition(elapsed: date.timeIntervalSince(start), difficulty: setup.difficulty)
    }

    func isNoticeVisible(at date: Date) -> Bool {
        guard let notice else { return false }
        return date.timeIntervalSince(notice.at) < Self.noticeDuration
    }

    /// How well the batter is lined up with the coming ball: the timing-window scale, nil when out of reach. The line
    /// is known from "get set" on (it's marked on the crease). 1 in the bowling innings.
    var lineUp: Double? {
        guard userIsBatting, let delivery else { return 1 }
        return BattingEngine.lineUpScale(gap: delivery.arrivalLateral - stance)
    }

    /// The big moment on show (six, four, wicket), while its result is on screen.
    var celebration: Celebration? {
        guard case .result(let event, _, _) = phase, let innings else { return nil }
        return Celebration(event: event, innings: innings)
    }

    /// The player can slide the batter: during "get set" only, so a swipe while the ball is coming is always a shot.
    var canMoveBatter: Bool { stage == .playing && userIsBatting && getSetUntil != nil }

    /// The ball's line is marked on the crease from "get set" until it reaches the batter.
    var showsLineMarker: Bool {
        guard stage == .playing, userIsBatting, delivery != nil else { return false }
        if getSetUntil != nil { return true }
        switch phase {
        case .runUp, .inFlight: return true
        default: return false
        }
    }

    /// Whole seconds left to get set (4, 3, 2, 1), nil when not getting set.
    func getSetCountdown(at date: Date) -> Int? {
        guard let getSetUntil else { return nil }
        return max(1, Int(ceil(getSetUntil.timeIntervalSince(date))))
    }

    /// The sweet spot for the batting timing meter, in seconds either side of the ball's arrival. Grows when the
    /// batter is in line, vanishes when they can't reach the ball.
    var timingWindows: (perfect: Double, good: Double, edge: Double) {
        let scale = setup.difficulty.windowScale * (lineUp ?? 0)
        return (BattingEngine.perfectWindow * scale, BattingEngine.goodWindow * scale, BattingEngine.edgeWindow * scale)
    }

    /// How far past the ball's arrival the timing meter runs (fixed, so the meter doesn't rescale as the batter moves).
    var timingMeterTail: Double { batting.userLateLimit }

    /// Moves the batter across the crease (`by` in pitch half-widths, + = off side). Only while getting set.
    func moveBatter(by delta: Double) {
        guard canMoveBatter else { return }
        stance = min(max(stance + delta, -BattingEngine.stanceLimit), BattingEngine.stanceLimit)
    }

    /// Presses earlier than this before the ball arrives are "too early" and don't use up the shot.
    var earliestSwing: Double { max(0.38, batting.lateLimit * 2.2) }

    // MARK: - Toss

    func callToss(_ call: TossCall) {
        guard stage == .toss, tossStep == .call else { return }
        let landed = bowling.coin()
        let computerBats = bowling.computerBatsFirst()
        tossCall = call
        tossStep = .flipping
        haptics?.selection()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.coinFlipDuration))
            guard let self, self.stage == .toss else { return }
            self.tossLanded = landed
            self.tossStep = .landed
            if call != landed {
                self.toss = TossOutcome(call: call, landed: landed, winnerBats: computerBats)
            }
            self.haptics?.play(call == landed ? .four : .dot)
        }
    }

    /// The player won the toss: bat or bowl first. Starts the match.
    func elect(bat: Bool) {
        guard stage == .toss, tossStep == .landed, userWonToss, let call = tossCall, let landed = tossLanded else { return }
        toss = TossOutcome(call: call, landed: landed, winnerBats: bat)
        beginMatch()
    }

    /// After the toss is decided: first ball.
    func beginMatch() {
        guard stage == .toss, let toss else { return }
        match = MatchGameState(setup: setup, toss: toss)
        stage = .playing
        start()
    }

    func startSecondInnings() {
        guard stage == .inningsBreak, match?.isInningsBreak == true else { return }
        match?.startSecondInnings()
        commentary = []
        delivery = nil
        swingAt = nil
        lastBowled = nil
        stance = 0
        phase = .waiting
        stage = .playing
        start()
    }

    // MARK: - Loop control

    func start() {
        // The crowd is there from the toss to the result card.
        sounds?.startCrowd()
        #if DEBUG
        if stage == .toss, tossStep == .call, AppConfig.autoBat { autoToss() }
        #endif
        guard stage == .playing, loop == nil, let match, !match.isFinished, !match.isInningsBreak else { return }
        loop = Task { [weak self] in
            await self?.run()
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        pendingAccuracy = nil
        sounds?.stopCrowd()
    }

    #if DEBUG
    /// `-autoBat`: calls the toss and picks to bowl first, so both innings can be watched hands-free.
    private func autoToss() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.callToss(.heads)
            try? await Task.sleep(for: .seconds(Self.coinFlipDuration + 1.2))
            guard let self, self.stage == .toss else { return }
            if self.userWonToss { self.elect(bat: false) } else { self.beginMatch() }
        }
    }
    #endif

    // MARK: - Player input

    /// The player plays a shot. Called on touch-down so timing is as accurate as possible.
    func swing(_ shot: ShotType) {
        guard stage == .playing, userIsBatting else { return }
        let now = clock()
        if let lockedUntil, now < lockedUntil { return }
        switch phase {
        case .inFlight(let release):
            guard swingAt == nil, let delivery else { return }
            let arrival = release.addingTimeInterval(delivery.travelTime)
            if now < arrival.addingTimeInterval(-earliestSwing) {
                warn("Too early — wait for the ball!", lock: 0.3)
                return
            }
            swingAt = now
            swingShot = shot
            haptics?.selection()
            // A wide out of reach is the bowler's fault: it gets called, no telling-off needed.
            if lineUp == nil, !delivery.isWide {
                notice = Notice(text: "Out of reach — get in line before the bowler runs in", at: now)
            }
        case .runUp, .waiting, .aiming:
            warn("Wait for the bowler to let it go", lock: 0.25)
        case .result:
            break
        }
    }

    /// The player lets the ball go at the meter's current position.
    func bowl() {
        guard canBowl, let position = meterPosition(at: clock()) else { return }
        pendingAccuracy = BowlingEngine.accuracy(position: position)
        haptics?.selection()
    }

    private func warn(_ text: String, lock: Double) {
        let now = clock()
        notice = Notice(text: text, at: now)
        lockedUntil = now.addingTimeInterval(lock)
        haptics?.play(.dot)
    }

    // MARK: - Game loop

    private func run() async {
        while !Task.isCancelled, stage == .playing, let innings = match?.current, !innings.isComplete {
            if innings.userIsBatting {
                let next = await getSet(innings)
                guard !Task.isCancelled else { return }
                await batBall(innings, next)
            } else {
                await bowlBall(innings)
            }
            guard !Task.isCancelled else { return }
            // The player's next ball starts with "get set" (it has the over break in it); bowling has a short breather.
            if let current = match?.current, !current.isComplete, !current.userIsBatting {
                let endOfOver = current.isEndOfOver
                isOverBreak = endOfOver
                phase = .waiting
                await pause(endOfOver ? Self.endOfOverPause : Self.betweenBalls)
                isOverBreak = false
            }
        }
        guard !Task.isCancelled else { return }
        loop = nil
        endOfInnings()
    }

    /// Before each ball the player faces: back to guard, the ball's line is marked, and the bowler waits at his mark
    /// while the player slides into line. Returns the ball he's about to bowl.
    private func getSet(_ innings: InningsState) async -> Delivery {
        let next = batting.nextDelivery(ballIndex: innings.legalBalls, totalBalls: innings.maxBalls)
        delivery = next
        swingAt = nil
        swingShot = nil
        lastBowled = nil
        stance = 0
        phase = .waiting
        isOverBreak = innings.isEndOfOver
        getSetUntil = clock().addingTimeInterval(Self.getSetDuration)
        await pause(Self.getSetDuration)
        getSetUntil = nil
        isOverBreak = false
        return next
    }

    /// The player bats: the computer bowls, the player swings.
    private func batBall(_ innings: InningsState, _ next: Delivery) async {
        phase = .runUp(start: clock())
        await pause(Self.runUpDuration)
        guard !Task.isCancelled else { return }

        let release = clock()
        phase = .inFlight(release: release)
        let arrival = release.addingTimeInterval(next.travelTime)
        // Long enough for a lined-up batter's late window; `resolve` decides whether a late swing still connects.
        let deadline = arrival.addingTimeInterval(batting.userLateLimit)

        #if DEBUG
        let autoSwing = AppConfig.autoBat ? arrival.addingTimeInterval(Double.random(in: -0.12...0.08)) : nil
        #endif
        while swingAt == nil, clock() < deadline, !Task.isCancelled {
            #if DEBUG
            if let autoSwing, clock() >= autoSwing { swing(Bool.random() ? .loft : .drive) }
            #endif
            try? await Task.sleep(for: .milliseconds(8))
        }
        guard !Task.isCancelled else { return }

        let shot = swingAt.map { (shot: swingShot ?? .drive, offset: $0.timeIntervalSince(arrival)) }
        // The batter can't move after swinging, so `stance` is where they stood for the shot.
        let event = batting.resolve(next, swing: shot, stance: stance, id: innings.nextDeliveryID, ball: innings.nextBall,
                                    bowlingTeam: innings.bowling.short)
        await play(event, release: release, arrival: arrival)
    }

    /// The player bowls: plan + release on the meter, the computer bats.
    private func bowlBall(_ innings: InningsState) async {
        delivery = nil
        swingAt = nil
        swingShot = nil
        pendingAccuracy = nil
        phase = .aiming(start: clock())

        #if DEBUG
        let autoBowl = AppConfig.autoBat
        #endif
        while pendingAccuracy == nil, !Task.isCancelled {
            #if DEBUG
            if autoBowl, let position = meterPosition(at: clock()), abs(position - 0.5) < 0.12 { bowl() }
            #endif
            try? await Task.sleep(for: .milliseconds(8))
        }
        guard !Task.isCancelled, let accuracy = pendingAccuracy else { return }

        let bowled = bowling.bowl(plan, line: line, accuracy: accuracy)
        lastBowled = bowled
        delivery = bowled.delivery
        notice = Notice(text: "\(bowled.quality.label) · \(bowled.callout)", at: clock(),
                        isWarning: bowled.quality == .loose || bowled.quality == .poor)

        phase = .runUp(start: clock())
        await pause(Self.runUpDuration)
        guard !Task.isCancelled else { return }

        let release = clock()
        phase = .inFlight(release: release)
        let arrival = release.addingTimeInterval(bowled.delivery.travelTime)

        let event: BallEvent
        if bowled.isWide {
            await pause(bowled.delivery.travelTime)
            event = batting.wide(bowled.delivery, id: innings.nextDeliveryID, ball: innings.nextBall,
                                 bowlingTeam: innings.bowling.short)
        } else {
            let shot = bowling.batterSwing(at: bowled, aggression: BowlingEngine.aggression(innings: innings), windows: batting)
            let swingTime = shot.map { arrival.addingTimeInterval($0.offset) } ?? arrival
            let wait = swingTime.timeIntervalSince(clock())
            if wait > 0 { await pause(wait) }
            guard !Task.isCancelled else { return }
            if let shot {
                swingAt = swingTime
                swingShot = shot.shot
            }
            event = batting.resolve(bowled.delivery, swing: shot, id: innings.nextDeliveryID, ball: innings.nextBall,
                                    bowlingTeam: innings.bowling.short)
        }
        await play(event, release: release, arrival: arrival)
    }

    /// Waits for contact, records the ball and shows the result.
    private func play(_ event: BallEvent, release: Date, arrival: Date) async {
        // Clean contact happens when the bat swings; misses, leaves and wides play out when the ball arrives.
        let madeContact = event.timing != .missed && event.timing != .left
        let contact = madeContact ? (swingAt ?? arrival) : arrival
        let wait = contact.timeIntervalSince(clock())
        if wait > 0 { await pause(wait) }
        guard !Task.isCancelled else { return }

        match?.record(event)
        commentary.insert(event, at: 0)
        phase = .result(event, release: release, contact: contact)
        let moment = celebration
        feedback(for: event, celebration: moment)
        // Big moments (fire, confetti, the duck) stay on screen a little longer.
        await pause(moment?.duration ?? Self.resultDuration)
    }

    private func endOfInnings() {
        guard let match else { return }
        phase = .waiting
        if match.isInningsBreak {
            stage = .inningsBreak
            haptics?.selection()
            #if DEBUG
            if AppConfig.autoBat {
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(2.5))
                    self?.startSecondInnings()
                }
            }
            #endif
        } else if match.isFinished {
            finish()
        }
    }

    private func finish() {
        stage = .finished
        phase = .waiting
        guard let match else { return }
        isNewHighScore = records?.add(match) ?? false
        haptics?.matchEnded(passed: match.result?.outcome == .won)
    }

    private func feedback(for event: BallEvent, celebration: Celebration?) {
        let outcome: BallOutcome
        switch event.result {
        case .six: outcome = .six
        case .four: outcome = .four
        case .bowled, .lbw, .caught: outcome = .wicket
        default: outcome = .dot
        }
        haptics?.play(outcome)
        sounds?.playBall(event, celebration: celebration)
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    // MARK: - Sharing

    var shareText: String {
        guard let match, let result = match.result else { return "Lofomatix 🏏" }
        let lines = match.innings.map { "\($0.batting.flag) \($0.batting.short) \($0.scoreText) (\($0.oversText))" }
        return "\(setup.title): \(result.summary). \(lines.joined(separator: " · ")) — played in Lofomatix 🏏"
    }
}

private extension InningsState {
    /// The ball just played finished an over.
    var isEndOfOver: Bool { legalBalls % 6 == 0 && events.last?.isLegal == true }
}
