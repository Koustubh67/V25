import Foundation

// The cricket game: a toss, then each side bats and bowls (or a single chase from a live match's real equation).
// When batting the player times a Drive (along the ground) or a Loft (in the air); when bowling they pick the delivery
// and time the release (Models/CricketMatchGame.swift). Everything here is pure and seeded so it can be unit-tested and
// replayed. Rendering lives in Views/Play.

// MARK: - Random numbers

// `SeededGenerator` (SplitMix64) lives in QuestionPicker.swift.

extension RandomNumberGenerator {
    /// Picks from weighted options. Weights needn't sum to 1.
    mutating func weighted<T>(_ options: [(T, Double)]) -> T {
        let total = options.reduce(0) { $0 + max(0, $1.1) }
        var roll = Double.random(in: 0..<max(total, .leastNonzeroMagnitude), using: &self)
        for (value, weight) in options where weight > 0 {
            if roll < weight { return value }
            roll -= weight
        }
        return options.last!.0
    }
}

// MARK: - Teams and setups

struct CricketNation: Hashable, Sendable, Identifiable {
    let code: String
    let name: String
    let short: String
    let flag: String

    var id: String { code }

    static let all: [CricketNation] = [
        CricketNation(code: "IN", name: "India", short: "IND", flag: "🇮🇳"),
        CricketNation(code: "PK", name: "Pakistan", short: "PAK", flag: "🇵🇰"),
        CricketNation(code: "AU", name: "Australia", short: "AUS", flag: "🇦🇺"),
        CricketNation(code: "EN", name: "England", short: "ENG", flag: "🏴󠁧󠁢󠁥󠁮󠁧󠁿"),
        CricketNation(code: "ZA", name: "South Africa", short: "SA", flag: "🇿🇦"),
        CricketNation(code: "NZ", name: "New Zealand", short: "NZ", flag: "🇳🇿"),
        CricketNation(code: "LK", name: "Sri Lanka", short: "SL", flag: "🇱🇰"),
        CricketNation(code: "BD", name: "Bangladesh", short: "BAN", flag: "🇧🇩"),
        CricketNation(code: "AF", name: "Afghanistan", short: "AFG", flag: "🇦🇫"),
        CricketNation(code: "WI", name: "West Indies", short: "WI", flag: "🌴"),
    ]

    static let india = all[0]
    static let pakistan = all[1]

    static func named(_ code: String) -> CricketNation? {
        all.first { $0.code == code }
    }

    /// Matches a live-feed team (ISO code or name) to a playable nation.
    static func matching(_ team: LiveTeam) -> CricketNation? {
        let code = team.code == "GB" ? "EN" : team.code
        return all.first { $0.code == code || $0.name.caseInsensitiveCompare(team.name) == .orderedSame }
    }

    /// The default rival: the classic India–Pakistan pairing, otherwise India.
    var rival: CricketNation {
        self == .india ? .pakistan : (self == .pakistan ? .india : .india)
    }
}

enum GameDifficulty: String, CaseIterable, Identifiable, Sendable {
    case easy, pro, legend

    var id: String { rawValue }

    var title: String {
        switch self {
        case .easy: "Easy"
        case .pro: "Pro"
        case .legend: "Legend"
        }
    }

    /// Multiplies every timing window.
    var windowScale: Double {
        switch self {
        case .easy: 1.3
        case .pro: 1.0
        case .legend: 0.8
        }
    }

    /// Multiplies how long the ball takes to arrive (lower = quicker bowling).
    var paceScale: Double {
        switch self {
        case .easy: 1.15
        case .pro: 1.0
        case .legend: 0.88
        }
    }
}

enum ChaseKind: String, Sendable, Hashable {
    case superOver, twoOvers, deathOvers, live
}

/// One game: a full mini-match (toss, both sides bat and bowl) or, for live matches, a single chase of the real target.
struct GameSetup: Hashable, Identifiable, Sendable {
    var kind: ChaseKind
    var title: String
    /// Legal balls per innings.
    var balls: Int
    /// Wickets per innings (the innings ends when they're all gone).
    var wickets: Int
    var team: CricketNation
    var opponent: CricketNation
    var difficulty: GameDifficulty
    var seed: UInt64
    /// Shown under the title, e.g. "From the live match: need 120 off 90 (scaled)".
    var note: String?
    /// Set only for a live-match chase: the player bats once, chasing this. `nil` = toss + two innings.
    var chaseTarget: Int?

