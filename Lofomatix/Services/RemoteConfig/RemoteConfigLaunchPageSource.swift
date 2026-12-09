import FirebaseRemoteConfig
import Foundation

/// Reads the launch announcement page from Firebase Remote Config (PLAN.md §P.22; parameters in
/// `remoteconfig.template.json`). Remote Config only picks a page on `domain`, which is fixed in the app. Any error or
/// bad value means no page, and the app opens normally.
@MainActor
final class RemoteConfigLaunchPageSource: LaunchPageSourceProtocol {
    private let domain: String

    init(domain: String = AppConfig.launchPageDomain) {
        self.domain = domain
    }

    func fetch() async -> LaunchPage? {
        // No domain in this build: there's nothing that could be shown, so skip the network.
        guard !domain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        let config = RemoteConfig.remoteConfig()
        let settings = RemoteConfigSettings()
        #if DEBUG
        settings.minimumFetchInterval = 0
        #else
        // Cached for 15 minutes; Remote Config also keeps the last values between launches.
        settings.minimumFetchInterval = 900
        #endif
        settings.fetchTimeout = 7
        config.configSettings = settings
        config.setDefaults([
            LaunchPage.Key.enabled: NSNumber(value: false),
            LaunchPage.Key.id: "" as NSString,
        ])

        do {
            _ = try await config.fetchAndActivate()
        } catch {
            return nil
        }

        let remoteID = config.configValue(forKey: LaunchPage.Key.id).stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return LaunchPage.resolve(
            enabled: config.configValue(forKey: LaunchPage.Key.enabled).boolValue,
            path: AppConfig.launchPagePath,
            id: remoteID.isEmpty ? AppConfig.launchPageID : remoteID,
            domain: domain
        )
    }
}