import Foundation

/// The big moments of a ball, for the animations and the crowd: a six (fire), a four (confetti) or a wicket (the
/// duck walks on).
enum Celebration: Equatable, Sendable {
    case six
    case four
    /// A wicket. `runs` and `balls` are the dismissed batter's (since the previous wicket), dismissal ball included.
    case out(runs: Int, balls: Int)

    /// Out for nought: the cricket meaning of a duck.
    var isDuck: Bool {
        if case .out(0, _) = self { return true }
        return false
    }

    /// Out for nought, first ball faced.
    var isGoldenDuck: Bool {
        if case .out(0, 1) = self { return true }
        return false
    }

    /// What the duck's sign says on a wicket.
    var duckSign: String? {
        guard case .out(let runs, _) = self else { return nil }
        if isGoldenDuck { return "GOLDEN DUCK!" }
        if isDuck { return "DUCK!" }
        return "OUT for \(runs)"
    }

    /// How long the moment stays on screen before the game moves on.
    var duration: Double {
        switch self {
        case .six, .out: 2.8
        case .four: 2.4
        }
    }

    /// nil for an ordinary ball. `innings` is the innings the ball belongs to, with or without it recorded yet.
    init?(event: BallEvent, innings: InningsState) {
        switch event.result {
        case .six:
            self = .six
        case .four:
            self = .four
        case .bowled, .lbw, .caught:
            var balls = innings.events
            if let index = balls.lastIndex(where: { $0.id == event.id }) {
                balls = Array(balls[...index])
            } else {
                balls.append(event)
            }
            // The dismissed batter came in after the previous wicket.
            let start = balls.dropLast().lastIndex(where: { $0.result.isWicket }).map { $0 + 1 } ?? 0
            let faced = balls[start...].filter(\.isLegal)
            self = .out(runs: faced.reduce(0) { $0 + $1.result.runs }, balls: faced.count)
        default:
            return nil
        }
    }
}
