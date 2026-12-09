import Foundation

extension GameMode {
    /// How many questions a match is dealt. Spares beyond the ball limit cover Super Sub swaps.
    var servedQuestions: Int {
        switch self {
        case .career: 9
        case .superOver: 40
        case .testMatch: 60
        case .livePulse: 13
        }
    }

    /// Fewest questions a match can start with.
    var minimumQuestions: Int {
        switch self {
        case .career: 6
        case .superOver, .testMatch, .livePulse: 10
        }
    }
}

/// Deals questions for a match from the bank. Pure, so it is easy to test.
///
/// Recently seen questions are dealt only when there aren't enough fresh ones.
struct QuestionPicker {
    let bank: [Question]
    let recent: Set<String>

    init(bank: [Question], recent: Set<String> = []) {
        self.bank = bank
        self.recent = recent
    }

    /// Career: questions at the chapter's difficulty, topped up from the nearest difficulties. Shuffled.
    func career(level: Int, using rng: inout some RandomNumberGenerator) -> [Question] {
        let difficulty = CareerChapter.chapter(forLevel: level).difficulty
        return pick(difficulty: difficulty, count: GameMode.career.servedQuestions, excluding: [], using: &rng)
            .shuffled(using: &rng)
    }

    /// Super Over: a spread across all difficulties, shuffled.
    func superOver(using rng: inout some RandomNumberGenerator) -> [Question] {
        spread(count: GameMode.superOver.servedQuestions, using: &rng).shuffled(using: &rng)
    }

    /// Test Match: a spread across all difficulties, easy to hard.
    func testMatch(using rng: inout some RandomNumberGenerator) -> [Question] {
        spread(count: GameMode.testMatch.servedQuestions, using: &rng)
    }

    /// Live Match Pulse: the challenge's questions in order, then spares for Super Sub.
    func livePulse(_ challenge: DailyChallenge, using rng: inout some RandomNumberGenerator) -> [Question] {
        let byId = Dictionary(bank.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let main = challenge.questionIds.compactMap { byId[$0] }
        let spareCount = max(0, GameMode.livePulse.servedQuestions - main.count)
        let spares = pick(difficulty: 3, count: spareCount, excluding: Set(main.map(\.id)), using: &rng)
        return main + spares
    }

    // MARK: - Private

    /// `count` questions, preferring `difficulty`, then the nearest difficulties (lower first on ties).
    private func pick(
        difficulty: Int,
        count: Int,
        excluding excluded: Set<String>,
        using rng: inout some RandomNumberGenerator
    ) -> [Question] {
        guard count > 0 else { return [] }
        let order = (1...5).sorted { (abs($0 - difficulty), $0) < (abs($1 - difficulty), $1) }
        var picked: [Question] = []
        var taken = excluded
        for level in order where picked.count < count {
            let batch = take(count - picked.count, from: bank.filter { $0.difficulty == level && !taken.contains($0.id) }, using: &rng)
            batch.forEach { taken.insert($0.id) }
            picked += batch
        }
        return picked
    }

    /// Up to `ceil(count / 5)` per difficulty, easy to hard.
    private func spread(count: Int, using rng: inout some RandomNumberGenerator) -> [Question] {
        let perLevel = Int((Double(count) / 5).rounded(.up))
        let all = (1...5).flatMap { level in
            take(perLevel, from: bank.filter { $0.difficulty == level }, using: &rng)
        }
        return Array(all.prefix(count))
    }

    /// Takes `count` at random, fresh questions first.
    private func take(_ count: Int, from pool: [Question], using rng: inout some RandomNumberGenerator) -> [Question] {
        let fresh = pool.filter { !recent.contains($0.id) }.shuffled(using: &rng)
        let seen = pool.filter { recent.contains($0.id) }.shuffled(using: &rng)
        return Array((fresh + seen).prefix(count))
    }
}

/// A small, fast, seedable generator (SplitMix64) so picks can be reproduced on every device.
struct SeededGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    /// Seeds from a string with FNV-1a, which is stable across launches (unlike `Hasher`).
    init(seed string: String) {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        self.init(seed: hash)
    }

    mutating func next() -> UInt64 {
        state = state &+ 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }
}