    var id: String { "\(kind.rawValue)-\(seed)" }

    /// A full match (toss, then both sides bat and bowl).
    var isMatch: Bool { chaseTarget == nil }

    /// "1 over a side · 2 wickets"
    var formatLine: String {
        let overs = Double(balls) / 6
        let oversText = balls % 6 == 0 ? "\(balls / 6) over\(balls == 6 ? "" : "s")" : String(format: "%.1f overs", overs)
        return isMatch ? "\(oversText) a side · \(wickets) wickets" : "\(oversText) · \(wickets) wickets in hand"
    }

    static func superOver(team: CricketNation, opponent: CricketNation, difficulty: GameDifficulty, seed: UInt64 = .random(in: 1...UInt64.max)) -> GameSetup {
        GameSetup(kind: .superOver, title: "Super Over", balls: 6, wickets: 2,
                  team: team, opponent: opponent, difficulty: difficulty, seed: seed)
    }

    static func twoOvers(team: CricketNation, opponent: CricketNation, difficulty: GameDifficulty, seed: UInt64 = .random(in: 1...UInt64.max)) -> GameSetup {
        GameSetup(kind: .twoOvers, title: "Two-Over Thriller", balls: 12, wickets: 3,
                  team: team, opponent: opponent, difficulty: difficulty, seed: seed)
    }

    static func deathOvers(team: CricketNation, opponent: CricketNation, difficulty: GameDifficulty, seed: UInt64 = .random(in: 1...UInt64.max)) -> GameSetup {
        GameSetup(kind: .deathOvers, title: "Death Overs", balls: 18, wickets: 4,
                  team: team, opponent: opponent, difficulty: difficulty, seed: seed)
    }

    /// Recreates a live match's equation ("need 34 from 18"). Long chases are scaled down to six overs.
    static func live(_ match: LiveMatch, difficulty: GameDifficulty, seed: UInt64 = .random(in: 1...UInt64.max)) -> GameSetup? {
        guard let chase = match.playableChase, let batting = match.battingSide else { return nil }
        let maxBalls = 36
        let balls = min(chase.balls, maxBalls)
        let runs = chase.balls > maxBalls
            ? max(1, Int((Double(chase.runs) * Double(maxBalls) / Double(chase.balls)).rounded(.up)))
            : chase.runs
        let wickets = min(chase.wickets, 5)
        let team = CricketNation.matching(match.team(batting)) ?? .india
        let opponent = CricketNation.matching(match.team(batting.other)) ?? team.rival
        let note = chase.balls > maxBalls
            ? "Live: need \(chase.runs) off \(chase.balls) — scaled to \(runs) off \(balls)"
            : "Live: \(match.team(batting).short) need \(chase.runs) off \(chase.balls)"
        return GameSetup(kind: .live, title: match.title, balls: balls, wickets: wickets,
                         team: team, opponent: opponent == team ? team.rival : opponent,
                         difficulty: difficulty, seed: seed, note: note, chaseTarget: runs)
    }

    func replay() -> GameSetup {
        var copy = self
        copy.seed = .random(in: 1...UInt64.max)
        return copy
    }
}

/// The old name, kept so existing call sites read naturally.
typealias ChaseSetup = GameSetup

// MARK: - Deliveries

enum DeliveryLength: String, CaseIterable, Sendable {
    case yorker, full, goodLength, short, bouncer
    /// Doesn't bounce; arrives around waist height. A bowler's mistake.
    case fullToss

    var name: String {
        switch self {
        case .fullToss: "Full toss"
        case .yorker: "Yorker"
        case .full: "Full"
        case .goodLength: "Good length"
        case .short: "Short"
        case .bouncer: "Bouncer"
        }
    }

    /// Where the ball pitches, as a fraction of its journey (0 = release, 1 = the batter).
    var pitchPoint: Double {
        switch self {
        case .fullToss: 1.2
        case .yorker: 0.95
        case .full: 0.82
        case .goodLength: 0.68
        case .short: 0.56
        case .bouncer: 0.46
        }
    }

    /// Height the ball rises to after bouncing (stump heights).
    var bounceHeight: Double {
        switch self {
        case .fullToss: 1.3
        case .yorker: 0.08
        case .full: 0.45
        case .goodLength: 0.8
        case .short: 1.25
        case .bouncer: 1.9
        }
    }

