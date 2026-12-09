import GoogleSignIn
import SwiftUI

@main
struct LofomatixApp: App {
    /// Built just after the first frame (see `setUp()`), so iOS's launch screen hands over to the splash sooner.
    @State private var container: AppContainer?
    @State private var session: SessionViewModel?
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
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let container, let session {
                    RootView()
                        .environment(container)
                        .environment(session)
                        .task {
                            session.start()
                        }
                } else {
                    // The same splash RootView opens with (its ball turns in step), so the hand-over doesn't show.
                    SplashView()
                        .task { await setUp() }
                }
            }
            .environment(coordinator)
            .preferredColorScheme(.light)
            .tint(Theme.primary)
            .onOpenURL { url in
                if GIDSignIn.sharedInstance.handle(url) { return }
                coordinator.handle(url)
            }
        }
    }

    /// iOS keeps its launch screen up until the app's first frame, so the first frame is the splash alone and the setup
    /// (Firebase, the services, then RootView's first render) runs under it. The splash ball is a Core Animation spin,
    /// so it keeps turning while that work holds the main thread.
    private func setUp() async {
        guard container == nil else { return }
        // A short pause lets the splash frame reach the screen first.
        try? await Task.sleep(for: .milliseconds(50))
        // Firebase is configured inside `AppContainer.live()`, before any service touches it.
        let container = AppConfig.useMockServices
            ? AppContainer.mock(signedIn: AppConfig.mockSignedIn)
            : AppContainer.live()
        session = SessionViewModel(auth: container.auth, users: container.users)
        self.container = container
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
