import Foundation

/// Everything the match centre shows for one match, from one fetch.
struct MatchCentre: Sendable, Equatable {
    var match: LiveMatch?
    var commentary: [CommentaryEntry]
    var scorecards: [InningsScorecard]
}

/// Maps ESPN's public cricket feed (`site.api.espn.com/apis/site/v2/sports/cricket`) into the app's live models.
/// Unofficial and unlicensed (owner's choice, PLAN.md §P.9). Lenient: anything malformed is skipped.
///
/// Field names verified against real responses on 8 Dec 2026:
///   scorepanel: scores[{leagues[{id, name, calendar[]}], events[event]}]
///   event: id, date, name, competitions[{description, date, class{generalClassCard, internationalClassId},
///          venue{fullName, address{country}}, competitors[{homeAway, score, team{displayName, abbreviation, countryCode},
///          linescores[{period, runs, wickets, overs, isBatting, isCurrent, description, target}]}],
///          status{summary, type{state pre|in|post, description}}}]
///   {league}/summary?event=: header (an event + league), notes[{type: toss}], rosters[{homeAway, roster[{athlete,
///          linescores[{period, linescores[{statistics{categories[{stats[{name, displayValue}]}]}}]}]}]}],
///          header.competitions[0].commentaries{id: ball} (last ~18 balls with batter / bowler figures)
enum ESPNMapper {
    static let idPrefix = "es-"
    static let baseURL = URL(string: "https://site.api.espn.com/apis/site/v2/sports/cricket")!

    /// "es-24484-1525666": league first, because the match centre URL needs both.
    static func matchID(league: String, event: String) -> String { "\(idPrefix)\(league)-\(event)" }

    static func parseMatchID(_ id: String) -> (league: String, event: String)? {
        guard id.hasPrefix(idPrefix) else { return nil }
        let parts = id.dropFirst(idPrefix.count).split(separator: "-")
        guard parts.count == 2 else { return nil }
        return (String(parts[0]), String(parts[1]))
    }

    static func seriesID(league: String) -> String { "\(idPrefix)\(league)" }

    static func parseSeriesID(_ id: String) -> String? {
        guard id.hasPrefix(idPrefix) else { return nil }
        let rest = String(id.dropFirst(idPrefix.count))
        return rest.isEmpty || rest.contains("-") ? nil : rest
    }

    // MARK: - Lists

    /// Every match in a `scorepanel` or `{league}/scoreboard` response.
    static func matches(from root: Any?, now: Date = Date()) -> [LiveMatch] {
        groups(root).flatMap { league, events in
            events.compactMap { match(event: $0, league: league, now: now) }
        }
    }

    /// The competitions in a `scorepanel` response, as series.
    static func series(from root: Any?) -> [CricketSeries] {
        groups(root).compactMap { league, events in series(league: league, eventCount: events.count) }
    }

    static func series(league: [String: Any], eventCount: Int) -> CricketSeries? {
        guard let id = FeedJSON.string(league["id"]), let name = FeedJSON.string(league["name"]) else { return nil }
        let days = (league["calendar"] as? [Any] ?? []).compactMap(FeedJSON.date).sorted()
        return CricketSeries(
            id: seriesID(league: id), name: name, startDate: days.first, endDate: days.last,
            odi: 0, t20: 0, test: 0, matchCount: max(eventCount, 0)
        )
    }

    /// The calendar days of a competition (match days), from a `scorepanel` league.
    static func calendar(of league: [String: Any]) -> [Date] {
        (league["calendar"] as? [Any] ?? []).compactMap(FeedJSON.date).sorted()
    }

    /// (league, events) pairs from either response shape.
    static func groups(_ root: Any?) -> [(league: [String: Any], events: [[String: Any]])] {
        let r = FeedJSON.dict(root)
        if let scores = r["scores"] as? [Any] {
            return scores.compactMap { $0 as? [String: Any] }.map { score in
                (FeedJSON.list(score["leagues"]).first ?? [:], FeedJSON.list(score["events"]))
            }
        }
        return [(FeedJSON.list(r["leagues"]).first ?? [:], FeedJSON.list(r["events"]))]
    }

