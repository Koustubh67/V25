import SwiftUI

struct LeaderboardView: View {
    @State private var viewModel: LeaderboardViewModel

    init(viewModel: LeaderboardViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        @Bindable var viewModel = viewModel

        NavigationStack {
            VStack(spacing: 12) {
                Picker("Board", selection: $viewModel.scope) {
                    ForEach(LeaderboardScope.allCases) { scope in
                        Text(scope.title).tag(scope)
                    }
                }
                .pickerStyle(.segmented)

                Text(viewModel.boardSubtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)

                content
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .background(PitchBackground())
            .navigationTitle("Leaderboards")
            .task(id: viewModel.scope) { await viewModel.load() }
            .safeAreaInset(edge: .bottom) {
                if viewModel.showsPinnedEntry, let mine = viewModel.myEntry {
                    LeaderboardRow(entry: mine, isCurrentPlayer: true)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                        .background(.ultraThinMaterial)
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let error = viewModel.state.errorMessage, viewModel.entries.isEmpty {
            ErrorStateView(title: "Scoreboard offline", message: error) {
                Task { await viewModel.load() }
            }
            Spacer()
        } else if viewModel.state.isLoading && viewModel.entries.isEmpty {
            Spacer()
            ProgressView().tint(Theme.chalk)
            Spacer()
        } else if viewModel.entries.isEmpty {
            Spacer()
            VStack(spacing: 8) {
                Image(systemName: "trophy")
                    .font(.system(size: 44))
                    .foregroundStyle(Theme.gold)
                Text("No scores yet")
                    .font(.headline)
                Text("Finish a match to get on the board.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(viewModel.entries) { entry in
                        LeaderboardRow(entry: entry, isCurrentPlayer: viewModel.isCurrentPlayer(entry))
                    }
                }
                .padding(.bottom, 16)
            }
            .refreshable { await viewModel.load() }
        }
    }
}

private struct LeaderboardRow: View {
    let entry: LeaderboardEntry
    let isCurrentPlayer: Bool

    private var rankColor: Color {
        switch entry.rank {
        case 1: Theme.gold
        case 2: Color(white: 0.8)
        case 3: Color(red: 0.8, green: 0.5, blue: 0.3)
        default: Theme.secondaryText
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(entry.rank.map { "#\($0)" } ?? "—")
                .font(.subheadline.weight(.heavy).monospacedDigit())
                .foregroundStyle(rankColor)
                .frame(width: 48, alignment: .leading)
            Text(Countries.flag(for: entry.countryCode))
                .font(.title3)
            Text(isCurrentPlayer ? "\(entry.username) (You)" : entry.username)
                .font(.body.weight(isCurrentPlayer ? .bold : .regular))
                .lineLimit(1)
            Spacer()
            Text(entry.score.formatted())
                .font(.body.weight(.semibold).monospacedDigit())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(isCurrentPlayer ? Theme.gold.opacity(0.15) : Theme.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(isCurrentPlayer ? Theme.gold.opacity(0.6) : Color.clear))
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    let container = AppContainer.mock(signedIn: true)
    let session = SessionViewModel(auth: container.auth, users: container.users)
    return LeaderboardView(viewModel: LeaderboardViewModel(repository: container.leaderboards, session: session))
        .task { session.start() }
        .preferredColorScheme(.light)
}
