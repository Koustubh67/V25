import Foundation

/// Maps SportMonks Cricket v2 (`cricket.sportmonks.com/api/v2.0`) into the app's live models.
/// The owner's licensed source; the free plan covers T20Is, Big Bash and CSA T20 Challenge.
///
/// Field names verified against real responses on 8 Dec 2026:
///   fixture: id, round, type (T20I/ODI/Test/T20/4day/List A/T10), status (NS, 1st Innings…, Innings Break, Lunch, Tea,
///            Stump Day N, Int., Delayed, Finished, Aban., Cancl., Postp.), note, starting_at, localteam_id,
///            visitorteam_id, toss_won_team_id, elected, rpc_target, live,
///            includes: localteam/visitorteam{name, code}, league{name, code}, venue{name, city},
///            runs[{team_id, inning, score, wickets, overs}]
///   fixtures/{id} with batting(.batsman,.bowler,.catchstump), bowling(.bowler), lineup, balls:
///            batting[{scoreboard S1…, sort, team_id, player_id, score, ball, four_x, six_x, wicket_id,
///                     catch_stump_player_id, runout_by_id, bowling_player_id, active}],
///            bowling[{scoreboard, sort, team_id, player_id, overs, medians, runs, wickets, wide, noball}],
///            balls[{ball 19.2, scoreboard, team_id, batsman, bowler, score{name, runs, four, six, bye, leg_bye,
///                   noball, noball_runs, is_wicket, ball}, updated_at}]
enum SportMonksMapper {
    static let idPrefix = "sm-"
    static let baseURL = URL(string: "https://cricket.sportmonks.com/api/v2.0")!
    static let listIncludes = "localteam,visitorteam,runs,league,venue"
    static let centreIncludes = "localteam,visitorteam,runs,league,venue,batting.batsman,batting.bowler,batting.catchstump,"
        + "bowling.bowler,lineup,balls"

    static func rawID(_ id: String) -> String? {
        id.hasPrefix(idPrefix) ? String(id.dropFirst(idPrefix.count)) : nil
    }

    // MARK: - Lists

    static func fixtures(from root: Any?, now: Date = Date()) -> [LiveMatch] {
        FeedJSON.list(FeedJSON.dict(root)["data"]).compactMap { fixture($0, now: now) }
    }