    // MARK: - One match

    static func match(event e: [String: Any], league: [String: Any]?, now: Date = Date()) -> LiveMatch? {
        guard let eventID = FeedJSON.string(e["id"]) else { return nil }
        let comp = FeedJSON.list(e["competitions"]).first ?? [:]
        let leagueID = FeedJSON.string(league?["id"]) ?? FeedJSON.string(e["leagueId"])
            ?? FeedJSON.string(FeedJSON.dict(e["season"])["type"]) ?? "0"

        let competitors = FeedJSON.list(comp["competitors"])
        guard competitors.count >= 2 else { return nil }
        let homeIndex = competitors.firstIndex { FeedJSON.string($0["homeAway"]) == "home" } ?? 0
        let awayIndex = competitors.indices.first { $0 != homeIndex && FeedJSON.string(competitors[$0]["homeAway"]) == "away" }
            ?? (homeIndex == 0 ? 1 : 0)
        let homeRaw = competitors[homeIndex]
        let awayRaw = competitors[awayIndex]
        let home = team(homeRaw)
        let away = team(awayRaw)

        let statusNode = FeedJSON.dict(comp["status"]).isEmpty ? FeedJSON.dict(e["status"]) : FeedJSON.dict(comp["status"])
        let type = FeedJSON.dict(statusNode["type"])
        let state = FeedJSON.string(type["state"]) ?? ""
        let description = FeedJSON.string(type["description"]) ?? ""
        let status = mapStatus(state: state, description: description)

        let classNode = FeedJSON.dict(comp["class"])
        var (format, maxOvers) = mapFormat(FeedJSON.string(classNode["generalClassCard"]) ?? FeedJSON.string(classNode["eventType"]))

        // Innings from each side's batting linescores.
        var innings: [LiveInnings] = []
        var limits: [Int] = []
        for (raw, side) in [(homeRaw, TeamSide.home), (awayRaw, TeamSide.away)] {
            let parsed = parseScore(FeedJSON.string(raw["score"]))
            if let limit = parsed.limit { limits.append(limit) }
            var mine: [LiveInnings] = []
            for ls in FeedJSON.list(raw["linescores"]) where FeedJSON.bool(ls["isBatting"]) {
                guard let period = FeedJSON.int(ls["period"]) else { continue }
                let runs = FeedJSON.int(ls["runs"]) ?? 0
                let wickets = FeedJSON.int(ls["wickets"]) ?? 0
                let balls = CricketDataMapper.oversToBalls(ls["overs"])
                let current = FeedJSON.int(ls["isCurrent"]) == 1
                if runs == 0, wickets == 0, balls == 0, !(state == "in" && current) { continue }
                let target = FeedJSON.int(ls["target"]).flatMap { $0 > 0 ? $0 : nil }
                let note = (FeedJSON.string(ls["description"]) ?? "").lowercased()
                mine.append(LiveInnings(number: period, team: side, runs: runs, wickets: wickets, balls: balls,
                                        target: target, declared: note.contains("dec")))
            }
            if let target = parsed.target, let last = mine.indices.max(by: { mine[$0].number < mine[$1].number }),
               mine[last].target == nil {
                mine[last].target = target
            }
            innings += mine
        }
        innings.sort { $0.number < $1.number }
        if let limit = limits.max(), limit > 0, format != "Test", format != "First-class" {
            maxOvers = limit
            if format == "Match" { format = limit <= 10 ? "T10" : (limit <= 20 ? "T20" : "One-day") }
        }
        // A limited-overs chase without a target in the feed: first innings + 1.
        if maxOvers != nil, innings.count == 2, innings[1].target == nil, innings[0].team != innings[1].team {
            innings[1].target = innings[0].runs + 1
        }

        let leagueName = FeedJSON.string(league?["name"]) ?? FeedJSON.string(FeedJSON.dict(e["league"])["name"])
        let matchName = FeedJSON.string(comp["description"])
        let series: String?
        switch (leagueName, matchName) {
        case let (l?, m?) where !l.localizedCaseInsensitiveContains(m): series = "\(l) · \(m)"
        case let (l?, _): series = l
        case let (nil, m): series = m
        }

        let venue = FeedJSON.dict(comp["venue"])
        let country = FeedJSON.string(FeedJSON.dict(venue["address"])["country"])
        let internationalClass = FeedJSON.string(classNode["internationalClassId"]) ?? "0"

        var match = LiveMatch(
            id: matchID(league: leagueID, event: eventID),
            title: "\(home.name) vs \(away.name)",
            series: series,
            venue: FeedJSON.string(venue["fullName"]),
            toss: nil,
            format: format,
            status: status,
            statusText: statusText(state: state, description: description, summary: FeedJSON.string(statusNode["summary"])),
            startTime: FeedJSON.date(comp["date"]) ?? FeedJSON.date(e["date"]),
            updatedAt: now,
            priority: FeedJSON.priority(status: status, home: home.name, away: away.name,
                                        international: internationalClass != "0"),
            maxOvers: maxOvers,
            home: home,
            away: away,
            innings: innings,
            current: nil,
            seriesID: seriesID(league: leagueID),
            hostCountry: country.flatMap(CricketNation.code(forTeamName:))
        )
        // ESPN's summary line can trail its own score by a ball or two; a live chase states the equation from the score.
        if let equation = chaseEquation(match) {
            match.statusText = equation
        }
        return match
    }

