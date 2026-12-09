import FirebaseAuth
import Foundation
import Observation

/// Root dependency container. Views read it from the environment and use it to build ViewModels.
@MainActor
@Observable
final class AppContainer {
    let auth: AuthServiceProtocol
    let users: UserRepositoryProtocol
    let quiz: QuizRepositoryProtocol
    let leaderboards: LeaderboardRepositoryProtocol
    let live: LiveScoreRepositoryProtocol
    /// Series and leagues (CricketData); `nil` when the build has no API key.
    let seriesRepository: SeriesRepositoryProtocol?
    let favorites: FavoriteTeamsStore
    let haptics: HapticManager
    let sounds: SoundManager
    let records: GameRecordStore
    let predictions: PredictionStore
    /// The app-wide live match list, shared by Home, Matches and Play.
    let liveFeed: LiveMatchesViewModel
    /// The app-wide series list, shared by Home and Matches.
    let seriesFeed: SeriesFeedViewModel
    /// The launch announcement page (PLAN.md §P.22).
    let launchPages: LaunchPageViewModel
    /// AdMob banners (Home and the match-over screen); `NoAdsService` in previews, tests and mocks.
    let ads: AdsService

    init(
        auth: AuthServiceProtocol,
        users: UserRepositoryProtocol,
        quiz: QuizRepositoryProtocol,
        leaderboards: LeaderboardRepositoryProtocol,
        live: LiveScoreRepositoryProtocol,
        series: SeriesRepositoryProtocol? = nil,
        favorites: FavoriteTeamsStore? = nil,
        haptics: HapticManager? = nil,
        sounds: SoundManager? = nil,
        records: GameRecordStore? = nil,
        predictions: PredictionStore? = nil,
        launchPageSource: LaunchPageSourceProtocol? = nil,
        ads: AdsService? = nil
    ) {
        self.auth = auth
        self.users = users
        self.quiz = quiz
        self.leaderboards = leaderboards
        self.live = live
        self.seriesRepository = series
        let favorites = favorites ?? FavoriteTeamsStore()
        self.favorites = favorites
        self.haptics = haptics ?? HapticManager()
        self.sounds = sounds ?? SoundManager()
        self.records = records ?? GameRecordStore()
        self.predictions = predictions ?? PredictionStore()
        self.liveFeed = LiveMatchesViewModel(repository: live, favorites: favorites)
        self.seriesFeed = SeriesFeedViewModel(repository: series, favorites: favorites)
        self.launchPages = LaunchPageViewModel(source: launchPageSource ?? MockLaunchPageSource())
        self.ads = ads ?? NoAdsService()
    }

    /// Production wiring: Firebase Auth and the Realtime Database (no server code). Scores come straight from the
    /// providers (PLAN.md §P.10): the owner's scorer feed (`/live`) > SportMonks (owner's key) > ESPN's public feed >
    /// CricketData (when keyed). ESPN needs no key, so every build has scores.
    static func live() -> AppContainer {
        FirebaseBootstrap.configure()
        let root = FirebaseBootstrap.database.reference()
        let currentUID = { FirebaseBootstrap.auth.currentUser?.uid }
        let favorites = FavoriteTeamsStore()
        let (live, series) = scoreSources(scorerFeed: RealtimeLiveScoreRepository(root: root), favorites: favorites)

        return AppContainer(
            auth: FirebaseAuthService(),
            users: RealtimeUserRepository(root: root, currentUID: currentUID),
            quiz: RealtimeQuizRepository(root: root, bank: QuestionBank(root: root), currentUID: currentUID),
            leaderboards: RealtimeLeaderboardRepository(root: root),
            live: live,
            series: series,
            favorites: favorites,
            launchPageSource: launchPageSource(live: true),
            ads: liveAds()
        )
    }

    /// Google's ads SDK when the build carries well-formed AdMob IDs (made-up ones too, by the client's rule), else none.
    static func liveAds() -> AdsService {
        guard let bannerUnitID = AppConfig.Ads.bannerUnitID else { return NoAdsService() }
        return GoogleAdsService(bannerUnitID: bannerUnitID)
    }

