import Foundation
import Observation

@MainActor
@Observable
final class ProfileViewModel {
    // Edit-profile form
    var editUsername = ""
    var editCountryCode = "IN"

    private(set) var isSaving = false
    private(set) var isDeleting = false
    private(set) var purchasing: LifelineType?
    private(set) var hapticsEnabled: Bool
    private(set) var soundEnabled: Bool
    var errorMessage: String?

    static let usernameRange = 3...20

    @ObservationIgnored let session: SessionViewModel
    /// The shared score feed, closed before the account is deleted (PLAN.md §P.15).
    @ObservationIgnored private let liveFeed: LiveMatchesViewModel?
    @ObservationIgnored private let auth: AuthServiceProtocol
    @ObservationIgnored private let users: UserRepositoryProtocol
    @ObservationIgnored private let haptics: HapticManager
    @ObservationIgnored private let sounds: SoundManager
    @ObservationIgnored private let ads: AdsService
    /// Wipes what the app saved on this device (teams, records, Cricket IQ, the "intro done" flag) after the account is
    /// deleted, so the player really starts afresh (PLAN.md §P.23).
    @ObservationIgnored private let resetDeviceData: @MainActor () -> Void
    @ObservationIgnored private let appleController = AppleSignInController()

    init(
        session: SessionViewModel,
        auth: AuthServiceProtocol,
        users: UserRepositoryProtocol,
        haptics: HapticManager,
        sounds: SoundManager,
        liveFeed: LiveMatchesViewModel? = nil,
        ads: AdsService? = nil,
        resetDeviceData: @escaping @MainActor () -> Void = {}
    ) {
        self.session = session
        self.liveFeed = liveFeed
        self.auth = auth
        self.users = users
        self.haptics = haptics
        self.sounds = sounds
        self.ads = ads ?? NoAdsService()
        self.resetDeviceData = resetDeviceData
        self.hapticsEnabled = haptics.isEnabled
        self.soundEnabled = sounds.isEnabled
    }

    var profile: UserProfile? { session.profile }

    /// Only where the law requires it (UK/EU): the player can change their ad consent at any time.
    var showsAdPrivacyChoices: Bool { ads.needsPrivacyOptions }

    func openAdPrivacyChoices() async {
        await ads.presentPrivacyOptions()
    }
    var user: AppUser? { session.user }
    var isGuest: Bool { user?.isAnonymous ?? true }

    /// There is no sign-in: every player has an anonymous account kept on this device until they delete it.
    var accountDescription: String {
        "No sign-in needed. Your profile, teams and records stay on this device until you delete your account."
    }

    // MARK: - Edit profile

    func beginEditing() {
        editUsername = profile?.username ?? ""
        editCountryCode = profile?.countryCode ?? Countries.deviceRegionCode
    }

    var usernameValidationMessage: String? {
        let name = editUsername.trimmingCharacters(in: .whitespaces)
        if !Self.usernameRange.contains(name.count) {
            return "Use \(Self.usernameRange.lowerBound)–\(Self.usernameRange.upperBound) characters."
        }
        if !name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) {
            return "Letters, numbers and underscores only."
        }
        return nil
    }

    /// Returns `true` when saved.
    func saveProfile() async -> Bool {
        guard let profile, usernameValidationMessage == nil else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            try await users.updateProfile(
                uid: profile.id,
                username: editUsername.trimmingCharacters(in: .whitespaces),
                countryCode: editCountryCode
            )
            return true
        } catch {
            errorMessage = AppError.message(for: error)
            return false
        }
    }

    // MARK: - Lifeline shop

    func canAfford(_ lifeline: LifelineType) -> Bool {
        (profile?.coins ?? 0) >= lifeline.coinCost
    }

    func purchase(_ lifeline: LifelineType) async {
        guard purchasing == nil, canAfford(lifeline) else { return }
        purchasing = lifeline
        defer { purchasing = nil }
        do {
            try await users.purchaseLifeline(lifeline, quantity: 1)
            haptics.selection()
        } catch {
            errorMessage = AppError.message(for: error)
        }
    }

    // MARK: - Settings

    func setHapticsEnabled(_ enabled: Bool) {
        haptics.isEnabled = enabled
        hapticsEnabled = enabled
    }

    func setSoundEnabled(_ enabled: Bool) {
        sounds.isEnabled = enabled
        soundEnabled = enabled
    }

    // MARK: - Account

    /// Permanently deletes the account: delete all data, then the anonymous sign-in account. The session then starts a
    /// fresh anonymous account. (Accounts linked to Apple in older builds are re-authenticated and their token revoked.)
    ///
    /// The live database listeners (scores, profile) are closed first. They need a signed-in player, so once the
    /// account is gone Firebase would revoke them with `permission_denied`. If deleting fails they're reopened; after
    /// a successful delete the fresh account opens new ones.
    func deleteAccount() async {
        guard let uid = user?.uid else { return }
        isDeleting = true
        defer { isDeleting = false }
        var listenersClosed = false
        do {
            var apple: AppleCredential?
            if user?.isLinkedWithApple == true {
                apple = try await appleController.authorize()
            }
            try await auth.prepareAccountDeletion(apple: apple)
            liveFeed?.stop()
            session.pauseProfileUpdates()
            listenersClosed = true
            try await users.deleteAllData(uid: uid)
            try await auth.deleteSignInAccount()
            // The server data is gone; now wipe what's saved on this device (teams, records, the "intro done" flag),
            // so the fresh guest account the session creates next is a real clean start (PLAN.md §P.23).
            resetDeviceData()
        } catch {
            if listenersClosed {
                session.resumeProfileUpdates()
                liveFeed?.resume()
            }
            // `.cancelled`: the player backed out of the Apple prompt.
            if (error as? AppError) != .cancelled {
                errorMessage = AppError.message(for: error)
            }
        }
    }
}
