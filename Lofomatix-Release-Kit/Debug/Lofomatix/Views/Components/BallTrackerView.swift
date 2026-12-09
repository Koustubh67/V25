import SwiftUI

/// "This over" strip: 6 • 4 W FH SS, with empty slots for the balls still to come.
struct BallTrackerView: View {
    let outcomes: [BallOutcome]
    var ballsPerOver = 6

    private var emptySlots: Int {
        let counted = outcomes.filter { $0 != .skipped }.count
        return max(0, ballsPerOver - counted)
    }

    var body: some View {
        HStack(spacing: 8) {
            Text("THIS OVER")
                .font(.caption2.weight(.bold))
                .foregroundStyle(Theme.secondaryText)
            ForEach(Array(outcomes.enumerated()), id: \.offset) { _, outcome in
                BallChip(outcome: outcome)
                    .transition(.scale.combined(with: .opacity))
            }
            ForEach(0..<emptySlots, id: \.self) { _ in
                Circle()
                    .stroke(Color.white.opacity(0.2), lineWidth: 1.5)
                    .frame(width: 28, height: 28)
            }
        }
        .animation(.spring(response: 0.3), value: outcomes)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("This over: " + outcomes.map(\.symbol).joined(separator: ", "))
    }
}

struct BallChip: View {
    let outcome: BallOutcome

    var body: some View {
        Text(outcome.symbol)
            .font(.system(size: outcome.symbol.count > 1 ? 10 : 13, weight: .heavy, design: .rounded))
            .foregroundStyle(outcome == .six ? Theme.pitchDark : .white)
            .frame(width: 28, height: 28)
            .background(Theme.color(for: outcome), in: Circle())
    }
}

#Preview {
    BallTrackerView(outcomes: [.six, .four, .wicket, .skipped, .freeHit])
        .padding()
        .background(Theme.pitch)
}
