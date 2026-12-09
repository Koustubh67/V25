import SwiftUI

/// Signed-in shell: Home / Matches / Play / Profile tabs, plus the full-screen batting game.
struct MainTabView: View {
    @Environment(AppContainer.self) private var container
    @Environment(SessionViewModel.self) private var session
    @Environment(AppCoordinator.self) private var coordinator

    var body: some View {
        @Bindable var coordinator = coordinator

        Group {
            if session.profile != nil {
                TabView(selection: $coordinator.selectedTab) {
                    ScoresHomeView()
                        .tabItem { Label("Home", systemImage: "house.fill") }
                        .tag(AppCoordinator.Tab.home)

                    MatchesView()
                        .tabItem { Label("Matches", systemImage: "sportscourt.fill") }
                        .tag(AppCoordinator.Tab.matches)

                    PlayView()
                        .tabItem { Label("Play", systemImage: "figure.cricket") }
                        .tag(AppCoordinator.Tab.play)

                    ProfileView(viewModel: container.makeProfileViewModel(session: session))
                        .tabItem { Label("Profile", systemImage: "person.crop.circle.fill") }
                        .tag(AppCoordinator.Tab.profile)
                }
                // One live feed and one series list for the whole app (Home, Matches and Play read them).
                .environment(container.liveFeed)
                .environment(container.seriesFeed)
                // Restarted by `liveFeed.resume()` (e.g. after a failed account deletion closed it).
                .task(id: container.liveFeed.generation) { await container.liveFeed.observe() }
                .task(id: container.favorites.codes) { await container.seriesFeed.load() }
                // Ad consent, then the ads SDK: once the app itself is on screen, never over the splash or the intro.
                .task { await container.ads.prepare() }
                .onAppear {
                    if !container.favorites.hasChosen, !AppConfig.skipTeamPicker {
                        coordinator.showsTeamPicker = true
                    }
                }
            } else if let error = session.profileError {
                ZStack {
                    PitchBackground()
                    ErrorStateView(
                        title: "Rain delay",
                        message: error,
                        onRetry: { Task { await session.retryProfile() } }
                    )
                }
            } else {
                ZStack {
                    PitchBackground()
                    VStack(spacing: 12) {
                        ProgressView().tint(Theme.chalk)
                        Text("Padding up…")
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        }
        #if DEBUG
        .task(id: session.profile != nil) {
            if session.profile != nil, let url = AppConfig.launchDeepLink {
                coordinator.handle(url)
            }
        }
        #endif
        .sheet(isPresented: $coordinator.showsTeamPicker) {
            MyTeamsPicker(favorites: container.favorites) {
                container.liveFeed.refresh()
            }
            .environment(container)
            .environment(coordinator)
        }
        .fullScreenCover(item: $coordinator.activeGame) { setup in
            CricketGameView(viewModel: container.makeGameViewModel(setup: setup))
                .environment(container)
                .environment(session)
                .environment(coordinator)
        }
    }
}
