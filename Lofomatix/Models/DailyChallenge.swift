import Foundation

/// A Live Match Pulse challenge: generated daily on the device, or hand-made in `/dailyChallenges`.
struct DailyChallenge: Identifiable, Codable, Sendable, Equatable {
    let id: String
    let title: String
    let league: String
    let subtitle: String?
    let expiresAt: Date
    let questionIds: [String]

    init(id: String, title: String, league: String, subtitle: String? = nil, expiresAt: Date, questionIds: [String]) {
        self.id = id
        self.title = title
        self.league = league
        self.subtitle = subtitle
        self.expiresAt = expiresAt
        self.questionIds = questionIds
    }

    var questionCount: Int { questionIds.count }

    func isExpired(at date: Date = Date()) -> Bool {
        expiresAt <= date
    }
}
