import Foundation

enum AuthProvider: String, Sendable {
    case apple = "apple.com"
    case google = "google.com"
}

/// Auth identity, decoupled from FirebaseAuth so ViewModels never import Firebase.
struct AppUser: Equatable, Sendable {
    let uid: String
    let isAnonymous: Bool
    let displayName: String?
    let email: String?
    let providers: [AuthProvider]

    var isLinkedWithApple: Bool { providers.contains(.apple) }
    var isLinkedWithGoogle: Bool { providers.contains(.google) }
}
