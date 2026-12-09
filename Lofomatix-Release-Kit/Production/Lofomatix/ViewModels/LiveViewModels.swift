import Foundation
import Observation

/// Every match in the feed, updating in real time. One instance is shared by Home, Matches and Play.
@MainActor
@Observable
final class LiveMatchesViewModel {
    /// Everything in the feed.
    private(set) var allMatches: [LiveMatch] = [] {
        didSet { revision &+= 1 }
    }
    private(set) var state: ViewState = .idle
    /// The player's countries; `nil` shows everything (tests, previews).
    let favorites: FavoriteTeamsStore?

    @ObservationIgnored private let repository: LiveScoreRepositoryProtocol
    /// The running feed, so `stop()` can close it (and its Firebase listener) at once.
    @ObservationIgnored private var observation: Task<Void, Never>?
    /// Bumped by `resume()`; the view that owns the feed restarts it with `.task(id: generation)`.
    private(set) var generation = 0
    /// Bumped whenever the feed changes; with My teams / All it keys the cached lists below.
    private var revision = 0
    @ObservationIgnored private var cache: (key: DerivedKey, value: Derived)?

    init(repository: LiveScoreRepositoryProtocol, favorites: FavoriteTeamsStore? = nil) {
        self.repository = repository
        self.favorites = favorites
    }

    // MARK: - Lists on screen (computed once per change, not on every read)

    private struct DerivedKey: Equatable {
        let revision: Int
        let codes: Set<String>?
        let showAll: Bool?
    }

    private struct Derived {
        let followed: [LiveMatch]
        let isFallback: Bool
        let matches: [LiveMatch]
        let inPlay: [LiveMatch]
        let upcoming: [LiveMatch]
        let results: [LiveMatch]
        let upcomingByDay: [(day: Date, matches: [LiveMatch])]

        @MainActor init(all: [LiveMatch], favorites: FavoriteTeamsStore?) {
            if let favorites, !favorites.showAll {
                followed = all.filter(favorites.follows)
                // "My teams" is on but none of them has anything live or coming up, while other matches are on.
                let mineActive = followed.contains { $0.status.isInPlay || $0.status == .upcoming }
                let othersActive = all.contains { $0.status.isInPlay || $0.status == .upcoming }
                isFallback = !all.isEmpty && !mineActive && othersActive
            } else {
                followed = all
                isFallback = false
            }
            matches = isFallback ? all : followed
            inPlay = matches.filter { $0.status.isInPlay }
            upcoming = matches.filter { $0.status == .upcoming || $0.status == .unknown }
            results = matches.filter { $0.status == .completed }
            let calendar = Calendar.current
            let groups = Dictionary(grouping: upcoming) { calendar.startOfDay(for: $0.startTime ?? .distantFuture) }
            upcomingByDay = groups.keys.sorted().map { ($0, groups[$0] ?? []) }
        }
    }

    /// Reading the key registers the feed, My teams and All with Observation, so views still update when they change.
    private var derived: Derived {
        let key = DerivedKey(revision: revision, codes: favorites?.codes, showAll: favorites?.showAll)
        if let cache, cache.key == key { return cache.value }
        let value = Derived(all: allMatches, favorites: favorites)
        cache = (key, value)
        return value
    }

    /// The player's teams' matches (and their leagues), ignoring the fallback below.
    var followedMatches: [LiveMatch] { derived.followed }

    /// "My teams" is on but none of them has anything live or coming up, while other matches are on: show everything
    /// (other countries, local leagues) instead of an empty screen. The views say so in one line.
    var isShowingEverythingAsFallback: Bool { derived.isFallback }

    /// The matches on screen: the player's teams (and their leagues), or everything when "All" is on or as a fallback.
    var matches: [LiveMatch] { derived.matches }

    /// Matches in the feed that the "My teams" filter is hiding.
    var hiddenCount: Int { allMatches.count - matches.count }

    func match(id: String) -> LiveMatch? {
        allMatches.first { $0.id == id }
    }

    /// Ask the feed for fresh data (the player's teams changed).
    func refresh() {
        repository.refresh()
    }

    var inPlay: [LiveMatch] { derived.inPlay }
    var upcoming: [LiveMatch] { derived.upcoming }
    var results: [LiveMatch] { derived.results }

    /// The match to headline on Home: the top live match, else the next fixture.
    var featured: LiveMatch? { inPlay.first ?? upcoming.first }

    /// Upcoming fixtures grouped by calendar day (local time), soonest first.
    var upcomingByDay: [(day: Date, matches: [LiveMatch])] { derived.upcomingByDay }

