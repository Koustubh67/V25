import Foundation

// Live scores and commentary, read from `/live` in the Realtime Database.
// Contract: PLAN.md §P.3. Written only by owner-run tools (backend/tools/scorer.mjs, live-feed.mjs).

enum LiveMatchStatus: String, Sendable, Equatable {
    case upcoming
    case live
    case inningsBreak = "break"
    case completed
    case unknown

    init(raw: String?) {
        self = raw.flatMap(LiveMatchStatus.init(rawValue:)) ?? .unknown
    }

    /// Sort order for the match list: live first, then upcoming, then results.
    var sortRank: Int {
        switch self {
        case .live: 0
        case .inningsBreak: 1
        case .upcoming: 2
        case .unknown: 3
        case .completed: 4
        }
    }

    var badge: String {
        switch self {
        case .live: "LIVE"
        case .inningsBreak: "BREAK"
        case .upcoming: "UPCOMING"
        case .completed: "RESULT"
        case .unknown: "MATCH"
        }
    }

    var isInPlay: Bool { self == .live || self == .inningsBreak }
}

enum TeamSide: String, Codable, Sendable, Equatable {
    case home
    case away

    var other: TeamSide { self == .home ? .away : .home }
}

struct LiveTeam: Codable, Sendable, Equatable, Hashable {
    var name: String
    var short: String
    var code: String?

    var flag: String {
        if let code, code.count == 2, code != "GB" { return Countries.flag(for: code) }
        // Feeds omit ISO codes for teams without one; England and West Indies get their own symbols.
        switch name.lowercased() {
        case let n where n.hasPrefix("england"): return "🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}"
        case let n where n.hasPrefix("west indies"): return "🌴"
        case let n where n.hasPrefix("scotland"): return "🏴\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}"
        default: return code.map(Countries.flag(for:)) ?? "🏏"
        }
    }
}

struct LiveInnings: Sendable, Equatable, Identifiable {
    var number: Int
    var team: TeamSide
    var runs: Int
    var wickets: Int
    var balls: Int
    var target: Int?
    var declared: Bool

    var id: Int { number }

    var oversText: String { Overs.text(balls: balls) }

    var scoreText: String {
        let base = wickets >= 10 ? "\(runs)" : "\(runs)/\(wickets)"
        return declared ? "\(base)d" : base
    }

    var runRate: Double? {
        balls > 0 ? Double(runs) * 6 / Double(balls) : nil
    }
}

struct LiveBatter: Sendable, Equatable, Identifiable {
    var key: String
    var name: String
    var runs: Int
    var balls: Int
    var fours: Int
    var sixes: Int
    var onStrike: Bool

    var id: String { key }

    var strikeRate: String {
        guard balls > 0 else { return "–" }
        return String(format: "%.1f", Double(runs) * 100 / Double(balls))
    }
}

struct LiveBowler: Sendable, Equatable {
    var name: String
    var balls: Int
    var runs: Int
    var wickets: Int
    var maidens: Int

    var oversText: String { Overs.text(balls: balls) }

    var economy: String {
        guard balls > 0 else { return "–" }
        return String(format: "%.1f", Double(runs) * 6 / Double(balls))
    }
}

struct LivePartnership: Sendable, Equatable {
    var runs: Int
    var balls: Int
}

struct LiveCurrent: Sendable, Equatable {
    var batters: [LiveBatter]
    var bowler: LiveBowler?
    var recent: [String]
    var partnership: LivePartnership?
}

struct LiveMatch: Identifiable, Sendable, Equatable {
    var id: String
    var title: String
    var series: String?
    var venue: String?
    var toss: String? = nil
    var format: String
    var status: LiveMatchStatus
    var statusText: String
    var startTime: Date?
    var updatedAt: Date?
    var priority: Int
    var maxOvers: Int?
    var home: LiveTeam
    var away: LiveTeam
    var innings: [LiveInnings]
    var current: LiveCurrent?
    /// The provider's series id (CricketData matches), for the series screen.
    var seriesID: String? = nil
    /// Nation code of the country hosting the match (ESPN venue), so league and domestic matches follow "My teams".
    var hostCountry: String? = nil

    func team(_ side: TeamSide) -> LiveTeam {
        side == .home ? home : away
    }

    /// Our scorer, ESPN ("es-…") and SportMonks ("sm-…") have ball-by-ball; CricketData ones ("cd-…") only have scores.
    var hasBallByBall: Bool { !id.hasPrefix("cd-") }

    /// The innings in progress (or the last one played).
    var currentInnings: LiveInnings? { innings.last }

    var battingSide: TeamSide? {
        status.isInPlay ? currentInnings?.team : nil
    }

