import Foundation

/// Scores from ESPN's public feed: every competition today (internationals, associates, franchise and domestic), plus
/// yesterday's results and the next three days' fixtures. Match centre from `summary` (linescores, the batters in,
/// the latest balls, full batting and bowling cards). No key; unofficial (PLAN.md §P.5).
@MainActor
final class ESPNLiveScoreRepository: LiveScoreRepositoryProtocol {
    static let liveInterval: TimeInterval = 30
    static let idleInterval: TimeInterval = 5 * 60
    static let centreLiveInterval: TimeInterval = 20
    static let centreUpcomingInterval: TimeInterval = 120
    /// Days around today fetched for the list (yesterday's results, the next fixtures).
    static let extraDays = [-1, 1, 2, 3]

    private let client: ScoreFeedClient
    private let now: () -> Date
    private let signal = RefreshSignal()
    private var latest: [String: LiveMatch] = [:]
    /// League nodes (name, calendar) seen in the feed, by ESPN league id.
    private var leagues: [String: [String: Any]] = [:]
    /// Every ball seen per match while the app runs (the feed only sends the latest ~18).
    private var commentaryLog: [String: [String: CommentaryEntry]] = [:]

    init(client: ScoreFeedClient, now: @escaping () -> Date = Date.init) {
        self.client = client
        self.now = now
    }

    func refresh() {
        signal.fire()
    }

    // MARK: - Streams

