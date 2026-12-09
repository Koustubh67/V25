import Foundation
import Observation
import OSLog
@preconcurrency import GoogleMobileAds
@preconcurrency import UserMessagingPlatform

let adsLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Lofomatix", category: "ads")

/// AdMob through Google's SDK, with Google's consent popup (UMP) for UK/EU players.
///
/// Google's required order, on every launch: refresh the consent info → show the consent form only where it's
/// required → start the ads SDK only once ads may be requested. The popup's wording comes from AdMob → Privacy &
/// messaging, not from this app.
@MainActor
@Observable
final class GoogleAdsService: AdsService {
    let bannerUnitID: String?
    private(set) var canShowAds = false
    private(set) var needsPrivacyOptions = false

    @ObservationIgnored private var isPreparing = false
    @ObservationIgnored private var hasStartedSDK = false

    init(bannerUnitID: String) {
        self.bannerUnitID = bannerUnitID
    }

    func prepare() async {
        guard !isPreparing else { return }
        isPreparing = true
        defer { isPreparing = false }

        do {
            try await ConsentInformation.shared.requestConsentInfoUpdate(with: RequestParameters())
            try await ConsentForm.loadAndPresentIfRequired(from: nil)
        } catch {
            // Offline, or no consent message published in AdMob yet: fall back to the last known consent.
            adsLog.notice("Ad consent check failed: \(error.localizedDescription, privacy: .public)")
        }
        refreshFromConsent()
    }

    func presentPrivacyOptions() async {
        do {
            try await ConsentForm.presentPrivacyOptionsForm(from: nil)
        } catch {
            adsLog.notice("Ad privacy options failed: \(error.localizedDescription, privacy: .public)")
        }
        refreshFromConsent()
    }

    // MARK: - Private

    private func refreshFromConsent() {
        let consent = ConsentInformation.shared
        needsPrivacyOptions = consent.privacyOptionsRequirementStatus == .required
        guard consent.canRequestAds else {
            adsLog.notice("Ads not requested: no consent to request ads yet")
            canShowAds = false
            return
        }
        if !hasStartedSDK {
            hasStartedSDK = true
            MobileAds.shared.start(completionHandler: nil)
            adsLog.notice("Google Mobile Ads SDK started")
        }
        canShowAds = true
    }
}