    /// "South Africa need 12 runs in 19 balls" for a live limited-overs chase.
    static func chaseEquation(_ match: LiveMatch) -> String? {
        guard match.status == .live, match.oversLimit != nil, let innings = match.currentInnings, innings.target != nil,
              let needed = match.runsNeeded, needed > 0, let balls = match.ballsRemaining, balls > 0 else { return nil }
        let team = match.team(innings.team).name
        return "\(team) need \(needed) run\(needed == 1 ? "" : "s") in \(balls) ball\(balls == 1 ? "" : "s")"
    }

    // MARK: - Match centre

    /// `{league}/summary?event=` → the match (live linescores, toss, batters at the crease), the latest balls and the
    /// scorecard. `base` (the list version) fills in what the summary leaves out, e.g. country codes for flags.
    static func centre(from root: Any?, base: LiveMatch?, now: Date = Date()) -> MatchCentre {
        let r = FeedJSON.dict(root)
        let header = FeedJSON.dict(r["header"])
        let league = FeedJSON.dict(header["league"]).isEmpty ? FeedJSON.list(header["leagues"]).first : FeedJSON.dict(header["league"])
        var match = header.isEmpty ? nil : self.match(event: header, league: league, now: now)

        let comp = FeedJSON.list(header["competitions"]).first ?? [:]
        let balls = commentaryBalls(comp["commentaries"])
        let commentary = balls.map(entry(from:)).sorted { $0.id > $1.id }

        if var m = match {
            if let base {
                if m.home.code == nil { m.home.code = base.home.code }
                if m.away.code == nil { m.away.code = base.away.code }
                m.hostCountry = m.hostCountry ?? base.hostCountry
                m.priority = max(m.priority, base.priority)
            }
            let notes = FeedJSON.list(r["notes"])
            m.toss = FeedJSON.toss(notes.first { FeedJSON.string($0["type"]) == "toss" }.flatMap { FeedJSON.string($0["text"]) })
            if let latest = balls.max(by: { sequence($0) < sequence($1) }) {
                let inn = FeedJSON.dict(latest["innings"])
                if m.maxOvers == nil, let limit = FeedJSON.int(inn["ballLimit"]), limit > 0, limit % 6 == 0, limit <= 600 {
                    m.maxOvers = limit / 6
                }
                if m.status == .live {
                    m.current = current(latest: latest, balls: balls)
                }
            }
            match = m
        }

        let cards = scorecards(rosters: FeedJSON.list(r["rosters"]), competitors: FeedJSON.list(comp["competitors"]), match: match)
        return MatchCentre(match: match, commentary: commentary, scorecards: cards)
    }

