import FirebaseDatabase
import Foundation

/// `/users/{uid}`: the editable `profile` and the rules-guarded `wallet`.
@MainActor
final class RealtimeUserRepository: UserRepositoryProtocol {
    private let root: DatabaseReference
    private let currentUID: () -> String?

    init(root: DatabaseReference, currentUID: @escaping () -> String?) {
        self.root = root
        self.currentUID = currentUID
    }

    func ensureProfile(defaultCountryCode: String) async throws -> UserProfile {
        guard let uid = currentUID() else { throw AppError.notSignedIn }
        let userRef = root.child("users").child(uid)
        do {
            let node = try await userRef.getData().value as? [String: Any]
            if let existing = try RealtimeCoding.profile(uid: uid, from: node) {
                return existing
            }

            let profile = UserProfile(
                id: uid,
                username: UsernameGenerator.random(),
                countryCode: Self.validCountryCode(defaultCountryCode),
                coins: RewardRules.startingCoins,
                inventory: .starter
            )
            var updates: [String: Any] = [
                "profile": [
                    "username": profile.username,
                    "countryCode": profile.countryCode,
                    "createdAt": ServerValue.timestamp(),
                ],
            ]
            if node?["wallet"] == nil {
                updates["wallet"] = RealtimeCoding.starterWallet
            }
            try await userRef.updateChildValues(updates)
            return try RealtimeCoding.profile(uid: uid, from: try await userRef.getData().value) ?? profile
        } catch {
            // Another device may have created the profile at the same moment.
            if let node = try? await userRef.getData().value,
               let existing = try? RealtimeCoding.profile(uid: uid, from: node) {
                return existing
            }
            throw RealtimeCoding.map(error)
        }
    }

    func profileUpdates(uid: String) -> AsyncThrowingStream<UserProfile, Error> {
        let reference = root.child("users").child(uid)
        return AsyncThrowingStream { continuation in
            let handle = reference.observe(.value) { snapshot in
                if let profile = try? RealtimeCoding.profile(uid: uid, from: snapshot.value) {
                    continuation.yield(profile)
                }
            } withCancel: { error in
                continuation.finish(throwing: error)
            }
            continuation.onTermination = { _ in
                reference.removeObserver(withHandle: handle)
            }
        }
    }

    func updateProfile(uid: String, username: String, countryCode: String) async throws {
        do {
            try await root.child("users").child(uid).child("profile").updateChildValues([
                "username": username,
                "countryCode": countryCode,
            ])
        } catch {
            throw RealtimeCoding.map(error)
        }
    }

    /// The rules accept this only if coins drop by exactly the listed price and nothing else changes.
    func purchaseLifeline(_ type: LifelineType, quantity: Int) async throws {
        guard let uid = currentUID() else { throw AppError.notSignedIn }
        let wallet = root.child("users").child(uid).child("wallet")
        do {
            try await wallet.updateChildValues([
                "coins": RealtimeCoding.increment(-type.coinCost * quantity),
                "inventory/\(type.rawValue)": RealtimeCoding.increment(quantity),
                "lastPurchase": ["type": type.rawValue, "quantity": quantity, "at": ServerValue.timestamp()],
            ])
        } catch {
            let coins = try? await wallet.child("coins").getData().value as? Int
            if let coins, coins < type.coinCost * quantity {
                throw AppError.server("Not enough coins.")
            }
            throw RealtimeCoding.map(error)
        }
    }

    /// Deletes the profile, wallet, match history and leaderboard entries in one atomic update.
    func deleteAllData(uid: String) async throws {
        do {
            let boards = try await root.child("users").child(uid).child("boards").getData()
            var updates: [String: Any] = [
                "users/\(uid)": NSNull(),
                "sessions/\(uid)": NSNull(),
            ]
            for case let board as DataSnapshot in boards.children {
                updates["leaderboards/\(board.key)/\(uid)"] = NSNull()
            }
            try await root.updateChildValues(updates)
        } catch {
            throw RealtimeCoding.map(error)
        }
    }

    private static func validCountryCode(_ code: String) -> String {
        let upper = code.uppercased()
        return upper.count == 2 && upper.allSatisfy({ $0.isASCII && $0.isLetter }) ? upper : "IN"
    }
}

/// Friendly default usernames, e.g. "CoverDrive482".
enum UsernameGenerator {
    static let words = [
        "CoverDrive", "Yorker", "Googly", "SquareCut", "Doosra", "Bouncer", "SlipCordon",
        "LegSpin", "Inswinger", "Paddle", "Helicopter", "ReverseSwing", "Nightwatch", "SillyPoint",
    ]

    static func random() -> String {
        "\(words.randomElement() ?? "Cricketer")\(Int.random(in: 10...999))"
    }
}
