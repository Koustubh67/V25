import AudioToolbox
import Foundation

/// Lightweight audio cues. Uses system sounds for now; swap in bundled custom sounds in Phase 8.
@MainActor
final class SoundManager {
    static let enabledKey = "settings.soundEnabled"

    var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.enabledKey) }
    }

    func play(_ outcome: BallOutcome) {
        guard isEnabled else { return }
        switch outcome {
        case .six, .four: AudioServicesPlaySystemSound(1057)
        case .wicket: AudioServicesPlaySystemSound(1073)
        case .dot, .freeHit, .skipped: AudioServicesPlaySystemSound(1104)
        }
    }

    func tick() {
        guard isEnabled else { return }
        AudioServicesPlaySystemSound(1103)
    }

    // MARK: Cricket game: the stadium

    /// Created on first use, so screens without the game never start audio.
    private lazy var stadium = StadiumSound()
    private var stadiumStarted = false

    /// The crowd's murmur, while the game screen is open.
    func startCrowd() {
        guard isEnabled else { return }
        stadiumStarted = true
        stadium.startMurmur()
    }

    func stopCrowd() {
        guard stadiumStarted else { return }
        stadium.stopMurmur()
    }

    /// The sound of a ball as it's played: the bat if it connected, and the crowd for a big moment.
    func playBall(_ event: BallEvent, celebration: Celebration?) {
        guard isEnabled else { return }
        stadiumStarted = true
        let connected = event.timing != .missed && event.timing != .left && event.result != .wide
        if connected { stadium.play(.bat, volume: 0.9) }
        switch celebration {
        case .six:
            stadium.play(.roar)
            stadium.play(.whoosh, volume: 0.7, after: 0.05)
        case .four:
            stadium.play(.cheer)
        case .out:
            stadium.play(.groan, volume: 0.9)
            // As the duck walks on.
            stadium.play(.quack, volume: 0.8, after: 0.75)
        case nil:
            break
        }
    }
}