    /// Whether the ball would go on to hit the stumps when on a straight line.
    var hitsStumps: Bool {
        self == .yorker || self == .full || self == .goodLength
    }
}

enum DeliveryLine: String, CaseIterable, Sendable {
    case legSide, stumps, outsideOff

    var name: String {
        switch self {
        case .legSide: "on the pads"
        case .stumps: "at the stumps"
        case .outsideOff: "outside off"
        }
    }

    /// Lateral position relative to the stumps (−1 leg side … +1 off side), as seen from behind the batter.
    var offset: Double {
        switch self {
        case .legSide: -0.42
        case .stumps: 0
        case .outsideOff: 0.42
        }
    }
}

struct Delivery: Equatable, Sendable {
    var length: DeliveryLength
    var line: DeliveryLine
    var speedKph: Int
    /// Seconds from release to reaching the batter.
    var travelTime: Double
    /// Late lateral movement, −1 … 1.
    var swing: Double
    var isSlowerBall: Bool
    /// Sprayed well past the return crease on its line's side (a bouncer: over the batter's head). Called wide unless
    /// the batter gets bat on it.
    var isWide = false

    var description: String {
        let pace = isSlowerBall ? "slower ball" : "\(speedKph) km/h"
        return "\(length.name), \(line.name) (\(pace))"
    }

    /// How far the late swing moves the ball sideways by the time it reaches the batter (pitch half-widths per unit).
    static let swingDrift = 0.22
    /// Where a sideways wide passes the batter (pitch half-widths from the stumps): outside the return crease.
    static let wideOffset = 1.05

    /// Where the ball is heading across the crease before any late swing: its line, or well wide of it on that side.
    /// A wide bouncer goes over the head, not sideways.
    var targetLateral: Double {
        guard isWide, length != .bouncer else { return line.offset }
        return line == .outsideOff ? Self.wideOffset : -Self.wideOffset
    }

    /// Where the ball reaches the batter across the crease (pitch half-widths, + = off side). The pitch draws the ball
    /// arriving here, and the batter's line-up is measured against it.
    var arrivalLateral: Double { targetLateral + swing * Self.swingDrift }
}

// MARK: - Shots and results

enum ShotType: String, Sendable {
    /// Along the ground: safer, tops out at four.
    case drive
    /// In the air: can clear the rope, can be caught.
    case loft

    /// How far (points) a finger has to travel before a swipe on the pitch counts as a shot.
    static let swipeDistance = 24.0
    /// Swipes within this many degrees of straight up the pitch drive; wider ones loft.
    static let driveCone = 30.0
    /// Swipes past this angle from straight up are heading back down the screen and play nothing. (Flat swipes loft:
    /// the batter is moved during "get set", never mid-delivery, so a swipe while the ball is coming is always a shot.)
    static let loftLimit = 100.0

    /// Degrees between a swipe and straight up the pitch: 0 = up, 90 = sideways, 180 = down (y grows downwards).
    static func degreesFromUp(dx: Double, dy: Double) -> Double {
        abs(atan2(dx, -dy)) * 180 / .pi
    }

    /// The shot a swipe plays (screen points, y grows downwards). Straight up drives; any angle, either side, lofts —
    /// the same arrows the shot buttons show. nil while the swipe is too short, or when it goes back down.
    static func forSwipe(dx: Double, dy: Double) -> ShotType? {
        guard (dx * dx + dy * dy).squareRoot() >= swipeDistance else { return nil }
        let angle = degreesFromUp(dx: dx, dy: dy)
        if angle <= driveCone { return .drive }
        if angle <= loftLimit { return .loft }
        return nil
    }
}

/// One finger on the pitch while batting. Two steps, never mixed: during "get set" the batter follows the finger
/// sideways; once the ball is coming, a swipe plays a shot. A touch held from get set into the delivery measures its
/// swipe from where get set ended. Screen points, y grows downwards.
struct BatTouch: Sendable {
    enum Action: Equatable, Sendable {
        /// Move the batter this many points sideways (+ = screen right).
        case move(Double)
        case shot(ShotType)
    }

