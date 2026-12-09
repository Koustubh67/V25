import Foundation
import Observation

// Series, tournaments and leagues, plus which countries they belong to (for "My teams").
// Country codes are `CricketNation` codes: ISO-3166 alpha-2, except England "EN", Scotland "SC" and West Indies "WI".

enum SeriesKind: String, Sendable, CaseIterable {
    case icc, multiNation, bilateral, league, domestic, other

    var title: String {
        switch self {
        case .icc: "ICC events"
        case .multiNation: "Multi-nation"
        case .bilateral: "International tours"
        case .league: "T20 leagues"
        case .domestic: "Domestic"
        case .other: "Other"
        }
    }

    var badge: String {
        switch self {
        case .icc: "ICC"
        case .multiNation: "CUP"
        case .bilateral: "INTL"
        case .league: "LEAGUE"
        case .domestic: "DOMESTIC"
        case .other: "SERIES"
        }
    }
}

struct CricketSeries: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var startDate: Date?
    var endDate: Date?
    var odi: Int
    var t20: Int
    var test: Int
    var matchCount: Int

    var kind: SeriesKind { SeriesClassifier.kind(of: name) }
    /// Countries the series belongs to; empty for global ICC events (shown to everyone).
    var countries: Set<String> { SeriesClassifier.countries(of: name) }
    var isWomen: Bool { name.range(of: "women", options: .caseInsensitive) != nil }

    var dateText: String? {
        guard let startDate else { return nil }
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        guard let endDate, endDate != startDate else { return startDate.formatted(style) }
        return "\(startDate.formatted(style)) – \(endDate.formatted(style))"
    }

    func isOngoingOrUpcoming(now: Date = Date()) -> Bool {
        let end = endDate ?? startDate ?? now
        return end >= Calendar.current.startOfDay(for: now).addingTimeInterval(-86_400)
    }

    func isOngoing(now: Date = Date()) -> Bool {
        guard let startDate else { return false }
        return startDate <= now && isOngoingOrUpcoming(now: now)
    }
}

/// Recognises tournaments and leagues by name. Factual names only, no logos.
enum SeriesClassifier {
    /// (keyword, country) for franchise leagues.
    static let leagues: [(String, String)] = [
        ("indian premier league", "IN"), ("ipl", "IN"), ("women's premier league", "IN"), ("wpl", "IN"),
        ("pakistan super league", "PK"), ("psl", "PK"),
        ("big bash", "AU"), ("bbl", "AU"), ("wbbl", "AU"),
        ("sa20", "ZA"), ("the hundred", "EN"), ("vitality blast", "EN"), ("t20 blast", "EN"),
        ("caribbean premier league", "WI"), ("cpl", "WI"),
        ("bangladesh premier league", "BD"), ("bpl", "BD"),
        ("lanka premier league", "LK"), ("lpl", "LK"),
        ("international league t20", "AE"), ("ilt20", "AE"), ("abu dhabi t10", "AE"),
        ("major league cricket", "US"), ("mlc", "US"),
        ("super smash", "NZ"), ("global t20 canada", "CA"), ("shpageeza", "AF"), ("nepal premier league", "NP"),
        ("zim afro t10", "ZW"), ("maharaja trophy", "IN"), ("tamil nadu premier league", "IN"), ("tnpl", "IN"),
    ]

    /// (keyword, country) for first-class / one-day / T20 domestic competitions.
    static let domestic: [(String, String)] = [
        ("ranji trophy", "IN"), ("vijay hazare", "IN"), ("syed mushtaq ali", "IN"), ("duleep trophy", "IN"),
        ("irani", "IN"), ("deodhar", "IN"),
        ("sheffield shield", "AU"), ("marsh cup", "AU"), ("one-day cup", "AU"),
        ("county championship", "EN"), ("metro bank", "EN"),
        ("quaid-e-azam", "PK"), ("national t20 cup", "PK"), ("pakistan cup", "PK"),
        ("plunket shield", "NZ"), ("ford trophy", "NZ"),
        ("csa ", "ZA"), ("four-day series", "ZA"),
        ("national cricket league", "BD"), ("dhaka premier", "BD"),
        ("major clubs", "LK"), ("national super league", "LK"),
        ("super50", "WI"), ("west indies championship", "WI"),
        ("ahmad shah abdali", "AF"), ("logan cup", "ZW"),
    ]

