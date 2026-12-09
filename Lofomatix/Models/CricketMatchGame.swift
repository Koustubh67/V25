import Foundation

// A whole game: toss → first innings → innings break → second innings (chasing the real target) → result.
// The player bats in one innings and bowls in the other. Pure and seeded; the view model drives the clock.

// MARK: - Innings

struct InningsState: Equatable, Sendable {
    /// 1 or 2.
    let number: Int
    let batting: CricketNation
    let bowling: CricketNation
    /// True when the player is the batting side.
    let userIsBatting: Bool
    let maxBalls: Int
    let maxWickets: Int
    /// Runs needed to win (second innings and live chases only).
    let target: Int?

    private(set) var runs = 0
    private(set) var wickets = 0
    private(set) var legalBalls = 0
    private(set) var extras = 0
    private(set) var events: [BallEvent] = []

    init(number: Int, batting: CricketNation, bowling: CricketNation, userIsBatting: Bool,
         maxBalls: Int, maxWickets: Int, target: Int?) {
        self.number = number
        self.batting = batting
        self.bowling = bowling
        self.userIsBatting = userIsBatting
        self.maxBalls = maxBalls
        self.maxWickets = maxWickets
        self.target = target
    }

    var ballsLeft: Int { max(0, maxBalls - legalBalls) }
    var wicketsLeft: Int { max(0, maxWickets - wickets) }
    var runsNeeded: Int? { target.map { max(0, $0 - runs) } }
    var targetReached: Bool { target.map { runs >= $0 } ?? false }

    var isComplete: Bool {
        targetReached || wickets >= maxWickets || legalBalls >= maxBalls
    }

    /// The number the next legal ball will carry (1-based).
    var nextBall: Int { legalBalls + 1 }
    /// The id the next delivery will carry (1-based, wides included).
    var nextDeliveryID: Int { events.count + 1 }

    var fours: Int { events.filter { $0.result == .four }.count }
    var sixes: Int { events.filter { $0.result == .six }.count }
    var dots: Int { events.filter { $0.isLegal && $0.result.runs == 0 && !$0.result.isWicket }.count }
    var wides: Int { events.filter { $0.result == .wide }.count }
    /// Runs off the bat (wides excluded).
    var batterRuns: Int { runs - extras }
    var ballsFaced: Int { legalBalls }

    var scoreText: String { "\(runs)/\(wickets)" }
    var oversText: String { Overs.text(balls: legalBalls) }

    var runRate: Double? { legalBalls > 0 ? Double(runs) * 6 / Double(legalBalls) : nil }

    var requiredRate: Double? {
        guard let needed = runsNeeded, ballsLeft > 0 else { return nil }
        return Double(needed) * 6 / Double(ballsLeft)
    }

    var strikeRate: Double {
        legalBalls > 0 ? Double(batterRuns) * 100 / Double(legalBalls) : 0
    }

    /// Deliveries of the over on show: the over in progress, or the one just finished until the next ball.
    var thisOver: [BallEvent] {
        guard let last = events.last else { return [] }
        let over = (last.ball - 1) / 6
        return events.filter { ($0.ball - 1) / 6 == over }
    }

    /// "Need 12 off 5" / "Won with 2 balls to spare" for chases; "18/1 after 1.0 ov" otherwise.
    var equation: String {
        if let needed = runsNeeded {
            if targetReached { return "\(batting.short) got there with \(ballsLeft) ball\(ballsLeft == 1 ? "" : "s") to spare" }
            if isComplete { return needed == 1 ? "Scores level" : "Fell \(needed - 1) short" }
            return "Need \(needed) off \(ballsLeft) ball\(ballsLeft == 1 ? "" : "s")"
        }
        return "\(scoreText) after \(oversText) ov"
    }

    mutating func record(_ event: BallEvent) {
        guard !isComplete else { return }
        events.append(event)
        runs += event.result.runs
        if event.result == .wide { extras += 1 }
        if event.isLegal { legalBalls += 1 }
        if event.result.isWicket { wickets += 1 }
    }
}

// MARK: - Toss

enum TossCall: String, CaseIterable, Sendable, Identifiable {
    case heads, tails

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct TossOutcome: Equatable, Sendable {
    let call: TossCall
    let landed: TossCall
    /// True when the side that won the toss chose to bat first.
    let winnerBats: Bool

    var userWon: Bool { call == landed }
    var userBatsFirst: Bool { userWon == winnerBats }

    func text(user: CricketNation, opponent: CricketNation) -> String {
        let winner = userWon ? user : opponent
        return "\(winner.name) won the toss and chose to \(winnerBats ? "bat" : "bowl")"
    }
}

// MARK: - Match

struct GameResult: Equatable, Sendable {
    enum Outcome: Equatable, Sendable { case won, lost, tied }

