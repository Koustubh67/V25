import Foundation
import Observation

/// Tab selection, NavigationStack routing, the presented game and deep links.
@MainActor
@Observable
final class AppCoordinator {
    enum Tab: Hashable {
        case home
        case matches
        case play
        case profile
        /// Quiz leaderboards (hidden since the live-cricket pivot; kept for the quiz code).
        case leaderboard
    }

    enum Route: Hashable {
        case career
    }

    /// Screens pushed on the Home and Matches stacks.
    enum LiveRoute: Hashable {
        case match(String)
        case series(String)
    }

    var selectedTab: Tab = .home
    /// Matches and series pushed on the Home tab.
    var homePath: [LiveRoute] = []
    /// Matches and series pushed on the Matches tab.
    var matchesPath: [LiveRoute] = []
    /// The "My teams" picker sheet.
    var showsTeamPicker = false
    var matchFilter: MatchListFilter = .live
    /// Quiz routes (the quiz is hidden; kept so its views still compile).
    var playPath: [Route] = []
    /// The batting chase on screen (presented full-screen), if any.
    var activeGame: ChaseSetup?
    /// The quiz match on screen (unused since the pivot; kept for the quiz code).
    var activeMatch: MatchConfig?

    func startGame(_ setup: ChaseSetup) {
        activeGame = setup
    }

    func closeGame() {
        activeGame = nil
    }

    func showMatch(id: String) {
        selectedTab = .home
        homePath = [.match(id)]
    }

    func showSeries(id: String) {
        selectedTab = .home
        homePath = [.series(id)]
    }

    func showMatches(_ filter: MatchListFilter) {
        matchFilter = filter
        matchesPath = []
        selectedTab = .matches
    }

    // Quiz entry points, kept for the hidden quiz screens.
    func showCareer() {
        if playPath.last != .career {
            playPath = [.career]
        }
    }

    func start(_ config: MatchConfig) {
        activeMatch = config
    }

    func closeMatch() {
        activeMatch = nil
    }

    /// Handles `lofomatix://home`, `lofomatix://live`, `lofomatix://live/{matchId}`, `lofomatix://play` and
    /// `lofomatix://profile`. Old quiz links open the Play tab.
    func handle(_ url: URL) {
        guard url.scheme == "lofomatix" else { return }
        switch url.host?.lowercased() {
        case "live", "match":
            let id = url.pathComponents.dropFirst().first
            if let id, !id.isEmpty {
                showMatch(id: id)
            } else {
                showMatches(.live)
            }
        case "home":
            selectedTab = .home
        case "series":
            if let id = url.pathComponents.dropFirst().first, !id.isEmpty {
                showSeries(id: id)
            } else {
                showMatches(.series)
            }
        case "teams":
            showsTeamPicker = true
        case "matches":
            showMatches(.upcoming)
        case "profile":
            selectedTab = .profile
        case "play":
            selectedTab = .play
            // lofomatix://play/superover | twoovers | deathovers starts that chase as India vs Pakistan.
            let mode = url.pathComponents.dropFirst().first?.lowercased()
            let (team, rival) = (CricketNation.india, CricketNation.pakistan)
            switch mode {
            case "superover": startGame(.superOver(team: team, opponent: rival, difficulty: .pro))
            case "twoovers": startGame(.twoOvers(team: team, opponent: rival, difficulty: .pro))
            case "deathovers": startGame(.deathOvers(team: team, opponent: rival, difficulty: .pro))
            default: break
            }
        default:
            selectedTab = .play
        }
    }
}
