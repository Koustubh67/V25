import Foundation
import Testing
@testable import Lofomatix

/// The backend's CricketData fixtures (one source of truth for the JS and Swift mappers).
enum CricketDataFixtures {
    static func load(_ name: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("backend/test/fixtures/\(name).json")
        let data = try Data(contentsOf: url)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

@Suite("CricketData mapping")
struct CricketDataMapperTests {
    @Test func mapsALiveChase() throws {
        let root = try CricketDataFixtures.load("cricketdata-currentMatches.sample")
        let matches = CricketDataMapper.matches(from: root["data"])
        let match = try #require(matches.first { $0.title == "India vs Pakistan" })

        #expect(match.id == "cd-7c1e2a90-1111-4c5e-9b0a-ind000pak001")
        #expect(match.status == .live)
        #expect(match.format == "T20")
        #expect(match.maxOvers == 20)
        #expect(match.series == "4th Match, Group A, Asia Cup 2026")
        #expect(match.seriesID == "a1b2c3d4-0000-4000-8000-asiacup2026")
        #expect(match.home.short == "IND")
        #expect(match.home.flag == "🇮🇳")
        #expect(match.innings.map(\.team) == [.away, .home])
        #expect(match.innings[1].balls == 98)
        #expect(match.target == 173)
        #expect(match.runsNeeded == 34)
        #expect(match.ballsRemaining == 22)
        #expect(match.startTime == ISO8601DateFormatter().date(from: "2026-12-07T14:00:00Z"))
        #expect(!match.hasBallByBall)
    }

    @Test func mapsAFinishedTestWithEnglandFlag() throws {
        let root = try CricketDataFixtures.load("cricketdata-currentMatches.sample")
        let match = try #require(CricketDataMapper.matches(from: root["data"]).first { $0.format == "Test" })
        #expect(match.status == .completed)
        #expect(match.maxOvers == nil)
        #expect(match.innings.count == 4)
        #expect(match.away.code == nil)
        #expect(match.away.flag == "🏴󠁧󠁢󠁥󠁮󠁧󠁿")
        // Fourth-innings target: (371 + 349) − 286 + 1.
        #expect(match.innings[3].target == 435)
    }

    @Test func statusAndOvers() {
        #expect(CricketDataMapper.mapStatus(["matchStarted": true, "matchEnded": false, "status": "Innings Break"]) == .inningsBreak)
        #expect(CricketDataMapper.mapStatus(["matchStarted": true, "matchEnded": false, "status": "Stumps - Day 1"]) == .inningsBreak)
        #expect(CricketDataMapper.mapStatus(["matchStarted": false]) == .upcoming)
        #expect(CricketDataMapper.mapStatus(["matchStarted": true, "matchEnded": true]) == .completed)
        #expect(CricketDataMapper.oversToBalls(16.2) == 98)
        #expect(CricketDataMapper.oversToBalls("19.5") == 119)
        #expect(CricketDataMapper.oversToBalls(20) == 120)
        #expect(CricketDataMapper.oversToBalls(nil) == 0)
    }

    @Test func datesAndToss() throws {
        let utc = TimeZone(identifier: "UTC")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let iso = try #require(CricketDataMapper.parseDay("2026-12-07", reference: nil))
        #expect(calendar.dateComponents([.year, .month, .day], from: iso) == DateComponents(year: 2026, month: 12, day: 7))
        let start = try #require(CricketDataMapper.parseDay("Nov 25", reference: Date(timeIntervalSince1970: 1_795_000_000)))
        let end = try #require(CricketDataMapper.parseDay("Jan 10", reference: start))
        #expect(end > start)
        #expect(calendar.component(.month, from: end) == 1)
        #expect(CricketDataMapper.parseDay("", reference: nil) == nil)
        #expect(CricketDataMapper.tossText(winner: "pakistan", choice: "bat") == "Pakistan won the toss and chose to bat")
        #expect(CricketDataMapper.tossText(winner: "Sri Lanka", choice: "fielding") == "Sri Lanka won the toss and chose to bowl")
        #expect(CricketDataMapper.tossText(winner: nil, choice: "bat") == nil)
    }

    @Test func mapsTheScorecard() throws {
        let root = try CricketDataFixtures.load("cricketdata-match_scorecard.sample")
        let live = try #require(CricketDataMapper.match(from: root["data"]))
        let (cards, toss) = CricketDataMapper.scorecards(from: root["data"], match: live)
        #expect(toss == "Pakistan won the toss and chose to bat")
        let first = try #require(cards.first)
        #expect(first.team == .away)
        #expect(first.batting.first?.name == "Babar Azam")
        #expect(first.batting.first?.dismissal == "c Ravindra Jadeja b Jasprit Bumrah")
        #expect(first.bowling.isEmpty == false)
        #expect(cards.count == 2)
    }

    @Test func mapsSeriesAndSeriesInfo() throws {
        let list = CricketDataMapper.series(from: [
            ["id": "s1", "name": "Indian Premier League 2027", "startDate": "2027-03-20", "endDate": "May 30", "t20": 74, "matches": 74],
            ["id": "s2", "name": "India tour of Australia, 2026-27", "startDate": "2026-12-20", "endDate": "Jan 15", "odi": 3, "t20": 5],
            ["name": "No id"],
        ])
        #expect(list.map(\.id) == ["s1", "s2"])
        #expect(list[0].kind == .league)
        #expect(list[0].countries == ["IN"])
        #expect(list[1].kind == .bilateral)
        #expect(list[1].countries == ["IN", "AU"])
        #expect(try #require(list[1].endDate) > (try #require(list[1].startDate)))

        let info = CricketDataMapper.seriesInfo(from: [
            "info": ["name": "India tour of Australia, 2026-27", "startdate": "2026-12-20", "enddate": "Jan 15", "odi": 3, "t20": 5],
            "matchList": [
                ["id": "m1", "name": "Australia vs India, 1st ODI", "matchType": "odi", "teams": ["Australia", "India"],
                 "dateTimeGMT": "2026-12-20T03:30:00", "matchStarted": false, "matchEnded": false, "status": "Match not started"],
            ],
        ], id: "s2")
        #expect(info.series?.name == "India tour of Australia, 2026-27")
        #expect(info.matches.first?.id == "cd-m1")
        #expect(info.matches.first?.seriesID == "s2")
        #expect(info.matches.first?.status == .upcoming)
    }

    @Test func leagueMatchesGetTheirSeriesName() {
        let match = CricketDataMapper.match(from: [
            "id": "x", "name": "Mumbai Indians vs Chennai Super Kings, 12th Match", "matchType": "t20",
            "teams": ["Mumbai Indians", "Chennai Super Kings"], "series_id": "ipl", "matchStarted": false,
        ])!
        let named = CricketDataLiveScoreRepository.named(match, names: ["ipl": "Indian Premier League 2027"])
        #expect(named.series == "Indian Premier League 2027 · 12th Match")
        #expect(SeriesClassifier.countries(of: named) == ["IN"])
        #expect(named.home.code == nil)
        #expect(named.home.short == "MUM")
    }
}

@Suite("Series classifier and My teams")
struct SeriesClassifierTests {
    @Test func classifiesSeries() {
        #expect(SeriesClassifier.kind(of: "ICC Men's T20 World Cup 2028") == .icc)
        #expect(SeriesClassifier.kind(of: "Asia Cup 2027") == .multiNation)
        #expect(SeriesClassifier.countries(of: "Asia Cup 2027").isSuperset(of: ["IN", "PK", "LK", "BD", "AF"]))
        #expect(SeriesClassifier.kind(of: "Pakistan Super League 2027") == .league)
        #expect(SeriesClassifier.countries(of: "Pakistan Super League 2027") == ["PK"])
        #expect(SeriesClassifier.kind(of: "Big Bash League 2026-27") == .league)
        #expect(SeriesClassifier.kind(of: "Ranji Trophy 2026-27") == .domestic)
        #expect(SeriesClassifier.countries(of: "Sheffield Shield 2026-27") == ["AU"])
        #expect(SeriesClassifier.kind(of: "Sri Lanka tour of England, 2027") == .bilateral)
        #expect(SeriesClassifier.countries(of: "West Indies tour of South Africa 2027") == ["WI", "ZA"])
        // "india" inside "indian" doesn't count as a nation on its own…
        #expect(SeriesClassifier.nations(in: "Indian Premier League") == [])
    }

    @Test func teamNamesToNations() {
        #expect(CricketNation.code(forTeamName: "India Women") == "IN")
        #expect(CricketNation.code(forTeamName: "Pakistan A") == "PK")
        #expect(CricketNation.code(forTeamName: "Sri Lanka U19") == "LK")
        #expect(CricketNation.code(forTeamName: "England") == "EN")
        #expect(CricketNation.code(forTeamName: "United Arab Emirates") == "AE")
        #expect(CricketNation.code(forTeamName: "Mumbai Indians") == nil)
    }

    @Test @MainActor func favoritesFilterMatchesAndSeries() throws {
        let defaults = try #require(UserDefaults(suiteName: "test.fav.\(UUID().uuidString)"))
        let store = FavoriteTeamsStore(defaults: defaults, regionCode: "PK")
        #expect(store.codes == ["PK"])
        #expect(!store.hasChosen)

        store.set(["IN"])
        #expect(store.hasChosen)
        let fixtures = MockLiveScoreRepository.fixtures
        let tour = try #require(fixtures.first { $0.id == "mock-ind-aus-1" })
        let psl = try #require(fixtures.first { $0.id == "mock-psl-1" })
        let ashes = try #require(fixtures.first { $0.id == "mock-upcoming" })
        #expect(store.follows(tour))
        #expect(!store.follows(psl))
        #expect(!store.follows(ashes))

        store.toggle("PK")
        #expect(store.follows(psl))
        store.toggle("PK")
        store.toggle("IN") // can't remove the last team
        #expect(store.codes == ["IN"])

        let wtc = try #require(MockSeriesRepository.series.first { $0.id == "mock-wtc" })
        let bbl = try #require(MockSeriesRepository.series.first { $0.id == "mock-bbl" })
        #expect(store.follows(wtc))
        #expect(!store.follows(bbl))

        // Persisted.
        let reloaded = FavoriteTeamsStore(defaults: defaults, regionCode: "AU")
        #expect(reloaded.codes == ["IN"])
        #expect(reloaded.hasChosen)
    }

    @Test func defaultTeamFromRegion() {
        #expect(FavoriteTeamsStore.defaultCodes(regionCode: "GB") == ["EN"])
        #expect(FavoriteTeamsStore.defaultCodes(regionCode: "au") == ["AU"])
        #expect(FavoriteTeamsStore.defaultCodes(regionCode: "FR") == ["IN"])
        #expect(FavoriteTeamsStore.defaultCodes(regionCode: nil) == ["IN"])
    }

    @Test @MainActor func listViewModelFiltersByMyTeams() async throws {
        let defaults = try #require(UserDefaults(suiteName: "test.feed.\(UUID().uuidString)"))
        let store = FavoriteTeamsStore(defaults: defaults, regionCode: "IN")
        let vm = LiveMatchesViewModel(repository: MockLiveScoreRepository(tickInterval: .seconds(60)), favorites: store)
        let task = Task { await vm.observe() }
        defer { task.cancel() }
        for _ in 0..<50 where vm.allMatches.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(vm.allMatches.count == 5)
        #expect(Set(vm.matches.map(\.id)) == ["mock-live", "mock-ind-aus-1"])
        #expect(vm.hiddenCount == 3)
        store.showAll = true
        #expect(vm.matches.count == 5)
        #expect(vm.hiddenCount == 0)
    }
}

@Suite("CricketData client and repositories", .serialized)
struct CricketDataClientTests {
    @Test @MainActor func cachesAndReportsUsage() async throws {
        StubProtocol.reset()
        StubProtocol.responses["/v1/currentMatches"] = .json(["status": "success", "data": [["id": "a"]], "info": ["hitsToday": 7, "hitsLimit": 100]])
        let client = makeClient()
        _ = try await client.fetch("currentMatches", ["offset": "0"], ttl: 60)
        let second = try await client.fetch("currentMatches", ["offset": "0"], ttl: 60)
        #expect(client.requestCount == 1)
        #expect((second as? [[String: Any]])?.first?["id"] as? String == "a")
        #expect(client.usage == CricketDataClient.Usage(hitsToday: 7, hitsLimit: 100))
        #expect(StubProtocol.lastQuery?.contains("apikey=test-key") == true)
    }

    @Test @MainActor func mapsFailuresAndServesStaleWhenOffline() async throws {
        StubProtocol.reset()
        let client = makeClient()

        StubProtocol.responses["/v1/series"] = .json(["status": "failure", "reason": "hits today exceeded hits limit"])
        await #expect(throws: CricketDataError.limitReached) {
            _ = try await client.fetch("series", [:], ttl: 60)
        }

        StubProtocol.responses["/v1/match_info"] = .json(["status": "success", "data": ["id": "m"]])
        _ = try await client.fetch("match_info", ["id": "m"], ttl: 0)
        StubProtocol.responses["/v1/match_info"] = .offline
        let stale = try await client.fetch("match_info", ["id": "m"], ttl: 0)
        #expect((stale as? [String: Any])?["id"] as? String == "m")
    }

    @Test @MainActor func compositeKeepsScoresWhenTheScorerFeedFails() async throws {
        let composite = CompositeLiveScoreRepository(api: MockLiveScoreRepository(tickInterval: .seconds(60)), feed: FailingLiveRepository())
        var iterator = composite.matches().makeAsyncIterator()
        let first = try await iterator.next()
        #expect(first?.count == 5)
    }

    @Test func fixtureWindow() {
        let now = Date()
        func match(_ status: LiveMatchStatus, _ offsetDays: Double) -> LiveMatch {
            var m = MockLiveScoreRepository.upcoming
            m.status = status
            m.startTime = now.addingTimeInterval(offsetDays * 86_400)
            return m
        }
        #expect(CricketDataLiveScoreRepository.isRecentOrSoon(match(.upcoming, 5), now: now))
        #expect(!CricketDataLiveScoreRepository.isRecentOrSoon(match(.upcoming, 40), now: now))
        #expect(CricketDataLiveScoreRepository.isRecentOrSoon(match(.completed, -2), now: now))
        #expect(!CricketDataLiveScoreRepository.isRecentOrSoon(match(.completed, -10), now: now))
        #expect(CricketDataLiveScoreRepository.isRecentOrSoon(match(.live, -10), now: now))
    }

    @MainActor private func makeClient() -> CricketDataClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return CricketDataClient(apiKey: "test-key", session: URLSession(configuration: config), cacheDirectory: nil)
    }
}

@MainActor
private final class FailingLiveRepository: LiveScoreRepositoryProtocol {
    func matches() -> AsyncThrowingStream<[LiveMatch], Error> { AsyncThrowingStream { $0.finish(throwing: AppError.rejected) } }
    func match(id: String) -> AsyncThrowingStream<LiveMatch?, Error> { AsyncThrowingStream { $0.finish(throwing: AppError.rejected) } }
    func commentary(matchID: String, limit: Int) -> AsyncThrowingStream<[CommentaryEntry], Error> { AsyncThrowingStream { $0.finish() } }
    func scorecard(matchID: String) -> AsyncThrowingStream<[InningsScorecard], Error> { AsyncThrowingStream { $0.finish() } }
}

/// Canned CricketData responses, keyed by URL path.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    enum Response {
        case json([String: Any])
        case offline
    }

    nonisolated(unsafe) static var responses: [String: Response] = [:]
    nonisolated(unsafe) static var lastQuery: String?

    static func reset() {
        responses = [:]
        lastQuery = nil
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        Self.lastQuery = url.query
        switch Self.responses[url.path] {
        case .json(let body)?:
            let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case .offline?, nil:
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        }
    }

    override func stopLoading() {}
}
