import Foundation

/// A series and its fixtures.
struct SeriesDetail: Sendable, Equatable {
    var series: CricketSeries?
    var matches: [LiveMatch]
}

/// Tournaments, tours and leagues (World Cups, Asia Cup, bilateral tours, IPL / PSL / BBL…, domestic).
@MainActor
protocol SeriesRepositoryProtocol: AnyObject {
    /// Ongoing and upcoming series, ongoing first, then by start date.
    func allSeries() async throws -> [CricketSeries]
    /// One series with every fixture and result.
    func series(id: String) async throws -> SeriesDetail
}

extension LiveScoreRepositoryProtocol {
    func refresh() {}
}

// MARK: - CricketData series

@MainActor
final class CricketDataSeriesRepository: SeriesRepositoryProtocol {
    static let pageSize = 25
    static let pages = 3

    private let client: CricketDataClient

    init(client: CricketDataClient) {
        self.client = client
    }

    func allSeries() async throws -> [CricketSeries] {
        var all: [CricketSeries] = []
        for page in 0..<Self.pages {
            let data: Any
            do {
                data = try await client.fetch("series", ["offset": String(page * Self.pageSize)], ttl: 12 * 3600)
            } catch {
                // The first page is required; later pages are a bonus.
                if page == 0 { throw error }
                break
            }
            let items = CricketDataMapper.series(from: data)
            all += items
            if items.count < Self.pageSize { break }
        }
        return Self.ordered(all)
    }

    func series(id: String) async throws -> SeriesDetail {
        let data = try await client.fetch("series_info", ["id": id], ttl: 3 * 3600)
        let parsed = CricketDataMapper.seriesInfo(from: data, id: id)
        return SeriesDetail(series: parsed.series, matches: parsed.matches.sorted(by: LiveDecoding.listOrder))
    }

    /// Unique, still running or still to come; ongoing first, then soonest.
    nonisolated static func ordered(_ series: [CricketSeries], now: Date = Date()) -> [CricketSeries] {
        var seen = Set<String>()
        return series
            .filter { seen.insert($0.id).inserted && $0.isOngoingOrUpcoming(now: now) }
            .sorted { a, b in
                let aOn = a.isOngoing(now: now), bOn = b.isOngoing(now: now)
                if aOn != bOn { return aOn }
                return (a.startDate ?? .distantFuture) < (b.startDate ?? .distantFuture)
            }
    }
}

// MARK: - CricketData live scores

/// Scores straight from CricketData.org: `currentMatches` (live and just-finished matches, polled every minute while
/// anything is in play) plus the fixture lists of the series the player follows. No ball-by-ball commentary.
@MainActor
final class CricketDataLiveScoreRepository: LiveScoreRepositoryProtocol {
    static let liveInterval: TimeInterval = 60
    static let idleInterval: TimeInterval = 15 * 60
    /// How many followed series contribute fixtures (each costs one hit per 3 hours).
    static let scheduleSeriesLimit = 5

    private let client: CricketDataClient
    private let seriesRepository: SeriesRepositoryProtocol
    private let favorites: FavoriteTeamsStore?
    private var latest: [String: LiveMatch] = [:]
    private var refreshRequested = false

    init(client: CricketDataClient, series: SeriesRepositoryProtocol, favorites: FavoriteTeamsStore?) {
        self.client = client
        self.seriesRepository = series
        self.favorites = favorites
    }

    func refresh() {
        refreshRequested = true
    }

    func matches() -> AsyncThrowingStream<[LiveMatch], Error> {
        poll { [weak self] in
            guard let self else { return nil }
            let list = try await self.loadMatches()
            return (list, list.contains { $0.status.isInPlay })
        }
    }

    func match(id: String) -> AsyncThrowingStream<LiveMatch?, Error> {
        poll { [weak self] in
            guard let self else { return nil }
            let match = try await self.loadMatch(id: id)
            return (match, match?.status.isInPlay == true)
        }
    }

    /// CricketData has no text commentary; the match centre explains that.
    func commentary(matchID: String, limit: Int) -> AsyncThrowingStream<[CommentaryEntry], Error> {
        AsyncThrowingStream { continuation in
            continuation.yield([])
            continuation.finish()
        }
    }

