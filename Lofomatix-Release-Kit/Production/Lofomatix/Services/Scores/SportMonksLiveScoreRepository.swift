import Foundation

/// Scores from SportMonks Cricket v2 with the owner's key (licensed; the free plan covers T20Is, Big Bash and the CSA T20
/// Challenge). One key is shared by every phone (180 calls an hour), so it is polled gently; when the provider says
/// "too many requests" its matches drop out of the list and ESPN's copies of the same matches show instead.
@MainActor
final class SportMonksLiveScoreRepository: LiveScoreRepositoryProtocol {
    static let liveInterval: TimeInterval = 90
    static let idleInterval: TimeInterval = 15 * 60
    static let centreLiveInterval: TimeInterval = 60
    static let fixturesTTL: TimeInterval = 30 * 60

    private let client: ScoreFeedClient
    private let apiKey: String
    private let now: () -> Date
    private let signal = RefreshSignal()
    private var latest: [String: LiveMatch] = [:]

    init(client: ScoreFeedClient, apiKey: String, now: @escaping () -> Date = Date.init) {
        self.client = client
        self.apiKey = apiKey
        self.now = now
    }

    func refresh() {
        signal.fire()
    }

    var isRateLimited: Bool { client.isRateLimited }

    // MARK: - Streams

    func matches() -> AsyncThrowingStream<[LiveMatch], Error> {
        FeedPolling.stream(signal: signal, load: { [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.loadMatches()
        }, interval: { list in
            list.contains { $0.status == .live } ? Self.liveInterval : Self.idleInterval
        }, recover: { error in
            // Throttled or failing: show nothing from this source (ESPN carries the same matches).
            [] as [LiveMatch]
        })
    }

    func match(id: String) -> AsyncThrowingStream<LiveMatch?, Error> {
        centreStream(id) { [weak self] centre in centre.match ?? self?.latest[id] }
    }

    func commentary(matchID: String, limit: Int) -> AsyncThrowingStream<[CommentaryEntry], Error> {
        centreStream(matchID) { centre in Array(centre.commentary.prefix(limit)) }
    }

    func scorecard(matchID: String) -> AsyncThrowingStream<[InningsScorecard], Error> {
        centreStream(matchID) { centre in centre.scorecards }
    }

    private func centreStream<T>(_ id: String, pick: @escaping @MainActor (MatchCentre) -> T) -> AsyncThrowingStream<T, Error> {
        FeedPolling.stream(signal: signal, load: { [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.centre(id: id)
        }, interval: { centre in
            switch centre.match?.status {
            case .live?, .inningsBreak?: Self.centreLiveInterval
            case .completed?: nil
            default: Self.idleInterval
            }
        })
        .mapped(pick)
    }

    // MARK: - Loading

    private func url(_ path: String, _ query: [String: String]) -> URL? {
        var components = URLComponents(url: SportMonksMapper.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "api_token", value: apiKey)]
            + query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return components?.url
    }

    func loadMatches() async throws -> [LiveMatch] {
        let today = now()
        let from = FeedJSON.isoDay(today.addingTimeInterval(-2 * 86_400))
        let to = FeedJSON.isoDay(today.addingTimeInterval(3 * 86_400))
        guard let liveURL = url("livescores", ["include": SportMonksMapper.listIncludes]),
              let fixturesURL = url("fixtures", ["include": SportMonksMapper.listIncludes,
                                                 "filter[starts_between]": "\(from),\(to)", "sort": "starting_at"])
        else { throw ScoreFeedError.badResponse(0) }

        // Fixtures first (cached for 30 minutes), then the live list on top.
        let fixtures = try? await client.json(fixturesURL, key: "fixtures-\(from)-\(to)", ttl: Self.fixturesTTL)
        let live: Any
        do {
            live = try await client.json(liveURL, key: "livescores", ttl: Self.liveInterval - 5)
        } catch {
            guard fixtures != nil else { throw error }
            live = [:] as [String: Any]
        }

        var byID: [String: LiveMatch] = [:]
        for match in SportMonksMapper.fixtures(from: fixtures, now: today) { byID[match.id] = match }
        for match in SportMonksMapper.fixtures(from: live, now: today) { byID[match.id] = match }
        let list = byID.values.filter { ESPNLiveScoreRepository.isWorthListing($0, now: today) }
        latest = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return list.sorted(by: LiveDecoding.listOrder)
    }

    func centre(id: String) async throws -> MatchCentre {
        guard let raw = SportMonksMapper.rawID(id),
              let url = url("fixtures/\(raw)", ["include": SportMonksMapper.centreIncludes]) else {
            return MatchCentre(match: latest[id], commentary: [], scorecards: [])
        }
        let ttl: TimeInterval = switch latest[id]?.status {
        case .completed?: 3600
        case .upcoming?: 10 * 60
        default: Self.centreLiveInterval - 5
        }
        let root = try await client.json(url, key: "fixture-\(raw)", ttl: ttl)
        var centre = SportMonksMapper.centre(from: root, now: now())
        if var match = centre.match, let known = latest[id] {
            // The list knows the league name and venue; the detail call may not include them.
            match.series = match.series ?? known.series
            match.venue = match.venue ?? known.venue
            centre.match = match
        }
        if let match = centre.match { latest[id] = match }
        return centre
    }
}
