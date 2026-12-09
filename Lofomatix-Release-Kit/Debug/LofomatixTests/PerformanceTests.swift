import Foundation
import Observation
import Testing
@testable import Lofomatix

/// The round 9 speed-ups (PLAN.md §P.13) must not change what's on screen.
@Suite("Performance: cached lists and lookups")
@MainActor
struct PerformanceTests {
    private func fixtureMatches() throws -> [LiveMatch] {
        ESPNMapper.matches(from: try FeedFixtures.load("espn-scorepanel"), now: FeedFixtures.savedAt)
            .sorted(by: LiveDecoding.listOrder)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }

    @Test func cachedListsFollowMyTeamsChanges() async throws {
        let defaults = try #require(UserDefaults(suiteName: "perf-\(UUID().uuidString)"))
        let favorites = FavoriteTeamsStore(defaults: defaults, regionCode: "IN")
        favorites.set(["ZA"])
        let vm = LiveMatchesViewModel(repository: FeedStaticRepository(list: try fixtureMatches()), favorites: favorites)
        await vm.observe()
        #expect(vm.matches.map(\.title) == ["South Africa vs Bangladesh"])

        // Changing My teams after the lists were cached must show the new team's matches.
        favorites.set(["TH"])
        #expect(Set(vm.matches.map(\.title)) == ["Bhutan vs Thailand", "Bahrain vs Thailand"])
        #expect(vm.hiddenCount == vm.allMatches.count - 2)

        favorites.showAll = true
        #expect(vm.matches.count == vm.allMatches.count)
        #expect(vm.upcomingByDay.flatMap(\.matches).count == vm.upcoming.count)
    }

    @Test func listsNotifyWhenMyTeamsChange() async throws {
        let defaults = try #require(UserDefaults(suiteName: "perf-\(UUID().uuidString)"))
        let favorites = FavoriteTeamsStore(defaults: defaults, regionCode: "IN")
        favorites.set(["ZA"])
        let vm = LiveMatchesViewModel(repository: FeedStaticRepository(list: try fixtureMatches()), favorites: favorites)
        await vm.observe()
        let changed = Flag()
        withObservationTracking { _ = vm.matches } onChange: { changed.set() }
        favorites.set(["TH"])
        #expect(changed.value, "views reading the cached list must still redraw when My teams changes")
    }

    @Test func unchangedPollsDontRedraw() async throws {
        let list = try fixtureMatches()
        let repository = FeedPushRepository()
        let vm = LiveMatchesViewModel(repository: repository)
        let task = Task { await vm.observe() }
        defer { task.cancel() }

        repository.push(list)
        try await waitUntil { vm.allMatches.count == list.count }

        let changed = Flag()
        withObservationTracking {
            _ = vm.matches
            _ = vm.state
        } onChange: { changed.set() }
        repository.push(list)
        try await Task.sleep(for: .milliseconds(100))
        #expect(!changed.value, "the same scores again must not re-render the screens")

        repository.push(Array(list.dropFirst()))
        try await waitUntil { vm.allMatches.count == list.count - 1 }
        #expect(changed.value)
    }

    @Test func memoCacheKeepsNilAnswers() {
        let cache = MemoCache<String, String?>()
        var calls = 0
        for _ in 0..<3 {
            #expect(cache.value(for: "Sample Kings") { calls += 1; return nil } == nil)
        }
        #expect(calls == 1)
        #expect(cache.value(for: "India") { "IN" } == "IN")
    }

    @Test func cachedLookupsGiveTheSameAnswers() {
        for _ in 0..<2 {
            #expect(CricketNation.code(forTeamName: "India Women") == "IN")
            #expect(CricketNation.code(forTeamName: "Sri Lanka U19") == "LK")
            #expect(CricketNation.code(forTeamName: "Sample Kings") == nil)
            #expect(SeriesClassifier.kind(of: "Indian Premier League 2026") == .league)
            #expect(SeriesClassifier.kind(of: "India tour of Australia 2026-27") == .bilateral)
            #expect(SeriesClassifier.kind(of: "ICC Men's T20 World Cup") == .icc)
            #expect(SeriesClassifier.countries(of: "India tour of Australia 2026-27") == ["IN", "AU"])
            #expect(SeriesClassifier.countries(of: "Asia Cup 2026").contains("NP"))
            #expect(SeriesClassifier.nations(in: "Indian Premier League").isEmpty)
        }
    }

    @Test func sharedDateFormattersParseEveryFeedFormat() {
        let utc = TimeZone(identifier: "UTC")!
        func expected(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
            var c = Calendar(identifier: .gregorian)
            c.timeZone = utc
            return c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
        }
        for _ in 0..<2 {
            #expect(FeedJSON.date("2026-12-07T11:30Z") == expected(2026, 12, 7, 11, 30))
            #expect(FeedJSON.date("2026-12-07T11:30:00Z") == expected(2026, 12, 7, 11, 30))
            #expect(FeedJSON.date("2026-12-10T16:00:00.000000Z") == expected(2026, 12, 10, 16))
            #expect(FeedJSON.date("2026-12-10 16:00:00") == expected(2026, 12, 10, 16))
            #expect(FeedJSON.date("2026-12-10") == expected(2026, 12, 10))
            #expect(FeedJSON.date("not a date") == nil)
        }
        #expect(FeedJSON.espnDay(expected(2026, 12, 8, 23)) == "20261208")
        #expect(FeedJSON.isoDay(expected(2026, 12, 8)) == "2026-12-08")
    }
}

/// Set from an observation callback.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false
    var value: Bool { lock.withLock { raised } }
    func set() { lock.withLock { raised = true } }
}

/// A live feed the test pushes updates into, like a poll every 30 s.
@MainActor
private final class FeedPushRepository: LiveScoreRepositoryProtocol {
    private let stream: AsyncThrowingStream<[LiveMatch], Error>
    private let continuation: AsyncThrowingStream<[LiveMatch], Error>.Continuation

    init() {
        (stream, continuation) = AsyncThrowingStream.makeStream(of: [LiveMatch].self)
    }

    func push(_ list: [LiveMatch]) { continuation.yield(list) }

    func matches() -> AsyncThrowingStream<[LiveMatch], Error> { stream }
    func match(id: String) -> AsyncThrowingStream<LiveMatch?, Error> {
        AsyncThrowingStream { $0.finish() }
    }
    func commentary(matchID: String, limit: Int) -> AsyncThrowingStream<[CommentaryEntry], Error> {
        AsyncThrowingStream { $0.finish() }
    }
    func scorecard(matchID: String) -> AsyncThrowingStream<[InningsScorecard], Error> {
        AsyncThrowingStream { $0.finish() }
    }
}