    /// The launch page comes from Remote Config in live builds; previews, tests and mocks have none. DEBUG builds can
    /// force one with `-previewLaunchPage <https url>`.
    static func launchPageSource(live: Bool) -> LaunchPageSourceProtocol {
        #if DEBUG
        if let page = AppConfig.previewLaunchPage {
            return MockLaunchPageSource(page: page)
        }
        #endif
        return live ? RemoteConfigLaunchPageSource() : MockLaunchPageSource()
    }

    /// Every score source this build can use, merged. `scorerFeed` is optional so the wiring can be checked without Firebase.
    static func scoreSources(
        scorerFeed: LiveScoreRepositoryProtocol?,
        favorites: FavoriteTeamsStore?
    ) -> (LiveScoreRepositoryProtocol, SeriesRepositoryProtocol) {
        var sources: [MultiSourceLiveScoreRepository.Source] = []
        let known = [SportMonksMapper.idPrefix, ESPNMapper.idPrefix, CricketDataMapper.idPrefix]
        if let scorerFeed {
            sources.append(.init(name: "scorer", repository: scorerFeed, owns: { id in !known.contains { id.hasPrefix($0) } }))
        }
        if let key = AppConfig.sportMonksAPIKey {
            let repository = SportMonksLiveScoreRepository(client: ScoreFeedClient(name: "sportmonks"), apiKey: key)
            sources.append(.init(name: "sportmonks", repository: repository, owns: { $0.hasPrefix(SportMonksMapper.idPrefix) }))
        }
        let espn = ESPNLiveScoreRepository(client: ScoreFeedClient(name: "espn"))
        sources.append(.init(name: "espn", repository: espn, owns: { $0.hasPrefix(ESPNMapper.idPrefix) }))

        var cricketDataSeries: SeriesRepositoryProtocol?
        if let key = AppConfig.cricketDataAPIKey {
            let client = CricketDataClient(apiKey: key)
            let seriesRepository = CricketDataSeriesRepository(client: client)
            cricketDataSeries = seriesRepository
            let repository = CricketDataLiveScoreRepository(client: client, series: seriesRepository, favorites: favorites)
            sources.append(.init(name: "cricketdata", repository: repository, owns: { $0.hasPrefix(CricketDataMapper.idPrefix) }))
        }
        return (
            MultiSourceLiveScoreRepository(sources: sources),
            FeedSeriesRepository(espn: espn, cricketData: cricketDataSeries)
        )
    }

    /// Fully offline wiring for previews, tests and `-useMockServices`.
    static func mock(signedIn: Bool = false) -> AppContainer {
        let users = MockUserRepository()
        return AppContainer(
            auth: MockAuthService(signedIn: signedIn),
            users: users,
            quiz: MockQuizRepository(users: users),
            leaderboards: MockLeaderboardRepository(),
            live: MockLiveScoreRepository(),
            series: MockSeriesRepository(),
            launchPageSource: launchPageSource(live: false)
        )
    }

    // MARK: - ViewModel factories

    func makeGameplayViewModel(config: MatchConfig, inventory: LifelineInventory) -> GameplayViewModel {
        GameplayViewModel(config: config, quiz: quiz, inventory: inventory, haptics: haptics, sounds: sounds)
    }

    func makeGameViewModel(setup: GameSetup) -> CricketGameViewModel {
        CricketGameViewModel(setup: setup, haptics: haptics, sounds: sounds, records: records)
    }

    func makeMatchDetailViewModel(matchID: String, initial: LiveMatch?) -> MatchDetailViewModel {
        MatchDetailViewModel(matchID: matchID, initial: initial, repository: live, haptics: haptics, predictions: predictions)
    }

    func makeSeriesDetailViewModel(seriesID: String) -> SeriesDetailViewModel {
        SeriesDetailViewModel(seriesID: seriesID, initial: seriesFeed.series(id: seriesID), repository: seriesRepository)
    }

    func makeProfileViewModel(session: SessionViewModel) -> ProfileViewModel {
        ProfileViewModel(session: session, auth: auth, users: users, haptics: haptics, sounds: sounds, liveFeed: liveFeed,
                         ads: ads,
                         resetDeviceData: { [favorites, records, predictions] in
                             favorites.reset()
                             records.reset()
                             predictions.reset()
                             // The intro shows again, and the quiz's recently-seen list clears.
                             let defaults = UserDefaults.standard
                             defaults.removeObject(forKey: OnboardingViewModel.completedKey)
                             defaults.removeObject(forKey: "recentQuestionIds")
                         })
    }
}
