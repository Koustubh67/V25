import FirebaseAuth
import FirebaseCore
import FirebaseDatabase
import Foundation

/// One-time Firebase setup, plus optional wiring to the local Emulator Suite.
enum FirebaseBootstrap {
    private static var usesEmulators = false
    /// Emulator runs (tests, `-useFirebaseEmulators`) use their own Firebase app instance. Firebase saves each
    /// instance's sign-in under its own keychain entry, so an emulator sign-in can never replace the real one
    /// (PLAN.md §P.16).
    static let emulatorAppName = "emulator"

    /// Configures Firebase once.
    /// - Parameter useEmulators: point Auth and the Realtime Database at `firebase emulators:start`.
    static func configure(useEmulators: Bool = AppConfig.useFirebaseEmulators) {
        guard FirebaseApp.app() == nil else { return }
        FirebaseApp.configure()
        // The real instance never holds an emulator sign-in from now on; clear one saved by an older build.
        discardEmulatorSession(in: Auth.auth())
        guard useEmulators, let options = FirebaseApp.app()?.options else { return }
        FirebaseApp.configure(name: emulatorAppName, options: options)
        usesEmulators = true
        auth.useEmulator(withHost: AppConfig.emulatorHost, port: AppConfig.authEmulatorPort)
    }

    /// Firebase Auth for this run: the real instance, or the emulator's own.
    static var auth: Auth {
        if usesEmulators, let app = FirebaseApp.app(name: emulatorAppName) { return Auth.auth(app: app) }
        return Auth.auth()
    }

    /// The Realtime Database. Created on first use, after `configure()`.
    static let database: Database = {
        if usesEmulators, let app = FirebaseApp.app(name: emulatorAppName) {
            let database = Database.database(app: app, url: app.options.databaseURL ?? AppConfig.databaseURL)
            database.useEmulator(withHost: AppConfig.emulatorHost, port: AppConfig.databaseEmulatorPort)
            return database
        }
        return Database.database(url: FirebaseApp.app()?.options.databaseURL ?? AppConfig.databaseURL)
    }()

    /// Signs out a saved emulator sign-in. Its tokens are unsigned (`alg: none`), so the real database refuses every
    /// request with `invalid_token (Unsupported jwt algorithm: none)` and the app can't read anything. Once it's gone
    /// the session creates a normal guest account. Real sign-ins are never touched.
    static func discardEmulatorSession(in auth: Auth) {
        guard let user = auth.currentUser, isEmulatorRefreshToken(user.refreshToken) else { return }
        try? auth.signOut()
    }

    /// The Auth emulator's refresh token is base64-encoded JSON marked `_AuthEmulatorRefreshToken`
    /// (firebase-tools `emulator/auth/state.js`). Real refresh tokens are opaque strings.
    nonisolated static func isEmulatorRefreshToken(_ token: String?) -> Bool {
        guard var text = token?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return false }
        text = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        guard let data = Data(base64Encoded: text),
              let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return record["_AuthEmulatorRefreshToken"] != nil
    }
}

/// Helpers shared by the Realtime Database repositories.
enum RealtimeCoding {
    /// Decodes a Realtime Database value (dictionaries, arrays, numbers, strings) with `JSONDecoder`.
    nonisolated static func decode<T: Decodable>(_ type: T.Type, from value: Any) throws -> T {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// Builds a `UserProfile` from `/users/{uid}` (`profile` + `wallet`). `nil` until both exist.
    nonisolated static func profile(uid: String, from value: Any?) throws -> UserProfile? {
        guard let node = value as? [String: Any],
              let profile = node["profile"] as? [String: Any],
              let wallet = node["wallet"] as? [String: Any] else { return nil }

        var merged: [String: Any] = [
            "id": uid,
            "username": profile["username"] ?? "Player",
            "countryCode": profile["countryCode"] ?? "IN",
        ]
        for key in ["coins", "xp", "unlockedLevel", "inventory", "stats"] {
            merged[key] = wallet[key]
        }
        // Stars are stored as `L{level}` so the database never turns them into an array.
        if let stars = wallet["levelStars"] as? [String: Any] {
            merged["levelStars"] = Dictionary(
                stars.compactMap { key, value in key.hasPrefix("L") ? (String(key.dropFirst()), value) : nil },
                uniquingKeysWith: { first, _ in first }
            )
        }
        return try decode(UserProfile.self, from: merged)
    }

    /// Wallet field values for a brand-new account. Must match the "create" rule in `backend/rules/build.mjs`.
    nonisolated static var starterWallet: [String: Any] {
        [
            "coins": RewardRules.startingCoins,
            "xp": 0,
            "unlockedLevel": 1,
            "inventory": Dictionary(uniqueKeysWithValues: LifelineType.allCases.map { ($0.rawValue, LifelineInventory.starter[$0]) }),
            "stats": ["matchesPlayed": 0, "correctAnswers": 0, "bestStreak": 0, "totalScore": 0],
        ]
    }

    nonisolated static func increment(_ value: Int) -> [AnyHashable: Any] {
        ServerValue.increment(NSNumber(value: value))
    }

    /// Maps SDK errors to user-facing ones.
    nonisolated static func map(_ error: Error) -> Error {
        if error is AppError { return error }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain { return AppError.network }
        let message = nsError.localizedDescription.lowercased()
        if message.contains("permission") { return AppError.rejected }
        if message.contains("offline") || message.contains("network") || message.contains("disconnect") {
            return AppError.network
        }
        return error
    }
}