    /// Where the swipe for a shot is measured from.
    private(set) var swipeStart: (x: Double, y: Double)
    private var last: (x: Double, y: Double)
    /// A shot has been played; the rest of this touch does nothing.
    private(set) var isDone = false

    init(x: Double, y: Double) {
        swipeStart = (x, y)
        last = (x, y)
    }

    /// `canMove`: get set (slide the batter). `canSwing`: the ball is coming (swipe to play).
    mutating func update(x: Double, y: Double, canMove: Bool, canSwing: Bool) -> Action? {
        defer { last = (x, y) }
        guard !isDone else { return nil }
        if canMove {
            swipeStart = (x, y)
            let dx = x - last.x
            return dx == 0 ? nil : .move(dx)
        }
        guard canSwing else {
            swipeStart = (x, y) // between balls: nothing counts yet
            return nil
        }
        guard let shot = ShotType.forSwipe(dx: x - swipeStart.x, dy: y - swipeStart.y) else { return nil }
        isDone = true
        return .shot(shot)
    }
}

enum ShotTiming: String, Sendable {
    case perfect, good, early, late, missed, left

    var label: String {
        switch self {
        case .perfect: "PERFECT"
        case .good: "GOOD"
        case .early: "EARLY"
        case .late: "LATE"
        case .missed: "MISSED"
        case .left: "LEFT"
        }
    }
}

enum ShotResult: Equatable, Sendable {
    case dot
    case runs(Int)
    case four
    case six
    case bowled
    case lbw
    case caught(String)
    /// One extra; the ball is bowled again.
    case wide

    var runs: Int {
        switch self {
        case .runs(let n): n
        case .four: 4
        case .six: 6
        case .wide: 1
        default: 0
        }
    }

    /// Counts as one of the over's six balls (a wide doesn't).
    var isLegal: Bool { self != .wide }

    var isWicket: Bool {
        switch self {
        case .bowled, .lbw, .caught: true
        default: false
        }
    }

    /// Scorecard symbol: "0", "1"…"6", "W", "wd".
    var symbol: String {
        if self == .wide { return "wd" }
        return isWicket ? "W" : "\(runs)"
    }

    var headline: String {
        switch self {
        case .dot: "DOT BALL"
        case .runs(let n): n == 1 ? "1 RUN" : "\(n) RUNS"
        case .four: "FOUR!"
        case .six: "SIX!"
        case .bowled: "BOWLED!"
        case .lbw: "LBW!"
        case .caught: "CAUGHT!"
        case .wide: "WIDE"
        }
    }
}

struct BallEvent: Equatable, Identifiable, Sendable {
    /// 1-based delivery number in the innings (wides included).
    var id: Int
    /// 1-based legal ball this delivery belongs to (a wide carries the number of the ball still to come).
    var ball: Int
    var delivery: Delivery
    var shot: ShotType?
    var timing: ShotTiming
    var result: ShotResult
    /// Where the ball goes: 0 = straight back, negative = leg side (left), positive = off side (right). Radians.
    var direction: Double
    /// Fraction of the distance to the boundary (> 1 clears it).
    var distance: Double
    var commentary: String

    var overText: String { "\((ball - 1) / 6).\((ball - 1) % 6 + 1)" }
    var isLegal: Bool { result.isLegal }
}

// MARK: - Engine

/// Generates deliveries and turns a swing (or no swing) into a result. Deterministic for a given seed.
struct BattingEngine: Sendable {
    /// Timing windows in seconds either side of the ideal contact moment (Pro difficulty).
    static let perfectWindow = 0.05
    static let goodWindow = 0.11
    static let edgeWindow = 0.19

    let difficulty: GameDifficulty
    private var rng: SeededGenerator

    init(difficulty: GameDifficulty, seed: UInt64) {
        self.difficulty = difficulty
        rng = SeededGenerator(seed: seed)
    }

    /// The latest a swing still counts; after this the ball has passed the bat.
    var lateLimit: Double { Self.edgeWindow * difficulty.windowScale }

    // MARK: Deliveries

    /// How often the computer bowler sprays one wide (better bowlers less often).
    var wideRate: Double {
        switch difficulty {
        case .easy: 0.08
        case .pro: 0.06
        case .legend: 0.04
        }
    }

