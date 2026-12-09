import GoogleSignIn
import SwiftUI

@main
struct LofomatixApp: App {
    @State private var container: AppContainer
    @State private var session: SessionViewModel
    @State private var coordinator = AppCoordinator()

    init() {
        // `-resetData` (DEBUG only): start like a fresh install. Everything the app keeps on the phone is in UserDefaults.
        if AppConfig.resetData, let domain = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: domain)
        }
        #if DEBUG
        if AppConfig.demoData {
            Self.seedDemoData()
        }
        #endif
        if AppConfig.showOnboarding {
            UserDefaults.standard.removeObject(forKey: OnboardingViewModel.completedKey)
        }
        // Firebase is configured inside `AppContainer.live()`, before any service touches it.
        let container = AppConfig.useMockServices
            ? AppContainer.mock(signedIn: AppConfig.mockSignedIn)
            : AppContainer.live()
        _container = State(initialValue: container)
        _session = State(initialValue: SessionViewModel(auth: container.auth, users: container.users))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(container)
                .environment(session)
                .environment(coordinator)
                .preferredColorScheme(.light)
                .tint(Theme.primary)
                .onOpenURL { url in
                    if GIDSignIn.sharedInstance.handle(url) { return }
                    coordinator.handle(url)
                }
                .task {
                    session.start()
                }
        }
    }
}

#if DEBUG
private extension LofomatixApp {
    /// `-demoData`: what a player who has used the app for a while keeps on the phone, so the video and the store
    /// screenshots don't show empty boards. Only fills what is missing; the mocks supply the matches and the profile.
    static func seedDemoData(_ defaults: UserDefaults = .standard) {
        if defaults.stringArray(forKey: FavoriteTeamsStore.codesKey) == nil {
            defaults.set(["AU", "IN"], forKey: FavoriteTeamsStore.codesKey)
        }
        if defaults.data(forKey: GameRecordStore.storageKey) == nil {
            var records = GameRecords()
            records.played = 24
            records.won = 15
            records.sixes = 31
            records.fours = 58
            records.currentStreak = 3
            records.bestStreak = 6
            records.highestScore = 41
            records.wickets = 27
            defaults.set(try? JSONEncoder().encode(records), forKey: GameRecordStore.storageKey)
        }
        if defaults.data(forKey: PredictionStore.storageKey) == nil {
            let stats = PredictionStats(made: 64, correct: 23, streak: 2, bestStreak: 5)
            defaults.set(try? JSONEncoder().encode(stats), forKey: PredictionStore.storageKey)
        }
    }
}
#endif
