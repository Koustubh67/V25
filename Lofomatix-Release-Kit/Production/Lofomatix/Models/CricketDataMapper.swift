import Foundation

/// Maps CricketData.org (api.cricapi.com/v1) JSON into the app's live models.
/// Swift port of backend/tools/live/cricketdata.mjs — keep the two in step.
///
/// Field names verified from real responses / the vendor's official samples:
///   match: id, name, matchType, status, venue, date, dateTimeGMT (GMT, no zone), teams[2], teamInfo[{name, shortname, img}],
///          score[{r, w, o, inning}], series_id, matchStarted, matchEnded (+ tossWinner, tossChoice in match_info)
///   series list: data[{id, name, startDate, endDate, odi, t20, test, squads, matches}], info.totalRows
///   series_info: data.info{…}, data.matchList[match]
/// Documented but NOT verified against a live response: match_scorecard data.scorecard[{inning, batting[{batsman{name},
///   dismissal-text, r, b, 4s, 6s}], bowling[{bowler{name}, o, m, r, w, nb, wd}], extras{b, lb, w, nb, p}}] (paid plans).
enum CricketDataMapper {
    static let idPrefix = "cd-"

    // MARK: Matches

    static func matches(from data: Any?, now: Date = Date()) -> [LiveMatch] {
        (data as? [Any] ?? []).compactMap { match(from: $0, now: now) }
    }