    static let iccKeywords = ["icc", "world cup", "champions trophy", "world test championship", "wtc", "world cricket league", "cwc league"]
    static let asiaCupNations: Set<String> = ["IN", "PK", "LK", "BD", "AF", "NP", "AE", "OM", "HK"]

    /// " india tour of australia 2026 27 ": lower-cased, punctuation as spaces, padded so `has` matches whole words.
    static func normalized(_ text: String) -> String {
        let mapped = text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }
        return " " + String(mapped).split(separator: " ").joined(separator: " ") + " "
    }

    // Keywords normalised once (normalising allocates; the views ask about every match on every render).
    private static let normalizedLeagues = leagues.map { (normalized($0.0), $0.1) }
    private static let normalizedDomestic = domestic.map { (normalized($0.0), $0.1) }
    private static let normalizedMultiNation = ["asia cup", "tri series", "triangular", "quadrangular"].map(normalized)
    private static let normalizedICC = iccKeywords.map(normalized)
    private static let normalizedNations = CricketNation.nameIndex.map { (normalized($0.0), $0.1) }
    private static let tourOf = normalized("tour of")
    private static let versus = normalized("vs")
    private static let asiaCup = normalized("asia cup")

    // Answers per name. Feeds repeat the same few dozen series names, so these stay small.
    private static let kindCache = MemoCache<String, SeriesKind>()
    private static let countriesCache = MemoCache<String, Set<String>>()

    static func kind(of name: String) -> SeriesKind {
        kindCache.value(for: name) {
            let n = normalized(name)
            if normalizedLeagues.contains(where: { n.contains($0.0) }) { return .league }
            if normalizedDomestic.contains(where: { n.contains($0.0) }) { return .domestic }
            if normalizedMultiNation.contains(where: { n.contains($0) }) { return .multiNation }
            if normalizedICC.contains(where: { n.contains($0) }) { return .icc }
            if n.contains(tourOf) || n.contains(versus) || nations(normalized: n).count >= 2 { return .bilateral }
            return .other
        }
    }

    static func countries(of name: String) -> Set<String> {
        countriesCache.value(for: name) {
            let n = normalized(name)
            if let league = normalizedLeagues.first(where: { n.contains($0.0) }) { return [league.1] }
            if let comp = normalizedDomestic.first(where: { n.contains($0.0) }) { return [comp.1] }
            var found = nations(normalized: n)
            if n.contains(asiaCup) { found.formUnion(asiaCupNations) }
            return found
        }
    }

    /// Nation codes whose names appear in the text as whole words ("India tour of Australia" → IN, AU; "Indian" → none).
    static func nations(in text: String) -> Set<String> {
        nations(normalized: normalized(text))
    }

    private static func nations(normalized n: String) -> Set<String> {
        var codes = Set<String>()
        for (name, code) in normalizedNations where n.contains(name) {
            codes.insert(code)
        }
        return codes
    }

    /// Countries a match belongs to: its two nations, else the home country of its league / competition.
    static func countries(of match: LiveMatch) -> Set<String> {
        var codes = Set<String>()
        for team in [match.home, match.away] {
            if let code = CricketNation.code(forTeamName: team.name) { codes.insert(code) }
        }
        if let series = match.series {
            let kind = kind(of: series)
            if kind == .league || kind == .domestic || codes.isEmpty {
                codes.formUnion(countries(of: series))
            }
        }
        // Club / franchise / provincial sides: the country the match is played in.
        if codes.isEmpty, let host = match.hostCountry {
            codes.insert(host)
        }
        return codes
    }
}

