import Foundation
import Testing
@testable import Lofomatix

/// Logic behind the "Honours Board" views (PLAN.md §P.12).
@Suite("Honours Board helpers")
@MainActor
struct HonoursBoardTests {
    private func match(status: LiveMatchStatus, text: String, innings: [LiveInnings] = []) -> LiveMatch {
        LiveMatch(id: "t", title: "New Zealand vs South Africa", series: "Sample", venue: nil, format: "T20",
                  status: status, statusText: text, startTime: nil, updatedAt: nil, priority: 0, maxOvers: 20,
                  home: LiveTeam(name: "New Zealand", short: "NZ", code: "NZ"),
                  away: LiveTeam(name: "South Africa", short: "SA", code: "ZA"),
                  innings: innings, current: nil)
    }

    @Test func winnerIsReadFromTheResultLine() {
        #expect(match(status: .completed, text: "New Zealand won by 6 wickets").winningSide == .home)
        #expect(match(status: .completed, text: "South Africa won by 12 runs").winningSide == .away)
        #expect(match(status: .completed, text: "SA won by 12 runs").winningSide == .away)
        #expect(match(status: .completed, text: "Match tied").winningSide == nil)
        #expect(match(status: .completed, text: "No result").winningSide == nil)
        // Not finished: no winner even if the text says so.
        #expect(match(status: .live, text: "New Zealand won the toss").winningSide == nil)
    }

    @Test func spokenSummaryReadsScoresInWords() {
        let live = match(status: .live, text: "New Zealand need 12 runs in 6 balls", innings: [
            LiveInnings(number: 1, team: .away, runs: 171, wickets: 7, balls: 120, target: nil, declared: false),
            LiveInnings(number: 2, team: .home, runs: 160, wickets: 10, balls: 114, target: 172, declared: false),
        ])
        let text = live.spokenSummary
        #expect(text.hasPrefix("Live"))
        #expect(text.contains("South Africa 171 for 7 in 20.0 overs"))
        #expect(text.contains("New Zealand 160 all out in 19.0 overs"))
        #expect(text.hasSuffix("New Zealand need 12 runs in 6 balls"))
        #expect(!text.contains("/"))
    }

    @Test func clubColoursAreStableAndNationsKeepTheirKit() {
        let club = LiveTeam(name: "Sample Kings", short: "SK", code: nil)
        let first = TeamKit.stableIndex(club.name, count: 8)
        #expect(first == TeamKit.stableIndex("sample kings", count: 8))
        #expect((0..<8).contains(first))
        #expect(TeamKit.nationCode(LiveTeam(name: "England", short: "ENG", code: "GB")) == "EN")
        #expect(TeamKit.nationCode(LiveTeam(name: "West Indies", short: "WI", code: nil)) == "WI")
        #expect(TeamKit.nationCode(LiveTeam(name: "India A Women", short: "IN-AW", code: "IN")) == "IN")
        #expect(TeamKit.nationCode(club) == nil)
    }

    @Test func overMarkersSitBetweenOvers() {
        func entry(_ ball: String?) -> CommentaryEntry {
            CommentaryEntry(id: UUID().uuidString, ball: ball, kind: .run, runs: 1, text: "", at: nil, innings: 1)
        }
        #expect(CommentaryTimeline.endedOver(newer: entry("18.1"), older: entry("17.6")) == 18)
        #expect(CommentaryTimeline.endedOver(newer: entry("17.6"), older: entry("17.5")) == nil)
        #expect(CommentaryTimeline.endedOver(newer: entry("0.2"), older: entry("0.1")) == nil)
        #expect(CommentaryTimeline.endedOver(newer: entry("1.1"), older: entry("0.6")) == 1)
        #expect(CommentaryTimeline.endedOver(newer: entry(nil), older: entry("0.6")) == nil)
    }

    @Test func ballTokensSpeakAndShowTheScorebookDot() {
        #expect(BallToken.display("0") == "•")
        #expect(BallToken.display("wd") == "wd")
        #expect(BallToken.display("w") == "W")
        #expect(BallToken.spoken("0") == "dot ball")
        #expect(BallToken.spoken("W") == "wicket")
        #expect(BallToken.spoken("2b") == "2 byes")
        #expect(BallToken.spoken("3") == "3 runs")
    }

    @Test func seriesProgressIsClamped() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let series = CricketSeries(id: "s", name: "Sample Series", startDate: start, endDate: start.addingTimeInterval(10 * 86_400),
                                   odi: 3, t20: 2, test: 0, matchCount: 5)
        #expect(series.progress(now: start.addingTimeInterval(-86_400)) == 0)
        #expect(series.progress(now: start.addingTimeInterval(5 * 86_400)) == 0.5)
        #expect(series.progress(now: start.addingTimeInterval(20 * 86_400)) == 1)
        #expect(series.formatsText == "3 ODI · 2 T20")
    }
}