    /// "245 & 120/3" for multi-innings matches, "178/4" otherwise. `nil` if the side hasn't batted.
    func scoreLine(for side: TeamSide) -> String? {
        let parts = innings.filter { $0.team == side }.map(\.scoreText)
        return parts.isEmpty ? nil : parts.joined(separator: " & ")
    }

    /// Overs of the side's latest innings, e.g. "18.2".
    func oversLine(for side: TeamSide) -> String? {
        innings.last { $0.team == side }.map { "(\($0.oversText))" }
    }

    /// Overs per innings: the feed's value, else inferred from the format. `nil` for Tests.
    var oversLimit: Int? {
        if let maxOvers, maxOvers > 0 { return maxOvers }
        switch format.uppercased() {
        case "T20", "T20I": return 20
        case "ODI", "LIST A": return 50
        case "T10": return 10
        default: return nil
        }
    }

    var target: Int? { currentInnings?.target }

    var runsNeeded: Int? {
        guard let innings = currentInnings, let target = innings.target else { return nil }
        return max(0, target - innings.runs)
    }

    var ballsRemaining: Int? {
        guard let innings = currentInnings, let limit = oversLimit else { return nil }
        return max(0, limit * 6 - innings.balls)
    }

    var requiredRunRate: Double? {
        guard let needed = runsNeeded, let balls = ballsRemaining, balls > 0 else { return nil }
        return Double(needed) * 6 / Double(balls)
    }

    /// A chase the player can take on in the batting game ("India need 34 from 18").
    var playableChase: (runs: Int, balls: Int, wickets: Int)? {
        guard status == .live,
              let innings = currentInnings,
              let needed = runsNeeded, needed > 0,
              let balls = ballsRemaining, balls > 0 else { return nil }
        return (needed, balls, max(1, 10 - innings.wickets))
    }
}

enum CommentaryKind: String, Sendable, Equatable {
    case dot, run, four, six, wicket, wide, noball, bye, info

    init(raw: String?) {
        self = raw.flatMap(CommentaryKind.init(rawValue:)) ?? .info
    }
}

struct CommentaryEntry: Identifiable, Sendable, Equatable {
    var id: String
    var ball: String?
    var kind: CommentaryKind
    var runs: Int?
    var text: String
    var at: Date?
    var innings: Int?
}

// MARK: - Scorecards (`/live/scorecards/{matchId}/i{n}`)

struct ScorecardBatter: Identifiable, Sendable, Equatable {
    var key: String
    var name: String
    var dismissal: String
    var runs: Int
    var balls: Int
    var fours: Int
    var sixes: Int

    var id: String { key }
    var isNotOut: Bool { dismissal.isEmpty || dismissal.lowercased().hasPrefix("not out") || dismissal.lowercased() == "batting" }

    var strikeRate: String {
        guard balls > 0 else { return "–" }
        return String(format: "%.1f", Double(runs) * 100 / Double(balls))
    }
}

struct ScorecardBowler: Identifiable, Sendable, Equatable {
    var key: String
    var name: String
    var balls: Int
    var maidens: Int
    var runs: Int
    var wickets: Int
    var wides: Int
    var noballs: Int

    var id: String { key }
    var oversText: String { Overs.text(balls: balls) }

    var economy: String {
        guard balls > 0 else { return "–" }
        return String(format: "%.1f", Double(runs) * 6 / Double(balls))
    }
}

struct ScorecardExtras: Sendable, Equatable {
    var byes = 0
    var legByes = 0
    var wides = 0
    var noBalls = 0
    var penalty = 0
    var total = 0

    /// "(b 1, lb 2, w 3, nb 1)" — only the non-zero parts.
    var breakdown: String {
        let parts = [("b", byes), ("lb", legByes), ("w", wides), ("nb", noBalls), ("p", penalty)]
            .filter { $0.1 > 0 }
            .map { "\($0.0) \($0.1)" }
        return parts.isEmpty ? "" : "(\(parts.joined(separator: ", ")))"
    }
}

struct FallOfWicket: Identifiable, Sendable, Equatable {
    var key: String
    var runs: Int
    var wickets: Int
    var name: String
    var balls: Int?

    var id: String { key }

    var text: String {
        let over = balls.map { ", \(Overs.text(balls: $0)) ov" } ?? ""
        return "\(runs)-\(wickets) (\(name)\(over))"
    }
}

struct InningsScorecard: Identifiable, Sendable, Equatable {
    var number: Int
    var team: TeamSide
    var batting: [ScorecardBatter]
    var bowling: [ScorecardBowler]
    var extras: ScorecardExtras?
    var fallOfWickets: [FallOfWicket]
    var yetToBat: [String]

    var id: Int { number }
}

enum Overs {
    static func text(balls: Int) -> String {
        "\(balls / 6).\(balls % 6)"
    }
}

// MARK: - Decoding from Realtime Database values