    static func match(from value: Any?, now: Date = Date()) -> LiveMatch? {
        guard let m = value as? [String: Any], let rawID = string(m["id"]) else { return nil }
        let teams = (m["teams"] as? [Any])?.compactMap { string($0) } ?? []
        let homeName = teams.first ?? "TBC"
        let awayName = teams.count > 1 ? teams[1] : "TBC"
        let teamInfo = m["teamInfo"] as? [[String: Any]] ?? []
        let (format, maxOvers) = mapFormat(string(m["matchType"]))
        let status = mapStatus(m)

        var innings: [LiveInnings] = []
        for (index, raw) in ((m["score"] as? [[String: Any]]) ?? []).prefix(4).enumerated() {
            let side = inningsSide(string(raw["inning"]), home: homeName, away: awayName) ?? (index % 2 == 0 ? .home : .away)
            innings.append(LiveInnings(
                number: index + 1, team: side,
                runs: int(raw["r"]) ?? 0, wickets: int(raw["w"]) ?? 0, balls: oversToBalls(raw["o"]),
                target: nil, declared: false
            ))
        }
        // Targets: a limited-overs chase, or a Test's fourth innings.
        if maxOvers != nil, innings.count >= 2 {
            innings[1].target = innings[0].runs + 1
        } else if maxOvers == nil, innings.count == 4 {
            let chasing = innings[3].team
            var lead = 0
            for inn in innings.prefix(3) {
                lead += inn.team == chasing ? -inn.runs : inn.runs
            }
            if lead + 1 > 0 { innings[3].target = lead + 1 }
        }

        let nameParts = (string(m["name"]) ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let series = nameParts.dropFirst().joined(separator: ", ")
        let statusText = string(m["status"]) ?? (status == .upcoming ? "Match yet to begin" : "")

        return LiveMatch(
            id: idPrefix + rawID,
            title: "\(homeName) vs \(awayName)",
            series: series.isEmpty ? nil : series,
            venue: string(m["venue"]),
            toss: tossText(winner: string(m["tossWinner"]), choice: string(m["tossChoice"])),
            format: format,
            status: status,
            statusText: statusText,
            startTime: parseStart(gmt: string(m["dateTimeGMT"]), date: string(m["date"])),
            updatedAt: now,
            priority: priority(status: status, teams: [homeName, awayName]),
            maxOvers: maxOvers,
            home: team(homeName, info: teamInfo),
            away: team(awayName, info: teamInfo),
            innings: innings,
            current: nil,
            seriesID: string(m["series_id"])
        )
    }

    // MARK: Series

    static func series(from data: Any?) -> [CricketSeries] {
        (data as? [Any] ?? []).compactMap(seriesItem(from:))
    }

    static func seriesItem(from value: Any?) -> CricketSeries? {
        guard let s = value as? [String: Any], let id = string(s["id"]), let name = string(s["name"]) else { return nil }
        let start = parseDay(string(s["startDate"] ?? s["startdate"]), reference: nil)
        let end = parseDay(string(s["endDate"] ?? s["enddate"]), reference: start)
        return CricketSeries(
            id: id, name: name, startDate: start, endDate: end,
            odi: int(s["odi"]) ?? 0, t20: int(s["t20"]) ?? 0, test: int(s["test"]) ?? 0,
            matchCount: int(s["matches"]) ?? 0
        )
    }

    /// `series_info` → the series header (when present) and its matches.
    static func seriesInfo(from data: Any?, id: String, now: Date = Date()) -> (series: CricketSeries?, matches: [LiveMatch]) {
        guard let d = data as? [String: Any] else { return (nil, []) }
        var header = (d["info"] as? [String: Any]).flatMap { info -> CricketSeries? in
            var raw = info
            raw["id"] = raw["id"] ?? id
            return seriesItem(from: raw)
        }
        let matches = (d["matchList"] as? [Any] ?? []).compactMap { match(from: $0, now: now) }
            .map { match -> LiveMatch in
                var m = match
                if m.seriesID == nil { m.seriesID = id }
                if m.series == nil { m.series = header?.name }
                return m
            }
        if header == nil, let first = matches.first?.series {
            header = CricketSeries(id: id, name: first, startDate: nil, endDate: nil, odi: 0, t20: 0, test: 0, matchCount: matches.count)
        }
        return (header, matches)
    }

    // MARK: Scorecard

    static func scorecards(from data: Any?, match: LiveMatch?) -> (cards: [InningsScorecard], toss: String?) {
        guard let d = data as? [String: Any] else { return ([], nil) }
        let home = match?.home.name ?? ""
        let away = match?.away.name ?? ""
        let cards = ((d["scorecard"] as? [[String: Any]]) ?? []).prefix(4).enumerated().map { index, inn -> InningsScorecard in
            let side = inningsSide(string(inn["inning"]), home: home, away: away)
                ?? match?.innings.first { $0.number == index + 1 }?.team
                ?? (index % 2 == 0 ? .home : .away)
            let batting = ((inn["batting"] as? [[String: Any]]) ?? []).enumerated().compactMap { i, b -> ScorecardBatter? in
                guard let name = personName(b["batsman"] ?? b["batter"]) else { return nil }
                return ScorecardBatter(
                    key: String(format: "b%02d", i + 1), name: name,
                    dismissal: dismissal(string(b["dismissal-text"] ?? b["dismissalText"])),
                    runs: int(b["r"]) ?? 0, balls: int(b["b"]) ?? 0, fours: int(b["4s"]) ?? 0, sixes: int(b["6s"]) ?? 0
                )
            }
            let bowling = ((inn["bowling"] as? [[String: Any]]) ?? []).enumerated().compactMap { i, w -> ScorecardBowler? in
                guard let name = personName(w["bowler"]) else { return nil }
                return ScorecardBowler(
                    key: String(format: "w%02d", i + 1), name: name, balls: oversToBalls(w["o"]),
                    maidens: int(w["m"]) ?? 0, runs: int(w["r"]) ?? 0, wickets: int(w["w"]) ?? 0,
                    wides: int(w["wd"]) ?? 0, noballs: int(w["nb"]) ?? 0
                )
            }
            let e = inn["extras"] as? [String: Any] ?? [:]
            var extras = ScorecardExtras(byes: int(e["b"]) ?? 0, legByes: int(e["lb"]) ?? 0, wides: int(e["w"] ?? e["wd"]) ?? 0,
                                         noBalls: int(e["nb"]) ?? 0, penalty: int(e["p"]) ?? 0, total: 0)
            extras.total = extras.byes + extras.legByes + extras.wides + extras.noBalls + extras.penalty
            return InningsScorecard(number: index + 1, team: side, batting: batting, bowling: bowling,
                                    extras: extras, fallOfWickets: [], yetToBat: [])
        }
        return (cards, tossText(winner: string(d["tossWinner"]), choice: string(d["tossChoice"])))
    }

    // MARK: Pieces (mirrors cricketdata.mjs)

    static func mapFormat(_ matchType: String?) -> (String, Int?) {
        switch (matchType ?? "").lowercased() {
        case "t20", "t20i": ("T20", 20)
        case "odi": ("ODI", 50)
        case "t10": ("T10", 10)
        case "test": ("Test", nil)
        case "": ("Match", nil)
        case let other: (other.uppercased(), nil)
        }
    }

    static func mapStatus(_ m: [String: Any]) -> LiveMatchStatus {
        if m["matchEnded"] as? Bool == true { return .completed }
        if m["matchStarted"] as? Bool != true { return .upcoming }
        let text = (string(m["status"]) ?? "").lowercased()
        if ["innings break", "stumps", "lunch", "tea", "dinner", "drinks"].contains(where: text.contains) { return .inningsBreak }
        return .live
    }

    /// 16.2 overs → 98 balls. Tolerates strings and float noise.
    static func oversToBalls(_ value: Any?) -> Int {
        let overs: Double
        switch value {
        case let n as NSNumber: overs = n.doubleValue
        case let s as String: overs = Double(s) ?? 0
        default: overs = 0
        }
        guard overs > 0, overs.isFinite else { return 0 }
        let whole = Int((overs + 1e-9).rounded(.down))
        let part = Int(((overs - Double(whole)) * 10).rounded())
        return whole * 6 + min(part, 5)
    }

    /// "Pakistan Inning 1" → the side; "A,B Inning 1" uses the first name.
    static func inningsSide(_ label: String?, home: String, away: String) -> TeamSide? {
        guard var batting = label?.lowercased() else { return nil }
        if let range = batting.range(of: #"\s+innings?\s*\d*\s*$"#, options: .regularExpression) {
            batting.removeSubrange(range)
        }
        batting = batting.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        guard !batting.isEmpty else { return nil }
        func same(_ team: String) -> Bool {
            let t = team.lowercased()
            return batting == t || t.hasPrefix(batting) || batting.hasPrefix(t)
        }
        if same(home) { return .home }
        if same(away) { return .away }
        return nil
    }

    /// "2024-11-19T09:00:00" is GMT without a zone. Falls back to the `date` day.
    static func parseStart(gmt: String?, date: String?) -> Date? {
        if let gmt, !gmt.isEmpty {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime]
            if let d = iso.date(from: gmt) { return d }
            if let d = iso.date(from: gmt + "Z") { return d }
        }
        return parseDay(date, reference: nil)
    }

