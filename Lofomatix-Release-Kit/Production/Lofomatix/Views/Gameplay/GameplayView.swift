import SwiftUI

/// Full-screen match. Renders `GameplayViewModel` state and forwards taps; no game logic here.
struct GameplayView: View {
    @State private var viewModel: GameplayViewModel
    @State private var confirmQuit = false
    @Environment(AppCoordinator.self) private var coordinator

    init(viewModel: GameplayViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        ZStack {
            PitchBackground()

            switch viewModel.phase {
            case .loading:
                StatusView(symbol: "figure.cricket", title: "Walking out to bat…", showsProgress: true)
            case .countdown(let step):
                CountdownView(step: step, title: viewModel.config.displayTitle, isPowerplay: viewModel.rules.powerplayBalls > 0)
            case .playing, .revealing:
                matchContent
            case .submitting:
                StatusView(symbol: "video.fill", title: "Third umpire is checking…", showsProgress: true)
            case .finished(let result):
                MatchResultView(
                    result: result,
                    title: viewModel.resultTitle,
                    mode: viewModel.config.mode,
                    hasNext: viewModel.nextConfig != nil,
                    onNext: { if let next = viewModel.nextConfig { coordinator.start(next) } },
                    onReplay: { coordinator.start(viewModel.config.replay()) },
                    onDone: { coordinator.closeMatch() }
                )
            case .submitFailed(let message):
                ErrorStateView(
                    title: "Couldn't save your innings",
                    message: message,
                    retryTitle: "Retry upload",
                    onRetry: { Task { await viewModel.submit() } },
                    onClose: { coordinator.closeMatch() }
                )
            case .failed(let message):
                ErrorStateView(
                    title: "Match abandoned",
                    message: message,
                    onRetry: { Task { await viewModel.retry() } },
                    onClose: { coordinator.closeMatch() }
                )
            }
        }
        .foregroundStyle(Theme.chalk)
        .task { await viewModel.start() }
        .onDisappear { viewModel.stop() }
        .confirmationDialog("Leave this match?", isPresented: $confirmQuit, titleVisibility: .visible) {
            Button("Leave match", role: .destructive) {
                viewModel.stop()
                coordinator.closeMatch()
            }
            Button("Keep batting", role: .cancel) {}
        } message: {
            Text("Your score won't count and you won't earn rewards.")
        }
    }

    // MARK: - Match

