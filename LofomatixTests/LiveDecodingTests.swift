import Foundation
import Testing
@testable import Lofomatix

/// Decoding `/live` exactly as the backend tools write it (PLAN.md §P.3; sample taken from the scorer smoke test).
@Suite("Live decoding")
struct LiveDecodingTests {
    static let sampleNode: [String: Any] = [
        "title": "India vs Pakistan", "format": "T20", "status": "live", "statusText": "Pakistan batting first",
        "startTime": 1_796_626_798_524, "updatedAt": 1_796_626_807_419, "series": "Smoke Test Cup", "venue": "Dubai", "maxOvers": 20,
        "teams": [
            "home": ["name": "India", "short": "IND", "code": "IN"],
            "away": ["name": "Pakistan", "short": "PAK", "code": "PK"],
        ],
        "innings": ["i1": ["team": "away", "runs": 180, "wickets": 6, "balls": 120]],
        "current": [
            "batters": [
                "b1": ["name": "Babar", "runs": 1, "balls": 1, "fours": 0, "sixes": 0, "onStrike": false],
                "b2": ["name": "Shadab", "runs": 4, "balls": 1, "fours": 1, "sixes": 0, "onStrike": true],
            ],
            "bowler": ["name": "Hardik", "balls": 2, "runs": 4, "wickets": 1, "maidens": 0],
            "recent": ["1", "4", "wd", "0", "nb", "6", "2", "1", "W", "4"],
            "partnership": ["runs": 4, "balls": 1],
        ],
    ]

    static func sampleMatch() -> LiveMatch {
        LiveDecoding.match(id: "ind-pak", from: sampleNode)!
    }

    @Test func decodesTheScorerOutput() throws {
        let match = try #require(LiveDecoding.match(id: "ind-pak", from: Self.sampleNode))
        #expect(match.title == "India vs Pakistan")
        #expect(match.status == .live)
        #expect(match.maxOvers == 20)
        #expect(match.oversLimit == 20)
        #expect(match.home.flag == "🇮🇳")
        #expect(match.innings.count == 1)
        #expect(match.battingSide == .away)
        #expect(match.scoreLine(for: .away) == "180/6")
        #expect(match.oversLine(for: .away) == "(20.0)")
        #expect(match.scoreLine(for: .home) == nil)
        let current = try #require(match.current)
        #expect(current.batters.map(\.name) == ["Babar", "Shadab"])
        #expect(current.batters[1].onStrike)
        #expect(current.bowler?.oversText == "0.2")
        #expect(current.recent.count == 10)
        #expect(current.partnership == LivePartnership(runs: 4, balls: 1))
        #expect(match.startTime == Date(timeIntervalSince1970: 1_796_626_798.524))
    }

    @Test func chaseMaths() throws {
        var node = Self.sampleNode
        node["innings"] = [
            "i1": ["team": "away", "runs": 180, "wickets": 6, "balls": 120],
            "i2": ["team": "home", "runs": 147, "wickets": 4, "balls": 102, "target": 181],
        ]
        let match = try #require(LiveDecoding.match(id: "m", from: node))
        #expect(match.battingSide == .home)
        #expect(match.runsNeeded == 34)
        #expect(match.ballsRemaining == 18)
        #expect(match.requiredRunRate == 34 * 6 / 18.0)
        #expect(match.playableChase?.wickets == 6)
    }

    @Test func toleratesMissingOptionalParts() throws {
        let node: [String: Any] = [
            "status": "upcoming",
            "teams": ["home": ["name": "England"], "away": ["name": "West Indies", "short": "WI"]],
        ]
        let match = try #require(LiveDecoding.match(id: "cd-1", from: node))
        #expect(match.title == "England vs West Indies")
        #expect(match.home.short == "ENG")
        #expect(match.home.flag == "🏴󠁧󠁢󠁥󠁮󠁧󠁿")
        #expect(match.away.flag == "🌴")
        #expect(match.innings.isEmpty)
        #expect(match.current == nil)
        #expect(match.oversLimit == nil)
        #expect(match.playableChase == nil)
    }

