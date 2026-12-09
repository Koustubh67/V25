import CoreHaptics
import UIKit

/// Cricket-flavoured haptics: boundaries, wickets and match results.
@MainActor
final class HapticManager {
    static let enabledKey = "settings.hapticsEnabled"

    private var engine: CHHapticEngine?
    private let supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics

    var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.enabledKey) }
    }

    func selection() {
        guard isEnabled else { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    func play(_ outcome: BallOutcome) {
        guard isEnabled else { return }
        switch outcome {
        case .six:
            // Bat-on-ball crack followed by the crowd swell.
            playPattern([(0, 1.0, 1.0), (0.09, 0.6, 0.4), (0.18, 0.4, 0.2)])
        case .four:
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .wicket:
            // Stumps rattled: three sharp knocks.
            playPattern([(0, 0.9, 0.9), (0.07, 0.7, 0.9), (0.14, 0.5, 0.9)])
        case .dot:
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        case .freeHit, .skipped:
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }

    func matchEnded(passed: Bool) {
        guard isEnabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(passed ? .success : .error)
    }

    /// Plays transient taps as (time, intensity, sharpness). Falls back to UIKit feedback without CoreHaptics.
    private func playPattern(_ taps: [(TimeInterval, Float, Float)]) {
        guard supportsHaptics else {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            return
        }
        do {
            if engine == nil {
                engine = try CHHapticEngine()
                engine?.resetHandler = { [weak self] in
                    Task { @MainActor in try? self?.engine?.start() }
                }
            }
            try engine?.start()
            let events = taps.map { time, intensity, sharpness in
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
                    ],
                    relativeTime: time
                )
            }
            let player = try engine?.makePlayer(with: CHHapticPattern(events: events, parameters: []))
            try player?.start(atTime: CHHapticTimeImmediate)
        } catch {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        }
    }
}
