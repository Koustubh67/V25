import Foundation

/// Offline live feed for previews, tests and `-useMockServices`: one simulated chase that advances a ball
/// every few seconds, plus an upcoming fixture and a finished match. Never used in production builds' live mode.
@MainActor
final class MockLiveScoreRepository: LiveScoreRepositoryProtocol {
    private var chase = MockChase()
    private var log: [CommentaryEntry] = []
    private var subscribers: [UUID: () -> Void] = [:]
    private var ticker: Task<Void, Never>?
    private let tickInterval: Duration

    init(tickInterval: Duration = .seconds(4)) {
        self.tickInterval = tickInterval
        log = chase.openingCommentary()
    }

    func matches() -> AsyncThrowingStream<[LiveMatch], Error> {
        stream { [weak self] in
            guard let self else { return [] }
            return ([self.chase.match()] + Self.fixtures).sorted(by: LiveDecoding.listOrder)
        }
    }

    func match(id: String) -> AsyncThrowingStream<LiveMatch?, Error> {
        stream { [weak self] in
            guard let self else { return nil }
            return ([self.chase.match()] + Self.fixtures).first { $0.id == id }
        }
    }

    func commentary(matchID: String, limit: Int) -> AsyncThrowingStream<[CommentaryEntry], Error> {
        stream { [weak self] in
            guard let self, matchID == MockChase.id else { return [] }
            return Array(self.log.prefix(limit))
        }
    }

    func scorecard(matchID: String) -> AsyncThrowingStream<[InningsScorecard], Error> {
        stream { [weak self] in
            guard let self else { return [] }
            switch matchID {
            case MockChase.id: return self.chase.scorecards()
            case Self.result.id: return MockScorecards.result
            default: return []
            }
        }
    }

    private func stream<T>(_ value: @escaping () -> T) -> AsyncThrowingStream<T, Error> {
        AsyncThrowingStream { continuation in
            let id = UUID()
            continuation.yield(value())
            subscribers[id] = { continuation.yield(value()) }
            startTicking()
            continuation.onTermination = { _ in
                Task { @MainActor [weak self] in self?.subscribers[id] = nil }
            }
        }
    }

    private func startTicking() {
        guard ticker == nil else { return }
        ticker = Task { [weak self, tickInterval] in
            while !Task.isCancelled {
                try? await Task.sleep(for: tickInterval)
                guard let self else { return }
                if let entry = self.chase.bowl() {
                    self.log.insert(entry, at: 0)
                }
                self.subscribers.values.forEach { $0() }
            }
        }
    }

    // MARK: Static fixtures

    static var fixtures: [LiveMatch] { [upcoming, result, tourOpener, leagueFixture] }

    static let tourOpener = LiveMatch(
        id: "mock-ind-aus-1",
        title: "Australia vs India",
        series: MockText.shown("India tour of Australia (demo data) · 1st ODI"),
        venue: MockText.shown("Sample Oval"),
        format: "ODI",
        status: .upcoming,
        statusText: "Match yet to begin",
        startTime: Date().addingTimeInterval(3 * 86_400),
        updatedAt: nil,
        priority: 0,
        maxOvers: 50,
        home: LiveTeam(name: "Australia", short: "AUS", code: "AU"),
        away: LiveTeam(name: "India", short: "IND", code: "IN"),
        innings: [],
        current: nil,
        seriesID: "mock-ind-aus"
    )

    static let leagueFixture = LiveMatch(
        id: "mock-psl-1",
        title: MockText.shown("Sample Qalandars vs Sample Kings"),
        series: MockText.shown("Pakistan Super League (demo data) · 1st Match"),
        venue: MockText.shown("Sample Stadium"),
        format: "T20",
        status: .upcoming,
        statusText: "Match yet to begin",
        startTime: Date().addingTimeInterval(2 * 86_400 + 5 * 3600),
        updatedAt: nil,
        priority: 0,
        maxOvers: 20,
        home: LiveTeam(name: MockText.shown("Sample Qalandars"), short: "SQ", code: nil),
        away: LiveTeam(name: MockText.shown("Sample Kings"), short: "SK", code: nil),
        innings: [],
        current: nil,
        seriesID: "mock-psl"
    )

