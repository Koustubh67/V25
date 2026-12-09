import Foundation

/// Build- and launch-time switches.
enum AppConfig {
    /// The Realtime Database instance. Used when `GoogleService-Info.plist` has no `DATABASE_URL`.
    // old: static let databaseURL = "https://global-cricket-trivia-default-rtdb.firebaseio.com"
    static let databaseURL = "https://lofomatix-default-rtdb.firebaseio.com"

    /// Host and ports for the Firebase Emulator Suite (`firebase emulators:start --only auth,database`).
    static let emulatorHost = "127.0.0.1"
    static let authEmulatorPort = 9099
    static let databaseEmulatorPort = 9000

    private static var arguments: [String] { ProcessInfo.processInfo.arguments }
    private static var environment: [String: String] { ProcessInfo.processInfo.environment }

    static var isRunningTests: Bool {
        environment["XCTestConfigurationFilePath"] != nil
    }

    static var isRunningPreviews: Bool {
        environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    }

    /// Runs the whole app against in-memory mocks with no Firebase.
    /// Enable with the `-useMockServices` launch argument (Scheme → Run → Arguments). The release-kit presets below
    /// (`-demoData`, `-resetData`, `--ui-testing`) run on mocks too.
    static var useMockServices: Bool {
        arguments.contains("-useMockServices") || isRunningTests || isRunningPreviews || demoData || resetData || uiTesting
    }

    /// With mock services, start already signed in as a guest (handy for UI work and screenshots).
    static var mockSignedIn: Bool {
        arguments.contains("-mockSignedIn") || demoData
    }

    // MARK: Release-kit presets (DEBUG builds only). The release kit's Debug side has a scheme for each.

    /// Sample data, signed in as a guest, offline (`-demoData`): for the app video and the store screenshots. On top of
    /// the mocks it fills what the phone normally keeps (followed teams, honours board, Cricket IQ record) when empty.
    static var demoData: Bool { debugArgument("-demoData") }

    /// A fresh install kept in memory (`-resetData`): this app's saved settings are cleared at launch (intro, teams,
    /// records, seen launch pages), then the app runs on mocks, signed out unless `-demoData` is also given.
    static var resetData: Bool { debugArgument("-resetData") }

    /// UI tests (`--ui-testing`): mocks, so no Firebase, no ads and no launch page.
    static var uiTesting: Bool { debugArgument("--ui-testing") }

    private static func debugArgument(_ name: String) -> Bool {
        #if DEBUG
        arguments.contains(name)
        #else
        false
        #endif
    }

    #if DEBUG
    /// Signs in as a guest automatically when signed out (DEBUG builds only; for emulator runs and UI tests).
    static var autoSignInGuest: Bool {
        arguments.contains("-autoSignInGuest")
    }

    /// The batting game swings by itself (DEBUG builds only; for simulator checks and screenshots).
    static var autoBat: Bool {
        arguments.contains("-autoBat")
    }

    /// Opens a deep link on launch, e.g. `-deepLink lofomatix://superover` (DEBUG builds only).
    static var launchDeepLink: URL? {
        guard let index = arguments.firstIndex(of: "-deepLink"), arguments.indices.contains(index + 1) else { return nil }
        return URL(string: arguments[index + 1])
    }
    #endif

    /// Skips the first-launch "My teams" sheet (`-skipTeamPicker`, DEBUG builds only; screenshots and UI checks).
    static var skipTeamPicker: Bool {
        #if DEBUG
        arguments.contains("-skipTeamPicker")
        #else
        false
        #endif
    }

    /// Hides the first-launch intro (`-skipOnboarding`, DEBUG builds only). `-skipTeamPicker` hides it too, since the
    /// intro's last page is where teams are picked.
    static var skipOnboarding: Bool {
        #if DEBUG
        arguments.contains("-skipOnboarding") || arguments.contains("-skipTeamPicker")
        #else
        false
        #endif
    }

    /// Shows the first-launch intro again (`-showOnboarding`, DEBUG builds only).
    static var showOnboarding: Bool {
        #if DEBUG
        arguments.contains("-showOnboarding")
        #else
        false
        #endif
    }