    /// The next ball. Bowlers aim more yorkers at the death and when the batter needs big hits.
    mutating func nextDelivery(ballIndex: Int, totalBalls: Int) -> Delivery {
        let death = totalBalls > 0 && Double(ballIndex) >= Double(totalBalls) * 0.5
        let length: DeliveryLength = rng.weighted([
            (.yorker, death ? 0.26 : 0.12),
            (.full, 0.24),
            (.goodLength, 0.26),
            (.short, 0.16),
            (.bouncer, death ? 0.12 : 0.08),
            (.fullToss, 0.04),
        ])
        var line: DeliveryLine = rng.weighted([(.legSide, 0.22), (.stumps, 0.42), (.outsideOff, 0.36)])
        let isSlowerBall = Double.random(in: 0..<1, using: &rng) < 0.12
        let speed = isSlowerBall ? Int.random(in: 112...122, using: &rng) : Int.random(in: 128...151, using: &rng)
        // Game pace, not real pace: 0.85 s at 150 km/h up to ~1.2 s for slower balls.
        let base = 0.85 + Double(151 - speed) * 0.0095
        let travel = (base * difficulty.paceScale).clamped(to: 0.62...1.4)
        let swing = Double.random(in: -1...1, using: &rng) * (length == .bouncer ? 0.2 : 0.6)
        // Now and then one is sprayed past the return crease, down the leg side or outside off: a wide unless the
        // batter chases it and gets bat on it.
        let isWide = length != .bouncer && Double.random(in: 0..<1, using: &rng) < wideRate
        if isWide, line == .stumps { line = Bool.random(using: &rng) ? .legSide : .outsideOff }
        return Delivery(length: length, line: line, speedKph: speed, travelTime: travel, swing: swing,
                        isSlowerBall: isSlowerBall, isWide: isWide)
    }

    // MARK: Timing

    /// Classifies a swing `offset` seconds after the ideal contact moment (negative = early). `lineUp` widens or
    /// narrows the windows for how well the batter is in line with the ball (see `lineUpScale`).
    func timing(offset: Double, lineUp: Double = 1) -> ShotTiming {
        let scale = difficulty.windowScale * lineUp
        let magnitude = abs(offset)
        if magnitude <= Self.perfectWindow * scale { return .perfect }
        if magnitude <= Self.goodWindow * scale { return .good }
        if magnitude <= Self.edgeWindow * scale { return offset < 0 ? .early : .late }
        return .missed
    }

    // MARK: Lining up

    /// The batter can shuffle this far either side of guard (pitch half-widths).
    static let stanceLimit = 0.55
    /// Within this of the ball's line the batter is right in line: the easiest timing.
    static let inLineGap = 0.15
    /// Further than this from the ball's line the bat can't reach it.
    static let reachGap = 0.65
    /// Timing windows when right in line.
    static let bestLineUp = 1.4

    /// How much the timing windows grow (> 1) or shrink (< 1) for a batter `gap` pitch half-widths from the ball's
    /// line; nil when it's out of reach. A batter who stays on guard is never worse off than ×0.8 (the widest ball
    /// arrives ~0.55 from the middle), and a ball on the stumps is right in line.
    static func lineUpScale(gap: Double) -> Double? {
        let gap = abs(gap)
        if gap > reachGap { return nil }
        if gap <= inLineGap { return bestLineUp }
        if gap <= 0.45 { return bestLineUp - (bestLineUp - 1) * (gap - inLineGap) / (0.45 - inLineGap) }
        return 1 - 0.4 * (gap - 0.45) / (reachGap - 0.45)
    }

    /// The latest the player's swing can still count, when lined up as well as possible.
    var userLateLimit: Double { lateLimit * Self.bestLineUp }

    // MARK: Results

