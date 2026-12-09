import Foundation

/// Player profile & wallet. Wallet changes are checked by the Realtime Database security rules.
@MainActor
protocol UserRepositoryProtocol: AnyObject {
    /// Creates the profile and starter wallet on first sign-in, or returns the existing one.
    func ensureProfile(defaultCountryCode: String) async throws -> UserProfile

    /// Live updates of `/users/{uid}`.
    func profileUpdates(uid: String) -> AsyncThrowingStream<UserProfile, Error>

    /// Only `username` and `countryCode` are freely editable (enforced by the security rules).
    func updateProfile(uid: String, username: String, countryCode: String) async throws

    func purchaseLifeline(_ type: LifelineType, quantity: Int) async throws

    /// Account deletion, step 2 of 3: removes the profile, wallet, match history and leaderboard entries.
    func deleteAllData(uid: String) async throws
}
