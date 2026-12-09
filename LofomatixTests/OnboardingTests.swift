import Foundation
import Testing
@testable import Lofomatix

@Suite("Onboarding")
@MainActor
struct OnboardingTests {
    private func make(region: String = "IN", saved: Set<String>? = nil) -> (OnboardingViewModel, FavoriteTeamsStore, UserDefaults) {
        let defaults = UserDefaults(suiteName: "onboarding.\(UUID().uuidString)")!
        let favorites = FavoriteTeamsStore(defaults: defaults, regionCode: region)
        if let saved { favorites.set(saved) }
        return (OnboardingViewModel(favorites: favorites, defaults: defaults), favorites, defaults)
    }

    @Test func startsOnTheFirstPageWithTheRegionTeam() {
        let (model, _, defaults) = make(region: "AU")
        #expect(model.page == .live)
        #expect(model.selection == ["AU"])
        #expect(model.heroTeam.code == "AU")
        #expect(!OnboardingViewModel.isCompleted(defaults: defaults))
    }

    @Test func nextWalksThePagesAndStopsAtTheLast() {
        let (model, _, _) = make()
        model.next()
        #expect(model.page == .play)
        #expect(!model.isLastPage)
        model.next()
        #expect(model.page == .teams)
        #expect(model.isLastPage)
        model.next()
        #expect(model.page == .teams)
    }

    @Test func skipGoesToTheTeamsPage() {
        let (model, _, defaults) = make()
        model.skip()
        #expect(model.page == .teams)
        // Skipping doesn't finish the intro: the teams still need confirming.
        #expect(!OnboardingViewModel.isCompleted(defaults: defaults))
    }

    @Test func finishSavesTheTeamsAndMarksTheIntroSeen() {
        let (model, favorites, defaults) = make(region: "IN")
        #expect(!favorites.hasChosen)
        model.toggle("PK")
        model.toggle("IN")
        #expect(model.finish())
        #expect(favorites.codes == ["PK"])
        #expect(favorites.hasChosen)
        #expect(OnboardingViewModel.isCompleted(defaults: defaults))
    }

    @Test func cannotFinishWithNoTeams() {
        let (model, favorites, defaults) = make(region: "IN")
        model.toggle("IN")
        #expect(model.selection.isEmpty)
        #expect(!model.canFinish)
        #expect(!model.finish())
        #expect(!favorites.hasChosen)
        #expect(!OnboardingViewModel.isCompleted(defaults: defaults))
    }

    @Test func savedTeamsArePreselected() {
        let (model, _, _) = make(region: "IN", saved: ["NZ", "NP"])
        #expect(model.selection == ["NZ", "NP"])
        #expect(model.heroTeam.code == "NZ")
        #expect(model.otherTeams.map(\.code) == ["NP"])
    }

    @Test func heroFallsBackToIndiaWithoutAnAvatarTeam() {
        let (model, _, _) = make(region: "IN")
        model.toggle("IN")
        #expect(model.heroTeam.code == "IN")
        model.toggle("PK")
        #expect(model.heroTeam.code == "PK")
        #expect(model.heroTeam.rival.code == "IN")
    }

    @Test func fullListRoundTrip() {
        let (model, favorites, _) = make(region: "IN")
        model.toggle("BD")
        model.saveSelectionForFullList()
        #expect(favorites.codes == ["IN", "BD"])
        // The full My teams list saves its own choice; the page picks it up when the sheet closes.
        favorites.set(["BD", "NP"])
        model.reloadSelection()
        #expect(model.selection == ["BD", "NP"])
        #expect(model.otherTeams.map(\.code) == ["NP"])
    }
}
