import Foundation

/// Builds the daily "Daily Nets" Live Match Pulse challenge on the device.
///
/// With no server, every device derives the same challenge from the UTC date and the question bank:
/// questions are sorted by id and picked with a generator seeded from the date.
enum DailyChallengeGenerator {
    /// Difficulty of each of the 10 balls.
    static let curve = [1, 1, 2, 2, 3, 3, 3, 4, 4, 5]
    /// A challenge stays open until this hour (UTC) the next day, overlapping the next one slightly.
    static let closingHourUTC = 6

    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// `2026-12-07` for a date, in UTC.
    static func dateKey(for date: Date) -> String {
        let parts = utcCalendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func challengeId(for date: Date) -> String {
        "\(dateKey(for: date))_daily"
    }

    /// Whether an id belongs to a generated (not hand-made) challenge.
    static func isGenerated(_ id: String) -> Bool {
        id.hasSuffix("_daily")
    }

    /// The challenge for the UTC day containing `date`, or `nil` if the bank is too small.
    static func challenge(for date: Date, bank: [Question]) -> DailyChallenge? {
        let calendar = utcCalendar
        let day = calendar.startOfDay(for: date)
        let key = dateKey(for: day)

        var rng = SeededGenerator(seed: "daily-\(key)")
        let sorted = bank.sorted { $0.id < $1.id }
        var taken = Set<String>()
        var ids: [String] = []
        for difficulty in curve {
            let order = (1...5).sorted { (abs($0 - difficulty), $0) < (abs($1 - difficulty), $1) }
            for level in order {
                let candidates = sorted.filter { $0.difficulty == level && !taken.contains($0.id) }
                guard !candidates.isEmpty else { continue }
                let pick = candidates[Int(rng.next() % UInt64(candidates.count))]
                taken.insert(pick.id)
                ids.append(pick.id)
                break
            }
        }
        guard ids.count == curve.count else { return nil }

        let nextDay = calendar.date(byAdding: .day, value: 1, to: day) ?? day
        let expires = calendar.date(byAdding: .hour, value: closingHourUTC, to: nextDay) ?? nextDay
        let label = day.formatted(
            Date.FormatStyle(date: .omitted, time: .omitted, locale: Locale(identifier: "en_GB"), timeZone: TimeZone(identifier: "UTC")!)
                .day().month(.abbreviated)
        )
        return DailyChallenge(
            id: challengeId(for: day),
            title: "Daily Nets — \(label)",
            league: "Mixed",
            subtitle: "10 balls across Tests, ODIs, T20s and the global leagues",
            expiresAt: expires,
            questionIds: ids
        )
    }

    /// Today's challenge plus yesterday's while it is still open, soonest-closing first.
    static func activeChallenges(at now: Date, bank: [Question]) -> [DailyChallenge] {
        let yesterday = utcCalendar.date(byAdding: .day, value: -1, to: now) ?? now
        return [yesterday, now]
            .compactMap { challenge(for: $0, bank: bank) }
            .filter { !$0.isExpired(at: now) }
            .sorted { $0.expiresAt < $1.expiresAt }
    }
}