    /// CricketData.org API key (Info.plist `CricketDataAPIKey`, set from Config/Secrets.xcconfig).
    /// DEBUG builds also accept `-cricketDataKey <key>` on launch. `nil` = live scores come only from the scorer feed.
    static var cricketDataAPIKey: String? {
        #if DEBUG
        if let override = UserDefaults.standard.string(forKey: "cricketDataKey"), !override.isEmpty {
            return override
        }
        #endif
        let key = (Bundle.main.object(forInfoDictionaryKey: "CricketDataAPIKey") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return key.isEmpty || key.hasPrefix("$(") || key == "your-key-here" ? nil : key
    }

    /// SportMonks Cricket key (Info.plist `SportMonksAPIKey`, from `SPORTMONKS_API_KEY` in Config/Secrets.xcconfig).
    /// `nil` = scores come from ESPN (plus CricketData / the scorer feed when available).
    static var sportMonksAPIKey: String? {
        #if DEBUG
        // `-noSportMonks` checks the ESPN-only path.
        if arguments.contains("-noSportMonks") { return nil }
        #endif
        let key = (Bundle.main.object(forInfoDictionaryKey: "SportMonksAPIKey") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return key.isEmpty || key.hasPrefix("$(") || key == "your-key-here" ? nil : key
    }

    /// The owner's website for the launch announcement page (PLAN.md §P.22), e.g. `"globalcricket.app"`: the host only,
    /// no `https://` and no path. Empty = no launch page. Remote Config can only choose a page on this domain; it can
    /// never point the app at another site.
    static let launchPageDomain = "lofomatix-application.info"

    /// The page path on that domain. The page ID is supplied by Firebase Remote Config (`LaunchPage.Key.id`).
    static let launchPagePath = "/privacy-gdpr/"

    /// Each player sees the page once per ID. Used when Remote Config has no `id` value (or it is empty); a Remote
    /// Config `id` overrides it, so changing that shows the page to everyone again.
    static let launchPageID = "welcome-2"

    #if DEBUG
    /// Shows any `https` page as the launch page on every launch (`-previewLaunchPage https://…`, DEBUG builds only),
    /// to check the screen before the domain and Remote Config are set up.
    static var previewLaunchPage: LaunchPage? {
        guard let index = arguments.firstIndex(of: "-previewLaunchPage"), arguments.indices.contains(index + 1),
              let url = URL(string: arguments[index + 1]), url.scheme == "https", url.host() != nil else { return nil }
        return LaunchPage(id: "preview-\(UUID().uuidString)", url: url)
    }
    #endif

    /// Points Auth and the Realtime Database at the local Firebase Emulator Suite.
    /// Enable with the `-useFirebaseEmulators` launch argument.
    static var useFirebaseEmulators: Bool {
        arguments.contains("-useFirebaseEmulators")
    }

    /// Google AdMob: one inline banner on Home and one on the match-over screen, never while a ball is being played.
    ///
    /// The IDs are build settings in project.yml (`ADMOB_APP_ID`, `ADMOB_BANNER_UNIT_ID`) and reach the app through
    /// Info.plist. Client's rule: every build uses made-up IDs in AdMob's format, never Google's test IDs. The ad code
    /// still runs (consent check, SDK start, ad request), Google answers that it has no ad for this publisher, and the
    /// slot stays hidden. For real ads, put the IDs from AdMob → Apps in project.yml. AdMob IDs are not secrets.
    enum Ads {
        /// The banner unit this build may use, or nil when ads must stay off.
        static var bannerUnitID: String? {
            let info = Bundle.main.infoDictionary
            return usableBannerID(
                info?["LofomatixBannerAdUnitID"] as? String,
                appID: info?["GADApplicationIdentifier"] as? String
            )
        }

        /// Ads run only with a well-formed App ID (`ca-app-pub-…~…`) and banner ID (`ca-app-pub-…/…`).
        static func usableBannerID(_ banner: String?, appID: String?) -> String? {
            guard let banner = banner?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let appID = appID?.trimmingCharacters(in: .whitespacesAndNewlines),
                  banner.hasPrefix("ca-app-pub-"), banner.contains("/"), !banner.contains("~"),
                  appID.hasPrefix("ca-app-pub-"), appID.contains("~") else { return nil }
            return banner
        }
    }
}