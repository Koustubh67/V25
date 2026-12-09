import SwiftUI

/// Post-match scorecard with rewards and next actions.
struct MatchResultView: View {
    let result: MatchResult
    let title: String
    let mode: GameMode
    let hasNext: Bool
    let onNext: () -> Void
    let onReplay: () -> Void
    let onDone: () -> Void

    /// Career needs a pass; other modes celebrate any runs on the board.
    private var isWin: Bool {
        mode == .career ? result.passed : result.score > 0
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: isWin ? "trophy.fill" : "cloud.rain.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(isWin ? Theme.gold : Theme.sky)
                    .symbolEffect(.bounce, value: result.score)
                    .padding(.top, 32)

                Text(title)
                    .font(.largeTitle.bold())

                if mode == .career {
                    StarRow(stars: result.stars, size: 34)
                    if !result.passed {
                        Text("Score 4 out of 6 to win the over.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }

                VStack(spacing: 4) {
                    Text("\(result.score)")
                        .font(.system(size: 56, weight: .heavy, design: .rounded).monospacedDigit())
                    Text("POINTS")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.secondaryText)
                }

                HStack(spacing: 12) {
                    tile(value: "\(result.correctCount)/\(result.ballsFaced)", title: "Correct")
                    tile(value: "\(result.bestStreak)", title: "Best streak")
                    tile(value: "\(result.wicketsLost)", title: "Wickets")
                }

                HStack(spacing: 12) {
                    reward(symbol: "circle.hexagongrid.fill", value: "+\(result.coinsEarned)", title: "Coins")
                    reward(symbol: "sparkles", value: "+\(result.xpEarned)", title: "XP")
                }

                VStack(spacing: 12) {
                    if hasNext {
                        Button("Next Over", action: onNext)
                            .buttonStyle(PrimaryButtonStyle())
                    }
                    Button(hasNext ? "Replay" : "Play again", action: onReplay)
                        .buttonStyle(hasNext ? AnyButtonStyle(SecondaryButtonStyle()) : AnyButtonStyle(PrimaryButtonStyle()))
                    Button("Done", action: onDone)
                        .buttonStyle(SecondaryButtonStyle())
                }
                .padding(.top, 8)
            }
            .padding(24)
        }
    }

    private func tile(value: String, title: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
            Text(title)
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .cardStyle()
    }

    private func reward(symbol: String, value: String, title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(Theme.gold)
            Text(value)
                .font(.headline.monospacedDigit())
            Text(title)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .cardStyle(highlighted: true)
    }
}

/// Type-erased button style so one button can switch styles.
struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView

    init<S: ButtonStyle>(_ style: S) {
        make = { AnyView(style.makeBody(configuration: $0)) }
    }

    func makeBody(configuration: Configuration) -> some View {
        make(configuration)
    }
}

#Preview {
    ZStack {
        PitchBackground()
        MatchResultView(
            result: MatchResult(score: 2_340, correctCount: 5, ballsFaced: 6, wicketsLost: 1, bestStreak: 4,
                                stars: 2, passed: true, coinsEarned: 95, xpEarned: 234, unlockedLevel: 5),
            title: "Over won!",
            mode: .career,
            hasNext: true,
            onNext: {}, onReplay: {}, onDone: {}
        )
    }
    .foregroundStyle(Theme.chalk)
    .preferredColorScheme(.light)
}