    /// "2026-12-07", or "Dec 7" / "Dec 07" (year taken from `reference`, rolling into next year if earlier).
    static func parseDay(_ text: String?, reference: Date?) -> Date? {
        guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        for format in ["yyyy-MM-dd", "MMM dd, yyyy", "MMM d, yyyy", "dd MMM yyyy"] {
            formatter.dateFormat = format
            if let d = formatter.date(from: text) { return d }
        }
        for format in ["MMM dd", "MMM d"] {
            formatter.dateFormat = format
            if let partial = formatter.date(from: text) {
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = TimeZone(identifier: "UTC")!
                let ref = reference ?? Date()
                var parts = calendar.dateComponents([.month, .day], from: partial)
                parts.year = calendar.component(.year, from: ref)
                guard var date = calendar.date(from: parts) else { return nil }
                if let reference, date < reference { date = calendar.date(byAdding: .year, value: 1, to: date) ?? date }
                return date
            }
        }
        return nil
    }

    static func tossText(winner: String?, choice: String?) -> String? {
        guard let winner, !winner.isEmpty else { return nil }
        let titled = winner.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        let raw = (choice ?? "").lowercased()
        let pick = raw.contains("bowl") || raw.contains("field") ? "bowl" : (raw.contains("bat") ? "bat" : raw)
        return pick.isEmpty ? "\(titled) won the toss" : "\(titled) won the toss and chose to \(pick)"
    }

    private static func team(_ name: String, info: [[String: Any]]) -> LiveTeam {
        let provider = info.first { (string($0["name"]) ?? "").caseInsensitiveCompare(name) == .orderedSame }
        let nation = CricketNation.code(forTeamName: name)
        let short = string(provider?["shortname"]).map { String($0.uppercased().prefix(5)) }
            ?? CricketNation.catalog.first { $0.code == nation }?.short
            ?? String(name.filter(\.isLetter).prefix(3)).uppercased()
        // Only real ISO codes become flags; England / Scotland / West Indies use the name-based fallback.
        let iso = nation.flatMap { ["EN", "SC", "WI"].contains($0) ? nil : $0 }
        return LiveTeam(name: name, short: short.isEmpty ? "TBC" : short, code: iso)
    }

    private static func priority(status: LiveMatchStatus, teams: [String]) -> Int {
        let base: Int
        switch status {
        case .live: base = 100
        case .inningsBreak: base = 90
        case .upcoming: base = 50
        default: base = 10
        }
        let marquee = teams.contains { ["IN", "PK"].contains(CricketNation.code(forTeamName: $0) ?? "") }
        return base + (marquee ? 5 : 0)
    }

    private static func dismissal(_ text: String?) -> String {
        let t = (text ?? "").trimmingCharacters(in: .whitespaces)
        return t.isEmpty || ["not out", "batting", "not-out", "*"].contains(t.lowercased()) ? "not out" : t
    }

    private static func personName(_ value: Any?) -> String? {
        if let dict = value as? [String: Any] { return string(dict["name"]) }
        return string(value)
    }

    static func string(_ value: Any?) -> String? {
        switch value {
        case let s as String:
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        case let n as NSNumber:
            return n.stringValue
        default:
            return nil
        }
    }

    static func int(_ value: Any?) -> Int? {
        switch value {
        case let n as NSNumber: n.intValue
        case let s as String: Int(s) ?? Double(s).map { Int($0) }
        default: nil
        }
    }
}