    static let upcoming = LiveMatch(
        id: "mock-upcoming",
        title: "Australia vs England",
        series: MockText.shown("Sample Series"),
        venue: MockText.shown("Sample Ground"),
        format: "ODI",
        status: .upcoming,
        statusText: "Starts tomorrow",
        startTime: Date().addingTimeInterval(26 * 3600),
        updatedAt: nil,
        priority: 0,
        maxOvers: 50,
        home: LiveTeam(name: "Australia", short: "AUS", code: "AU"),
        away: LiveTeam(name: "England", short: "ENG", code: "GB"),
        innings: [],
        current: nil,
        seriesID: "mock-ashes"
    )

    static let result = LiveMatch(
        id: "mock-result",
        title: "New Zealand vs South Africa",
        series: MockText.shown("Sample Series"),
        venue: MockText.shown("Sample Park"),
        format: "T20",
        status: .completed,
        statusText: "New Zealand won by 6 wickets",
        startTime: Date().addingTimeInterval(-20 * 3600),
        updatedAt: nil,
        priority: 0,
        maxOvers: 20,
        home: LiveTeam(name: "New Zealand", short: "NZ", code: "NZ"),
        away: LiveTeam(name: "South Africa", short: "SA", code: "ZA"),
        innings: [
            LiveInnings(number: 1, team: .away, runs: 171, wickets: 7, balls: 120, target: nil, declared: false),
            LiveInnings(number: 2, team: .home, runs: 174, wickets: 4, balls: 112, target: 172, declared: false),
        ],
        current: nil
    )
}

enum MockScorecards {
    static let result: [InningsScorecard] = [
        InningsScorecard(
            number: 1, team: .away,
            batting: [
                ScorecardBatter(key: "b01", name: MockText.shown("Sample Opener A"), dismissal: MockText.shown("c Sample Keeper b Sample Quick"), runs: 54, balls: 38, fours: 6, sixes: 2),
                ScorecardBatter(key: "b02", name: MockText.shown("Sample Opener B"), dismissal: MockText.shown("b Sample Spinner"), runs: 31, balls: 25, fours: 3, sixes: 1),
                ScorecardBatter(key: "b03", name: MockText.shown("Sample Batter C"), dismissal: "not out", runs: 61, balls: 40, fours: 4, sixes: 3),
            ],
            bowling: [
                ScorecardBowler(key: "w01", name: MockText.shown("Sample Quick"), balls: 24, maidens: 0, runs: 33, wickets: 2, wides: 1, noballs: 0),
                ScorecardBowler(key: "w02", name: MockText.shown("Sample Spinner"), balls: 24, maidens: 1, runs: 27, wickets: 1, wides: 0, noballs: 0),
            ],
            extras: ScorecardExtras(byes: 1, legByes: 2, wides: 4, noBalls: 1, penalty: 0, total: 8),
            fallOfWickets: [
                FallOfWicket(key: "f01", runs: 72, wickets: 1, name: MockText.shown("Sample Opener B"), balls: 51),
                FallOfWicket(key: "f02", runs: 101, wickets: 2, name: MockText.shown("Sample Opener A"), balls: 66),
            ],
            yetToBat: []
        ),
    ]
}

/// A scripted second-innings chase used by the mock feed.
private struct MockChase {
    static let id = "mock-live"

    var runs = 142
    var wickets = 4
    var balls = 102
    let target = 176
    var striker = (name: MockText.shown("Sample Batter A"), runs: 48, balls: 33, fours: 4, sixes: 2)
    var nonStriker = (name: MockText.shown("Sample Batter B"), runs: 21, balls: 17, fours: 1, sixes: 1)
    var bowler = (name: MockText.shown("Sample Bowler"), balls: 16, runs: 27, wickets: 1)
    var recent = ["1", "4", "0", "2", "1", "W", "1", "6"]
    var script = ["1", "0", "4", "1", "2", "6", "0", "W", "1", "4", "1", "1", "2", "0", "6", "1", "4", "1"]
    var nextBatter = 3

