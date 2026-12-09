import Foundation
import Testing
@testable import Lofomatix

/// Trimmed real responses saved on 8 Dec 2026 (LofomatixTests/Fixtures).
enum FeedFixtures {
    static func load(_ name: String) throws -> Any {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/\(name).json")
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url))
    }

    static func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    /// 8 Dec 2026, 00:20 IST — when the fixtures were saved.
    static let savedAt = date("2026-12-07T18:50:00Z")
}

@Suite("ESPN mapping")
struct ESPNMapperTests {
    let matches: [LiveMatch]

    init() throws {
        matches = ESPNMapper.matches(from: try FeedFixtures.load("espn-scorepanel"), now: FeedFixtures.savedAt)
    }

    private func match(_ title: String) throws -> LiveMatch {
        try #require(matches.first { $0.title == title })
    }

    @Test func readsEveryEvent() {
        #expect(matches.count == 9)
        #expect(Set(matches.map(\.id)).count == 9)
    }

    @Test func mapsALiveODIChase() throws {
        let m = try match("South Africa vs Bangladesh")
        #expect(m.id == "es-24484-1525666")
        #expect(m.status == .live)
        #expect(m.format == "ODI")
        #expect(m.maxOvers == 50)
        #expect(m.series == "Bangladesh tour of South Africa 2026/27 · 3rd ODI")
        #expect(m.seriesID == "es-24484")
        #expect(m.venue == "Newlands, Cape Town")
        #expect(m.hostCountry == "ZA")
        #expect(m.home.short == "SA")
        #expect(m.home.flag == "🇿🇦")
        #expect(m.away.flag == "🇧🇩")
        #expect(m.statusText == "South Africa need 49 runs in 40 balls")
        #expect(m.innings.count == 2)
        #expect(m.innings[0].team == .away)
        #expect(m.innings[0].scoreText == "271/9")
        #expect(m.innings[0].balls == 300)
        #expect(m.innings[1].team == .home)
        #expect(m.innings[1].scoreText == "223/6")
        #expect(m.innings[1].balls == 43 * 6 + 2)
        #expect(m.target == 272)
        #expect(m.runsNeeded == 49)
        #expect(m.ballsRemaining == 40)
        #expect(m.playableChase != nil)
        #expect(m.hasBallByBall)
    }

    @Test func mapsAssociatesResultsAndFlags() throws {
        let m = try match("Jersey vs Kuwait")
        #expect(m.status == .completed)
        #expect(m.statusText == "Jersey won by 4 wkts (63b rem)")
        #expect(m.home.flag == "🇯🇪")
        #expect(m.away.flag == "🇰🇼")
        #expect(m.series?.hasPrefix("ICC Cricket World Cup Qualifier Play-off") == true)

        let t20 = try match("Bhutan vs Thailand")
        #expect(t20.format == "T20")
        #expect(t20.innings.map(\.scoreText) == ["101/9", "106/6"])
        #expect(t20.innings[1].target == 102)
    }

    @Test func mapsFirstClassStumpsAndUpcomingTests() throws {
        let shield = try match("Auckland vs Wellington")
        #expect(shield.status == .inningsBreak)
        #expect(shield.format == "First-class")
        #expect(shield.maxOvers == nil)
        #expect(shield.statusText.hasPrefix("Stumps"))
        #expect(shield.hostCountry == "NZ")

        let test = try match("Australia vs New Zealand")
        #expect(test.status == .upcoming)
        #expect(test.format == "Test")
        #expect(test.statusText == "Match yet to begin")
        #expect(test.innings.isEmpty)
        #expect(test.startTime == FeedFixtures.date("2026-12-09T02:20:00Z"))
    }

    @Test func internationalsOutrankDomesticMatches() throws {
        let odi = try match("South Africa vs Bangladesh")
        let domestic = try match("Peshawar Region Blues vs Islamabad Region")
        #expect(domestic.status == .live)
        #expect(odi.priority > domestic.priority)
        #expect(matches.sorted(by: LiveDecoding.listOrder).first?.id == odi.id)
    }