    @Test func rejectsMatchesWithoutTeams() {
        #expect(LiveDecoding.match(id: "x", from: ["title": "Broken"]) == nil)
        #expect(LiveDecoding.match(id: "x", from: "nonsense") == nil)
    }

    @Test func listIsLiveThenUpcomingThenResults() {
        func node(_ status: String, start: Int) -> [String: Any] {
            ["status": status, "startTime": start, "teams": ["home": ["name": "A"], "away": ["name": "B"]]]
        }
        let matches = LiveDecoding.matches(from: [
            "done-old": node("completed", start: 1_000),
            "soon": node("upcoming", start: 5_000),
            "later": node("upcoming", start: 9_000),
            "now": node("live", start: 2_000),
            "done-new": node("completed", start: 3_000),
            "tea": node("break", start: 2_500),
        ])
        #expect(matches.map(\.id) == ["now", "tea", "soon", "later", "done-new", "done-old"])
    }

    @Test func commentaryNewestFirstAndLenient() {
        let entries = LiveDecoding.commentary(from: [
            "-Nb001": ["ball": "0.1", "kind": "four", "runs": 4, "text": "FOUR!", "at": 1_000, "innings": 1],
            "-Nb002": ["ball": "0.2", "kind": "noball", "runs": 7, "text": "No-ball and SIX!"],
            "-Nb003": ["kind": "mystery", "text": "Drinks break."],
            "-Nb004": ["kind": "dot", "text": "  "],
        ])
        #expect(entries.map(\.id) == ["-Nb003", "-Nb002", "-Nb001"])
        #expect(entries[0].kind == .info)
        #expect(entries[0].ball == nil)
        #expect(entries[1].runs == 7)
        #expect(entries[2].innings == 1)
    }
}

@Suite("Scorecards and predictions")
struct ScorecardAndPredictionTests {
    @Test func decodesAScorecardInOrder() throws {
        let cards = LiveDecoding.scorecards(from: [
            "i2": ["team": "home", "batting": ["b01": ["name": "Late", "dismissal": "not out", "runs": 3, "balls": 2]]],
            "i1": [
                "team": "away",
                "batting": [
                    "b10": ["name": "Ten", "dismissal": "b X", "runs": 1, "balls": 1, "fours": 0, "sixes": 0],
                    "b02": ["name": "Two", "dismissal": "c Y b X", "runs": 40, "balls": 30, "fours": 4, "sixes": 1],
                    "b01": ["name": "One", "dismissal": "not out", "runs": 70, "balls": 45, "fours": 7, "sixes": 3],
                ],
                "bowling": ["w02": ["name": "Spin", "balls": 24, "runs": 30, "wickets": 1], "w01": ["name": "Pace", "balls": 23, "maidens": 1, "runs": 41, "wickets": 2, "wides": 3, "noballs": 1]],
                "extras": ["b": 1, "lb": 2, "wd": 3, "nb": 1, "p": 0, "total": 7],
                "fow": ["f02": ["runs": 90, "wickets": 2, "name": "Ten", "balls": 70], "f01": ["runs": 12, "wickets": 1, "name": "Two", "balls": 15]],
                "yetToBat": ["Eleven", "Twelve"],
            ],
        ])
        #expect(cards.map(\.number) == [1, 2])
        let first = try #require(cards.first)
        #expect(first.team == .away)
        #expect(first.batting.map(\.name) == ["One", "Two", "Ten"])
        #expect(first.batting[0].isNotOut)
        #expect(!first.batting[1].isNotOut)
        #expect(first.bowling.map(\.name) == ["Pace", "Spin"])
        #expect(first.bowling[0].oversText == "3.5")
        #expect(first.extras?.breakdown == "(b 1, lb 2, w 3, nb 1)")
        #expect(first.fallOfWickets.map(\.text) == ["12-1 (Two, 2.3 ov)", "90-2 (Ten, 11.4 ov)"])
        #expect(first.yetToBat == ["Eleven", "Twelve"])
    }