extension CricketNation {
    /// Associate nations, for "My teams" (the batting game uses `all`).
    static let associates: [CricketNation] = [
        CricketNation(code: "ZW", name: "Zimbabwe", short: "ZIM", flag: "🇿🇼"),
        CricketNation(code: "IE", name: "Ireland", short: "IRE", flag: "🇮🇪"),
        CricketNation(code: "SC", name: "Scotland", short: "SCO", flag: "🏴󠁧󠁢󠁳󠁣󠁴󠁿"),
        CricketNation(code: "NL", name: "Netherlands", short: "NED", flag: "🇳🇱"),
        CricketNation(code: "NP", name: "Nepal", short: "NEP", flag: "🇳🇵"),
        CricketNation(code: "AE", name: "UAE", short: "UAE", flag: "🇦🇪"),
        CricketNation(code: "US", name: "USA", short: "USA", flag: "🇺🇸"),
        CricketNation(code: "OM", name: "Oman", short: "OMA", flag: "🇴🇲"),
        CricketNation(code: "NA", name: "Namibia", short: "NAM", flag: "🇳🇦"),
        CricketNation(code: "CA", name: "Canada", short: "CAN", flag: "🇨🇦"),
    ]

    /// More associates that play in the feeds (World Cup qualifiers, regional T20Is). Flags only: no avatar images yet,
    /// so they are followable in "My teams" but not playable in the batting game.
    static let moreAssociates: [CricketNation] = [
        CricketNation(code: "HK", name: "Hong Kong", short: "HK", flag: "🇭🇰"),
        CricketNation(code: "PG", name: "Papua New Guinea", short: "PNG", flag: "🇵🇬"),
        CricketNation(code: "UG", name: "Uganda", short: "UGA", flag: "🇺🇬"),
        CricketNation(code: "KE", name: "Kenya", short: "KEN", flag: "🇰🇪"),
        CricketNation(code: "IT", name: "Italy", short: "ITA", flag: "🇮🇹"),
        CricketNation(code: "JE", name: "Jersey", short: "JER", flag: "🇯🇪"),
        CricketNation(code: "KW", name: "Kuwait", short: "KUW", flag: "🇰🇼"),
        CricketNation(code: "BH", name: "Bahrain", short: "BHR", flag: "🇧🇭"),
        CricketNation(code: "QA", name: "Qatar", short: "QAT", flag: "🇶🇦"),
        CricketNation(code: "SA", name: "Saudi Arabia", short: "KSA", flag: "🇸🇦"),
        CricketNation(code: "MY", name: "Malaysia", short: "MAS", flag: "🇲🇾"),
        CricketNation(code: "SG", name: "Singapore", short: "SIN", flag: "🇸🇬"),
        CricketNation(code: "TH", name: "Thailand", short: "THA", flag: "🇹🇭"),
        CricketNation(code: "BT", name: "Bhutan", short: "BHU", flag: "🇧🇹"),
        CricketNation(code: "MV", name: "Maldives", short: "MDV", flag: "🇲🇻"),
        CricketNation(code: "ID", name: "Indonesia", short: "INA", flag: "🇮🇩"),
        CricketNation(code: "KH", name: "Cambodia", short: "CAM", flag: "🇰🇭"),
        CricketNation(code: "UZ", name: "Uzbekistan", short: "UZB", flag: "🇺🇿"),
        CricketNation(code: "JP", name: "Japan", short: "JPN", flag: "🇯🇵"),
        CricketNation(code: "DE", name: "Germany", short: "GER", flag: "🇩🇪"),
        CricketNation(code: "DK", name: "Denmark", short: "DEN", flag: "🇩🇰"),
        CricketNation(code: "TZ", name: "Tanzania", short: "TAN", flag: "🇹🇿"),
        CricketNation(code: "BM", name: "Bermuda", short: "BER", flag: "🇧🇲"),
    ]

    static let catalog: [CricketNation] = all + associates + moreAssociates

    /// Nations with avatar images in Assets.xcassets/Avatars (tools/avatars).
    static var withAvatars: [CricketNation] { all + associates }