    @Test func franchiseMatchesFollowTheHostCountry() throws {
        let ilt20 = try match("Gulf Giants vs MI Emirates")
        #expect(ilt20.hostCountry == "AE")
        #expect(SeriesClassifier.countries(of: ilt20).contains("AE"))
        // Two nations playing abroad belong to their own countries, not the host.
        let qualifier = try match("Jersey vs Kuwait")
        #expect(SeriesClassifier.countries(of: qualifier) == ["JE", "KW"])
    }

    @Test func buildsSeriesFromCompetitions() throws {
        let series = ESPNMapper.series(from: try FeedFixtures.load("espn-scorepanel"))
        let tour = try #require(series.first { $0.id == "es-24484" })
        #expect(tour.name == "Bangladesh tour of South Africa 2026/27")
        #expect(tour.kind == .bilateral)
        #expect(tour.countries == ["ZA", "BD"])
        #expect(tour.startDate == FeedFixtures.date("2026-11-15T00:00:00Z"))
        #expect(series.first { $0.id == "es-21320" }?.kind == .icc)
        #expect(ESPNMapper.parseSeriesID("es-24484") == "24484")
        #expect(ESPNMapper.parseSeriesID("es-24484-1525666") == nil)
        #expect(ESPNMapper.parseMatchID("es-24484-1525666")! == ("24484", "1525666"))
    }

    @Test func readsALeagueDay() throws {
        let day = ESPNMapper.matches(from: try FeedFixtures.load("espn-league-day"), now: FeedFixtures.savedAt)
        let t20 = try #require(day.first)
        #expect(t20.id == "es-24484-1525667")
        #expect(t20.status == .upcoming)
        #expect(t20.format == "T20")
        #expect(t20.series == "Bangladesh tour of South Africa 2026/27 · 1st T20I")
    }

    @Test func parsesScoreStrings() {
        #expect(ESPNMapper.parseScore("223/6 (43.2/50 ov, target 272)") == (50, 272))
        #expect(ESPNMapper.parseScore("215/7 (55 ov)") == (nil, nil))
        #expect(ESPNMapper.parseScore("271/9") == (nil, nil))
        #expect(ESPNMapper.mapFormat("Other OD") == ("One-day", 50))
        #expect(ESPNMapper.mapFormat("Women's Test") == ("Test", nil))
        #expect(ESPNMapper.mapFormat("Twenty20") == ("T20", 20))
    }
}

@Suite("ESPN match centre")
struct ESPNCentreTests {
    let centre: MatchCentre

    init() throws {
        let list = ESPNMapper.matches(from: try FeedFixtures.load("espn-scorepanel"), now: FeedFixtures.savedAt)
        let base = list.first { $0.id == "es-24484-1525666" }
        centre = ESPNMapper.centre(from: try FeedFixtures.load("espn-summary"), base: base, now: FeedFixtures.savedAt)
    }

    @Test func liveMatchWithBattersAndBowler() throws {
        let m = try #require(centre.match)
        #expect(m.id == "es-24484-1525666")
        #expect(m.status == .live)
        #expect(m.toss == "Bangladesh won the toss and chose to bat")
        #expect(m.home.flag == "🇿🇦")
        let current = try #require(m.current)
        #expect(current.batters.count == 2)
        let striker = try #require(current.batters.first { $0.onStrike })
        #expect(striker.name == "Tristan Stubbs")
        #expect(striker.runs == 51)
        #expect(striker.balls == 44)
        #expect(current.bowler?.name == "Ripon Mondol")
        #expect(current.bowler?.wickets == 3)
        #expect(current.recent.count == 12)
        #expect(current.recent.last == "1")
        #expect(current.recent.contains("6"))
        #expect(current.recent.contains("wd"))
    }

