import SwiftUI

/// Shown for a moment on first launch (and after "Delete account") while the app creates the player's anonymous
/// account. There is no sign-in: if it fails (e.g. offline), the player can retry.
struct GuestSetupView: View {
    @Environment(SessionViewModel.self) private var session

    var body: some View {
        ZStack {
            PitchBackground()

            VStack(spacing: 22) {
                Spacer()

                VStack(spacing: 12) {
                    PlayerAvatar(code: FavoriteTeamsStore.defaultCodes(regionCode: Locale.current.region?.identifier).first ?? "IN",
                                 style: .full)
                        .frame(height: 280)
                        .background(
                            Ellipse()
                                .fill(Theme.primary.opacity(0.10))
                                .frame(width: 220, height: 36)
                                .offset(y: 132)
                        )
                    Text("LOFOMATIX")
                        .font(Typeface.eyebrow(.caption))
                        .kerning(1.5)
                        .foregroundStyle(Theme.primary)
                    Text("Step up to the crease")
                        .font(Typeface.title(.title))
                        .multilineTextAlignment(.center)
                    Text("Live scores from around the world.\nThen bat, bowl and win the match yourself.")
                        .font(Typeface.story(.callout))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.secondaryText)
                }

                Spacer()

                if let error = session.signInError {
                    VStack(spacing: 12) {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(Theme.leather)
                            .multilineTextAlignment(.center)
                        Button("Try again") {
                            Task { await session.signInAsGuest() }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    }
                } else {
                    HStack(spacing: 10) {
                        ProgressView().tint(Theme.primary)
                        Text("Getting the ground ready…")
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .frame(height: 52)
                }
            }
            .padding(24)
        }
    }
}

#Preview {
    let container = AppContainer.mock()
    GuestSetupView()
        .environment(SessionViewModel(auth: container.auth, users: container.users))
        .preferredColorScheme(.light)
}