    // MARK: - Pieces

    static func mapStatus(state: String, description: String) -> LiveMatchStatus {
        switch state {
        case "pre": return .upcoming
        case "post": return .completed
        case "in":
            let d = description.lowercased()
            let breaks = ["stumps", "lunch", "tea", "innings break", "dinner", "rain", "bad light", "wet outfield", "delayed"]
            return breaks.contains(where: d.contains) ? .inningsBreak : .live
        default: return .unknown
        }
    }

    static func statusText(state: String, description: String, summary: String?) -> String {
        let summary = summary?.trimmingCharacters(in: .whitespaces) ?? ""
        switch state {
        case "pre":
            if !description.isEmpty, description != "Scheduled" { return description }
            return "Match yet to begin"
        case "in":
            if summary.isEmpty { return description }
            let d = description.lowercased()
            if d != "live", !d.isEmpty, !summary.lowercased().contains(d) { return "\(description) · \(summary)" }
            return summary
        default:
            return summary.isEmpty ? description : summary
        }
    }

    /// ESPN class cards: "ODI", "T20I", "Test", "First-class", "Twenty20", "Other T20", "Women T20", "Women's Test",
    /// "Youth ODI", "Other OD", "List A", "Other match"…
    static func mapFormat(_ card: String?) -> (String, Int?) {
        let c = (card ?? "").lowercased()
        if c.contains("test") { return ("Test", nil) }
        if c.contains("first-class") || c.contains("first class") { return ("First-class", nil) }
        if c.contains("t10") { return ("T10", 10) }
        if c.contains("t20") || c.contains("twenty20") { return ("T20", 20) }
        if c.contains("odi") { return ("ODI", 50) }
        if c.contains("list a") || c.contains(" od") || c.hasPrefix("od") || c.contains("one-day") { return ("One-day", 50) }
        if c.contains("hundred") { return ("100-ball", nil) }
        return ("Match", nil)
    }

    /// "223/6 (43.2/50 ov, target 272)" → limit 50, target 272.
    static func parseScore(_ text: String?) -> (limit: Int?, target: Int?) {
        guard let text else { return (nil, nil) }
        var limit: Int?
        var target: Int?
        if let range = text.range(of: #"/(\d+) ov"#, options: .regularExpression) {
            limit = Int(text[range].filter(\.isNumber))
        }
        if let range = text.range(of: #"target (\d+)"#, options: [.regularExpression, .caseInsensitive]) {
            target = Int(text[range].filter(\.isNumber))
        }
        return (limit, target)
    }

    private static func team(_ competitor: [String: Any]) -> LiveTeam {
        let t = FeedJSON.dict(competitor["team"])
        let name = FeedJSON.string(t["displayName"]) ?? FeedJSON.string(t["name"]) ?? "TBC"
        return FeedJSON.team(name: name, short: FeedJSON.string(t["abbreviation"]), countryCode: FeedJSON.string(t["countryCode"]))
    }

    // MARK: Commentary

    private static func commentaryBalls(_ value: Any?) -> [[String: Any]] {
        if let dict = value as? [String: Any] { return dict.values.compactMap { $0 as? [String: Any] } }
        return FeedJSON.list(value)
    }

    private static func sequence(_ ball: [String: Any]) -> Int {
        if let s = FeedJSON.int(ball["sequence"]) { return s }
        return Int(((FeedJSON.double(ball["sortOrder"]) ?? 0) * 100).rounded())
    }