    /// Runs for as long as the calling task lives, or until `stop()`. Extra callers return immediately.
    /// Reconnects after errors.
    func observe() async {
        guard observation == nil else { return }
        let task = Task { await self.run() }
        observation = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if observation == task { observation = nil }
    }

    /// Closes every score source now, Firebase listeners included, keeping the last scores on screen. Called before
    /// the account is deleted: listeners that need a signed-in player would otherwise be revoked with
    /// `permission_denied` once the account is gone (PLAN.md §P.15).
    func stop() {
        observation?.cancel()
        observation = nil
    }

    /// Starts the feed again after `stop()` (deleting the account failed and the player is still signed in).
    func resume() {
        generation += 1
    }

    var isRunning: Bool { observation != nil }

    private func run() async {
        while !Task.isCancelled {
            if allMatches.isEmpty { state = .loading }
            do {
                for try await update in repository.matches() {
                    // Polls often bring nothing new; assigning anyway would re-render every screen.
                    if update != allMatches { allMatches = update }
                    if state != .loaded { state = .loaded }
                }
                return
            } catch {
                state = .error(LiveErrors.message(for: error))
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}

/// Ongoing and upcoming series (tournaments, tours, leagues), shared by Home and Matches.
@MainActor
@Observable
final class SeriesFeedViewModel {
    private(set) var all: [CricketSeries] = []
    private(set) var state: ViewState = .idle
    let favorites: FavoriteTeamsStore?

    @ObservationIgnored private let repository: SeriesRepositoryProtocol?
    @ObservationIgnored private var lastLoad: Date?

    init(repository: SeriesRepositoryProtocol?, favorites: FavoriteTeamsStore? = nil) {
        self.repository = repository
        self.favorites = favorites
    }

    /// False when this build has no series source (no CricketData key).
    var isAvailable: Bool { repository != nil }

    /// The series on screen: ICC events plus anything involving the player's countries, or everything.
    var series: [CricketSeries] {
        guard let favorites, !favorites.showAll else { return all }
        return all.filter(favorites.follows)
    }

    /// Grouped for the list: ICC, multi-nation cups, tours, leagues, domestic.
    var grouped: [(kind: SeriesKind, series: [CricketSeries])] {
        let groups = Dictionary(grouping: series, by: \.kind)
        return SeriesKind.allCases.compactMap { kind in
            groups[kind].map { (kind, $0) }
        }
    }

    func series(id: String) -> CricketSeries? {
        all.first { $0.id == id }
    }

    /// Loads once, then at most every 30 minutes (the client caches for 12 hours anyway).
    func load(force: Bool = false) async {
        guard let repository else { return }
        if !force, let lastLoad, Date().timeIntervalSince(lastLoad) < 1800, !all.isEmpty { return }
        if all.isEmpty { state = .loading }
        do {
            all = try await repository.allSeries()
            state = .loaded
            lastLoad = Date()
        } catch {
            if all.isEmpty { state = .error(LiveErrors.message(for: error)) }
        }
    }
}

/// One series: header plus live, upcoming (by day) and finished matches.
@MainActor
@Observable
final class SeriesDetailViewModel {
    let seriesID: String
    private(set) var series: CricketSeries?
    private(set) var fixtures: [LiveMatch] = []
    private(set) var state: ViewState = .idle

    @ObservationIgnored private let repository: SeriesRepositoryProtocol?

    init(seriesID: String, initial: CricketSeries?, repository: SeriesRepositoryProtocol?) {
        self.seriesID = seriesID
        self.series = initial
        self.repository = repository
    }

    func load() async {
        guard let repository else {
            state = .error(CricketDataError.notConfigured.errorDescription ?? "")
            return
        }
        if fixtures.isEmpty { state = .loading }
        do {
            let detail = try await repository.series(id: seriesID)
            series = detail.series ?? series
            fixtures = detail.matches
            state = .loaded
        } catch {
            if fixtures.isEmpty { state = .error(LiveErrors.message(for: error)) }
        }
    }

    /// Series fixtures with live scores laid over them where the live feed has the same match.
    func matches(overlay live: [LiveMatch]) -> [LiveMatch] {
        var byID = Dictionary(fixtures.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for match in live where match.seriesID == seriesID || byID[match.id] != nil {
            byID[match.id] = match
        }
        return byID.values.sorted(by: LiveDecoding.listOrder)
    }
}

/// Match centre: summary, scorecard, commentary and the predict-the-next-ball game.
@MainActor
@Observable
final class MatchDetailViewModel {
    enum Section: String, CaseIterable, Identifiable {
        case info = "Info"
        case live = "Live"
        case scorecard = "Scorecard"
        case commentary = "Commentary"

        var id: String { rawValue }
    }

    enum CommentaryFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case wickets = "Wickets"
        case boundaries = "4s & 6s"

        var id: String { rawValue }
    }

    static let commentaryLimit = 150

    let matchID: String
    private(set) var match: LiveMatch?
    private(set) var commentary: [CommentaryEntry] = []
    private(set) var scorecards: [InningsScorecard] = []
    private(set) var state: ViewState = .idle
    /// The newest entry's id, used to highlight the latest ball.
    private(set) var latestEntryID: String?
    var section: Section
    var commentaryFilter: CommentaryFilter = .all

    // Predict the next ball.
    private(set) var tracker = PredictionTracker()
    private(set) var lastPrediction: PredictionResult?

    @ObservationIgnored private let repository: LiveScoreRepositoryProtocol
    @ObservationIgnored private let haptics: HapticManager?
    @ObservationIgnored let predictions: PredictionStore?

    init(
        matchID: String,
        initial: LiveMatch? = nil,
        repository: LiveScoreRepositoryProtocol,
        haptics: HapticManager? = nil,
        predictions: PredictionStore? = nil
    ) {
        self.matchID = matchID
        self.match = initial
        self.repository = repository
        self.haptics = haptics
        self.predictions = predictions
        switch initial?.status {
        case .completed?: section = .scorecard
        case .upcoming?: section = .info
        default: section = .live
        }
        #if DEBUG
        // `-matchSection Scorecard` opens that section (simulator checks and screenshots).
        if let forced = UserDefaults.standard.string(forKey: "matchSection").flatMap(Section.init(rawValue:)) {
            section = forced
        }
        #endif
    }

    var hasEnded: Bool { state == .loaded && match == nil }
    /// CricketData matches have scores but no ball-by-ball feed (no commentary, no predictions).
    var hasBallByBall: Bool { !matchID.hasPrefix(CricketDataMapper.idPrefix) }
    var canPredict: Bool { hasBallByBall && match?.status == .live }
    var pendingPrediction: BallPrediction? { tracker.pending }

    var filteredCommentary: [CommentaryEntry] {
        switch commentaryFilter {
        case .all: commentary
        case .wickets: commentary.filter { $0.kind == .wicket }
        case .boundaries: commentary.filter { $0.kind == .four || $0.kind == .six }
        }
    }

    func predict(_ prediction: BallPrediction) {
        guard canPredict else { return }
        tracker.predict(prediction, latestEntryID: latestEntryID)
        lastPrediction = nil
        haptics?.selection()
    }

    func cancelPrediction() {
        tracker.cancel()
    }

    /// Listens to the match, its commentary and its scorecard until the view disappears.
    func observe() async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.observeMatch() }
            group.addTask { await self.observeCommentary() }
            group.addTask { await self.observeScorecard() }
        }
    }

