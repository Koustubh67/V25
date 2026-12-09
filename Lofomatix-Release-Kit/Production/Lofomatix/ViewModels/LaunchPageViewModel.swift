import Foundation
import Observation

/// Decides whether this launch shows the announcement page (PLAN.md §P.22): once per page ID, and only when the answer
/// comes in soon after launch.
@MainActor
@Observable
final class LaunchPageViewModel {
    static let seenKey = "launchPage.seenIDs"
    /// Page IDs remembered after Continue (oldest dropped first).
    static let seenLimit = 30

    /// The page to show now. `nil` = none, or the player tapped Continue.
    private(set) var page: LaunchPage?

    @ObservationIgnored private let source: LaunchPageSourceProtocol
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let deadline: Duration
    @ObservationIgnored private var started = false

    init(source: LaunchPageSourceProtocol, defaults: UserDefaults = .standard, deadline: Duration = .seconds(8)) {
        self.source = source
        self.defaults = defaults
        self.deadline = deadline
    }

    /// Asks the source once per launch. An answer later than `deadline` is skipped, so the page never pops up over a
    /// screen the player is already using; Remote Config keeps the values, so it shows on the next launch instead.
    func load() async {
        guard !started else { return }
        started = true
        let clock = ContinuousClock()
        let start = clock.now
        guard let found = await source.fetch(),
              start.duration(to: clock.now) <= deadline,
              !hasSeen(found.id) else { return }
        page = found
    }

    /// Continue: this page ID never shows again on this device.
    func dismiss() {
        guard let page else { return }
        var seen = seenIDs.filter { $0 != page.id }
        seen.append(page.id)
        defaults.set(Array(seen.suffix(Self.seenLimit)), forKey: Self.seenKey)
        self.page = nil
    }

    func hasSeen(_ id: String) -> Bool {
        seenIDs.contains(id)
    }

    private var seenIDs: [String] {
        defaults.stringArray(forKey: Self.seenKey) ?? []
    }
}