    /// From the player's side.
    let outcome: Outcome
    let winner: CricketNation?
    /// "India won by 2 wickets (3 balls left)" / "Pakistan won by 5 runs" / "Match tied".
    let summary: String
}

struct MatchGameState: Equatable, Sendable {
    let setup: GameSetup
    let toss: TossOutcome?
    let userBatsFirst: Bool
    private(set) var innings: [InningsState]

    /// A full match, after the toss.
    init(setup: GameSetup, toss: TossOutcome) {
        self.setup = setup
        self.toss = toss
        self.userBatsFirst = toss.userBatsFirst
        let batting = toss.userBatsFirst ? setup.team : setup.opponent
        let bowling = toss.userBatsFirst ? setup.opponent : setup.team
        innings = [InningsState(number: 1, batting: batting, bowling: bowling, userIsBatting: toss.userBatsFirst,
                                maxBalls: setup.balls, maxWickets: setup.wickets, target: nil)]
    }

    /// A live-match chase: the player bats once, chasing `setup.chaseTarget`.
    init(chase setup: GameSetup) {
        self.setup = setup
        self.toss = nil
        self.userBatsFirst = false
        innings = [InningsState(number: 2, batting: setup.team, bowling: setup.opponent, userIsBatting: true,
                                maxBalls: setup.balls, maxWickets: setup.wickets, target: setup.chaseTarget ?? 1)]
    }

    var current: InningsState { innings[innings.count - 1] }
    var first: InningsState { innings[0] }
    var second: InningsState? { setup.isMatch && innings.count > 1 ? innings[1] : nil }

    /// The player's batting / bowling innings (when played).
    var userBatting: InningsState? { innings.first { $0.userIsBatting } }
    var userBowling: InningsState? { innings.first { !$0.userIsBatting } }

    /// First innings over; the chase hasn't started.
    var isInningsBreak: Bool { setup.isMatch && innings.count == 1 && first.isComplete }
    var isFinished: Bool { current.isComplete && !isInningsBreak }

    /// The target the second innings will chase.
    var target: Int? { current.target ?? (first.isComplete ? first.runs + 1 : nil) }

    mutating func record(_ event: BallEvent) {
        guard !isFinished, !isInningsBreak else { return }
        innings[innings.count - 1].record(event)
    }

    mutating func startSecondInnings() {
        guard isInningsBreak else { return }
        let first = innings[0]
        innings.append(InningsState(number: 2, batting: first.bowling, bowling: first.batting, userIsBatting: !first.userIsBatting,
                                    maxBalls: setup.balls, maxWickets: setup.wickets, target: first.runs + 1))
    }

    var result: GameResult? {
        guard isFinished else { return nil }
        let chase = current
        guard let target = chase.target else { return nil }
        let user = setup.team
        if chase.runs >= target {
            let margin = chase.maxWickets - chase.wickets
            let balls = chase.ballsLeft > 0 ? " (\(chase.ballsLeft) ball\(chase.ballsLeft == 1 ? "" : "s") left)" : " (off the last ball)"
            return GameResult(
                outcome: chase.batting == user ? .won : .lost,
                winner: chase.batting,
                summary: "\(chase.batting.name) won by \(margin) wicket\(margin == 1 ? "" : "s")\(balls)"
            )
        }
        if chase.runs == target - 1 {
            return GameResult(outcome: .tied, winner: nil, summary: "Match tied — \(chase.runs) apiece")
        }
        let margin = target - 1 - chase.runs
        return GameResult(
            outcome: chase.bowling == user ? .won : .lost,
            winner: chase.bowling,
            summary: "\(chase.bowling.name) won by \(margin) run\(margin == 1 ? "" : "s")"
        )
    }
}

// MARK: - Bowling (the player bowls, the computer bats)

/// What the player asks for.
enum BowlingPlan: String, CaseIterable, Sendable, Identifiable {
    case yorker, goodLength, bouncer, slower

    var id: String { rawValue }

    var title: String {
        switch self {
        case .yorker: "Yorker"
        case .goodLength: "Length"
        case .bouncer: "Bouncer"
        case .slower: "Slower"
        }
    }

    var hint: String {
        switch self {
        case .yorker: "At the toes. Hard to hit when the release is clean."
        case .goodLength: "Safe and tight. Finds edges outside off."
        case .bouncer: "Rushes the batter. A wayward one sails over for a wide."
        case .slower: "Fools the big swing. A loose one sits up."
        }
    }
}

/// How well the release was timed on the accuracy meter.
enum ReleaseQuality: String, Sendable {
    case perfect, good, loose, poor

