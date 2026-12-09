import Foundation
import Observation

/// Cricket IQ: reading the next ball while watching a live match (PLAN.md §P.14). A test of cricket sense, not a
/// wager: every correct read counts the same (no odds, no payouts, no points) and the record stays on this device.
enum BallPrediction: String, CaseIterable, Identifiable, Sendable, Codable {
    case dot, runs, four, six, wicket

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dot: "Dot"
        case .runs: "1–3"
        case .four: "Four"
        case .six: "Six"
        case .wicket: "Wicket"
        }
    }

    /// What a delivery turned out to be. `nil` for extras and notes — those don't settle a prediction.
    static func outcome(of entry: CommentaryEntry) -> BallPrediction? {
        switch entry.kind {
        case .dot: return .dot
        case .run: return (entry.runs ?? 1) == 0 ? .dot : ((entry.runs ?? 1) >= 4 ? .four : .runs)
        case .four: return .four
        case .six: return .six
        case .wicket: return .wicket
        case .wide, .noball, .bye, .info: return nil
        }
    }
}

struct PredictionResult: Equatable, Sendable {
    var prediction: BallPrediction
    var actual: BallPrediction
    var ball: String?

    var isCorrect: Bool { prediction == actual }
}

/// Balls read, read right, and the current / best run of right reads. (Older saves also hold a `points` total from
/// when outcomes were weighted; it's ignored.)
struct PredictionStats: Codable, Equatable, Sendable {
    var made = 0
    var correct = 0
    var streak = 0
    var bestStreak = 0

    var accuracy: Int { made > 0 ? Int((Double(correct) / Double(made) * 100).rounded()) : 0 }
}

@MainActor
@Observable
final class PredictionStore {
    static let storageKey = "predictions.stats.v1"

    private(set) var stats: PredictionStats
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode(PredictionStats.self, from: data) {
            stats = saved
        } else {
            stats = PredictionStats()
        }
    }

    func record(_ result: PredictionResult) {
        var updated = stats
        updated.made += 1
        if result.isCorrect {
            updated.correct += 1
            updated.streak += 1
            updated.bestStreak = max(updated.bestStreak, updated.streak)
        } else {
            updated.streak = 0
        }
        stats = updated
        if let data = try? JSONEncoder().encode(updated) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    /// Clears the saved Cricket IQ record. Called when the account is deleted (PLAN.md §P.23).
    func reset() {
        stats = PredictionStats()
        defaults.removeObject(forKey: Self.storageKey)
    }
}

/// Tracks one pending prediction against the commentary feed.
struct PredictionTracker: Equatable, Sendable {
    private(set) var pending: BallPrediction?
    /// Newest commentary id when the prediction was made; only later balls settle it.
    private(set) var anchor: String?

    mutating func predict(_ prediction: BallPrediction, latestEntryID: String?) {
        if pending == nil { anchor = latestEntryID }
        pending = prediction
    }

    mutating func cancel() {
        pending = nil
        anchor = nil
    }

    /// Settles the prediction with the first legal delivery after the anchor. `entries` are newest first.
    mutating func settle(with entries: [CommentaryEntry]) -> PredictionResult? {
        guard let pending else { return nil }
        let newer = entries.filter { anchor == nil || $0.id > anchor! }.reversed()
        for entry in newer {
            if let actual = BallPrediction.outcome(of: entry) {
                self.pending = nil
                anchor = nil
                return PredictionResult(prediction: pending, actual: actual, ball: entry.ball)
            }
            // Extras and notes don't count; keep waiting after them.
            anchor = entry.id
        }
        return nil
    }
}
