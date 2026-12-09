import Foundation

/// Remembers the questions this device was dealt recently, so new matches prefer fresh ones.
@MainActor
final class RecentQuestions {
    static let capacity = 150

    private let defaults: UserDefaults
    private let key: String
    private var ids: [String]

    init(defaults: UserDefaults = .standard, key: String = "recentQuestionIds") {
        self.defaults = defaults
        self.key = key
        self.ids = defaults.stringArray(forKey: key) ?? []
    }

    var all: Set<String> { Set(ids) }

    func record(_ newIds: [String]) {
        guard !newIds.isEmpty else { return }
        let fresh = Set(newIds)
        ids = Array((ids.filter { !fresh.contains($0) } + newIds).suffix(Self.capacity))
        defaults.set(ids, forKey: key)
    }
}