    /// As a live-score team. England, Scotland and West Indies have no ISO code (their flags come from the name).
    var liveTeam: LiveTeam {
        LiveTeam(name: name, short: short, code: ["EN", "SC", "WI"].contains(code) ? nil : code)
    }

    /// Lower-cased names (and common alternatives) → code.
    static let nameIndex: [(String, String)] = {
        var index = catalog.map { ($0.name.lowercased(), $0.code) }
        index += [
            ("united arab emirates", "AE"), ("united states", "US"), ("hong kong", "HK"),
            ("windies", "WI"), ("proteas", "ZA"), ("black caps", "NZ"),
        ]
        return index
    }()

    /// `nameIndex` for lookups (first entry wins, as before).
    private static let nameLookup = Dictionary(nameIndex, uniquingKeysWith: { first, _ in first })
    private static let teamNameCache = MemoCache<String, String?>()

    /// "India Women", "Pakistan A", "Sri Lanka U19" → their nation. Franchise names → nil.
    static func code(forTeamName name: String) -> String? {
        teamNameCache.value(for: name) {
            var base = " \(name.lowercased()) "
            for suffix in [" women", " men", " u19", " u-19", " u23", " a ", " xi", " emerging", " legends"] {
                base = base.replacingOccurrences(of: suffix, with: " ")
            }
            base = base.trimmingCharacters(in: .whitespaces)
            return nameLookup[base]
        }
    }
}

/// The countries the player follows. Everything in Home and Matches is filtered to them unless "All" is on.
@MainActor
@Observable
final class FavoriteTeamsStore {
    static let codesKey = "favorites.teams.v1"
    static let showAllKey = "favorites.showAll"

    private(set) var codes: Set<String>
    /// Has the player confirmed a choice (drives the first-launch picker)?
    private(set) var hasChosen: Bool
    var showAll: Bool {
        didSet { defaults.set(showAll, forKey: Self.showAllKey) }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, regionCode: String? = Locale.current.region?.identifier) {
        self.defaults = defaults
        if let saved = defaults.stringArray(forKey: Self.codesKey), !saved.isEmpty {
            codes = Set(saved)
            hasChosen = true
        } else {
            codes = Self.defaultCodes(regionCode: regionCode)
            hasChosen = false
        }
        showAll = defaults.bool(forKey: Self.showAllKey)
    }

    nonisolated static func defaultCodes(regionCode: String?) -> Set<String> {
        let region = regionCode?.uppercased() == "GB" ? "EN" : regionCode?.uppercased()
        if let region, CricketNation.catalog.contains(where: { $0.code == region }) { return [region] }
        return ["IN"]
    }

    var nations: [CricketNation] {
        CricketNation.catalog.filter { codes.contains($0.code) }
    }

    func set(_ newCodes: Set<String>) {
        codes = newCodes.isEmpty ? codes : newCodes
        hasChosen = true
        defaults.set(Array(codes).sorted(), forKey: Self.codesKey)
    }

    func toggle(_ code: String) {
        var next = codes
        if next.contains(code) { next.remove(code) } else { next.insert(code) }
        guard !next.isEmpty else { return }
        set(next)
    }

    /// Back to first-launch state: no saved teams (so the intro picks them again), region default, "All" off.
    /// Called when the account is deleted (PLAN.md §P.23).
    func reset(regionCode: String? = Locale.current.region?.identifier) {
        defaults.removeObject(forKey: Self.codesKey)
        defaults.removeObject(forKey: Self.showAllKey)
        codes = Self.defaultCodes(regionCode: regionCode)
        hasChosen = false
        showAll = false
    }

    func follows(_ match: LiveMatch) -> Bool {
        !SeriesClassifier.countries(of: match).isDisjoint(with: codes)
    }

    /// ICC events are for everyone; everything else needs one of my countries.
    func follows(_ series: CricketSeries) -> Bool {
        series.kind == .icc || !series.countries.isDisjoint(with: codes)
    }
}