    @Test func tossIsDecoded() throws {
        var node = LiveDecodingTests.sampleNode
        node["toss"] = "Pakistan won the toss and chose to bat"
        #expect(LiveDecoding.match(id: "m", from: node)?.toss == "Pakistan won the toss and chose to bat")
    }

    private func entry(_ id: String, _ kind: CommentaryKind, runs: Int? = nil) -> CommentaryEntry {
        CommentaryEntry(id: id, ball: nil, kind: kind, runs: runs, text: "x", at: nil, innings: 1)
    }

    @Test func predictionSettlesOnTheNextLegalBall() {
        var tracker = PredictionTracker()
        let start = [entry("c01", .run, runs: 1)]
        tracker.predict(.four, latestEntryID: "c01")
        #expect(tracker.settle(with: start) == nil)
        // A wide doesn't settle it…
        #expect(tracker.settle(with: [entry("c02", .wide, runs: 1)] + start) == nil)
        #expect(tracker.pending == .four)
        // …the next legal ball does.
        let result = tracker.settle(with: [entry("c03", .four, runs: 4), entry("c02", .wide, runs: 1)] + start)
        #expect(result == PredictionResult(prediction: .four, actual: .four, ball: nil))
        #expect(result?.isCorrect == true)
        #expect(tracker.pending == nil)
    }

    @Test func wrongReadIsNotCounted() {
        var tracker = PredictionTracker()
        tracker.predict(.six, latestEntryID: nil)
        let result = tracker.settle(with: [entry("c01", .dot)])
        #expect(result?.actual == .dot)
        #expect(result?.isCorrect == false)
    }

    @Test func outcomeMapping() {
        #expect(BallPrediction.outcome(of: entry("a", .run, runs: 0)) == .dot)
        #expect(BallPrediction.outcome(of: entry("a", .run, runs: 2)) == .runs)
        #expect(BallPrediction.outcome(of: entry("a", .wicket)) == .wicket)
        #expect(BallPrediction.outcome(of: entry("a", .noball, runs: 7)) == nil)
        #expect(BallPrediction.outcome(of: entry("a", .info)) == nil)
    }

    @Test @MainActor func predictionStatsPersist() throws {
        let defaults = try #require(UserDefaults(suiteName: "test.predictions.\(UUID().uuidString)"))
        let store = PredictionStore(defaults: defaults)
        store.record(PredictionResult(prediction: .six, actual: .six, ball: "1.1"))
        store.record(PredictionResult(prediction: .dot, actual: .runs, ball: "1.2"))
        #expect(store.stats == PredictionStats(made: 2, correct: 1, streak: 0, bestStreak: 1))
        #expect(store.stats.accuracy == 50)
        #expect(PredictionStore(defaults: defaults).stats == store.stats)
    }

    @Test @MainActor func matchCentreSettlesPredictionsFromCommentary() {
        let defaults = UserDefaults(suiteName: "test.mc.\(UUID().uuidString)")!
        let vm = MatchDetailViewModel(
            matchID: "m", initial: LiveDecodingTests.sampleMatch(),
            repository: MockLiveScoreRepository(), predictions: PredictionStore(defaults: defaults)
        )
        #expect(vm.section == .live)
        vm.apply([entry("c01", .dot)])
        vm.predict(.wicket)
        vm.apply([entry("c02", .wicket), entry("c01", .dot)])
        #expect(vm.lastPrediction?.isCorrect == true)
        #expect(vm.predictions?.stats.correct == 1)
        vm.commentaryFilter = .wickets
        #expect(vm.filteredCommentary.map(\.id) == ["c02"])
    }
}
