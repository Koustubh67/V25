import Foundation
import Observation

/// App-wide session: the player's anonymous account, plus their live profile and wallet.
/// There is no sign-in screen: when nobody is signed in (first launch, or right after "Delete account") the session
/// creates an anonymous Firebase account by itself. Firebase keeps it on the device until the account is deleted.
@MainActor
@Observable
final class SessionViewModel {
    enum AuthState: Equatable {
        case launching
        case signedOut
        case signedIn(AppUser)
    }

    private(set) var authState: AuthState = .launching
    private(set) var profile: UserProfile?
    private(set) var profileError: String?
    private(set) var isLoadingProfile = false
    /// Set when the automatic guest sign-in failed (e.g. offline on first launch); `signInAsGuest()` retries.
    private(set) var signInError: String?
    private(set) var isSigningIn = false

    @ObservationIgnored private let auth: AuthServiceProtocol
    @ObservationIgnored private let users: UserRepositoryProtocol
    @ObservationIgnored private var authTask: Task<Void, Never>?
    @ObservationIgnored private var profileTask: Task<Void, Never>?

    init(auth: AuthServiceProtocol, users: UserRepositoryProtocol) {
        self.auth = auth
        self.users = users
    }

    var user: AppUser? {
        if case .signedIn(let user) = authState { return user }
        return nil
    }

    /// Starts listening to auth changes. Safe to call more than once.
    func start() {
        guard authTask == nil else { return }
        let stream = auth.authStateChanges()
        authTask = Task { [weak self] in
            for await user in stream {
                await self?.handleAuthChange(user)
            }
        }
    }

    /// Stops listening to auth changes and the profile, so the session no longer signs a guest in by itself.
    /// The app's session lives as long as the app; this is for tests that must leave nobody signed in.
    func stop() {
        authTask?.cancel()
        authTask = nil
        profileTask?.cancel()
        profileTask = nil
    }

    /// Re-reads the auth user, e.g. after linking a guest account to Apple or Google
    /// (linking keeps the uid, so no auth-state event fires).
    func refreshUser() {
        if let user = auth.currentUser {
            authState = .signedIn(user)
        }
    }

    func retryProfile() async {
        guard let user else { return }
        await loadProfile(for: user)
    }

    /// Closes the live profile listener, keeping the profile on screen. Called before the account is deleted: the
    /// listener needs a signed-in player, so it would be revoked with `permission_denied` once the account is gone.
    func pauseProfileUpdates() {
        profileTask?.cancel()
        profileTask = nil
    }

    /// Reopens the profile listener after `pauseProfileUpdates()` (deleting the account failed).
    func resumeProfileUpdates() {
        guard let user, profileTask == nil else { return }
        listenToProfile(uid: user.uid)
    }

    /// Is the live profile listener open? (Tests.)
    var isListeningToProfile: Bool { profileTask != nil }

    /// Creates the anonymous account. Called automatically whenever nobody is signed in.
    func signInAsGuest() async {
        guard !isSigningIn, auth.currentUser == nil else { return }
        isSigningIn = true
        signInError = nil
        defer { isSigningIn = false }
        do {
            _ = try await auth.signInAnonymously()
        } catch {
            signInError = AppError.message(for: error)
        }
    }

    // MARK: - Private

    private func handleAuthChange(_ user: AppUser?) async {
        profileTask?.cancel()
        profileTask = nil

        guard let user else {
            authState = .signedOut
            profile = nil
            profileError = nil
            await signInAsGuest()
            return
        }
        signInError = nil
        authState = .signedIn(user)
        if profile?.id != user.uid {
            profile = nil
        }
        await loadProfile(for: user)
    }

    private func loadProfile(for user: AppUser) async {
        isLoadingProfile = true
        profileError = nil
        defer { isLoadingProfile = false }

        do {
            profile = try await users.ensureProfile(defaultCountryCode: Countries.deviceRegionCode)
        } catch {
            profileError = AppError.message(for: error)
            return
        }
        listenToProfile(uid: user.uid)
    }

    private func listenToProfile(uid: String) {
        profileTask?.cancel()
        let stream = users.profileUpdates(uid: uid)
        profileTask = Task { [weak self] in
            do {
                for try await profile in stream {
                    self?.profile = profile
                }
            } catch {
                // Listener errors (e.g. after sign-out or deletion) aren't fatal; keep the last known profile.
            }
        }
    }
}