    /// Resolves one ball. `swing` is nil when the batter didn't play a shot in time. `stance` is where the player's
    /// batter stood across the crease when they swung (nil for the computer's batter, who is always in position).
    /// `id` is the delivery number in the innings, `ball` the legal ball it belongs to.
    mutating func resolve(_ delivery: Delivery, swing: (shot: ShotType, offset: Double)?, stance: Double? = nil,
                          id: Int, ball: Int, bowlingTeam: String) -> BallEvent {
        // nil = out of reach.
        let lineUp: Double? = if let stance { Self.lineUpScale(gap: delivery.arrivalLateral - stance) } else { 1 }
        var shotTiming: ShotTiming = swing.map { swing in
            guard let lineUp else { return .missed } // out of reach
            return self.timing(offset: swing.offset, lineUp: lineUp)
        } ?? .left
        let shot = swing?.shot
        // A wide the batter didn't get bat on (left alone, missed, or out of reach): one extra, bowled again.
        if delivery.isWide, shotTiming == .left || shotTiming == .missed {
            var event = wide(delivery, id: id, ball: ball, bowlingTeam: bowlingTeam)
            event.shot = shot
            event.timing = shotTiming
            return event
        }
        let result = outcome(delivery, shot: shot, timing: shotTiming)
        // Caught behind needs bat on ball: a swing at a short one that "misses" but carries to the keeper was a thin
        // edge, so it's shown and described as one (never "MISSED" and then "CAUGHT!").
        if shotTiming == .missed, case .caught = result { shotTiming = .late }
        let angle = direction(delivery, timing: shotTiming, result: result)
        let reach = distance(for: result)
        let commentary = Commentary.line(delivery: delivery, shot: shot, timing: shotTiming, result: result,
                                         opponent: bowlingTeam, rng: &rng)
        return BallEvent(id: id, ball: ball, delivery: delivery, shot: shot, timing: shotTiming, result: result,
                         direction: angle, distance: reach, commentary: commentary)
    }

    /// A wide: no shot, one extra, bowled again.
    mutating func wide(_ delivery: Delivery, id: Int, ball: Int, bowlingTeam: String) -> BallEvent {
        let calls: [String] = if delivery.length == .bouncer {
            ["Sails over the batter's head. Wide called.", "Too high — the umpire stretches both arms out."]
        } else if delivery.line == .outsideOff {
            ["Way outside the tramline. That's a wide.", "Too wide — the umpire stretches both arms out."]
        } else {
            ["Sprayed down the leg side. Wide called.", "Too wide — the umpire stretches both arms out."]
        }
        let call = calls.randomElement(using: &rng)!
        return BallEvent(id: id, ball: ball, delivery: delivery, shot: nil, timing: .left, result: .wide,
                         direction: .pi, distance: 0.1, commentary: "\(delivery.length.name) from the \(bowlingTeam) bowler. \(call)")
    }

    private mutating func outcome(_ d: Delivery, shot: ShotType?, timing: ShotTiming) -> ShotResult {
        let yorker = d.length == .yorker
        let short = d.length == .short || d.length == .bouncer
        let offside = d.line == .outsideOff

        switch (timing, shot) {
        case (.perfect, .loft?):
            return rng.weighted([
                (.six, yorker ? 0.35 : 0.88),
                (.four, yorker ? 0.45 : 0.12),
                (.runs(1), yorker ? 0.2 : 0),
            ])
        case (.perfect, _):
            return rng.weighted([(.four, yorker ? 0.4 : 0.78), (.runs(2), 0.12), (.runs(3), 0.1), (.runs(1), yorker ? 0.3 : 0)])
        case (.good, .loft?):
            return rng.weighted([
                (.six, yorker ? 0.15 : 0.42),
                (.four, 0.26),
                (.runs(2), 0.1),
                (.caught(fielder(.loft, d)), yorker ? 0.4 : 0.22),
            ])
        case (.good, _):
            return rng.weighted([(.four, 0.35), (.runs(1), 0.3), (.runs(2), 0.25), (.runs(3), 0.1)])
        case (.early, .loft?), (.late, .loft?):
            return rng.weighted([
                (.caught(fielder(.loft, d)), short ? 0.32 : 0.42),
                (.runs(1), 0.24),
                (.runs(2), 0.14),
                (.four, 0.1),
                (.dot, 0.1),
            ])
        case (.early, _), (.late, _):
            let edgeRisk = (timing == .late && offside) ? 0.22 : 0.1
            return rng.weighted([
                (.runs(1), 0.46),
                (.dot, 0.3),
                (.runs(2), 0.12),
                (.caught(timing == .late && offside ? "the keeper" : fielder(.drive, d)), edgeRisk),
            ])
        case (.missed, _), (.left, _):
            guard d.line == .stumps, d.length.hitsStumps else {
                if timing == .missed, short, Double.random(in: 0..<1, using: &rng) < 0.12 {
                    return .caught("the keeper")
                }
                return .dot
            }
            if timing == .left {
                return rng.weighted([(.bowled, 0.55), (.lbw, 0.3), (.dot, 0.15)])
            }
            return rng.weighted([(.bowled, 0.5), (.lbw, 0.25), (.dot, 0.25)])
        }
    }