    func match() -> LiveMatch {
        let finished = runs >= target || wickets >= 10 || balls >= 120
        let statusText: String
        if runs >= target {
            statusText = "India won by \(10 - wickets) wickets"
        } else if finished {
            statusText = "Pakistan won by \(target - 1 - runs) runs"
        } else {
            statusText = "India need \(target - runs) runs from \(120 - balls) balls"
        }
        return LiveMatch(
            id: Self.id,
            title: "India vs Pakistan",
            series: MockText.shown("Asia Cup (demo data) · Super Four"),
            venue: MockText.shown("Sample Stadium"),
            toss: "Pakistan won the toss and chose to bat",
            format: "T20",
            status: finished ? .completed : .live,
            statusText: statusText,
            startTime: Date().addingTimeInterval(-3 * 3600),
            updatedAt: Date(),
            priority: 10,
            maxOvers: 20,
            home: LiveTeam(name: "India", short: "IND", code: "IN"),
            away: LiveTeam(name: "Pakistan", short: "PAK", code: "PK"),
            innings: [
                LiveInnings(number: 1, team: .away, runs: target - 1, wickets: 6, balls: 120, target: nil, declared: false),
                LiveInnings(number: 2, team: .home, runs: runs, wickets: wickets, balls: balls, target: target, declared: false),
            ],
            current: finished ? nil : LiveCurrent(
                batters: [
                    LiveBatter(key: "b1", name: striker.name, runs: striker.runs, balls: striker.balls,
                               fours: striker.fours, sixes: striker.sixes, onStrike: true),
                    LiveBatter(key: "b2", name: nonStriker.name, runs: nonStriker.runs, balls: nonStriker.balls,
                               fours: nonStriker.fours, sixes: nonStriker.sixes, onStrike: false),
                ],
                bowler: LiveBowler(name: bowler.name, balls: bowler.balls, runs: bowler.runs, wickets: bowler.wickets, maidens: 0),
                recent: Array(recent.suffix(12)),
                partnership: LivePartnership(runs: 38, balls: 24)
            ),
            seriesID: "mock-asia-cup"
        )
    }

    func scorecards() -> [InningsScorecard] {
        var first = MockScorecards.result[0]
        first.team = .away
        let chasing = InningsScorecard(
            number: 2, team: .home,
            batting: [
                ScorecardBatter(key: "b01", name: MockText.shown("Sample Opener D"), dismissal: MockText.shown("c Sample Fielder b Sample Bowler"), runs: 34, balls: 22, fours: 5, sixes: 0),
                ScorecardBatter(key: "b02", name: MockText.shown("Sample Opener E"), dismissal: MockText.shown("lbw b Sample Spinner"), runs: 12, balls: 14, fours: 1, sixes: 0),
                ScorecardBatter(key: "b03", name: striker.name, dismissal: "not out", runs: striker.runs, balls: striker.balls, fours: striker.fours, sixes: striker.sixes),
                ScorecardBatter(key: "b04", name: nonStriker.name, dismissal: "not out", runs: nonStriker.runs, balls: nonStriker.balls, fours: nonStriker.fours, sixes: nonStriker.sixes),
            ],
            bowling: [
                ScorecardBowler(key: "w01", name: bowler.name, balls: bowler.balls, maidens: 0, runs: bowler.runs, wickets: bowler.wickets, wides: 2, noballs: 0),
                ScorecardBowler(key: "w02", name: MockText.shown("Sample Spinner"), balls: 24, maidens: 0, runs: 29, wickets: 1, wides: 0, noballs: 1),
            ],
            extras: ScorecardExtras(byes: 0, legByes: 3, wides: 4, noBalls: 1, penalty: 0, total: 8),
            fallOfWickets: [
                FallOfWicket(key: "f01", runs: 41, wickets: 1, name: MockText.shown("Sample Opener E"), balls: 33),
                FallOfWicket(key: "f02", runs: 77, wickets: 2, name: MockText.shown("Sample Opener D"), balls: 52),
            ],
            yetToBat: [MockText.shown("Sample Batter F"), MockText.shown("Sample Batter G"), MockText.shown("Sample Batter H"), MockText.shown("Sample Batter I"), MockText.shown("Sample Batter J")]
        )
        return [first, chasing]
    }

    func openingCommentary() -> [CommentaryEntry] {
        [
            CommentaryEntry(id: "c0002", ball: "16.6", kind: .six, runs: 6, text: "\(bowler.name) to \(striker.name), SIX! Picked the slower ball and launched it over long-on.", at: Date(), innings: 2),
            CommentaryEntry(id: "c0001", ball: "16.5", kind: .run, runs: 1, text: "\(bowler.name) to \(nonStriker.name), 1 run, worked into the leg side.", at: Date(), innings: 2),
            CommentaryEntry(id: "c0000", ball: nil, kind: .info, runs: nil, text: MockText.shown("Demo feed: this match is simulated sample data."), at: Date(), innings: 2),
        ]
    }