    static func fixture(_ f: [String: Any], now: Date = Date()) -> LiveMatch? {
        guard let rawID = FeedJSON.string(f["id"]) else { return nil }
        let local = FeedJSON.dict(f["localteam"])
        let visitor = FeedJSON.dict(f["visitorteam"])
        let localID = FeedJSON.int(f["localteam_id"]) ?? FeedJSON.int(local["id"])
        let visitorID = FeedJSON.int(f["visitorteam_id"]) ?? FeedJSON.int(visitor["id"])
        let home = team(local)
        let away = team(visitor)

        let (format, maxOvers) = mapFormat(FeedJSON.string(f["type"]))
        let statusRaw = FeedJSON.string(f["status"]) ?? ""
        let status = mapStatus(statusRaw)

        var innings = FeedJSON.list(f["runs"])
            .sorted { (FeedJSON.int($0["inning"]) ?? 0) < (FeedJSON.int($1["inning"]) ?? 0) }
            .enumerated()
            .map { index, r in
                LiveInnings(
                    number: FeedJSON.int(r["inning"]) ?? index + 1,
                    team: FeedJSON.int(r["team_id"]) == visitorID && visitorID != nil ? .away
                        : (FeedJSON.int(r["team_id"]) == localID ? .home : (index % 2 == 0 ? .home : .away)),
                    runs: FeedJSON.int(r["score"]) ?? 0,
                    wickets: FeedJSON.int(r["wickets"]) ?? 0,
                    balls: CricketDataMapper.oversToBalls(r["overs"]),
                    target: nil,
                    declared: false
                )
            }
        if maxOvers != nil, innings.count >= 2 {
            let revised = FeedJSON.int(f["rpc_target"]).flatMap { $0 > 0 ? $0 : nil }
            innings[1].target = revised ?? innings[0].runs + 1
        } else if maxOvers == nil, innings.count == 4 {
            let chasing = innings[3].team
            let lead = innings.prefix(3).reduce(0) { $0 + ($1.team == chasing ? -$1.runs : $1.runs) }
            if lead + 1 > 0 { innings[3].target = lead + 1 }
        }

        let league = FeedJSON.dict(f["league"])
        let round = FeedJSON.string(f["round"])
        let series: String? = switch (FeedJSON.string(league["name"]), round) {
        case let (l?, r?): "\(l) · \(r)"
        case let (l, r): l ?? r
        }

        let venue = FeedJSON.dict(f["venue"])
        let city = FeedJSON.string(venue["city"])?.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) }
        let venueText: String? = switch (FeedJSON.string(venue["name"]), city) {
        case let (n?, c?) where !n.localizedCaseInsensitiveContains(c): "\(n), \(c)"
        case let (n, c): n ?? c
        }

        let tossTeam = FeedJSON.int(f["toss_won_team_id"]).flatMap { id -> String? in
            id == localID ? home.name : (id == visitorID ? away.name : nil)
        }
        let international = ["T20I", "ODI", "TEST"].contains((FeedJSON.string(league["code"]) ?? "").uppercased())
            || (FeedJSON.bool(local["national_team"]) && FeedJSON.bool(visitor["national_team"]))

        return LiveMatch(
            id: idPrefix + rawID,
            title: "\(home.name) vs \(away.name)",
            series: series,
            venue: venueText,
            toss: CricketDataMapper.tossText(winner: tossTeam, choice: FeedJSON.string(f["elected"])),
            format: format,
            status: status,
            statusText: statusText(raw: statusRaw, note: FeedJSON.string(f["note"]), status: status),
            startTime: FeedJSON.date(f["starting_at"]),
            updatedAt: now,
            priority: FeedJSON.priority(status: status, home: home.name, away: away.name, international: international),
            maxOvers: maxOvers,
            home: home,
            away: away,
            innings: innings,
            current: nil
        )
    }

    // MARK: - Match centre

    static func centre(from root: Any?, now: Date = Date()) -> MatchCentre {
        let f = FeedJSON.dict(FeedJSON.dict(root)["data"])
        guard var match = fixture(f, now: now) else { return MatchCentre(match: nil, commentary: [], scorecards: []) }
        let localID = FeedJSON.int(f["localteam_id"])

        // Player names from every include that carries them.
        var names: [Int: String] = [:]
        func learn(_ value: Any?) {
            let p = FeedJSON.dict(value)
            if let id = FeedJSON.int(p["id"]), let name = FeedJSON.string(p["fullname"]) { names[id] = name }
        }
        FeedJSON.list(f["lineup"]).forEach(learn)
        for row in FeedJSON.list(f["batting"]) { learn(row["batsman"]); learn(row["bowler"]); learn(row["catchstump"]) }
        for row in FeedJSON.list(f["bowling"]) { learn(row["bowler"]) }
        let balls = FeedJSON.list(f["balls"])
        for ball in balls { learn(ball["batsman"]); learn(ball["bowler"]) }
        func name(_ id: Any?) -> String? { FeedJSON.int(id).flatMap { names[$0] } }

        // Wicket types by score id, learned from the balls (fallback: SportMonks' fixed ids).
        var wicketNames: [Int: String] = [54: "Catch Out", 56: "Stump Out", 63: "Run Out", 79: "Clean Bowled", 83: "LBW OUT", 84: "Not Out"]
        for ball in balls {
            let score = FeedJSON.dict(ball["score"])
            if let id = FeedJSON.int(score["id"]), let n = FeedJSON.string(score["name"]) { wicketNames[id] = n }
        }

        func side(_ teamID: Any?) -> TeamSide { FeedJSON.int(teamID) == localID ? .home : .away }
        func inningsNumber(_ row: [String: Any]) -> Int? {
            FeedJSON.string(row["scoreboard"]).flatMap { Int($0.filter(\.isNumber)) }
        }

        var cards: [Int: InningsScorecard] = [:]
        for row in FeedJSON.list(f["batting"]).sorted(by: { (FeedJSON.int($0["sort"]) ?? 0) < (FeedJSON.int($1["sort"]) ?? 0) }) {
            guard let number = inningsNumber(row), let batter = name(row["player_id"]) ?? FeedJSON.string(FeedJSON.dict(row["batsman"])["fullname"])
            else { continue }
            var card = cards[number] ?? InningsScorecard(number: number, team: side(row["team_id"]), batting: [], bowling: [],
                                                         extras: nil, fallOfWickets: [], yetToBat: [])
            card.batting.append(ScorecardBatter(
                key: "\(number)-\(FeedJSON.string(row["player_id"]) ?? batter)", name: batter,
                dismissal: dismissal(row, wicketNames: wicketNames, name: name),
                runs: FeedJSON.int(row["score"]) ?? 0, balls: FeedJSON.int(row["ball"]) ?? 0,
                fours: FeedJSON.int(row["four_x"]) ?? 0, sixes: FeedJSON.int(row["six_x"]) ?? 0
            ))
            if let fowRuns = FeedJSON.int(row["fow_score"]), fowRuns > 0 || FeedJSON.double(row["fow_balls"]) ?? 0 > 0,
               FeedJSON.int(row["wicket_id"]) != 84 {
                card.fallOfWickets.append(FallOfWicket(
                    key: "\(number)-\(card.fallOfWickets.count + 1)", runs: fowRuns, wickets: 0, name: batter,
                    balls: CricketDataMapper.oversToBalls(row["fow_balls"])
                ))
            }
            cards[number] = card
        }
        for row in FeedJSON.list(f["bowling"]).sorted(by: { (FeedJSON.int($0["sort"]) ?? 0) < (FeedJSON.int($1["sort"]) ?? 0) }) {
            guard let number = inningsNumber(row), let bowler = name(row["player_id"]) ?? FeedJSON.string(FeedJSON.dict(row["bowler"])["fullname"])
            else { continue }
            var card = cards[number] ?? InningsScorecard(number: number, team: side(row["team_id"]).other, batting: [], bowling: [],
                                                         extras: nil, fallOfWickets: [], yetToBat: [])
            card.bowling.append(ScorecardBowler(
                key: "\(number)-\(FeedJSON.string(row["player_id"]) ?? bowler)", name: bowler,
                balls: CricketDataMapper.oversToBalls(row["overs"]), maidens: FeedJSON.int(row["medians"]) ?? 0,
                runs: FeedJSON.int(row["runs"]) ?? 0, wickets: FeedJSON.int(row["wickets"]) ?? 0,
                wides: FeedJSON.int(row["wide"]) ?? 0, noballs: FeedJSON.int(row["noball"]) ?? 0
            ))
            cards[number] = card
        }
        // Fall of wickets in order, numbered; extras from the innings total minus what the batters scored.
        for (number, var card) in cards {
            card.fallOfWickets.sort { ($0.balls ?? 0, $0.runs) < ($1.balls ?? 0, $1.runs) }
            for index in card.fallOfWickets.indices { card.fallOfWickets[index].wickets = index + 1 }
            if let total = match.innings.first(where: { $0.number == number })?.runs {
                let fromBat = card.batting.reduce(0) { $0 + $1.runs }
                let wides = card.bowling.reduce(0) { $0 + $1.wides }
                let noBalls = card.bowling.reduce(0) { $0 + $1.noballs }
                let extrasTotal = max(0, total - fromBat)
                card.extras = ScorecardExtras(wides: wides, noBalls: noBalls, total: extrasTotal)
            }
            cards[number] = card
        }

        // Commentary and the current over from the balls.
        let entries = balls.compactMap { ball -> CommentaryEntry? in entry(from: ball, name: name) }
            .sorted { $0.id > $1.id }
        if match.status == .live, let latest = balls.max(by: { ballOrder($0) < ballOrder($1) }) {
            match.current = current(latest: latest, balls: balls, cards: cards, name: name)
        }

        return MatchCentre(match: match, commentary: entries, scorecards: cards.values.sorted { $0.number < $1.number })
    }

    // MARK: - Pieces

    static func mapStatus(_ raw: String) -> LiveMatchStatus {
        let s = raw.lowercased()
        if s == "ns" || s == "delayed" { return .upcoming }
        if s.hasPrefix("finished") || s.hasPrefix("aban") || s.hasPrefix("cancl") || s.hasPrefix("postp") { return .completed }
        if s.contains("innings break") || s.contains("lunch") || s.contains("tea") || s.contains("dinner")
            || s.hasPrefix("stump") || s.hasPrefix("int") { return .inningsBreak }
        if s.contains("innings") { return .live }
        return s.isEmpty ? .unknown : .live
    }

    static func statusText(raw: String, note: String?, status: LiveMatchStatus) -> String {
        if let note, !note.isEmpty { return note }
        switch raw.lowercased() {
        case "ns": return "Match yet to begin"
        case "aban.": return "Match abandoned"
        case "cancl.": return "Match cancelled"
        case "postp.": return "Match postponed"
        case "int.": return "Play interrupted"
        default: return status == .upcoming && raw.isEmpty ? "Match yet to begin" : raw
        }
    }

    static func mapFormat(_ type: String?) -> (String, Int?) {
        switch (type ?? "").lowercased() {
        case "t20i", "t20": ("T20", 20)
        case "odi": ("ODI", 50)
        case "list a": ("One-day", 50)
        case "t10": ("T10", 10)
        case "test", "test/5day": ("Test", nil)
        case "4day": ("First-class", nil)
        case "": ("Match", nil)
        case let other: (other.uppercased(), nil)
        }
    }

    private static func team(_ t: [String: Any]) -> LiveTeam {
        FeedJSON.team(name: FeedJSON.string(t["name"]) ?? "TBC", short: FeedJSON.string(t["code"]), countryCode: nil)
    }

    /// "c Salt b Curran", "b Rashid", "lbw b Wood", "st Buttler b Rashid", "run out (Salt)", "not out".
    private static func dismissal(_ row: [String: Any], wicketNames: [Int: String], name: (Any?) -> String?) -> String {
        let wicket = FeedJSON.int(row["wicket_id"])
        let kind = (wicket.flatMap { wicketNames[$0] } ?? "").lowercased()
        let bowler = name(row["bowling_player_id"]) ?? FeedJSON.string(FeedJSON.dict(row["bowler"])["fullname"])
        let fielder = name(row["catch_stump_player_id"]) ?? FeedJSON.string(FeedJSON.dict(row["catchstump"])["fullname"])
        if wicket == nil || wicket == 84 || kind.contains("not out") {
            return FeedJSON.bool(row["active"]) ? "batting" : "not out"
        }
        let b = bowler.map { " b \($0)" } ?? ""
        if kind.contains("run out") { return fielder.map { "run out (\($0))" } ?? "run out" }
        if kind.contains("catch") {
            if let fielder, fielder == bowler { return "c & b \(fielder)" }
            return (fielder.map { "c \($0)" } ?? "c") + b
        }
        if kind.contains("stump") { return (fielder.map { "st \($0)" } ?? "st") + b }
        if kind.contains("lbw") { return "lbw" + b }
        if kind.contains("bowled") { return bowler.map { "b \($0)" } ?? "bowled" }
        if kind.contains("hit wicket") { return "hit wicket" + b }
        if kind.contains("retired") { return "retired" }
        return kind.isEmpty ? (bowler.map { "b \($0)" } ?? "out") : kind
    }

    /// Sorts in delivery order as a string: innings, ball number (19.2 → 01920), then the feed's ball id (a wide and the
    /// ball re-bowled after it share a number).
    private static func ballOrder(_ ball: [String: Any]) -> String {
        let innings = FeedJSON.string(ball["scoreboard"]).flatMap { Int($0.filter(\.isNumber)) } ?? 0
        let overs = Int(((FeedJSON.double(ball["ball"]) ?? 0) * 100).rounded())
        let id = FeedJSON.int(ball["id"]) ?? 0
        return String(format: "%01d%05d%012d", min(innings, 9), overs, id)
    }

    static func kind(_ score: [String: Any]) -> CommentaryKind {
        let name = (FeedJSON.string(score["name"]) ?? "").lowercased()
        if FeedJSON.bool(score["is_wicket"]) || FeedJSON.bool(score["out"]) { return .wicket }
        if name.contains("wide") { return .wide }
        if (FeedJSON.int(score["noball"]) ?? 0) > 0 || name.contains("no ball") { return .noball }
        if (FeedJSON.int(score["bye"]) ?? 0) > 0 || (FeedJSON.int(score["leg_bye"]) ?? 0) > 0 { return .bye }
        if FeedJSON.bool(score["six"]) { return .six }
        if FeedJSON.bool(score["four"]) { return .four }
        return (FeedJSON.int(score["runs"]) ?? 0) == 0 ? .dot : .run
    }

    private static func runs(_ score: [String: Any]) -> Int {
        (FeedJSON.int(score["runs"]) ?? 0) + (FeedJSON.int(score["bye"]) ?? 0) + (FeedJSON.int(score["leg_bye"]) ?? 0)
            + (FeedJSON.int(score["noball_runs"]) ?? 0) + (FeedJSON.int(score["noball"]) ?? 0)
    }

    private static func entry(from ball: [String: Any], name: (Any?) -> String?) -> CommentaryEntry? {
        let score = FeedJSON.dict(ball["score"])
        guard let label = FeedJSON.double(ball["ball"]) else { return nil }
        let batter = FeedJSON.string(FeedJSON.dict(ball["batsman"])["fullname"]) ?? name(ball["batsman_id"]) ?? "the batter"
        let bowler = FeedJSON.string(FeedJSON.dict(ball["bowler"])["fullname"]) ?? name(ball["bowler_id"]) ?? "The bowler"
        let result = FeedJSON.string(score["name"]) ?? ""
        let innings = FeedJSON.string(ball["scoreboard"]).flatMap { Int($0.filter(\.isNumber)) }
        return CommentaryEntry(
            id: "sm" + ballOrder(ball),
            ball: String(format: "%.1f", label),
            kind: kind(score),
            runs: runs(score),
            text: "\(bowler) to \(batter), \(result)",
            at: FeedJSON.date(ball["updated_at"]),
            innings: innings
        )
    }

    private static func current(latest: [String: Any], balls: [[String: Any]], cards: [Int: InningsScorecard],
                                name: (Any?) -> String?) -> LiveCurrent? {
        guard let number = FeedJSON.string(latest["scoreboard"]).flatMap({ Int($0.filter(\.isNumber)) }),
              let card = cards[number] else { return nil }
        let atCrease = [latest["batsman_one_on_creeze_id"], latest["batsman_two_on_creeze_id"]].compactMap { name($0) }
        let strikerID = FeedJSON.int(latest["batsman_id"])
        let batters = card.batting.filter { b in atCrease.contains(b.name) && b.isNotOut }.enumerated().map { index, b in
            LiveBatter(key: "b\(index + 1)", name: b.name, runs: b.runs, balls: b.balls, fours: b.fours, sixes: b.sixes,
                       onStrike: strikerID.flatMap(name) == b.name)
        }
        let bowlerName = name(latest["bowler_id"]) ?? FeedJSON.string(FeedJSON.dict(latest["bowler"])["fullname"])
        let bowler = card.bowling.first { $0.name == bowlerName }.map {
            LiveBowler(name: $0.name, balls: $0.balls, runs: $0.runs, wickets: $0.wickets, maidens: $0.maidens)
        }
        let recent = balls
            .filter { FeedJSON.string($0["scoreboard"]).flatMap { Int($0.filter(\.isNumber)) } == number }
            .sorted { ballOrder($0) < ballOrder($1) }
            .suffix(12)
            .map { ball -> String in
                let score = FeedJSON.dict(ball["score"])
                let r = runs(score)
                switch kind(score) {
                case .wicket: return "W"
                case .wide: return r > 1 ? "\(r)wd" : "wd"
                case .noball: return r > 1 ? "\(r)nb" : "nb"
                case .bye: return (FeedJSON.int(score["leg_bye"]) ?? 0) > 0 ? "\(r)lb" : "\(r)b"
                default: return String(r)
                }
            }
        return LiveCurrent(batters: batters, bowler: bowler, recent: Array(recent), partnership: nil)
    }
}
