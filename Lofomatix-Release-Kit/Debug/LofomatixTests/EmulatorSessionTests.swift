import Foundation
import Testing
@testable import Lofomatix

/// Round 12 (PLAN.md §P.16): a sign-in saved by the Firebase emulator is recognised and dropped at launch, because the
/// real database refuses its unsigned tokens (`invalid_token (Unsupported jwt algorithm: none)`).
@Suite("Emulator sign-ins never reach the real database")
struct EmulatorSessionTests {
    /// What firebase-tools `emulator/auth/state.js` writes: `base64(JSON.stringify(record))`.
    private func emulatorToken(_ record: [String: Any]) throws -> String {
        try JSONSerialization.data(withJSONObject: record).base64EncodedString()
    }

    @Test func emulatorRefreshTokensAreRecognised() throws {
        let token = try emulatorToken([
            "_AuthEmulatorRefreshToken": "DO NOT MODIFY",
            "localId": "k3Yq0p9",
            "provider": "anonymous",
            "extraClaims": [String: Any](),
            "projectId": "lofomatix",
        ])
        #expect(FirebaseBootstrap.isEmulatorRefreshToken(token))
        // Also without padding, or in the URL-safe alphabet.
        #expect(FirebaseBootstrap.isEmulatorRefreshToken(token.replacingOccurrences(of: "=", with: "")))
        let urlSafe = token.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        #expect(FirebaseBootstrap.isEmulatorRefreshToken(urlSafe))
    }

    /// Real sign-ins are never signed out.
    @Test func realRefreshTokensAreKept() throws {
        // Shape of a real Secure Token refresh token: opaque, not JSON.
        let real = "AMf-vBxK3q7cR0d1Yh9mUe2T5wLz8nPq4sVa6Jb0Gc3Fd7Hk1Mn5Op9Qr2St6Uv0Wx4Yz8Ab3Cd7Ef1Gh5Ij9Kl3Mn7Op1Qr5St9Uv3Wx7Yz1"
        #expect(!FirebaseBootstrap.isEmulatorRefreshToken(real))
        #expect(!FirebaseBootstrap.isEmulatorRefreshToken(nil))
        #expect(!FirebaseBootstrap.isEmulatorRefreshToken(""))
        #expect(!FirebaseBootstrap.isEmulatorRefreshToken("not base64 at all!"))
        // JSON, but not the emulator's record.
        #expect(!FirebaseBootstrap.isEmulatorRefreshToken(try emulatorToken(["localId": "abc", "provider": "anonymous"])))
    }

    /// The session signs a guest in whenever nobody is signed in. Once stopped it doesn't, so a test can leave the
    /// device with no sign-in at all.
    @Test @MainActor func aStoppedSessionLeavesNobodySignedIn() async throws {
        let auth = MockAuthService(signedIn: true)
        let session = SessionViewModel(auth: auth, users: MockUserRepository())
        session.start()
        for _ in 0..<200 where !session.isListeningToProfile { try await Task.sleep(for: .milliseconds(10)) }
        #expect(session.isListeningToProfile)

        session.stop()
        #expect(!session.isListeningToProfile)
        try auth.signOut()
        try await Task.sleep(for: .milliseconds(200))
        #expect(auth.currentUser == nil, "no guest signed back in")
    }
}
