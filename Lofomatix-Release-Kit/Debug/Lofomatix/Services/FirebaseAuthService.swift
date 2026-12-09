import FirebaseAuth
import FirebaseCore
import GoogleSignIn
import UIKit

/// Sign in with Apple, Google and Anonymous, plus account deletion.
@MainActor
final class FirebaseAuthService: AuthServiceProtocol {
    private let auth: Auth

    init(auth: Auth = FirebaseBootstrap.auth) {
        self.auth = auth
    }

    var currentUser: AppUser? {
        auth.currentUser.map(AppUser.init(firebaseUser:))
    }

    var isGoogleSignInAvailable: Bool {
        FirebaseApp.app()?.options.clientID != nil
    }

    func authStateChanges() -> AsyncStream<AppUser?> {
        let auth = self.auth
        return AsyncStream { continuation in
            let handle = auth.addStateDidChangeListener { _, user in
                continuation.yield(user.map(AppUser.init(firebaseUser:)))
            }
            continuation.onTermination = { _ in
                auth.removeStateDidChangeListener(handle)
            }
        }
    }

    func signInAnonymously() async throws -> AppUser {
        let result = try await auth.signInAnonymously()
        return AppUser(firebaseUser: result.user)
    }

    func signInWithApple(idToken: String, rawNonce: String, fullName: PersonNameComponents?) async throws -> AppUser {
        let credential = OAuthProvider.appleCredential(withIDToken: idToken, rawNonce: rawNonce, fullName: fullName)
        return try await signInOrLink(with: credential)
    }

    func signInWithGoogle() async throws -> AppUser {
        try await signInOrLink(with: googleCredential())
    }

    func signOut() throws {
        GIDSignIn.sharedInstance.signOut()
        try auth.signOut()
    }

    func prepareAccountDeletion(apple: AppleCredential?) async throws {
        guard let user = auth.currentUser else { throw AppError.notSignedIn }

        // Deleting a sign-in account needs a recent login, so re-authenticate first where we can.
        if let apple {
            let credential = OAuthProvider.appleCredential(withIDToken: apple.idToken, rawNonce: apple.rawNonce, fullName: nil)
            try await user.reauthenticate(with: credential)
            // Guideline 5.1.1(v): revoke Sign in with Apple tokens when deleting the account.
            if let code = apple.authorizationCode {
                try await auth.revokeToken(withAuthorizationCode: code)
            }
        } else if user.providerData.contains(where: { $0.providerID == AuthProvider.google.rawValue }) {
            try await user.reauthenticate(with: googleCredential())
        }
    }

    func deleteSignInAccount() async throws {
        guard let user = auth.currentUser else { return }
        do {
            try await user.delete()
        } catch let error as NSError where error.code == AuthErrorCode.requiresRecentLogin.rawValue {
            // Guests can't re-authenticate. Their data is already gone, and once signed out the empty
            // anonymous account can never be signed into again, so signing out completes the deletion.
            guard user.isAnonymous else {
                throw AppError.server("For your security, please sign out, sign in again, then delete your account.")
            }
        }
        GIDSignIn.sharedInstance.signOut()
        try? auth.signOut()
    }

    // MARK: - Private

    /// Runs the Google sign-in sheet and returns a Firebase credential.
    private func googleCredential() async throws -> AuthCredential {
        guard let clientID = FirebaseApp.app()?.options.clientID else {
            throw AppError.googleSignInNotConfigured
        }
        guard let presenter = UIApplication.shared.topViewController else {
            throw AppError.noPresenter
        }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)

        let result: GIDSignInResult
        do {
            result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
        } catch let error as GIDSignInError where error.code == .canceled {
            throw AppError.cancelled
        }

        guard let idToken = result.user.idToken?.tokenString else {
            throw AppError.server("Google didn't return an ID token.")
        }
        return GoogleAuthProvider.credential(withIDToken: idToken, accessToken: result.user.accessToken.tokenString)
    }

    /// Guests are *linked* to the new credential so their progress is kept.
    /// If the credential already belongs to another account, we switch to that account instead.
    private func signInOrLink(with credential: AuthCredential) async throws -> AppUser {
        if let user = auth.currentUser, user.isAnonymous {
            do {
                let result = try await user.link(with: credential)
                return AppUser(firebaseUser: result.user)
            } catch let error as NSError where error.code == AuthErrorCode.credentialAlreadyInUse.rawValue {
                // Apple ID tokens are single-use, so prefer the updated credential Firebase hands back.
                let updated = error.userInfo["FIRAuthErrorUserInfoUpdatedCredentialKey"] as? AuthCredential
                let result = try await auth.signIn(with: updated ?? credential)
                return AppUser(firebaseUser: result.user)
            }
        }
        let result = try await auth.signIn(with: credential)
        return AppUser(firebaseUser: result.user)
    }
}

private extension AppUser {
    init(firebaseUser user: User) {
        self.init(
            uid: user.uid,
            isAnonymous: user.isAnonymous,
            displayName: user.displayName,
            email: user.email,
            providers: user.providerData.compactMap { AuthProvider(rawValue: $0.providerID) }
        )
    }
}
