import SwiftUI

/// One answer option. Appearance is driven entirely by the ViewModel's `OptionState`.
struct OptionButton: View {
    let letter: String
    let text: String
    let state: GameplayViewModel.OptionState
    /// "Ask the Dugout" percentage, if that lifeline is active.
    let pollPercentage: Int?
    let action: () -> Void

    private var fill: Color {
        switch state {
        case .idle: Theme.card
        case .eliminated: Color.clear
        case .correct: Theme.turf
        case .wrong: Theme.leather
        case .dimmed: Theme.card.opacity(0.5)
        }
    }

    private var border: Color {
        switch state {
        case .correct: Theme.chalk.opacity(0.8)
        case .wrong: Theme.leather
        default: Theme.stroke
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(letter)
                    .font(.subheadline.weight(.heavy))
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.12), in: Circle())
                Text(text)
                    .font(.body.weight(.semibold))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let pollPercentage {
                    Text("\(pollPercentage)%")
                        .font(.footnote.weight(.bold).monospacedDigit())
                        .foregroundStyle(Theme.gold)
                }
                if state == .correct {
                    Image(systemName: "checkmark.circle.fill")
                } else if state == .wrong {
                    Image(systemName: "xmark.circle.fill")
                }
            }
            .foregroundStyle(state == .eliminated ? Color.white.opacity(0.25) : Theme.chalk)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(minHeight: 56)
            .background(alignment: .leading) {
                if let pollPercentage, state == .idle {
                    GeometryReader { proxy in
                        Theme.gold.opacity(0.18)
                            .frame(width: proxy.size.width * CGFloat(pollPercentage) / 100)
                    }
                }
            }
            .background(fill)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(border, style: StrokeStyle(lineWidth: 1, dash: state == .eliminated ? [5] : []))
            )
            .strikethrough(state == .eliminated)
        }
        .buttonStyle(.plain)
        .disabled(state != .idle)
        .animation(.easeOut(duration: 0.2), value: state)
        .accessibilityLabel("Option \(letter): \(text)" + (pollPercentage.map { ", dugout says \($0) percent" } ?? ""))
    }
}

#Preview {
    VStack(spacing: 10) {
        OptionButton(letter: "A", text: "Brett Lee", state: .idle, pollPercentage: 64) {}
        OptionButton(letter: "B", text: "Lasith Malinga", state: .eliminated, pollPercentage: nil) {}
        OptionButton(letter: "C", text: "Umar Gul", state: .correct, pollPercentage: nil) {}
        OptionButton(letter: "D", text: "Stuart Broad", state: .wrong, pollPercentage: nil) {}
    }
    .padding()
    .background(Theme.pitch)
}