    private mutating func fielder(_ shot: ShotType, _ d: Delivery) -> String {
        let options: [String]
        switch (shot, d.line) {
        case (.loft, .legSide): options = ["deep midwicket", "deep square leg", "long-on"]
        case (.loft, .stumps): options = ["long-on", "long-off", "deep midwicket"]
        case (.loft, .outsideOff): options = ["long-off", "deep cover", "deep point"]
        case (.drive, .legSide): options = ["short midwicket", "square leg"]
        case (.drive, .stumps): options = ["mid-on", "mid-off", "the bowler"]
        case (.drive, .outsideOff): options = ["cover", "point", "first slip"]
        }
        return options.randomElement(using: &rng) ?? "mid-off"
    }

    private mutating func direction(_ d: Delivery, timing: ShotTiming, result: ShotResult) -> Double {
        var angle: Double
        switch d.line {
        case .legSide: angle = -0.75
        case .stumps: angle = 0
        case .outsideOff: angle = 0.75
        }
        if d.length == .short || d.length == .bouncer { angle -= 0.35 } // pulls and hooks go square on the leg side
        if timing == .early { angle -= 0.45 }
        if timing == .late { angle += 0.45 }
        if case .caught(let who) = result, who == "the keeper" { return .pi } // behind the batter
        angle += Double.random(in: -0.25...0.25, using: &rng)
        return angle.clamped(to: -1.35...1.35)
    }

    private func distance(for result: ShotResult) -> Double {
        switch result {
        case .six: 1.3
        case .four: 1.0
        case .runs(let n): n >= 3 ? 0.85 : (n == 2 ? 0.7 : 0.45)
        case .dot: 0.18
        case .caught(let who): who == "the keeper" ? 0.1 : (who.hasPrefix("deep") || who.hasPrefix("long") ? 0.9 : 0.4)
        case .bowled, .lbw: 0
        case .wide: 0.1
        }
    }
}

// MARK: - Commentary

enum Commentary {
    static func line<R: RandomNumberGenerator>(delivery: Delivery, shot: ShotType?, timing: ShotTiming, result: ShotResult,
                                               opponent: String, rng: inout R) -> String {
        let setup = "\(delivery.length.name) \(delivery.line.name) from the \(opponent) bowler"
        let call: String
        switch result {
        case .six:
            call = [
                "SIX! Launched into the stands!",
                "SIX! That's gone miles — what a strike!",
                "SIX! Picked the length early and cleared the rope with ease.",
            ].randomElement(using: &rng)!
        case .four:
            call = shot == .loft
                ? "FOUR! In the air… and safe, one bounce over the rope."
                : [
                    "FOUR! Driven on the up, the fielder is just a spectator.",
                    "FOUR! Timed to perfection through the gap.",
                    "FOUR! Pierced the field beautifully.",
                ].randomElement(using: &rng)!
        case .runs(let n):
            call = n == 1
                ? ["Worked away for a single.", "Pushed into the gap, they scamper through for one."].randomElement(using: &rng)!
                : "Placed into the gap, they come back for \(n)."
        case .dot:
            // A straight one that beat the bat and didn't hit the stumps: say why it's not out.
            let straight = delivery.line == .stumps && delivery.length.hitsStumps
            if timing == .left {
                call = straight ? "Shouldered arms… and it skims just over the bails. Not out!" : "Left alone — nothing doing."
            } else if timing == .missed {
                call = straight ? "Beaten! It's whistled just over the top of the stumps." : "Swing and a miss! Beaten all ends up."
            } else {
                call = "Straight to the fielder, no run."
            }
        case .bowled:
            call = "BOWLED HIM! The stumps are rattled!"
        case .lbw:
            call = "LBW! Trapped right in front — the finger goes up."
        case .caught(let who):
            call = who == "the keeper" && timing == .late
                ? "Feathered through to the keeper! A thin edge, and the finger goes up."
                : "OUT! Caught by \(who)."
        case .wide:
            call = "Wide."
        }
        let timingNote = (timing == .early || timing == .late) && !result.isWicket ? " (\(timing.rawValue) on the shot)" : ""
        return "\(setup). \(call)\(timingNote)"
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
