import SwiftUI

/// Circular ball clock that drains and turns red as time runs out.
struct TimerRingView: View {
    /// 1 = full, 0 = empty.
    let progress: Double
    let secondsLeft: Int
    var size: CGFloat = 64

    private var color: Color {
        switch progress {
        case ..<0.25: Theme.leather
        case ..<0.5: Theme.gold
        default: Theme.chalk
        }
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.12), lineWidth: 6)
            Circle()
                .trim(from: 0, to: max(0, min(1, progress)))
                .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.1), value: progress)
            Text("\(secondsLeft)")
                .font(.system(size: size * 0.36, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
                .contentTransition(.numericText())
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(secondsLeft) seconds left")
    }
}

#Preview {
    HStack(spacing: 20) {
        TimerRingView(progress: 0.9, secondsLeft: 14)
        TimerRingView(progress: 0.4, secondsLeft: 6)
        TimerRingView(progress: 0.1, secondsLeft: 1)
    }
    .padding()
    .background(Theme.pitch)
}