    func matches() -> AsyncThrowingStream<[LiveMatch], Error> {
        FeedPolling.stream(signal: signal, load: { [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.loadMatches()
        }, interval: { list in
            list.contains { $0.status == .live } ? Self.liveInterval : Self.idleInterval
        })
    }

    func match(id: String) -> AsyncThrowingStream<LiveMatch?, Error> {
        centreStream(id) { [weak self] centre in centre.match ?? self?.latest[id] }
    }

    func commentary(matchID: String, limit: Int) -> AsyncThrowingStream<[CommentaryEntry], Error> {
        centreStream(matchID) { [weak self] _ in
            let log = self?.commentaryLog[matchID] ?? [:]
            return Array(log.values.sorted { $0.id > $1.id }.prefix(limit))
        }
    }

    func scorecard(matchID: String) -> AsyncThrowingStream<[InningsScorecard], Error> {
        centreStream(matchID) { centre in centre.scorecards }
    }

    /// Polls the match centre (one shared, cached call for all three streams) and yields `pick(centre)`.
    private func centreStream<T>(_ id: String, pick: @escaping @MainActor (MatchCentre) -> T) -> AsyncThrowingStream<T, Error> {
        FeedPolling.stream(signal: signal, load: { [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.centre(id: id)
        }, interval: { centre in
            Self.centreInterval(centre.match?.status)
        })
        .mapped(pick)
    }

    nonisolated static func centreInterval(_ status: LiveMatchStatus?) -> TimeInterval? {
        switch status {
        case .live?, .inningsBreak?: centreLiveInterval
        case .upcoming?, .unknown?, nil: centreUpcomingInterval
        case .completed?: nil
        }
    }

    // MARK: - Loading

    func loadMatches() async throws -> [LiveMatch] {
        let today = now()
        // Today's panel is required; the other days are a bonus. All five calls run together.
        var primary: Result<FeedPayload, Error> = .failure(ScoreFeedError.unavailable)
        var others: [Any] = []
        await withTaskGroup(of: (Int, Result<FeedPayload, Error>).self) { group in
            for offset in [0] + Self.extraDays {
                let day = FeedJSON.espnDay(today.addingTimeInterval(Double(offset) * 86_400))
                var components = URLComponents(url: ESPNMapper.baseURL.appendingPathComponent("scorepanel"), resolvingAgainstBaseURL: false)
                if offset != 0 { components?.queryItems = [URLQueryItem(name: "dates", value: day)] }
                guard let url = components?.url else { continue }
                let key = offset == 0 ? "scorepanel" : "scorepanel-\(day)"
                let ttl: TimeInterval = offset == 0 ? Self.liveInterval - 5 : (offset < 0 ? 2 * 3600 : 30 * 60)
                group.addTask { @MainActor [client] in
                    (offset, await client.payload(url, key: key, ttl: ttl))
                }
            }
            for await (offset, result) in group {
                if offset == 0 {
                    primary = result
                } else if case .success(let payload) = result {
                    others.append(payload.value)
                }
            }
        }

        var byID: [String: LiveMatch] = [:]
        for root in others + [try primary.get().value] {
            remember(leaguesIn: root)
            for match in ESPNMapper.matches(from: root, now: today) {
                // Today's panel comes last and wins (it is the freshest).
                byID[match.id] = match
            }
        }
        let list = byID.values.filter { Self.isWorthListing($0, now: today) }
        latest = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return list.sorted(by: LiveDecoding.listOrder)
    }

    /// Results from the last two days, anything in play, fixtures in the next four days.
    nonisolated static func isWorthListing(_ match: LiveMatch, now: Date) -> Bool {
        if match.status.isInPlay { return true }
        guard let start = match.startTime else { return true }
        if match.status == .completed { return start > now.addingTimeInterval(-3 * 86_400) }
        return start < now.addingTimeInterval(5 * 86_400) && start > now.addingTimeInterval(-6 * 86_400)
    }

    func centre(id: String) async throws -> MatchCentre {
        guard let parts = ESPNMapper.parseMatchID(id) else {
            return MatchCentre(match: latest[id], commentary: [], scorecards: [])
        }
        let base = latest[id]
        var components = URLComponents(url: ESPNMapper.baseURL.appendingPathComponent("\(parts.league)/summary"),
                                       resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "event", value: parts.event)]
        guard let url = components?.url else { throw ScoreFeedError.badResponse(0) }
        let ttl: TimeInterval = switch base?.status {
        case .completed?: 30 * 60
        case .upcoming?: 60
        default: Self.centreLiveInterval - 5
        }
        let root = try await client.json(url, key: "summary-\(parts.event)", ttl: ttl)
        let centre = ESPNMapper.centre(from: root, base: base, now: now())
        if let match = centre.match {
            latest[id] = match
        }
        var log = commentaryLog[id] ?? [:]
        for entry in centre.commentary { log[entry.id] = entry }
        commentaryLog[id] = log
        return centre
    }

    private func remember(leaguesIn root: Any) {
        for (league, _) in ESPNMapper.groups(root) {
            guard let id = FeedJSON.string(league["id"]) else { continue }
            // Keep the node with the longest calendar (some responses omit it).
            let known = leagues[id].map(ESPNMapper.calendar(of:))?.count ?? -1
            if ESPNMapper.calendar(of: league).count >= known { leagues[id] = league }
        }
    }

    // MARK: - Series (tours, cups, leagues) built from the feed's competitions

    func allSeries() async throws -> [CricketSeries] {
        if leagues.isEmpty { _ = try await loadMatches() }
        let counts = Dictionary(grouping: latest.values.compactMap(\.seriesID), by: { $0 }).mapValues(\.count)
        return leagues.values.compactMap { league -> CricketSeries? in
            guard var series = ESPNMapper.series(league: league, eventCount: 0) else { return nil }
            series.matchCount = max(counts[series.id] ?? 0, ESPNMapper.calendar(of: league).count)
            return series
        }
    }

    /// The series' matches on its calendar days near today (one small call per day, cached).
    func series(id: String) async throws -> SeriesDetail {
        guard let leagueID = ESPNMapper.parseSeriesID(id) else { return SeriesDetail(series: nil, matches: []) }
        if leagues[leagueID] == nil { _ = try? await loadMatches() }
        let league = leagues[leagueID] ?? [:]
        let today = now()
        let days = ESPNMapper.calendar(of: league)
            .filter { $0 > today.addingTimeInterval(-21 * 86_400) && $0 < today.addingTimeInterval(45 * 86_400) }
            .sorted { abs($0.timeIntervalSince(today)) < abs($1.timeIntervalSince(today)) }
            .prefix(12)

        var byID: [String: LiveMatch] = [:]
        await withTaskGroup(of: Result<FeedPayload, Error>.self) { group in
            for day in days {
                let stamp = FeedJSON.espnDay(day)
                var components = URLComponents(url: ESPNMapper.baseURL.appendingPathComponent("\(leagueID)/scoreboard"),
                                               resolvingAgainstBaseURL: false)
                components?.queryItems = [URLQueryItem(name: "dates", value: stamp)]
                guard let url = components?.url else { continue }
                let ttl: TimeInterval = day < today.addingTimeInterval(-2 * 86_400) ? 6 * 3600 : 15 * 60
                group.addTask { @MainActor [client] in
                    await client.payload(url, key: "league-\(leagueID)-\(stamp)", ttl: ttl)
                }
            }
            for await result in group {
                guard case .success(let payload) = result else { continue }
                for match in ESPNMapper.matches(from: payload.value, now: today) where match.seriesID == id {
                    byID[match.id] = match
                }
            }
        }
        for match in latest.values where match.seriesID == id {
            byID[match.id] = match
        }
        var header = ESPNMapper.series(league: league, eventCount: byID.count)
        if header == nil, let any = byID.values.first {
            header = CricketSeries(id: id, name: any.series?.components(separatedBy: " · ").first ?? "Series",
                                   startDate: nil, endDate: nil, odi: 0, t20: 0, test: 0, matchCount: byID.count)
        }
        return SeriesDetail(series: header, matches: byID.values.sorted(by: LiveDecoding.listOrder))
    }
}

extension AsyncThrowingStream where Failure == Error {
    /// The same stream with every element transformed.
    @MainActor
    func mapped<U>(_ transform: @escaping @MainActor (Element) -> U) -> AsyncThrowingStream<U, Error> {
        AsyncThrowingStream<U, Error> { continuation in
            let task = Task { @MainActor in
                do {
                    for try await value in self {
                        continuation.yield(transform(value))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
