import Foundation
import Observation

/// The three first-launch intro pages (PLAN.md §P.11): live scores, the game, then picking "My teams".
/// Finishing saves the teams (so the first-launch My teams sheet doesn't open) and marks the intro as seen.
@MainActor
@Observable
final class OnboardingViewModel {
    enum Page: Int, CaseIterable, Identifiable {
        case live
        case play
        case teams

        var id: Int { rawValue }
    }

    /// UserDefaults flag: the intro has been finished on this install. Bump the version when the intro changes so every
    /// phone sees it once more (v2: Cricket IQ wording, PLAN.md §P.14). Profile → "Replay the intro" clears it.
    nonisolated static let completedKey = "onboarding.completed.v2"

    var page: Page = .live
    /// Nation codes picked on the last page. Starts from the saved teams (or the device-region default).
    private(set) var selection: Set<String>

    @ObservationIgnored let favorites: FavoriteTeamsStore
    @ObservationIgnored private let defaults: UserDefaults

    init(favorites: FavoriteTeamsStore, defaults: UserDefaults = .standard) {
        self.favorites = favorites
        self.defaults = defaults
        selection = favorites.codes
    }

    nonisolated static func isCompleted(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: completedKey)
    }

    var isLastPage: Bool { page == Page.allCases.last }

    var canFinish: Bool { !selection.isEmpty }

    /// The player's side on the game page: their first picked team that has an avatar, else India.
    var heroTeam: CricketNation {
        CricketNation.withAvatars.first { selection.contains($0.code) } ?? .india
    }

    /// Picked teams that aren't in the full-member grid (chosen through "More countries").
    var otherTeams: [CricketNation] {
        let grid = Set(CricketNation.all.map(\.code))
        return CricketNation.catalog.filter { selection.contains($0.code) && !grid.contains($0.code) }
    }

    func next() {
        page = Page(rawValue: page.rawValue + 1) ?? page
    }

    /// Jumps to the teams page: picking teams is the one step that matters.
    func skip() {
        page = .teams
    }

    func toggle(_ code: String) {
        if selection.contains(code) {
            selection.remove(code)
        } else {
            selection.insert(code)
        }
    }

    /// Before opening the full My teams list, so it starts from what's picked here.
    func saveSelectionForFullList() {
        guard canFinish else { return }
        favorites.set(selection)
    }

    /// After the full My teams list closes.
    func reloadSelection() {
        selection = favorites.codes
    }

    /// Saves the teams and marks the intro as seen. `false` when no team is picked.
    @discardableResult
    func finish() -> Bool {
        guard canFinish else { return false }
        favorites.set(selection)
        defaults.set(true, forKey: Self.completedKey)
        return true
    }
}