/// Turns raw Realtime Database values into live models. Lenient: a malformed match or entry is skipped,
/// never fatal, because the data comes from an external feed.
enum LiveDecoding {
    static func matches(from value: Any?) -> [LiveMatch] {
        guard let nodes = value as? [String: Any] else { return [] }
        return nodes.compactMap { key, node in match(id: key, from: node) }
            .sorted(by: listOrder)
    }

    static func listOrder(_ a: LiveMatch, _ b: LiveMatch) -> Bool {
        if a.status.sortRank != b.status.sortRank { return a.status.sortRank < b.status.sortRank }
        if a.priority != b.priority { return a.priority > b.priority }
        let aTime = a.startTime ?? .distantFuture
        let bTime = b.startTime ?? .distantFuture
        // Upcoming: soonest first. Results: most recent first.
        return a.status == .completed ? aTime > bTime : aTime < bTime
    }

    static func match(id: String, from value: Any?) -> LiveMatch? {
        guard let node = value as? [String: Any],
              let teams = node["teams"] as? [String: Any],
              let home = team(teams["home"]),
              let away = team(teams["away"]) else { return nil }

        let innings = dictionary(node["innings"])
            .compactMap { key, value -> LiveInnings? in
                guard let number = Int(key.drop { !$0.isNumber }), let raw = value as? [String: Any] else { return nil }
                return LiveInnings(
                    number: number,
                    team: TeamSide(rawValue: raw["team"] as? String ?? "") ?? .home,
                    runs: int(raw["runs"]) ?? 0,
                    wickets: int(raw["wickets"]) ?? 0,
                    balls: int(raw["balls"]) ?? 0,
                    target: int(raw["target"]),
                    declared: raw["declared"] as? Bool ?? false
                )
            }
            .sorted { $0.number < $1.number }

        return LiveMatch(
            id: id,
            title: node["title"] as? String ?? "\(home.name) vs \(away.name)",
            series: nonEmpty(node["series"]),
            venue: nonEmpty(node["venue"]),
            toss: nonEmpty(node["toss"]),
            format: node["format"] as? String ?? "",
            status: LiveMatchStatus(raw: node["status"] as? String),
            statusText: node["statusText"] as? String ?? "",
            startTime: date(node["startTime"]),
            updatedAt: date(node["updatedAt"]),
            priority: int(node["priority"]) ?? 0,
            maxOvers: int(node["maxOvers"]),
            home: home,
            away: away,
            innings: innings,
            current: current(node["current"])
        )
    }

    static func commentary(from value: Any?) -> [CommentaryEntry] {
        dictionary(value)
            .compactMap { key, value -> CommentaryEntry? in
                guard let raw = value as? [String: Any], let text = nonEmpty(raw["text"]) else { return nil }
                return CommentaryEntry(
                    id: key,
                    ball: nonEmpty(raw["ball"]),
                    kind: CommentaryKind(raw: raw["kind"] as? String),
                    runs: int(raw["runs"]),
                    text: text,
                    at: date(raw["at"]),
                    innings: int(raw["innings"])
                )
            }
            // Push ids sort chronologically; newest first for display.
            .sorted { $0.id > $1.id }
    }

    static func scorecards(from value: Any?) -> [InningsScorecard] {
        dictionary(value)
            .compactMap { key, value -> InningsScorecard? in
                guard let number = Int(key.drop { !$0.isNumber }), let raw = value as? [String: Any] else { return nil }
                let batting = dictionary(raw["batting"])
                    .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
                    .compactMap { key, value -> ScorecardBatter? in
                        guard let b = value as? [String: Any], let name = nonEmpty(b["name"]) else { return nil }
                        return ScorecardBatter(
                            key: key, name: name, dismissal: nonEmpty(b["dismissal"]) ?? "not out",
                            runs: int(b["runs"]) ?? 0, balls: int(b["balls"]) ?? 0,
                            fours: int(b["fours"]) ?? 0, sixes: int(b["sixes"]) ?? 0
                        )
                    }
                let bowling = dictionary(raw["bowling"])
                    .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
                    .compactMap { key, value -> ScorecardBowler? in
                        guard let b = value as? [String: Any], let name = nonEmpty(b["name"]) else { return nil }
                        return ScorecardBowler(
                            key: key, name: name, balls: int(b["balls"]) ?? 0, maidens: int(b["maidens"]) ?? 0,
                            runs: int(b["runs"]) ?? 0, wickets: int(b["wickets"]) ?? 0,
                            wides: int(b["wides"]) ?? 0, noballs: int(b["noballs"]) ?? 0
                        )
                    }
                let extras = (raw["extras"] as? [String: Any]).map { e in
                    ScorecardExtras(
                        byes: int(e["b"]) ?? 0, legByes: int(e["lb"]) ?? 0, wides: int(e["wd"]) ?? 0,
                        noBalls: int(e["nb"]) ?? 0, penalty: int(e["p"]) ?? 0, total: int(e["total"]) ?? 0
                    )
                }
                let fow = dictionary(raw["fow"])
                    .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
                    .compactMap { key, value -> FallOfWicket? in
                        guard let f = value as? [String: Any], let runs = int(f["runs"]) else { return nil }
                        return FallOfWicket(key: key, runs: runs, wickets: int(f["wickets"]) ?? 0,
                                            name: nonEmpty(f["name"]) ?? "", balls: int(f["balls"]))
                    }
                let yetToBat = (raw["yetToBat"] as? [Any])?.compactMap { nonEmpty($0) }
                    ?? dictionary(raw["yetToBat"]).sorted { $0.key < $1.key }.compactMap { nonEmpty($0.value) }
                return InningsScorecard(
                    number: number,
                    team: TeamSide(rawValue: raw["team"] as? String ?? "") ?? .home,
                    batting: batting,
                    bowling: bowling,
                    extras: extras,
                    fallOfWickets: fow,
                    yetToBat: yetToBat
                )
            }
            .sorted { $0.number < $1.number }
    }

