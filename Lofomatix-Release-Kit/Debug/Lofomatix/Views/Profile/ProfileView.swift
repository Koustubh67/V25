import SwiftUI

/// Profile: the player card (your kit, your avatar), then Following, On this phone, Account and Delete.
struct ProfileView: View {
    @Environment(AppContainer.self) private var container
    @Environment(AppCoordinator.self) private var coordinator
    @State private var viewModel: ProfileViewModel
    @State private var isEditing = false
    @State private var confirmDelete = false
    /// Cleared by "Replay the intro": the root view then shows the three intro pages again.
    @AppStorage(OnboardingViewModel.completedKey) private var onboardingDone = false

    init(viewModel: ProfileViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if let profile = viewModel.profile {
                        PlayerCard(username: profile.username,
                                   countryCode: profile.countryCode,
                                   kitCode: avatarCode(profile)) {
                            viewModel.beginEditing()
                            isEditing = true
                        }
                        // Quiz stats and the lifeline shop are hidden since the live-cricket pivot (PLAN.md §P).
                    } else {
                        ProgressView().tint(Theme.primary).frame(maxWidth: .infinity, minHeight: 200)
                    }

                    group("Following") {
                        Button {
                            coordinator.showsTeamPicker = true
                        } label: {
                            row(symbol: "star.fill", tint: Theme.gold, title: "My teams",
                                subtitle: container.favorites.nations.map { "\($0.flag) \($0.name)" }.joined(separator: "  ")) {
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                        .buttonStyle(.plain)
                    } footer: {
                        "Home and Matches show these countries, their home leagues and ICC events. Switch to All any time."
                    }

                    group("On this phone") {
                        row(symbol: "hand.tap.fill", tint: Theme.primary, title: "Haptics", subtitle: nil) {
                            Toggle("Haptics", isOn: Binding(
                                get: { viewModel.hapticsEnabled },
                                set: { viewModel.setHapticsEnabled($0) }
                            ))
                            .labelsHidden()
                            .tint(Theme.primary)
                        }
                        divider
                        row(symbol: "speaker.wave.2.fill", tint: Theme.sky, title: "Sounds", subtitle: nil) {
                            Toggle("Sounds", isOn: Binding(
                                get: { viewModel.soundEnabled },
                                set: { viewModel.setSoundEnabled($0) }
                            ))
                            .labelsHidden()
                            .tint(Theme.primary)
                        }
                        divider
                        Button {
                            onboardingDone = false
                        } label: {
                            row(symbol: "rectangle.stack.fill", tint: Theme.leather, title: "Replay the intro",
                                subtitle: "Live scores, the game and My teams in three pages") {
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Shows the three welcome pages again")
                        if viewModel.showsAdPrivacyChoices {
                            divider
                            Button {
                                Task { await viewModel.openAdPrivacyChoices() }
                            } label: {
                                row(symbol: "hand.raised.fill", tint: Theme.sky, title: "Ad privacy choices",
                                    subtitle: "Change what Google may use to choose ads") {
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(Theme.secondaryText)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    } footer: {
                        nil
                    }

                    // "No sign-in needed" card removed at the owner's request (kept commented, not deleted).
                    // group("Account") {
                    //     row(symbol: "lock.iphone", tint: Theme.tertiary, title: "No sign-in needed", subtitle: viewModel.accountDescription) {
                    //         EmptyView()
                    //     }
                    // } footer: {
                    //     nil
                    // }

                    VStack(alignment: .leading, spacing: 8) {
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Label("Delete account", systemImage: "trash")
                                .font(.headline)
                                .foregroundStyle(Theme.leather)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(Theme.leather.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.leather.opacity(0.35)))
                        }
                        .buttonStyle(PressableStyle())
                        .disabled(viewModel.isDeleting)
                        Text("Removes your profile and data from our servers. The app then starts a brand-new profile.")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    }

                    HStack(spacing: 8) {
                        StumpsMark().fill(Theme.secondaryText.opacity(0.6)).frame(width: 9, height: 12)
                        Text("Lofomatix \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .background(PitchBackground())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $isEditing) {
                EditProfileView(viewModel: viewModel)
            }
            .alert("Delete account?", isPresented: $confirmDelete) {
                Button("Delete permanently", role: .destructive) {
                    Task { await viewModel.deleteAccount() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently deletes your profile and everything saved with it, then starts you afresh. This can't be undone.")
            }
            .alert("Something went wrong", isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
            .overlay {
                if viewModel.isDeleting {
                    ProgressView("Deleting account…")
                        .padding(24)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
    }

    // MARK: - Pieces

    /// The player's country if it plays cricket (GB → England), else their first followed team.
    private func avatarCode(_ profile: UserProfile) -> String {
        let country = profile.countryCode.uppercased() == "GB" ? "EN" : profile.countryCode.uppercased()
        if CricketNation.catalog.contains(where: { $0.code == country }) { return country }
        return container.favorites.nations.first?.code ?? CricketNation.india.code
    }

    private var divider: some View {
        Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 62)
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content, footer: () -> String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(title, color: Theme.secondaryText)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                content()
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.stroke))
            if let footer = footer() {
                Text(footer)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private func row<Trailing: View>(symbol: String, tint: Color, title: String, subtitle: String?,
                                     @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(tint, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A collectible player card in the player's kit, with their full-body avatar.
struct PlayerCard: View {
    let username: String
    let countryCode: String
    let kitCode: String
    let onEdit: () -> Void

    var body: some View {
        let kit = TeamKit.colors(kitCode)
        ZStack(alignment: .bottomLeading) {
            // Kit colour, darkened so white type reads on every kit (yellow included).
            kit.shirt
            Color.black.opacity(0.42)
            LinearGradient(colors: [.white.opacity(0.14), .clear], startPoint: .topLeading, endPoint: .center)
            Rectangle()
                .fill(kit.trim.opacity(0.9))
                .frame(width: 34)
                .rotationEffect(.degrees(24))
                .offset(x: 236, y: -20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            StumpsMark()
                .fill(.white.opacity(0.06))
                .frame(width: 120, height: 150)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .offset(x: -20, y: -10)

            HStack(alignment: .bottom, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    Eyebrow("Player", color: .white.opacity(0.8), style: .caption2)
                    Text(username)
                        .font(Typeface.title(.title))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.45)
                    Text("\(Countries.flag(for: countryCode)) \(Countries.name(for: countryCode))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.92))
                    Button(action: onEdit) {
                        Label("Edit profile", systemImage: "pencil")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 40)
                            .background(.white.opacity(0.2), in: Capsule())
                            .overlay(Capsule().stroke(.white.opacity(0.35)))
                    }
                    .buttonStyle(PressableStyle())
                    .padding(.top, 4)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)

                PlayerAvatar(code: kitCode, style: .full)
                    .frame(width: 150, height: 236)
                    .shadow(color: .black.opacity(0.3), radius: 8, y: 6)
                    .offset(y: 18)
                    .accessibilityHidden(true)
            }
        }
        .frame(height: 260)
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.25), lineWidth: 1)
                .padding(7)
        )
        .castShadow(RoundedRectangle(cornerRadius: 30, style: .continuous), fill: kit.shirt,
                    color: kit.shirt.opacity(0.3), radius: 16, y: 8)
        .accessibilityElement(children: .contain)
    }
}

#Preview {
    let container = AppContainer.mock(signedIn: true)
    let session = SessionViewModel(auth: container.auth, users: container.users)
    return ProfileView(viewModel: container.makeProfileViewModel(session: session))
        .environment(container)
        .environment(AppCoordinator())
        .task { session.start() }
        .preferredColorScheme(.light)
}