    @Test func commentaryNewestFirst() throws {
        let entries = centre.commentary
        #expect(entries.count == 18)
        #expect(entries.first?.ball == "43.1")
        #expect(entries.first?.kind == .run)
        #expect(entries.first?.text.hasPrefix("Ripon Mondol is back in the attack. Mondol to Stubbs, 1 run") == true)
        #expect(entries.filter { $0.kind == .six }.count == 2)
        #expect(entries.filter { $0.kind == .wide }.count == 2)
        #expect(entries.map(\.id) == entries.map(\.id).sorted(by: >))
        // Extras before an over's first legal ball are labelled with that ball.
        #expect(entries.first { $0.kind == .wide && $0.ball?.hasPrefix("42") == true }?.ball == "42.1")
        // The predict-the-next-ball game can settle on these.
        #expect(BallPrediction.outcome(of: entries[0]) == .runs)
    }

    @Test func fullScorecard() throws {
        let cards = centre.scorecards
        #expect(cards.map(\.number) == [1, 2])
        let first = cards[0]
        #expect(first.team == .away)
        #expect(first.batting.count == 11)
        #expect(first.batting.first?.name == "Najmul Hossain Shanto")
        let naim = try #require(first.batting.first { $0.name == "Mohammad Naim" })
        #expect(naim.runs == 102)
        #expect(naim.balls == 111)
        #expect(naim.dismissal == "caught")
        #expect(first.bowling.count == 6)
        #expect(first.bowling.first?.name == "Lungi Ngidi")
        #expect(first.bowling.first?.balls == 32)
        #expect(first.extras?.total == 11)

        let second = cards[1]
        #expect(second.team == .home)
        #expect(second.batting.first { $0.name == "Tristan Stubbs" }?.isNotOut == true)
        #expect(second.batting.first { $0.name == "Jordan Hermann" }?.dismissal == "run out")
        #expect(second.yetToBat.contains("Quinton de Kock"))
        #expect(second.bowling.contains { $0.name == "Ripon Mondol" && $0.wickets == 3 })
    }
}

@Suite("SportMonks mapping")
struct SportMonksMapperTests {
    @Test func fixturesList() throws {
        let list = SportMonksMapper.fixtures(from: try FeedFixtures.load("sportmonks-fixtures"), now: FeedFixtures.savedAt)
        #expect(list.count == 3)

        let upcoming = try #require(list.first { $0.id == "sm-71039" })
        #expect(upcoming.title == "South Africa vs Bangladesh")
        #expect(upcoming.status == .upcoming)
        #expect(upcoming.statusText == "Match yet to begin")
        #expect(upcoming.format == "T20")
        #expect(upcoming.series == "Twenty20 International · 1st T20I")
        #expect(upcoming.startTime == FeedFixtures.date("2026-12-10T16:00:00Z"))
        #expect(upcoming.home.flag == "🇿🇦")

        let result = try #require(list.first { $0.id == "sm-71033" })
        #expect(result.status == .completed)
        #expect(result.statusText == "Australia won by 33 runs")
        #expect(result.innings.map(\.scoreText) == ["164", "131"])
        #expect(result.innings[0].team == .home)
        #expect(result.innings[1].target == 165)
    }

    @Test func statusesAndFormats() {
        #expect(SportMonksMapper.mapStatus("NS") == .upcoming)
        #expect(SportMonksMapper.mapStatus("1st Innings") == .live)
        #expect(SportMonksMapper.mapStatus("Innings Break") == .inningsBreak)
        #expect(SportMonksMapper.mapStatus("Stump Day 2") == .inningsBreak)
        #expect(SportMonksMapper.mapStatus("Finished") == .completed)
        #expect(SportMonksMapper.mapStatus("Aban.") == .completed)
        #expect(SportMonksMapper.mapFormat("4day") == ("First-class", nil))
    }