    /// Bowls the next scripted ball; returns its commentary, or `nil` once the match is over.
    mutating func bowl() -> CommentaryEntry? {
        guard runs < target, wickets < 10, balls < 120, !script.isEmpty else { return nil }
        let outcome = script.removeFirst()
        balls += 1
        bowler.balls += 1
        let ball = "\((balls - 1) / 6).\((balls - 1) % 6 + 1)"
        let batter = striker.name
        let kind: CommentaryKind
        let text: String
        var scored = 0

        if outcome == "W" {
            wickets += 1
            bowler.wickets += 1
            striker.balls += 1
            kind = .wicket
            text = "\(bowler.name) to \(batter), OUT! Bowled — the off stump is cartwheeling."
            striker = (name: MockText.shown("Sample Batter \(Character(UnicodeScalar(64 + nextBatter)!))"), runs: 0, balls: 0, fours: 0, sixes: 0)
            nextBatter += 1
        } else {
            scored = Int(outcome) ?? 0
            runs += scored
            bowler.runs += scored
            striker.runs += scored
            striker.balls += 1
            switch scored {
            case 6:
                striker.sixes += 1
                kind = .six
                text = "\(bowler.name) to \(batter), SIX! Cleared the front leg and sent it into the stands."
            case 4:
                striker.fours += 1
                kind = .four
                text = "\(bowler.name) to \(batter), FOUR! Driven on the up through extra cover."
            case 0:
                kind = .dot
                text = "\(bowler.name) to \(batter), no run, beaten outside off."
            default:
                kind = .run
                text = "\(bowler.name) to \(batter), \(scored) run\(scored == 1 ? "" : "s"), pushed into the gap."
            }
            if scored % 2 == 1 { swap(&striker, &nonStriker) }
        }
        recent.append(outcome)
        if balls % 6 == 0 {
            swap(&striker, &nonStriker)
            bowler = (name: bowler.name == MockText.shown("Sample Bowler") ? MockText.shown("Sample Spinner") : MockText.shown("Sample Bowler"), balls: 18, runs: 30, wickets: 1)
        }
        return CommentaryEntry(
            id: String(format: "c%04d", 100 + balls), ball: ball, kind: kind, runs: scored,
            text: text, at: Date(), innings: 2
        )
    }
}

/// `-demoData` (DEBUG): the mocks' "Sample …" and "(demo data)" labels become made-up, presentable names for the app
/// video and the store screenshots. Previews, tests and `-useMockServices` keep the sample labels.
enum MockText {
    static func shown(_ text: String) -> String {
        guard AppConfig.demoData else { return text }
        if text.hasPrefix("Demo feed:") { return "Super Four: India need 34 off the last three overs to win." }
        var out = text.replacingOccurrences(of: " (demo data)", with: "")
        for (sample, name) in names where out.contains(sample) {
            out = out.replacingOccurrences(of: sample, with: name)
        }
        return out
    }

    /// Full sample labels only (each is matched whole), so the order doesn't matter.
    private static let names: [(String, String)] = [
        // India, chasing in the live match.
        ("Sample Batter A", "Arjun Mehra"), ("Sample Batter B", "Kabir Sethi"), ("Sample Batter C", "Rohan Bhatt"),
        ("Sample Batter D", "Nikhil Rao"), ("Sample Batter E", "Varun Malik"), ("Sample Batter F", "Aditya Kher"),
        ("Sample Batter G", "Sameer Joshi"), ("Sample Batter H", "Pranav Desai"), ("Sample Batter I", "Manav Arora"),
        ("Sample Batter J", "Ishaan Bedi"), ("Sample Batter K", "Yash Kapoor"), ("Sample Batter L", "Tarun Sinha"),
        ("Sample Opener D", "Siddharth Nair"), ("Sample Opener E", "Aakash Verma"),
        // Pakistan's attack in the live match, and the other scorecards.
        ("Sample Bowler", "Faizan Qureshi"), ("Sample Spinner", "Bilal Hashmi"), ("Sample Fielder", "Omar Javed"),
        ("Sample Opener A", "Pieter Venter"), ("Sample Opener B", "Sipho Ndlovu"),
        ("Sample Keeper", "Jack Fenwick"), ("Sample Quick", "Ben Harland"),
        ("Sample Qalandars", "Sialkot Qalandars"), ("Sample Kings", "Sukkur Kings"),
        ("Sample Stadium", "Dubai International Stadium"), ("Sample Oval", "Adelaide Oval"),
        ("Sample Ground", "Riverside Ground"), ("Sample Park", "Eden Park"), ("Sample Series", "T20I Series"),
    ]
}