    private var matchContent: some View {
        VStack(spacing: 14) {
            topBar
            ScoreboardView(viewModel: viewModel)

            if let progress = viewModel.matchTimeProgress {
                MatchClockView(progress: progress, secondsLeft: Int((viewModel.matchTimeRemaining ?? 0).rounded(.up)))
            }

            ScrollView {
                VStack(spacing: 14) {
                    questionCard
                    options
                }
                .padding(.bottom, 8)
            }
            .scrollBounceBehavior(.basedOnSize)

            if viewModel.phase == .revealing && !viewModel.isSuperOver {
                RevealPanel(
                    headline: viewModel.revealHeadline,
                    outcome: viewModel.lastEvaluation?.outcome,
                    explanation: viewModel.currentQuestion?.explanation ?? "",
                    buttonTitle: viewModel.revealButtonTitle,
                    onNext: viewModel.nextBall
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                LifelineBar(
                    items: LifelineType.allCases.map { type in
                        LifelineBar.Item(
                            type: type,
                            count: viewModel.count(of: type),
                            isEnabled: viewModel.canUse(type),
                            isActive: viewModel.isActive(type)
                        )
                    },
                    usedThisMatch: viewModel.lifelinesUsed,
                    onUse: viewModel.use
                )
            }

            BallTrackerView(outcomes: viewModel.currentOver)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .animation(.easeInOut(duration: 0.25), value: viewModel.phase)
    }

    private var topBar: some View {
        HStack {
            Button {
                confirmQuit = true
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .frame(width: 36, height: 36)
                    .background(Theme.card, in: Circle())
            }
            .accessibilityLabel("Leave match")
            Spacer()
            Text(viewModel.config.displayTitle)
                .font(.headline)
            Spacer()
            TimerRingView(
                progress: viewModel.ballTimeProgress,
                secondsLeft: viewModel.ballSecondsLeft,
                size: 44
            )
        }
    }

    private var questionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(viewModel.ballCounterText.uppercased())
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.gold)
                Spacer()
                if let category = viewModel.currentQuestion?.category {
                    Text(category.displayName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            Text(viewModel.currentQuestion?.prompt ?? "")
                .font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            if viewModel.isFreeHitActive {
                Label("Free Hit active — you can't be out this ball", systemImage: "shield.lefthalf.filled")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.sky)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private var options: some View {
        VStack(spacing: 10) {
            if let question = viewModel.currentQuestion {
                ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                    OptionButton(
                        letter: String(UnicodeScalar(65 + index).map(Character.init) ?? "?"),
                        text: option,
                        state: viewModel.optionState(at: index),
                        pollPercentage: viewModel.dugoutPoll?[safe: index],
                        action: { viewModel.select(index) }
                    )
                }
            }
        }
        .id(viewModel.currentQuestion?.id)
        .transition(.asymmetric(insertion: .move(edge: .trailing), removal: .opacity))
    }
}

// MARK: - Subviews

private struct ScoreboardView: View {
    let viewModel: GameplayViewModel

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("SCORE")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Theme.secondaryText)
                Text("\(viewModel.score)")
                    .font(.system(.title, design: .rounded).weight(.heavy).monospacedDigit())
                    .contentTransition(.numericText())
                    .animation(.snappy, value: viewModel.score)
            }
            Spacer()
            stat(title: "OVERS", value: viewModel.oversText)
            if let limit = viewModel.rules.wicketLimit {
                VStack(spacing: 4) {
                    Text("WICKETS")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.secondaryText)
                    WicketIndicator(lost: viewModel.wickets, total: limit)
                }
            }
            VStack(spacing: 4) {
                Text("STREAK \(viewModel.streak)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Theme.secondaryText)
                HStack(spacing: 4) {
                    Text("×\(viewModel.nextMultiplier)")
                        .font(.headline.weight(.heavy))
                        .foregroundStyle(viewModel.nextMultiplier > 1 ? Theme.gold : Theme.chalk)
                    if viewModel.isPowerplay {
                        Text("PP")
                            .font(.caption2.weight(.heavy))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Theme.sky, in: Capsule())
                            .accessibilityLabel("Powerplay, double points")
                    }
                }
            }
        }
        .cardStyle()
    }

    private func stat(title: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(Theme.secondaryText)
            Text(value)
                .font(.headline.monospacedDigit())
        }
    }
}

private struct MatchClockView: View {
    let progress: Double
    let secondsLeft: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "stopwatch.fill")
                .foregroundStyle(progress < 0.2 ? Theme.leather : Theme.gold)
            ProgressView(value: max(0, min(1, progress)))
                .tint(progress < 0.2 ? Theme.leather : Theme.gold)
            Text("\(secondsLeft)s")
                .font(.headline.monospacedDigit())
                .frame(width: 40, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(secondsLeft) seconds left in the Super Over")
    }
}

private struct RevealPanel: View {
    let headline: String
    let outcome: BallOutcome?
    let explanation: String
    let buttonTitle: String
    let onNext: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if let outcome {
                    BallChip(outcome: outcome)
                }
                Text(headline)
                    .font(.headline.weight(.heavy))
            }
            if !explanation.isEmpty {
                Text(explanation)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(buttonTitle, action: onNext)
                .buttonStyle(PrimaryButtonStyle())
        }
        .cardStyle(highlighted: true)
    }
}

private struct CountdownView: View {
    let step: Int
    let title: String
    let isPowerplay: Bool

    var body: some View {
        VStack(spacing: 16) {
            Text(title.uppercased())
                .font(.headline)
                .foregroundStyle(Theme.secondaryText)
            Text("\(step)")
                .font(.system(size: 120, weight: .heavy, design: .rounded))
                .foregroundStyle(Theme.gold)
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy, value: step)
            if isPowerplay {
                Label("Powerplay: first over scores double", systemImage: "bolt.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.sky)
            }
        }
    }
}

private struct StatusView: View {
    let symbol: String
    let title: String
    var showsProgress = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 56))
                .foregroundStyle(Theme.gold)
                .symbolEffect(.pulse)
            Text(title)
                .font(.title3.weight(.semibold))
            if showsProgress {
                ProgressView().tint(Theme.chalk)
            }
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

#Preview {
    let container = AppContainer.mock(signedIn: true)
    return GameplayView(
        viewModel: GameplayViewModel(config: .career(level: 1), quiz: container.quiz, inventory: .starter, countdownSteps: 0)
    )
    .environment(AppCoordinator())
    .preferredColorScheme(.light)
}