    @Test func centreScorecardAndCommentary() throws {
        let centre = SportMonksMapper.centre(from: try FeedFixtures.load("sportmonks-fixture"), now: FeedFixtures.savedAt)
        let match = try #require(centre.match)
        #expect(match.id == "sm-71033")
        #expect(match.toss == "Australia won the toss and chose to bat")
        #expect(match.venue?.hasPrefix("Manuka Oval") == true)

        #expect(centre.scorecards.map(\.number) == [1, 2])
        let first = centre.scorecards[0]
        #expect(first.team == .home)
        #expect(first.batting.count == 11)
        #expect(first.batting[0].name == "Mitchell Owen")
        #expect(first.batting[0].dismissal == "c Philip Salt b Sam Curran")
        #expect(first.batting.first { $0.name == "Mitchell Marsh" }?.runs == 105)
        #expect(first.batting.first { $0.name == "Jack Edwards" }?.dismissal == "run out (Philip Salt)")
        #expect(first.batting.first { $0.name == "Tim David" }?.dismissal == "c & b Liam Dawson")
        #expect(first.batting.first { $0.name == "Riley Meredith" }?.isNotOut == true)
        #expect(first.bowling.isEmpty == false)
        #expect(first.fallOfWickets.count == 10)
        #expect(first.fallOfWickets.first?.text == "33-1 (Mitchell Owen, 3.2 ov)")
        #expect(first.extras?.total == 164 - first.batting.reduce(0) { $0 + $1.runs })

        #expect(centre.commentary.count == 242)
        #expect(centre.commentary.first?.ball == "19.2")
        #expect(centre.commentary.first?.kind == .wicket)
        #expect(centre.commentary.first?.text == "Jack Edwards to Adil Rashid, Catch Out")
        #expect(centre.commentary.map(\.id) == centre.commentary.map(\.id).sorted(by: >))
    }
}

@Suite("Merging score sources")
@MainActor
struct MultiSourceTests {
    private func espnT20() throws -> LiveMatch {
        try #require(ESPNMapper.matches(from: try FeedFixtures.load("espn-league-day"), now: FeedFixtures.savedAt).first)
    }

    private func sportMonksT20() throws -> LiveMatch {
        try #require(SportMonksMapper.fixtures(from: try FeedFixtures.load("sportmonks-fixtures"), now: FeedFixtures.savedAt)
            .first { $0.id == "sm-71039" })
    }

    @Test func sportMonksWinsDuplicatesAndKeepsESPNsSeries() throws {
        let merged = MultiSourceLiveScoreRepository.merge([[try sportMonksT20()], [try espnT20()]])
        #expect(merged.matches.count == 1)
        let m = try #require(merged.matches.first)
        #expect(m.id == "sm-71039")
        #expect(m.series == "Bangladesh tour of South Africa 2026/27 · 1st T20I")
        #expect(m.seriesID == "es-24484")
        #expect(merged.aliases["sm-71039"] == ["es-24484-1525667"])
        #expect(merged.aliases["es-24484-1525667"] == ["sm-71039"])
    }

    @Test func theCopyFurtherIntoTheMatchWins() throws {
        var espn = try espnT20()
        espn.status = .live
        espn.innings = [LiveInnings(number: 1, team: .home, runs: 40, wickets: 1, balls: 25, target: nil, declared: false)]
        let merged = MultiSourceLiveScoreRepository.merge([[try sportMonksT20()], [espn]])
        #expect(merged.matches.count == 1)
        #expect(merged.matches.first?.id == espn.id)
        #expect(merged.matches.first?.status == .live)
    }

    @Test func differentMatchesStaySeparate() throws {
        let all = ESPNMapper.matches(from: try FeedFixtures.load("espn-scorepanel"), now: FeedFixtures.savedAt)
        let merged = MultiSourceLiveScoreRepository.merge([[try sportMonksT20()], all])
        #expect(merged.matches.count == all.count + 1)
    }

    @Test func aFailingSourceDoesNotBlankTheList() async throws {
        let espn = ESPNMapper.matches(from: try FeedFixtures.load("espn-scorepanel"), now: FeedFixtures.savedAt)
        let repo = MultiSourceLiveScoreRepository(sources: [
            .init(name: "scorer", repository: FeedFailingRepository(), owns: { _ in true }),
            .init(name: "espn", repository: FeedStaticRepository(list: espn), owns: { $0.hasPrefix("es-") }),
        ])
        var received: [LiveMatch] = []
        for try await list in repo.matches() {
            received = list
        }
        #expect(received.count == espn.count)
    }

    @Test func everySourceFailingReportsAnError() async {
        let repo = MultiSourceLiveScoreRepository(sources: [
            .init(name: "a", repository: FeedFailingRepository(), owns: { _ in true }),
            .init(name: "b", repository: FeedFailingRepository(), owns: { _ in false }),
        ])
        await #expect(throws: (any Error).self) {
            for try await _ in repo.matches() {}
        }
    }

    @Test func matchCentreFallsBackToTheDuplicate() async throws {
        let sm = try sportMonksT20()
        let es = try espnT20()
        let repo = MultiSourceLiveScoreRepository(sources: [
            .init(name: "sportmonks", repository: FeedFailingRepository(list: [sm]), owns: { $0.hasPrefix("sm-") }),
            .init(name: "espn", repository: FeedStaticRepository(list: [es]), owns: { $0.hasPrefix("es-") }),
        ])
        for try await _ in repo.matches() {}
        #expect(repo.aliases[sm.id] == [es.id])
        var seen: LiveMatch??
        for try await value in repo.match(id: sm.id) {
            seen = value
        }
        #expect(seen??.id == es.id)
    }
}

