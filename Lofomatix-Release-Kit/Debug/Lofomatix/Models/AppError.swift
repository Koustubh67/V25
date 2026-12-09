import Foundation

/// User-presentable errors. Services map SDK errors into these.
enum AppError: LocalizedError, Equatable {
    case notSignedIn
    case cancelled
    case googleSignInNotConfigured
    case appleSignInFailed
    case noPresenter
    case backendUnavailable
    case network
    /// The security rules refused a write (stale data, or a tampered client).
    case rejected
    case server(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            "You need to be signed in to do that."
        case .cancelled:
            "Cancelled."
        case .googleSignInNotConfigured:
            "Google Sign-In isn't configured yet. Enable it in Firebase and update GoogleService-Info.plist."
        case .appleSignInFailed:
            "Sign in with Apple didn't return a valid credential. Please try again."
        case .noPresenter:
            "Couldn't open the sign-in screen. Please try again."
        case .backendUnavailable:
            "The game server isn't reachable right now. Please try again in a moment."
        case .network:
            "You appear to be offline. Check your connection and try again."
        case .rejected:
            "The game server didn't accept that update. Please try again."
        case .server(let message):
            message
        }
    }

    /// Best-effort message for any error.
    static func message(for error: Error) -> String {
        if let appError = error as? AppError {
            return appError.errorDescription ?? "Something went wrong."
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return AppError.network.errorDescription ?? ""
        }
        return error.localizedDescription
    }
}
