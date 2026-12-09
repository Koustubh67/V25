import Foundation

/// Cricket-themed lifelines. Raw values are the `inventory` keys in the database and the security rules.
enum LifelineType: String, Codable, Sendable, CaseIterable, Identifiable, Comparable {
    case fiftyFifty
    case dugoutPoll
    case freeHit
    case superSub

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fiftyFifty: "DRS Review"
        case .dugoutPoll: "Ask the Dugout"
        case .freeHit: "Free Hit"
        case .superSub: "Super Sub"
        }
    }

    var summary: String {
        switch self {
        case .fiftyFifty: "Removes two wrong answers."
        case .dugoutPoll: "Shows how other players answered."
        case .freeHit: "A wrong answer won't cost a wicket or break your streak."
        case .superSub: "Swap this ball for a fresh one. Your streak stays."
        }
    }

    /// Price in coins in the lifeline shop. Mirrored in `backend/rules/build.mjs`.
    var coinCost: Int {
        switch self {
        case .fiftyFifty: 40
        case .dugoutPoll: 30
        case .freeHit: 50
        case .superSub: 60
        }
    }

    static func < (lhs: LifelineType, rhs: LifelineType) -> Bool {
        lhs.sortOrder < rhs.sortOrder
    }

    private var sortOrder: Int {
        LifelineType.allCases.firstIndex(of: self) ?? 0
    }
}

/// How many of each lifeline a player owns.
struct LifelineInventory: Codable, Sendable, Equatable {
    var fiftyFifty: Int
    var dugoutPoll: Int
    var freeHit: Int
    var superSub: Int

    init(fiftyFifty: Int = 0, dugoutPoll: Int = 0, freeHit: Int = 0, superSub: Int = 0) {
        self.fiftyFifty = fiftyFifty
        self.dugoutPoll = dugoutPoll
        self.freeHit = freeHit
        self.superSub = superSub
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fiftyFifty = try c.decodeIfPresent(Int.self, forKey: .fiftyFifty) ?? 0
        dugoutPoll = try c.decodeIfPresent(Int.self, forKey: .dugoutPoll) ?? 0
        freeHit = try c.decodeIfPresent(Int.self, forKey: .freeHit) ?? 0
        superSub = try c.decodeIfPresent(Int.self, forKey: .superSub) ?? 0
    }

    subscript(type: LifelineType) -> Int {
        get {
            switch type {
            case .fiftyFifty: fiftyFifty
            case .dugoutPoll: dugoutPoll
            case .freeHit: freeHit
            case .superSub: superSub
            }
        }
        set {
            switch type {
            case .fiftyFifty: fiftyFifty = newValue
            case .dugoutPoll: dugoutPoll = newValue
            case .freeHit: freeHit = newValue
            case .superSub: superSub = newValue
            }
        }
    }

    /// What a brand-new account starts with. Mirrored in `backend/rules/build.mjs`.
    static let starter = LifelineInventory(fiftyFifty: 1, dugoutPoll: 1, freeHit: 1, superSub: 1)
}

/// "Ask the Dugout" answer distribution.
enum DugoutPoll {
    /// Minimum answers before we trust historical data over the synthetic fallback.
    static let minimumSample = 20

    /// Returns whole-number percentages (summing to 100), one per option.
    static func percentages(for question: Question) -> [Int] {
        let optionCount = question.options.count
        guard optionCount > 0 else { return [] }

        if let counts = question.answerCounts, counts.count == optionCount {
            let total = counts.reduce(0, +)
            if total >= minimumSample {
                return normalise(counts.map(Double.init))
            }
        }

        // Synthetic fallback: the "dugout" leans toward the right answer, less so for harder questions.
        let correctShare = max(0.34, 0.80 - Double(question.difficulty - 1) * 0.1)
        var weights = [Double](repeating: 0, count: optionCount)
        let remaining = 1 - correctShare
        // Stable pseudo-random spread for the wrong options, seeded from the question id.
        var seed = question.id.unicodeScalars.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1.value) }
        var wrongWeights: [Double] = []
        for _ in 0..<(optionCount - 1) {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            wrongWeights.append(0.5 + Double((seed >> 33) % 1000) / 1000.0)
        }
        let wrongTotal = wrongWeights.reduce(0, +)
        var wrongIterator = wrongWeights.makeIterator()
        for index in 0..<optionCount {
            if index == question.correctIndex {
                weights[index] = correctShare
            } else if let w = wrongIterator.next() {
                weights[index] = remaining * (w / wrongTotal)
            }
        }
        return normalise(weights)
    }

    /// Largest-remainder rounding so the percentages always add up to exactly 100.
    static func normalise(_ values: [Double]) -> [Int] {
        let total = values.reduce(0, +)
        guard total > 0 else { return values.map { _ in 100 / max(values.count, 1) } }
        let raw = values.map { $0 / total * 100 }
        var floors = raw.map { Int($0.rounded(.down)) }
        var shortfall = 100 - floors.reduce(0, +)
        let order = raw.indices.sorted { (raw[$0] - Double(floors[$0])) > (raw[$1] - Double(floors[$1])) }
        for index in order where shortfall > 0 {
            floors[index] += 1
            shortfall -= 1
        }
        return floors
    }
}
