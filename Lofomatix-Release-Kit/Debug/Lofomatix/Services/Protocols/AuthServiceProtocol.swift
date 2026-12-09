import Foundation

/// Authentication boundary. Implemented by `FirebaseAuthService` and `MockAuthService`.
@MainActor
protocol AuthServiceProtocol: AnyObject {
    var currentUser: AppUser? { get }

    /// Whether Google Sign-In is configured (needs CLIENT_ID in GoogleService-Info.plist).
    var isGoogleSignInAvailable: Bool { get }

    /// Emits the signed-in user (or `nil`) right away, then on every sign-in or sign-out.
    func authStateChanges() -> AsyncStream<AppUser?>

    func signInAnonymously() async throws -> AppUser

    /// Signs in with Apple. If the current user is a guest, the Apple account is linked so progress is kept.
    func signInWithApple(idToken: String, rawNonce: String, fullName: PersonNameComponents?) async throws -> AppUser

    /// Signs in with Google. If the current user is a guest, the Google account is linked so progress is kept.
    func signInWithGoogle() async throws -> AppUser

    func signOut() throws

    /// Account deletion, step 1 of 3: re-authenticates where the provider allows it and revokes
    /// Sign in with Apple tokens (App Review guideline 5.1.1(v)).
    /// - Parameter apple: a fresh Apple credential, required when the account is linked with Apple.
    func prepareAccountDeletion(apple: AppleCredential?) async throws

    /// Account deletion, step 3 of 3 (after `UserRepositoryProtocol.deleteAllData`):
    /// deletes the sign-in account and signs out.
    func deleteSignInAccount() async throws
}
