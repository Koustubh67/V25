import SwiftUI

/// Career chapters and their 10 Overs, with stars and locks.
struct CareerMapView: View {
    @State private var viewModel: CareerViewModel
    @Environment(AppCoordinator.self) private var coordinator

    init(viewModel: CareerViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 5)

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ForEach(viewModel.chapters) { chapter in
                    chapterCard(chapter)
                }
            }
            .padding(16)
        }
        .background(PitchBackground())
        .navigationTitle("Career")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func chapterCard(_ chapter: CareerChapter) -> some View {
        let unlocked = viewModel.isUnlocked(chapter)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("CHAPTER \(chapter.rawValue)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.gold)
                    Text(chapter.title)
                        .font(.headline)
                    Text(chapter.subtitle)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                if unlocked {
                    Text(viewModel.starsText(for: chapter))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Theme.gold)
                } else {
                    Image(systemName: "lock.fill")
                        .foregroundStyle(Theme.secondaryText)
                }
            }

            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(viewModel.levels(in: chapter)) { status in
                    LevelButton(status: status) {
                        coordinator.start(.career(level: status.level))
                    }
                }
            }
        }
        .cardStyle(highlighted: unlocked && chapter == CareerChapter.chapter(forLevel: viewModel.unlockedLevel))
        .opacity(unlocked ? 1 : 0.55)
    }
}

private struct LevelButton: View {
    let status: CareerLevelStatus
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ZStack {
                    Circle()
                        .fill(status.isCurrent ? Theme.gold : (status.isUnlocked ? Theme.cardStrong : Theme.card))
                    if status.isUnlocked {
                        Text("\(status.level)")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(status.isCurrent ? Theme.pitchDark : Theme.chalk)
                    } else {
                        Image(systemName: "lock.fill")
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                .frame(width: 44, height: 44)
                StarRow(stars: status.stars, size: 8)
            }
        }
        .buttonStyle(.plain)
        .disabled(!status.isUnlocked)
        .accessibilityLabel(status.isUnlocked ? "Over \(status.level), \(status.stars) stars" : "Over \(status.level), locked")
    }
}

#Preview {
    let container = AppContainer.mock(signedIn: true)
    let session = SessionViewModel(auth: container.auth, users: container.users)
    return NavigationStack {
        CareerMapView(viewModel: CareerViewModel(session: session))
    }
    .environment(AppCoordinator())
    .task { session.start() }
    .preferredColorScheme(.light)
}