    /// `accuracy` 1 = dead centre of the meter, 0 = the edge.
    init(accuracy: Double) {
        switch accuracy {
        case 0.82...: self = .perfect
        case 0.55..<0.82: self = .good
        case 0.28..<0.55: self = .loose
        default: self = .poor
        }
    }

    var label: String {
        switch self {
        case .perfect: "PERFECT RELEASE"
        case .good: "GOOD RELEASE"
        case .loose: "LOOSE"
        case .poor: "WAYWARD"
        }
    }
}

/// The ball that actually comes out, and how hard it is to score off (0 = a gift, 1 = unplayable).
struct BowledBall: Equatable, Sendable {
    var delivery: Delivery
    var isWide: Bool
    var quality: ReleaseQuality
    var difficulty: Double
    /// What the commentators call it, e.g. "Perfect yorker" / "Full toss" (the plan went wrong).
    var callout: String
}

/// Turns the player's plan + release into a delivery, and plays the computer batter's shot.
struct BowlingEngine: Sendable {
    let difficulty: GameDifficulty
    private var rng: SeededGenerator

    init(difficulty: GameDifficulty, seed: UInt64) {
        self.difficulty = difficulty
        rng = SeededGenerator(seed: seed ^ 0x9E37_79B9_7F4A_7C15)
    }

    /// How good the computer batter is (higher difficulty = better batter).
    var batterSkill: Double {
        switch difficulty {
        case .easy: 0.36
        case .pro: 0.5
        case .legend: 0.62
        }
    }

    /// Seconds for the accuracy meter to sweep there and back.
    static func meterPeriod(_ difficulty: GameDifficulty) -> Double {
        switch difficulty {
        case .easy: 1.6
        case .pro: 1.25
        case .legend: 0.95
        }
    }

    /// Meter position 0…1 (0.5 = centre) `elapsed` seconds after it started.
    static func meterPosition(elapsed: Double, difficulty: GameDifficulty) -> Double {
        let period = meterPeriod(difficulty)
        let phase = (elapsed / period).truncatingRemainder(dividingBy: 1)
        // Starts at the left edge, sweeps right, comes back.
        return phase < 0.5 ? phase * 2 : 2 - phase * 2
    }

    /// 1 at the centre of the meter, 0 at either end.
    static func accuracy(position: Double) -> Double {
        max(0, 1 - abs(position - 0.5) * 2)
    }

    /// The length each plan pitches at. The ball always comes out at this length and the chosen line.
    static func length(for plan: BowlingPlan) -> DeliveryLength {
        switch plan {
        case .yorker: .yorker
        case .goodLength, .slower: .goodLength
        case .bouncer: .bouncer
        }
    }

    /// The ball comes out at the length and line the player picked. The release only decides how hard it is to hit,
    /// and a wayward one can go wide — always on the side they aimed (a bouncer: over the head). A ball at the
    /// stumps is never a wide.
    mutating func bowl(_ plan: BowlingPlan, line: DeliveryLine, accuracy: Double) -> BowledBall {
        let quality = ReleaseQuality(accuracy: accuracy)
        let length = Self.length(for: plan)
        let slower = plan == .slower
        var difficulty: Double
        var callout: String

        func roll() -> Double { Double.random(in: 0..<1, using: &rng) }

        switch (plan, quality) {
        case (.yorker, .perfect): difficulty = 0.84; callout = "Perfect yorker"
        case (.yorker, .good): difficulty = 0.64; callout = "Yorker"
        case (.yorker, .loose): difficulty = 0.3; callout = "Yorker, not quite at the toes"
        case (.yorker, .poor): difficulty = 0.12; callout = "Wayward yorker"
        case (.goodLength, .perfect): difficulty = 0.64; callout = "Right on a length"
        case (.goodLength, .good): difficulty = 0.52; callout = "Good length"
        case (.goodLength, .loose): difficulty = 0.28; callout = "Length ball, a bit loose"
        case (.goodLength, .poor): difficulty = 0.15; callout = "Wayward length ball"
        case (.bouncer, .perfect): difficulty = 0.7; callout = "Brute of a bouncer"
        case (.bouncer, .good): difficulty = 0.52; callout = "Bouncer"
        case (.bouncer, .loose): difficulty = 0.26; callout = "Bouncer, sitting up"
        case (.bouncer, .poor): difficulty = 0.15; callout = "Wayward bouncer"
        case (.slower, .perfect): difficulty = 0.74; callout = "Cracking slower ball"
        case (.slower, .good): difficulty = 0.56; callout = "Slower ball"
        case (.slower, .loose): difficulty = 0.22; callout = "Slower one, sits up"
        case (.slower, .poor): difficulty = 0.12; callout = "Wayward slower ball"
        }

        let wideChance: Double = switch (quality, plan == .bouncer) {
        case (.poor, true): 0.5
        case (.loose, true): 0.2
        case (.poor, false): line == .stumps ? 0 : 0.3
        case (.loose, false): line == .stumps ? 0 : 0.08
        default: 0
        }
        let isWide = wideChance > 0 && roll() < wideChance
        if isWide {
            callout = plan == .bouncer ? "Over the head — wide"
                : (line == .legSide ? "Down the leg side — wide" : "Outside the tramline — wide")
        }
        switch line {
        case .stumps: difficulty += 0.03
        case .outsideOff: break
        case .legSide: difficulty -= 0.08
        }

        let speed = slower ? Int.random(in: 108...118, using: &rng)
            : (plan == .bouncer ? Int.random(in: 140...150, using: &rng) : Int.random(in: 132...147, using: &rng))
        let base = 0.85 + Double(151 - speed) * 0.0095
        let travel = (base * self.difficulty.paceScale).clamped(to: 0.62...1.4)
        let swing = Double.random(in: -1...1, using: &rng) * (length == .bouncer ? 0.15 : 0.45)
        let delivery = Delivery(length: length, line: line, speedKph: speed, travelTime: travel, swing: swing,
                                isSlowerBall: slower, isWide: isWide)
        return BowledBall(delivery: delivery, isWide: isWide, quality: quality,
                          difficulty: difficulty.clamped(to: 0.05...0.95), callout: callout)
    }

