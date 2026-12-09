import FirebaseDatabase
import Foundation

/// The question bank from `/questions`, with "Ask the Dugout" counts from `/questionStats`.
/// Loaded once and cached for a few hours; the whole bank is small (about 400 bytes per question).
@MainActor
final class QuestionBank {
    static let maxAge: TimeInterval = 6 * 60 * 60

    private let root: DatabaseReference
    private var cached: [Question]?
    private var loadedAt = Date.distantPast
    private var loading: Task<[Question], Error>?

    init(root: DatabaseReference) {
        self.root = root
    }

    func questions() async throws -> [Question] {
        if let cached, Date().timeIntervalSince(loadedAt) < Self.maxAge { return cached }
        if let loading { return try await loading.value }

        let task = Task { try await load() }
        loading = task
        defer { loading = nil }
        let questions = try await task.value
        cached = questions
        loadedAt = Date()
        return questions
    }

    private func load() async throws -> [Question] {
        do {
            let questions = try await root.child("questions").getData().value as? [String: Any] ?? [:]
            let stats = (try? await root.child("questionStats").getData().value as? [String: Any]) ?? [:]
            return Self.parse(questions: questions, stats: stats)
        } catch {
            throw RealtimeCoding.map(error)
        }
    }

    /// Turns the raw nodes into `Question`s, skipping inactive or malformed ones. Sorted by id.
    nonisolated static func parse(questions: [String: Any], stats: [String: Any]) -> [Question] {
        questions.compactMap { id, raw -> Question? in
            guard var node = raw as? [String: Any], node["active"] as? Bool != false else { return nil }
            node["id"] = id
            node.removeValue(forKey: "active")
            if let counts = stats[id] as? [String: Any], let options = node["options"] as? [Any] {
                node["answerCounts"] = options.indices.map { (counts["o\($0)"] as? Int) ?? 0 }
            }
            return try? RealtimeCoding.decode(Question.self, from: node)
        }
        .sorted { $0.id < $1.id }
    }
}
