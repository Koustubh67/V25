import SwiftUI

struct HomeView: View {
    @State private var viewModel: HomeViewModel
    @Environment(SessionViewModel.self) private var session
    @Environment(AppCoordinator.self) private var coordinator

    init(viewModel: HomeViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        @Bindable var coordinator = coordinator

        NavigationStack(path: $coordinator.playPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let profile = session.profile {
                        HomeHeader(profile: profile)
                    }

                    livePulseSection

                    Text("Game Modes")
                        .font(.title3.bold())
                        .padding(.top, 4)

                    ModeCard(
                        mode: .career,
                        subtitle: viewModel.careerSubtitle(for: session.profile),
                        symbol: "map.fill",
                        accent: Theme.gold
                    ) {
                        coordinator.showCareer()
                    }

                    ModeCard(mode: .superOver, subtitle: GameMode.superOver.tagline, symbol: "bolt.fill", accent: Theme.sky) {
                        coordinator.start(.superOver)
                    }

                    ModeCard(mode: .testMatch, subtitle: GameMode.testMatch.tagline, symbol: "infinity", accent: Theme.leather) {
                        coordinator.start(.testMatch)
                    }
                }
                .padding(16)
            }
            .background(PitchBackground())
            .navigationTitle("Play")
            .toolbar {
                if let coins = session.profile?.coins {
                    ToolbarItem(placement: .topBarTrailing) { CoinBadge(coins: coins) }
                }
            }
            .navigationDestination(for: AppCoordinator.Route.self) { route in
                switch route {
                case .career:
                    CareerMapView(viewModel: CareerViewModel(session: session))
                }
            }
            .task { await viewModel.loadChallenges() }
            .refreshable { await viewModel.loadChallenges() }
        }
    }

    @ViewBuilder
    private var livePulseSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Live Match Pulse", systemImage: "dot.radiowaves.left.and.right")
                    .font(.title3.bold())
                Spacer()
                if viewModel.challengeState.isLoading {
                    ProgressView().tint(Theme.chalk)
                }
            }

            if let error = viewModel.challengeState.errorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .cardStyle()
            } else if viewModel.challenges.isEmpty && viewModel.challengeState == .loaded {
                Text("No live challenge right now. A new one drops every day.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardStyle()
            } else {
                ForEach(viewModel.challenges) { challenge in
                    Button {
                        coordinator.start(.live(challenge))
                    } label: {
                        LiveChallengeCard(
                            challenge: challenge,
                            timeRemaining: viewModel.timeRemainingText(for: challenge)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct HomeHeader: View {
    let profile: UserProfile

    var body: some View {
        HStack(spacing: 14) {
            Text(Countries.flag(for: profile.countryCode))
                .font(.system(size: 40))
            VStack(alignment: .leading, spacing: 4) {
                Text(profile.username)
                    .font(.title2.bold())
                Text("\(profile.rank.title) · \(profile.xp) XP")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                ProgressView(value: profile.rank.progress(xp: profile.xp))
                    .tint(Theme.primary)
            }
        }
        .cardStyle()
    }
}

private struct LiveChallengeCard: View {
    let challenge: DailyChallenge
    let timeRemaining: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("LIVE")
                    .font(.caption.weight(.heavy))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.leather, in: Capsule())
                Text(challenge.league.uppercased())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                Text(timeRemaining)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
            }
            Text(challenge.title)
                .font(.headline)
            if let subtitle = challenge.subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
            HStack {
                Text("\(challenge.questionCount) balls · Powerplay ×2 on the first over")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.gold)
            }
        }
        .foregroundStyle(Theme.chalk)
        .cardStyle(highlighted: true)
    }
}

private struct ModeCard: View {
    let mode: GameMode
    let subtitle: String
    let symbol: String
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(accent)
                    .frame(width: 52, height: 52)
                    .background(accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 4) {
                    Text(mode.title)
                        .font(.headline)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundStyle(Theme.secondaryText)
            }
            .foregroundStyle(Theme.chalk)
            .cardStyle()
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    let container = AppContainer.mock(signedIn: true)
    let session = SessionViewModel(auth: container.auth, users: container.users)
    return HomeView(viewModel: HomeViewModel(quiz: container.quiz))
        .environment(session)
        .environment(AppCoordinator())
        .task { session.start() }
        .preferredColorScheme(.light)
}
