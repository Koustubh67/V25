import Foundation
import Testing
@testable import Lofomatix

@MainActor
@Suite("Ads (AdMob)")
struct AdsConfigTests {
    /// The made-up IDs every build uses (project.yml build settings `ADMOB_APP_ID`, `ADMOB_BANNER_UNIT_ID`).
    private let app = "ca-app-pub-3311997992783113~9780298891"
    private let banner = "ca-app-pub-3311997992783113/2691823452"
    /// Google's sample publisher: the client's rule forbids its test IDs in the app.
    private let googleTestPublisher = "3940256099942544"

    /// IDs in AdMob's format go to the SDK, made-up or real: the ad code runs either way.
    @Test func wellFormedIDsReachTheSDK() {
        #expect(AppConfig.Ads.usableBannerID(banner, appID: app) == banner)
        #expect(AppConfig.Ads.usableBannerID(" \(banner) ", appID: app) == banner)
    }

    @Test(arguments: [nil, "", "   ", "ca-app-pub-3311997992783113~9780298891", "banner-123", "$(ADMOB_BANNER_UNIT_ID)"])
    func aMissingOrWrongBannerIDMeansNoAds(_ banner: String?) {
        #expect(AppConfig.Ads.usableBannerID(banner, appID: app) == nil)
    }

    @Test func aMalformedAppIDMeansNoAds() {
        #expect(AppConfig.Ads.usableBannerID(banner, appID: nil) == nil)
        #expect(AppConfig.Ads.usableBannerID(banner, appID: "ca-app-pub-3311997992783113/1") == nil)
    }

    /// The build settings really reach the app's Info.plist (the test host is a Debug build), and they are the
    /// made-up IDs, not Google's test IDs.
    @Test func theBuildCarriesTheMadeUpIDs() {
        let appID = Bundle.main.object(forInfoDictionaryKey: "GADApplicationIdentifier") as? String
        #expect(appID == app)
        #expect(AppConfig.Ads.bannerUnitID == banner)
        #expect(appID?.contains(googleTestPublisher) == false)
        #expect(AppConfig.Ads.bannerUnitID?.contains(googleTestPublisher) == false)
        let networks = Bundle.main.object(forInfoDictionaryKey: "SKAdNetworkItems") as? [[String: String]]
        #expect(networks?.contains { $0["SKAdNetworkIdentifier"] == "cstr6suwn9.skadnetwork" } == true)
    }

    /// The live wiring picks Google's SDK for this build; mocks, previews and tests never touch it.
    @Test func onlyTheLiveAppUsesTheGoogleSDK() {
        #expect(AppContainer.liveAds() is GoogleAdsService)
        #expect(AppContainer.mock().ads is NoAdsService)
        #expect(!AppContainer.mock().ads.canShowAds)
    }

    @Test func adPrivacyChoicesAppearOnlyWhenTheLawRequiresThem() async {
        let ads = FakeAdsService()
        let container = AppContainer.mock(signedIn: true)
        let session = SessionViewModel(auth: container.auth, users: container.users)
        let profile = ProfileViewModel(session: session, auth: container.auth, users: container.users,
                                       haptics: HapticManager(), sounds: SoundManager(), ads: ads)
        #expect(!profile.showsAdPrivacyChoices)

        ads.needsPrivacyOptions = true  // e.g. a player in the UK or EU
        #expect(profile.showsAdPrivacyChoices)
        await profile.openAdPrivacyChoices()
        #expect(ads.privacyFormOpened == 1)
    }
}

/// Controllable ads for view-model tests.
@MainActor
final class FakeAdsService: AdsService {
    var canShowAds = false
    var needsPrivacyOptions = false
    var bannerUnitID: String? = "ca-app-pub-3311997992783113/2691823452"
    private(set) var privacyFormOpened = 0

    func prepare() async { canShowAds = true }
    func presentPrivacyOptions() async { privacyFormOpened += 1 }
}