    private func observeMatch() async {
        while !Task.isCancelled {
            if match == nil { state = .loading }
            do {
                for try await update in repository.match(id: matchID) {
                    if update != match { match = update }
                    if state != .loaded { state = .loaded }
                }
                return
            } catch {
                state = .error(LiveErrors.message(for: error))
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func observeCommentary() async {
        while !Task.isCancelled {
            do {
                for try await entries in repository.commentary(matchID: matchID, limit: Self.commentaryLimit) {
                    apply(entries)
                }
                return
            } catch {
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func observeScorecard() async {
        while !Task.isCancelled {
            do {
                for try await cards in repository.scorecard(matchID: matchID) {
                    if cards != scorecards { scorecards = cards }
                }
                return
            } catch {
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// New commentary: highlight it, buzz for big moments, and settle any pending prediction.
    func apply(_ entries: [CommentaryEntry]) {
        let previousLatest = latestEntryID
        // Unchanged polls leave the properties alone, so the commentary list isn't re-rendered for nothing.
        if entries != commentary { commentary = entries }
        if entries.first?.id != latestEntryID { latestEntryID = entries.first?.id }

        if let result = tracker.settle(with: entries) {
            lastPrediction = result
            predictions?.record(result)
            if result.isCorrect {
                haptics?.play(.six)
            }
        }

        if previousLatest != nil, let newest = entries.first, newest.id != previousLatest {
            switch newest.kind {
            case .six: haptics?.play(.six)
            case .four: haptics?.play(.four)
            case .wicket: haptics?.play(.wicket)
            default: break
            }
        }
    }
}