@Suite("My teams fallback")
@MainActor
struct MyTeamsFallbackTests {
    private func viewModel(following codes: Set<String>) async throws -> LiveMatchesViewModel {
        let defaults = try #require(UserDefaults(suiteName: "fallback-\(UUID().uuidString)"))
        let favorites = FavoriteTeamsStore(defaults: defaults, regionCode: "IN")
        favorites.set(codes)
        let list = ESPNMapper.matches(from: try FeedFixtures.load("espn-scorepanel"), now: FeedFixtures.savedAt)
        let vm = LiveMatchesViewModel(repository: FeedStaticRepository(list: list.sorted(by: LiveDecoding.listOrder)),
                                      favorites: favorites)
        await vm.observe()
        return vm
    }

    @Test func showsEverythingWhenMyTeamsHaveNothingOn() async throws {
        let vm = try await viewModel(following: ["IN"])
        #expect(vm.followedMatches.isEmpty)
        #expect(vm.isShowingEverythingAsFallback)
        #expect(vm.matches.count == vm.allMatches.count)
        #expect(vm.featured?.title == "South Africa vs Bangladesh")
    }

    @Test func keepsTheFilterWhenMyTeamsArePlaying() async throws {
        let vm = try await viewModel(following: ["ZA"])
        #expect(!vm.isShowingEverythingAsFallback)
        #expect(vm.matches.map(\.title) == ["South Africa vs Bangladesh"])
    }

    @Test func associatesCanBeFollowed() async throws {
        let vm = try await viewModel(following: ["TH"])
        #expect(!vm.isShowingEverythingAsFallback)
        #expect(Set(vm.matches.map(\.title)) == ["Bhutan vs Thailand", "Bahrain vs Thailand"])
        #expect(CricketNation.catalog.contains { $0.code == "KW" && $0.name == "Kuwait" })
    }
}