    /// How hard the computer batter goes after it: 0 (blocks) … 1 (swings at everything).
    static func aggression(innings: InningsState) -> Double {
        var value: Double
        if let needed = innings.runsNeeded, innings.ballsLeft > 0 {
            let perBall = Double(needed) / Double(innings.ballsLeft)
            value = 0.2 + (perBall - 1.0) * 0.38
        } else {
            let progress = Double(innings.legalBalls) / Double(max(1, innings.maxBalls))
            value = 0.5 + 0.25 * progress
        }
        if innings.wicketsLeft <= 1 { value *= 0.75 }
        return value.clamped(to: 0.12...0.95)
    }

    /// The computer batter's shot at `ball`: `nil` = left alone, else the shot and its timing offset in seconds
    /// (negative = early), using `batting`'s timing windows so the result reads the same as the player's shots.
    mutating func batterSwing(at ball: BowledBall, aggression: Double, windows batting: BattingEngine) -> (shot: ShotType, offset: Double)? {
        let delivery = ball.delivery
        func roll() -> Double { Double.random(in: 0..<1, using: &rng) }

        // Leaves outside off when there's no hurry.
        if delivery.line == .outsideOff, aggression < 0.45, ball.quality != .poor, roll() < 0.28 {
            return nil
        }
        let shot: ShotType = roll() < aggression ? .loft : .drive
        let margin = batterSkill - ball.difficulty
        enum Contact { case perfect, good, early, late, miss }
        let contact: Contact = rng.weighted([
            (.perfect, max(0.03, 0.1 + 0.7 * margin)),
            (.good, max(0.08, 0.32 + 0.35 * margin)),
            (.early, delivery.isSlowerBall ? 0.24 : 0.15),
            (.late, delivery.isSlowerBall ? 0.06 : 0.15),
            (.miss, max(0.03, 0.1 - 0.25 * margin)),
        ])
        let scale = batting.difficulty.windowScale
        let perfect = BattingEngine.perfectWindow * scale
        let good = BattingEngine.goodWindow * scale
        let edge = BattingEngine.edgeWindow * scale
        let offset: Double
        switch contact {
        case .perfect: offset = Double.random(in: -perfect * 0.9...perfect * 0.9, using: &rng)
        case .good: offset = (roll() < 0.5 ? -1 : 1) * Double.random(in: perfect * 1.05...good * 0.95, using: &rng)
        case .early: offset = -Double.random(in: good * 1.05...edge * 0.95, using: &rng)
        case .late: offset = Double.random(in: good * 1.05...edge * 0.95, using: &rng)
        case .miss: offset = (roll() < 0.6 ? -1 : 1) * Double.random(in: edge * 1.1...edge * 1.5, using: &rng)
        }
        return (shot, offset)
    }

    /// The computer's toss decision: usually bowl first in short games (chasing is easier to pace).
    mutating func computerBatsFirst() -> Bool {
        Double.random(in: 0..<1, using: &rng) < 0.35
    }

    mutating func coin() -> TossCall {
        Bool.random(using: &rng) ? .heads : .tails
    }
}