    /// The result part of "Mondol to Stubbs, 1 run".
    private static func outcomeText(_ ball: [String: Any]) -> String {
        let short = FeedJSON.string(ball["shortText"]) ?? ""
        guard let comma = short.firstIndex(of: ",") else { return short.lowercased() }
        return short[short.index(after: comma)...].trimmingCharacters(in: .whitespaces).lowercased()
    }

    static func kind(_ ball: [String: Any]) -> CommentaryKind {
        let outcome = outcomeText(ball)
        let runs = FeedJSON.int(ball["scoreValue"]) ?? 0
        if FeedJSON.bool(FeedJSON.dict(ball["dismissal"])["dismissal"]) || outcome.hasPrefix("out") { return .wicket }
        if outcome.contains("wide") { return .wide }
        if outcome.contains("no ball") || outcome.contains("no-ball") { return .noball }
        if outcome.contains("bye") { return .bye }
        if outcome.contains("six") || (FeedJSON.bool(ball["boundary"]) && runs == 6) { return .six }
        if outcome.contains("four") || (FeedJSON.bool(ball["boundary"]) && runs == 4) { return .four }
        if outcome.contains("no run") || runs == 0 { return .dot }
        return .run
    }

    /// "43.1"; extras bowled before an over's first legal ball (ESPN's "42.0") show as "42.1".
    private static func ballLabel(_ ball: [String: Any]) -> String? {
        let over = FeedJSON.dict(ball["over"])
        guard let overs = FeedJSON.double(over["overs"]) else { return nil }
        var whole = Int((overs + 1e-9).rounded(.down))
        var part = Int(((overs - Double(whole)) * 10).rounded())
        if part == 0 {
            if let number = FeedJSON.int(over["number"]), number > 0 { whole = number - 1 }
            part = 1
        }
        return "\(whole).\(part)"
    }