@Suite("Score feed client", .serialized)
@MainActor
struct ScoreFeedClientTests {
    private func makeClient() -> ScoreFeedClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FeedStubProtocol.self]
        return ScoreFeedClient(name: "test", session: URLSession(configuration: config), useDiskCache: false)
    }

    @Test func cachesWithinTTL() async throws {
        FeedStubProtocol.reset()
        FeedStubProtocol.responses["/a"] = (200, ["ok": 1])
        let client = makeClient()
        let url = URL(string: "https://feed.test/a")!
        _ = try await client.json(url, key: "a", ttl: 60)
        _ = try await client.json(url, key: "a", ttl: 60)
        #expect(client.requestCount == 1)
    }

    @Test func rateLimitIsReportedAndBacksOff() async throws {
        FeedStubProtocol.reset()
        FeedStubProtocol.responses["/limited"] = (429, ["message": "Too Many Attempts."])
        let client = makeClient()
        let url = URL(string: "https://feed.test/limited")!
        await #expect(throws: ScoreFeedError.rateLimited) { _ = try await client.json(url, key: "l", ttl: 60) }
        #expect(client.isRateLimited)
        await #expect(throws: ScoreFeedError.rateLimited) { _ = try await client.json(url, key: "l", ttl: 60) }
        #expect(client.requestCount == 1)
    }

    @Test func offlineReturnsTheLastGoodAnswer() async throws {
        FeedStubProtocol.reset()
        FeedStubProtocol.responses["/b"] = (200, ["score": "271/9"])
        let client = makeClient()
        let url = URL(string: "https://feed.test/b")!
        _ = try await client.json(url, key: "b", ttl: 0)
        FeedStubProtocol.responses["/b"] = nil
        let stale = try await client.json(url, key: "b", ttl: 0)
        #expect((stale as? [String: Any])?["score"] as? String == "271/9")
    }
}

// MARK: - Test doubles

@MainActor
final class FeedStaticRepository: LiveScoreRepositoryProtocol {
    let list: [LiveMatch]
    init(list: [LiveMatch]) { self.list = list }

    func matches() -> AsyncThrowingStream<[LiveMatch], Error> {
        AsyncThrowingStream { $0.yield(list); $0.finish() }
    }
    func match(id: String) -> AsyncThrowingStream<LiveMatch?, Error> {
        let match = list.first { $0.id == id }
        return AsyncThrowingStream { $0.yield(match); $0.finish() }
    }
    func commentary(matchID: String, limit: Int) -> AsyncThrowingStream<[CommentaryEntry], Error> {
        AsyncThrowingStream { $0.yield([]); $0.finish() }
    }
    func scorecard(matchID: String) -> AsyncThrowingStream<[InningsScorecard], Error> {
        AsyncThrowingStream { $0.yield([]); $0.finish() }
    }
}

/// Lists `list` (if any), but every match-centre call fails.
@MainActor
final class FeedFailingRepository: LiveScoreRepositoryProtocol {
    let list: [LiveMatch]?
    init(list: [LiveMatch]? = nil) { self.list = list }

    func matches() -> AsyncThrowingStream<[LiveMatch], Error> {
        let list = list
        return AsyncThrowingStream {
            if let list { $0.yield(list); $0.finish() } else { $0.finish(throwing: ScoreFeedError.rateLimited) }
        }
    }
    func match(id: String) -> AsyncThrowingStream<LiveMatch?, Error> {
        AsyncThrowingStream { $0.finish(throwing: ScoreFeedError.rateLimited) }
    }
    func commentary(matchID: String, limit: Int) -> AsyncThrowingStream<[CommentaryEntry], Error> {
        AsyncThrowingStream { $0.finish(throwing: ScoreFeedError.rateLimited) }
    }
    func scorecard(matchID: String) -> AsyncThrowingStream<[InningsScorecard], Error> {
        AsyncThrowingStream { $0.finish(throwing: ScoreFeedError.rateLimited) }
    }
}

/// Canned feed responses by URL path: (status, JSON body). Missing path = offline.
final class FeedStubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responses: [String: (Int, [String: Any])] = [:]

    static func reset() { responses = [:] }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        guard let (status, body) = Self.responses[url.path] else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
