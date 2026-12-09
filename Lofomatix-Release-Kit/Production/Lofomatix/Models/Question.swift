import Foundation

/// Broad editorial bucket a question belongs to.
enum QuestionCategory: String, Codable, Sendable, CaseIterable {
    case icc = "ICC"
    case international = "International"
    case league = "League"
    case domestic = "Domestic"
    case records = "Records"
    case legends = "Legends"
    case womens = "Womens"
    case laws = "Laws"
    case unknown = "Unknown"

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = QuestionCategory(rawValue: raw) ?? .unknown
    }

    var displayName: String {
        switch self {
        case .icc: "ICC Events"
        case .international: "International"
        case .league: "T20 Leagues"
        case .domestic: "Domestic"
        case .records: "Records"
        case .legends: "Legends"
        case .womens: "Women's Cricket"
        case .laws: "Laws of the Game"
        case .unknown: "Cricket"
        }
    }
}

/// A single trivia "ball", from `/questions` in the Realtime Database.
struct Question: Identifiable, Codable, Sendable, Hashable {
    let id: String
    let prompt: String
    let options: [String]
    let correctIndex: Int
    let explanation: String
    let category: QuestionCategory
    let leagueTag: String?
    let countryTags: [String]
    let difficulty: Int
    /// Historical answer counts per option index (for "Ask the Dugout"). `nil` when no data yet.
    let answerCounts: [Int]?

    init(
        id: String,
        prompt: String,
        options: [String],
        correctIndex: Int,
        explanation: String,
        category: QuestionCategory,
        leagueTag: String? = nil,
        countryTags: [String] = [],
        difficulty: Int,
        answerCounts: [Int]? = nil
    ) {
        self.id = id
        self.prompt = prompt
        self.options = options
        self.correctIndex = correctIndex
        self.explanation = explanation
        self.category = category
        self.leagueTag = leagueTag
        self.countryTags = countryTags
        self.difficulty = difficulty
        self.answerCounts = answerCounts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        prompt = try c.decode(String.self, forKey: .prompt)
        options = try c.decode([String].self, forKey: .options)
        correctIndex = try c.decode(Int.self, forKey: .correctIndex)
        explanation = try c.decodeIfPresent(String.self, forKey: .explanation) ?? ""
        category = try c.decodeIfPresent(QuestionCategory.self, forKey: .category) ?? .unknown
        leagueTag = try c.decodeIfPresent(String.self, forKey: .leagueTag)
        countryTags = try c.decodeIfPresent([String].self, forKey: .countryTags) ?? []
        difficulty = try c.decodeIfPresent(Int.self, forKey: .difficulty) ?? 1
        answerCounts = try c.decodeIfPresent([Int].self, forKey: .answerCounts)
    }

    func isCorrect(_ index: Int?) -> Bool {
        index == correctIndex
    }

    /// A copy with the options reordered for display. `order[i]` is the original index shown at position `i`.
    func reordered(_ order: [Int]) -> Question {
        guard order.count == options.count, Set(order) == Set(options.indices) else { return self }
        return Question(
            id: id,
            prompt: prompt,
            options: order.map { options[$0] },
            correctIndex: order.firstIndex(of: correctIndex) ?? correctIndex,
            explanation: explanation,
            category: category,
            leagueTag: leagueTag,
            countryTags: countryTags,
            difficulty: difficulty,
            answerCounts: answerCounts.flatMap { counts in
                counts.count == order.count ? order.map { counts[$0] } : nil
            }
        )
    }
}