    /// `match_scorecard` (paid plans). If the plan doesn't include it, the innings totals are shown instead.
    func scorecard(matchID: String) -> AsyncThrowingStream<[InningsScorecard], Error> {
        AsyncThrowingStream { continuation in
            let task = Task { @MainActor [weak self] in
                while !Task.isCancelled, let self {
                    let match = self.latest[matchID]
                    let inPlay = match?.status.isInPlay ?? false
                    do {
                        let data = try await self.client.fetch(
                            "match_scorecard", ["id": Self.rawID(matchID)], ttl: inPlay ? Self.liveInterval - 5 : 3600
                        )
                        continuation.yield(CricketDataMapper.scorecards(from: data, match: match).cards)
                    } catch {
                        continuation.yield([])
                        break
                    }
                    guard inPlay else { break }
                    await self.wait(Self.liveInterval)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Loading

    private func loadMatches() async throws -> [LiveMatch] {
        let data = try await client.fetch("currentMatches", ["offset": "0"], ttl: Self.liveInterval - 5)
        let current = CricketDataMapper.matches(from: data)
        var byID: [String: LiveMatch] = [:]
        for match in current where byID[match.id] == nil {
            byID[match.id] = match
        }

        // Fixtures of the followed series, and real series names for league matches.
        if let allSeries = try? await seriesRepository.allSeries() {
            let names = Dictionary(allSeries.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            for (id, match) in byID {
                byID[id] = Self.named(match, names: names)
            }
            let followed = allSeries.filter { favorites?.follows($0) ?? true }.prefix(Self.scheduleSeriesLimit)
            for series in followed {
                guard let detail = try? await seriesRepository.series(id: series.id) else { continue }
                for match in detail.matches where byID[match.id] == nil && Self.isRecentOrSoon(match) {
                    byID[match.id] = Self.named(match, names: names)
                }
            }
        }

        latest = byID
        return byID.values.sorted(by: LiveDecoding.listOrder)
    }

    private func loadMatch(id: String) async throws -> LiveMatch? {
        if let known = latest[id], !known.status.isInPlay {
            return known
        }
        if latest[id] != nil {
            // In play: refresh the shared list (one hit per minute however many screens watch).
            _ = try await loadMatches()
            if let fresh = latest[id] { return fresh }
        }
        let data = try await client.fetch("match_info", ["id": Self.rawID(id)], ttl: 120)
        let match = CricketDataMapper.match(from: data)
        if let match { latest[id] = match }
        return match
    }

    /// Yields `load()` now and again every minute while something is in play, else every 15 minutes.
    /// A failure before the first value ends the stream (the view model retries); later failures keep the last value.
    private func poll<T>(_ load: @escaping @MainActor () async throws -> (T, Bool)?) -> AsyncThrowingStream<T, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { @MainActor [weak self] in
                var delivered = false
                var inPlay = false
                while !Task.isCancelled {
                    do {
                        guard let (value, live) = try await load() else { break }
                        continuation.yield(value)
                        delivered = true
                        inPlay = live
                    } catch {
                        if error is CancellationError { break }
                        if !delivered {
                            continuation.finish(throwing: error)
                            return
                        }
                    }
                    guard let self else { break }
                    await self.wait(inPlay ? Self.liveInterval : Self.idleInterval)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Sleeps for `seconds`, waking early when `refresh()` is called.
    private func wait(_ seconds: TimeInterval) async {
        let deadline = Date().addingTimeInterval(seconds)
        refreshRequested = false
        while Date() < deadline, !Task.isCancelled, !refreshRequested {
            try? await Task.sleep(for: .seconds(1))
        }
    }

    // MARK: - Helpers

    nonisolated static func rawID(_ id: String) -> String {
        id.hasPrefix(CricketDataMapper.idPrefix) ? String(id.dropFirst(CricketDataMapper.idPrefix.count)) : id
    }

    /// "IPL 2027 · 12th Match": the real series name in front of the match description.
    nonisolated static func named(_ match: LiveMatch, names: [String: String]) -> LiveMatch {
        guard let seriesID = match.seriesID, let name = names[seriesID] else { return match }
        var copy = match
        if let description = match.series, !description.isEmpty, description != name,
           !description.localizedCaseInsensitiveContains(name) {
            copy.series = "\(name) · \(description)"
        } else {
            copy.series = name
        }
        return copy
    }

    /// Series fixtures worth listing: in play, finished in the last 3 days, or starting within 3 weeks.
    nonisolated static func isRecentOrSoon(_ match: LiveMatch, now: Date = Date()) -> Bool {
        if match.status.isInPlay { return true }
        guard let start = match.startTime else { return match.status == .upcoming }
        switch match.status {
        case .completed: return start > now.addingTimeInterval(-3 * 86_400)
        default: return start > now.addingTimeInterval(-86_400) && start < now.addingTimeInterval(21 * 86_400)
        }
    }
}

// MARK: - Composite

/// CricketData scores plus the optional Firebase `/live` feed written by the owner's scorer console
/// (ball-by-ball commentary and predictions). Firebase failures never hide the CricketData scores.
@MainActor
final class CompositeLiveScoreRepository: LiveScoreRepositoryProtocol {
    private let api: LiveScoreRepositoryProtocol
    private let feed: LiveScoreRepositoryProtocol

    init(api: LiveScoreRepositoryProtocol, feed: LiveScoreRepositoryProtocol) {
        self.api = api
        self.feed = feed
    }

    func refresh() {
        api.refresh()
    }

    private func source(for id: String) -> LiveScoreRepositoryProtocol {
        id.hasPrefix(CricketDataMapper.idPrefix) ? api : feed
    }

    func match(id: String) -> AsyncThrowingStream<LiveMatch?, Error> { source(for: id).match(id: id) }

    func commentary(matchID: String, limit: Int) -> AsyncThrowingStream<[CommentaryEntry], Error> {
        source(for: matchID).commentary(matchID: matchID, limit: limit)
    }

    func scorecard(matchID: String) -> AsyncThrowingStream<[InningsScorecard], Error> {
        source(for: matchID).scorecard(matchID: matchID)
    }

    func matches() -> AsyncThrowingStream<[LiveMatch], Error> {
        let api = api
        let feed = feed
        return AsyncThrowingStream { continuation in
            let box = MergeBox()
            let task = Task { @MainActor in
                await withTaskGroup(of: Void.self) { group in
                    group.addTask { @MainActor in
                        do {
                            for try await list in api.matches() {
                                box.api = list
                                continuation.yield(box.merged)
                            }
                        } catch {
                            if box.feed.isEmpty {
                                continuation.finish(throwing: error)
                            }
                        }
                    }
                    group.addTask { @MainActor in
                        do {
                            for try await list in feed.matches() {
                                box.feed = list
                                if box.api != nil || !list.isEmpty { continuation.yield(box.merged) }
                            }
                        } catch {
                            // No scorer feed (e.g. rules not deployed yet): CricketData alone is fine.
                            box.feed = []
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    @MainActor
    private final class MergeBox {
        var api: [LiveMatch]?
        var feed: [LiveMatch] = []

        /// Scorer matches win over the same fixture from CricketData (they have ball-by-ball).
        var merged: [LiveMatch] {
            let calendar = Calendar.current
            func key(_ m: LiveMatch) -> String {
                let day = m.startTime.map { calendar.startOfDay(for: $0).timeIntervalSince1970 } ?? 0
                return "\(m.title.lowercased())|\(day)"
            }
            let scored = Set(feed.map(key))
            let fromAPI = (api ?? []).filter { !scored.contains(key($0)) }
            return (feed + fromAPI).sorted(by: LiveDecoding.listOrder)
        }
    }
}

// MARK: - Mock series

@MainActor
final class MockSeriesRepository: SeriesRepositoryProtocol {
    static func day(_ offset: Double) -> Date { Date().addingTimeInterval(offset * 86_400) }

    static let series: [CricketSeries] = [
        CricketSeries(id: "mock-asia-cup", name: MockText.shown("Asia Cup (demo data)"), startDate: day(-4), endDate: day(10), odi: 0, t20: 13, test: 0, matchCount: 13),
        CricketSeries(id: "mock-wtc", name: MockText.shown("ICC World Test Championship (demo data)"), startDate: day(-200), endDate: day(180), odi: 0, t20: 0, test: 60, matchCount: 60),
        CricketSeries(id: "mock-ind-aus", name: MockText.shown("India tour of Australia (demo data)"), startDate: day(3), endDate: day(30), odi: 3, t20: 5, test: 0, matchCount: 8),
        CricketSeries(id: "mock-ipl", name: MockText.shown("Indian Premier League (demo data)"), startDate: day(90), endDate: day(150), odi: 0, t20: 74, test: 0, matchCount: 74),
        CricketSeries(id: "mock-psl", name: MockText.shown("Pakistan Super League (demo data)"), startDate: day(60), endDate: day(95), odi: 0, t20: 34, test: 0, matchCount: 34),
        CricketSeries(id: "mock-bbl", name: MockText.shown("Big Bash League (demo data)"), startDate: day(-10), endDate: day(40), odi: 0, t20: 44, test: 0, matchCount: 44),
        CricketSeries(id: "mock-ranji", name: MockText.shown("Ranji Trophy (demo data)"), startDate: day(-30), endDate: day(60), odi: 0, t20: 0, test: 0, matchCount: 70),
        CricketSeries(id: "mock-ashes", name: MockText.shown("England tour of Australia (demo data)"), startDate: day(-15), endDate: day(25), odi: 0, t20: 0, test: 5, matchCount: 5),
    ]

    func allSeries() async throws -> [CricketSeries] {
        CricketDataSeriesRepository.ordered(Self.series)
    }

    func series(id: String) async throws -> SeriesDetail {
        let series = Self.series.first { $0.id == id }
        var matches = MockLiveScoreRepository.fixtures.filter { $0.seriesID == id }
        if matches.isEmpty, let series {
            // A short generated fixture list so every demo series opens to something.
            let teams = SeriesClassifier.countries(of: series.name).sorted()
            let nations = teams.compactMap { code in CricketNation.catalog.first { $0.code == code } }
            let home = nations.first ?? .india
            let away = nations.dropFirst().first ?? home.rival
            matches = (1...3).map { n in
                LiveMatch(
                    id: "\(id)-\(n)", title: "\(home.name) vs \(away.name)", series: "\(series.name) · Match \(n)",
                    venue: MockText.shown("Sample Ground"), format: series.test > 0 ? "Test" : "T20", status: .upcoming,
                    statusText: "Match yet to begin", startTime: Self.day(Double(n) * 2), updatedAt: nil, priority: 0,
                    maxOvers: series.test > 0 ? nil : 20,
                    home: home.liveTeam,
                    away: away.liveTeam,
                    innings: [], current: nil, seriesID: id
                )
            }
        }
        return SeriesDetail(series: series, matches: matches.sorted(by: LiveDecoding.listOrder))
    }
}
