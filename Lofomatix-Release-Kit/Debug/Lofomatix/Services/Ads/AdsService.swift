import Foundation

/// Ads behind a protocol, so views, view models and tests never touch the Google SDK directly.
@MainActor
protocol AdsService: AnyObject, Sendable {
    /// True once consent allows ads and the SDK has started. Banners render only then.
    var canShowAds: Bool { get }
    /// UK/EU players must be able to change their ad consent later (Profile → "Ad privacy choices").
    var needsPrivacyOptions: Bool { get }
    /// The banner ad unit for this build; nil means no ads.
    var bannerUnitID: String? { get }

    /// Consent check (Google's popup appears only where the law requires it), then SDK start.
    /// Runs on every launch, as Google requires; safe to call repeatedly.
    func prepare() async
    /// Re-opens Google's consent form so the player can change their choice.
    func presentPrivacyOptions() async
}

/// No ads: unit tests, previews, `-useMockServices`, and builds without well-formed AdMob IDs.
@MainActor
final class NoAdsService: AdsService {
    let canShowAds = false
    let needsPrivacyOptions = false
    let bannerUnitID: String? = nil

    func prepare() async {}
    func presentPrivacyOptions() async {}
}