    static func entry(from ball: [String: Any]) -> CommentaryEntry {
        let short = FeedJSON.string(ball["shortText"]) ?? ""
        let body = FeedJSON.string(ball["text"]) ?? ""
        let dismissal = FeedJSON.string(FeedJSON.dict(ball["dismissal"])["text"])
        var text = body.isEmpty ? short : (short.isEmpty ? body : "\(short), \(body)")
        if let dismissal, !dismissal.isEmpty { text += " — \(dismissal)" }
        if let pre = FeedJSON.string(ball["preText"]), !pre.isEmpty { text = "\(pre). \(text)" }
        let stamp = FeedJSON.double(ball["bbbTimestamp"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil }
        return CommentaryEntry(
            id: String(format: "es%010d", sequence(ball)),
            ball: ballLabel(ball),
            kind: kind(ball),
            runs: FeedJSON.int(ball["scoreValue"]),
            text: text,
            at: stamp,
            innings: FeedJSON.int(FeedJSON.dict(ball["innings"])["number"]) ?? FeedJSON.int(ball["period"])
        )
    }

    /// Batters, bowler and the last balls from the newest commentary entry.
    private static func current(latest: [String: Any], balls: [[String: Any]]) -> LiveCurrent? {
        func batter(_ raw: Any?, key: String, onStrike: Bool) -> LiveBatter? {
            let b = FeedJSON.dict(raw)
            guard let name = FeedJSON.string(FeedJSON.dict(b["athlete"])["displayName"]) ?? FeedJSON.string(FeedJSON.dict(b["athlete"])["name"])
            else { return nil }
            return LiveBatter(key: key, name: name, runs: FeedJSON.int(b["totalRuns"]) ?? 0, balls: FeedJSON.int(b["faced"]) ?? 0,
                              fours: FeedJSON.int(b["fours"]) ?? 0, sixes: FeedJSON.int(b["sixes"]) ?? 0, onStrike: onStrike)
        }
        // A batter who was out on the last ball isn't at the crease any more.
        let out = FeedJSON.bool(FeedJSON.dict(latest["dismissal"])["dismissal"])
        let batters = [
            out ? nil : batter(latest["batsman"], key: "b1", onStrike: true),
            batter(latest["otherBatsman"], key: "b2", onStrike: false),
        ].compactMap { $0 }

        let w = FeedJSON.dict(latest["bowler"])
        let bowler = FeedJSON.string(FeedJSON.dict(w["athlete"])["displayName"]).map { name in
            LiveBowler(name: name, balls: FeedJSON.int(w["balls"]) ?? 0, runs: FeedJSON.int(w["conceded"]) ?? 0,
                       wickets: FeedJSON.int(w["wickets"]) ?? 0, maidens: FeedJSON.int(w["maidens"]) ?? 0)
        }

        let inningsNumber = FeedJSON.int(FeedJSON.dict(latest["innings"])["number"])
        let recent = balls
            .filter { FeedJSON.int(FeedJSON.dict($0["innings"])["number"]) == inningsNumber }
            .sorted { sequence($0) < sequence($1) }
            .suffix(12)
            .map(token(for:))
        guard !batters.isEmpty || bowler != nil else { return nil }
        return LiveCurrent(batters: batters, bowler: bowler, recent: Array(recent), partnership: nil)
    }

    /// Scorecard symbol: "0"…"6", "W", "wd", "nb", "lb", "b".
    private static func token(for ball: [String: Any]) -> String {
        let runs = FeedJSON.int(ball["scoreValue"]) ?? 0
        switch kind(ball) {
        case .wicket: return "W"
        case .wide: return runs > 1 ? "\(runs)wd" : "wd"
        case .noball: return runs > 1 ? "\(runs)nb" : "nb"
        case .bye: return outcomeText(ball).contains("leg") ? "\(runs)lb" : "\(runs)b"
        default: return String(runs)
        }
    }

    // MARK: Scorecard

    private static func stats(_ node: [String: Any]) -> [String: String] {
        var out: [String: String] = [:]
        for category in FeedJSON.list(FeedJSON.dict(node["statistics"])["categories"]) {
            for stat in FeedJSON.list(category["stats"]) {
                guard let name = FeedJSON.string(stat["name"]) else { continue }
                // An empty displayValue means "none" (e.g. retiredDescription); its numeric value is a meaningless 0.
                if let display = stat["displayValue"] as? String {
                    out[name] = display.trimmingCharacters(in: .whitespaces)
                } else {
                    out[name] = FeedJSON.string(stat["value"]) ?? ""
                }
            }
        }
        return out
    }

    static func dismissal(card: String?, stats s: [String: String]) -> String {
        if s["notouts"] == "1" { return "not out" }
        if let retired = s["retiredDescription"], !retired.isEmpty { return retired }
        switch (card ?? "").lowercased() {
        case "", "out": return s["outs"] == "1" ? "out" : "not out"
        case "c": return "caught"
        case "b": return "bowled"
        case "lbw": return "lbw"
        case "st": return "stumped"
        case "hw": return "hit wicket"
        case "not out": return "not out"
        case let other: return other
        }
    }

    private static func scorecards(rosters: [[String: Any]], competitors: [[String: Any]], match: LiveMatch?) -> [InningsScorecard] {
        typealias Bat = (position: Int, batter: ScorecardBatter)
        typealias Bowl = (position: Int, bowler: ScorecardBowler)
        var batting: [Int: [TeamSide: [Bat]]] = [:]
        var bowling: [Int: [TeamSide: [Bowl]]] = [:]
        var didNotBat: [Int: [TeamSide: [String]]] = [:]

        for roster in rosters {
            guard let side = TeamSide(rawValue: FeedJSON.string(roster["homeAway"]) ?? "") else { continue }
            for player in FeedJSON.list(roster["roster"]) {
                let athlete = FeedJSON.dict(player["athlete"])
                guard let name = FeedJSON.string(athlete["displayName"]) ?? FeedJSON.string(athlete["name"]) else { continue }
                let playerID = FeedJSON.string(athlete["id"]) ?? name
                for period in FeedJSON.list(player["linescores"]) {
                    guard let number = FeedJSON.int(period["period"]) else { continue }
                    for sub in FeedJSON.list(period["linescores"]) {
                        let s = stats(sub)
                        if s["batted"] == "1" {
                            let batter = ScorecardBatter(
                                key: "\(number)-\(playerID)", name: name,
                                dismissal: dismissal(card: s["dismissalCard"], stats: s),
                                runs: Int(s["runs"] ?? "") ?? 0, balls: Int(s["ballsFaced"] ?? "") ?? 0,
                                fours: Int(s["fours"] ?? "") ?? 0, sixes: Int(s["sixes"] ?? "") ?? 0
                            )
                            batting[number, default: [:]][side, default: []].append((Int(s["battingPosition"] ?? "") ?? 99, batter))
                        } else if s["batted"] == "0" {
                            didNotBat[number, default: [:]][side, default: []].append(name)
                        }
                        let balls = Int(s["balls"] ?? "") ?? 0
                        if s["conceded"] != nil, s["bowled"] == "1" || balls > 0 {
                            let bowler = ScorecardBowler(
                                key: "\(number)-\(playerID)", name: name, balls: balls,
                                maidens: Int(s["maidens"] ?? "") ?? 0, runs: Int(s["conceded"] ?? "") ?? 0,
                                wickets: Int(s["wickets"] ?? "") ?? 0, wides: Int(s["wides"] ?? "") ?? 0,
                                noballs: Int(s["noballs"] ?? "") ?? 0
                            )
                            bowling[number, default: [:]][side, default: []].append((Int(s["bowlingPosition"] ?? "") ?? 99, bowler))
                        }
                    }
                }
            }
        }

        // Extras per innings, from the batting side's linescore.
        var extras: [Int: ScorecardExtras] = [:]
        for competitor in competitors {
            for ls in FeedJSON.list(competitor["linescores"]) where FeedJSON.bool(ls["isBatting"]) {
                guard let number = FeedJSON.int(ls["period"]) else { continue }
                var s: [String: String] = [:]
                for category in FeedJSON.list(FeedJSON.dict(ls["statistics"])["categories"]) {
                    for stat in FeedJSON.list(category["stats"]) {
                        if let name = FeedJSON.string(stat["name"]) { s[name] = FeedJSON.string(stat["displayValue"]) ?? "" }
                    }
                }
                guard !s.isEmpty else { continue }
                extras[number] = ScorecardExtras(
                    byes: Int(s["byes"] ?? "") ?? 0, legByes: Int(s["legbyes"] ?? "") ?? 0,
                    wides: Int(s["wides"] ?? "") ?? 0, noBalls: Int(s["noballs"] ?? "") ?? 0,
                    penalty: Int(s["penalties"] ?? "") ?? 0, total: Int(s["extras"] ?? "") ?? 0
                )
            }
        }

        let played = Set(match?.innings.map(\.number) ?? []).union(batting.keys)
        return played.sorted().compactMap { number -> InningsScorecard? in
            let side = match?.innings.first { $0.number == number }?.team
                ?? batting[number]?.keys.first
            guard let side else { return nil }
            let bats = (batting[number]?[side] ?? []).sorted { $0.position < $1.position }.map(\.batter)
            let bowls = (bowling[number]?[side.other] ?? []).sorted { $0.position < $1.position }.map(\.bowler)
            guard !bats.isEmpty || !bowls.isEmpty else { return nil }
            return InningsScorecard(
                number: number, team: side, batting: bats, bowling: bowls, extras: extras[number],
                fallOfWickets: [], yetToBat: didNotBat[number]?[side] ?? []
            )
        }
    }
}