    // MARK: Helpers

    private static func team(_ value: Any?) -> LiveTeam? {
        guard let raw = value as? [String: Any], let name = nonEmpty(raw["name"]) else { return nil }
        let short = nonEmpty(raw["short"]) ?? String(name.prefix(3)).uppercased()
        return LiveTeam(name: name, short: short, code: nonEmpty(raw["code"])?.uppercased())
    }

    private static func current(_ value: Any?) -> LiveCurrent? {
        guard let raw = value as? [String: Any] else { return nil }
        let batters = dictionary(raw["batters"])
            .compactMap { key, value -> LiveBatter? in
                guard let b = value as? [String: Any], let name = nonEmpty(b["name"]) else { return nil }
                return LiveBatter(
                    key: key,
                    name: name,
                    runs: int(b["runs"]) ?? 0,
                    balls: int(b["balls"]) ?? 0,
                    fours: int(b["fours"]) ?? 0,
                    sixes: int(b["sixes"]) ?? 0,
                    onStrike: b["onStrike"] as? Bool ?? false
                )
            }
            .sorted { $0.key < $1.key }
        let bowler = (raw["bowler"] as? [String: Any]).flatMap { b -> LiveBowler? in
            guard let name = nonEmpty(b["name"]) else { return nil }
            return LiveBowler(
                name: name,
                balls: int(b["balls"]) ?? 0,
                runs: int(b["runs"]) ?? 0,
                wickets: int(b["wickets"]) ?? 0,
                maidens: int(b["maidens"]) ?? 0
            )
        }
        let recent: [String]
        if let list = raw["recent"] as? [Any] {
            recent = list.compactMap { ($0 as? String) ?? int($0).map(String.init) }
        } else {
            recent = dictionary(raw["recent"]).sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
                .compactMap { ($0.value as? String) ?? int($0.value).map(String.init) }
        }
        let partnership = (raw["partnership"] as? [String: Any]).map {
            LivePartnership(runs: int($0["runs"]) ?? 0, balls: int($0["balls"]) ?? 0)
        }
        return LiveCurrent(batters: batters, bowler: bowler, recent: Array(recent.suffix(12)), partnership: partnership)
    }

    /// Children as a dictionary. The database turns `0,1,2…` keys into arrays; map those back.
    private static func dictionary(_ value: Any?) -> [String: Any] {
        if let dict = value as? [String: Any] { return dict }
        if let array = value as? [Any] {
            return Dictionary(uniqueKeysWithValues: array.enumerated().compactMap { index, element in
                element is NSNull ? nil : (String(index), element)
            })
        }
        return [:]
    }

    private static func int(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber: number.intValue
        case let string as String: Int(string)
        default: nil
        }
    }

    private static func date(_ value: Any?) -> Date? {
        guard let number = value as? NSNumber, number.doubleValue > 0 else { return nil }
        return Date(timeIntervalSince1970: number.doubleValue / 1000)
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Messages for live-score read failures (the generic `AppError` texts are written for saving data).
enum LiveErrors {
    static func message(for error: Error) -> String {
        switch error as? AppError {
        case .network?:
            return "You're offline. Scores will update as soon as you're back online."
        case .rejected?:
            return "Live scores aren't available right now. We'll keep trying automatically."
        case nil where error is CricketDataError:
            return (error as? CricketDataError)?.errorDescription ?? "Couldn't load live scores."
        case nil where error is ScoreFeedError:
            return (error as? ScoreFeedError)?.errorDescription ?? "Couldn't load live scores."
        default:
            return "Couldn't load live scores. We'll keep trying automatically."
        }
    }
}
