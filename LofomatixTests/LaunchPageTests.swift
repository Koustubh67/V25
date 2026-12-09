import Foundation
import Testing
@testable import Lofomatix

/// The launch announcement page (PLAN.md §P.22): the domain lock, bad Remote Config values, once per ID, late answers.
@Suite("Launch page")
@MainActor
struct LaunchPageTests {
    private let domain = "globalcricket.app"

    private func resolve(_ path: String, enabled: Bool = true, id: String = "welcome-1", domain: String? = nil) -> LaunchPage? {
        LaunchPage.resolve(enabled: enabled, path: path, id: id, domain: domain ?? self.domain)
    }

    // MARK: Building the page from Remote Config

    @Test func buildsAPageOnTheDomain() throws {
        let page = try #require(resolve("/news"))
        #expect(page.url.absoluteString == "https://globalcricket.app/news")
        #expect(page.id == "welcome-1")
        #expect(page.domain == domain)
        #expect(resolve("/")?.url.absoluteString == "https://globalcricket.app/")
        #expect(resolve(" /news?ref=app#top ")?.url.absoluteString == "https://globalcricket.app/news?ref=app#top")
    }

    @Test func nothingWhenSwitchedOffOrUnset() {
        #expect(resolve("/news", enabled: false) == nil)
        #expect(resolve("/news", id: "  ") == nil)
        // A build without a domain never shows a page, whatever Remote Config says.
        #expect(resolve("/news", domain: "") == nil)
        #expect(resolve("/news", domain: "https://globalcricket.app") == nil)
        #expect(resolve("/news", domain: "localhost") == nil)
    }

    @Test func remoteConfigCannotPointAtAnotherSite() {
        let attempts = [
            "https://other.site/", "http://other.site", "other.site", "@other.site", ".other.site", "//other.site",
            "//other.site/path", ":8080/news", "/\\other.site", "/news page", "/news\nother", "/a@other.site", "",
        ]
        for path in attempts {
            #expect(resolve(path) == nil, "\(path) must be refused")
        }
    }

    @Test func onlyTheDomainAndItsSubdomainsLoadInTheApp() throws {
        let yes = ["https://globalcricket.app/", "https://www.globalcricket.app/news", "https://GLOBALCRICKET.APP/x"]
        let no = ["http://globalcricket.app/", "https://globalcricket.app.other.site/", "https://otherglobalcricket.app/",
                  "https://other.site/?globalcricket.app", "mailto:hi@globalcricket.app"]
        for text in yes {
            #expect(LaunchPage.isOnDomain(try #require(URL(string: text)), domain: domain), "\(text) stays in the app")
        }
        for text in no {
            #expect(!LaunchPage.isOnDomain(try #require(URL(string: text)), domain: domain), "\(text) leaves the app")
        }
    }

    // MARK: When it shows

    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "launchPage.\(UUID().uuidString)")!
    }

    private func page(_ id: String = "welcome-1") -> LaunchPage {
        LaunchPage(id: id, url: URL(string: "https://globalcricket.app/news")!)
    }

    @Test func showsThePageThenNeverAgainAfterContinue() async {
        let defaults = freshDefaults()
        let model = LaunchPageViewModel(source: MockLaunchPageSource(page: page()), defaults: defaults)
        await model.load()
        #expect(model.page == page())

        model.dismiss()
        #expect(model.page == nil)

        // Next launch: same ID, already seen.
        let nextLaunch = LaunchPageViewModel(source: MockLaunchPageSource(page: page()), defaults: defaults)
        await nextLaunch.load()
        #expect(nextLaunch.page == nil)

        // A new ID shows again.
        let newPage = LaunchPageViewModel(source: MockLaunchPageSource(page: page("welcome-2")), defaults: defaults)
        await newPage.load()
        #expect(newPage.page?.id == "welcome-2")
    }

    @Test func noPageMeansNothingShows() async {
        let model = LaunchPageViewModel(source: MockLaunchPageSource(), defaults: freshDefaults())
        await model.load()
        #expect(model.page == nil)
        model.dismiss()
        #expect(model.page == nil)
    }

    @Test func aLateAnswerWaitsForTheNextLaunch() async {
        let source = MockLaunchPageSource(page: page(), delay: .milliseconds(300))
        let model = LaunchPageViewModel(source: source, defaults: freshDefaults(), deadline: .milliseconds(50))
        await model.load()
        #expect(model.page == nil)
    }

    @Test func asksOncePerLaunch() async {
        let source = MockLaunchPageSource(page: page())
        let model = LaunchPageViewModel(source: source, defaults: freshDefaults())
        await model.load()
        model.dismiss()
        await model.load()
        #expect(source.fetchCount == 1)
        #expect(model.page == nil)
    }

    @Test func remembersOnlyTheLatestIDs() async {
        let defaults = freshDefaults()
        for index in 0..<(LaunchPageViewModel.seenLimit + 5) {
            let model = LaunchPageViewModel(source: MockLaunchPageSource(page: page("id-\(index)")), defaults: defaults)
            await model.load()
            model.dismiss()
        }
        let seen = defaults.stringArray(forKey: LaunchPageViewModel.seenKey) ?? []
        #expect(seen.count == LaunchPageViewModel.seenLimit)
        #expect(seen.last == "id-\(LaunchPageViewModel.seenLimit + 4)")
        #expect(!seen.contains("id-0"))
    }

    @Test func mockContainerHasNoLaunchPage() async {
        let container = AppContainer.mock(signedIn: true)
        await container.launchPages.load()
        #expect(container.launchPages.page == nil)
    }
}
