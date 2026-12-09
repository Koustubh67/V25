import SwiftUI

/// The header chip on Home and Matches: my teams' flags (tap to edit) and a Mine / All switch.
struct MyTeamsBar: View {
    @Environment(LiveMatchesViewModel.self) private var live
    @Environment(AppCoordinator.self) private var coordinator

    var body: some View {
        if let favorites = live.favorites {
            HStack(spacing: 0) {
                Button {
                    coordinator.showsTeamPicker = true
                } label: {
                    Text(flags(favorites.nations))
                        .font(.body)
                        .lineLimit(1)
                        .padding(.leading, 12)
                        .padding(.trailing, 8)
                        .frame(minHeight: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("My teams: \(favorites.nations.map(\.name).joined(separator: ", "))")
                .accessibilityHint("Edits the teams you follow")

                Rectangle()
                    .fill(Theme.stroke)
                    .frame(width: 1, height: 22)

                Button {
                    withAnimation(.snappy) { favorites.showAll.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: favorites.showAll ? "globe" : "star.fill")
                            .font(.caption.weight(.bold))
                        Text(favorites.showAll ? "All" : "Mine")
                            .font(.subheadline.weight(.bold))
                    }
                    .foregroundStyle(favorites.showAll ? Theme.sky : Theme.gold)
                    .padding(.leading, 8)
                    .padding(.trailing, 12)
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(favorites.showAll ? "Showing all teams" : "Showing my teams")
                .accessibilityHint(favorites.showAll ? "Switches to my teams only" : "Switches to all teams")
            }
            .castShadow(Capsule(), color: Theme.primary.opacity(0.06), radius: 6, y: 2)
            .overlay(Capsule().stroke(Theme.stroke))
        }
    }

    private func flags(_ nations: [CricketNation]) -> String {
        let shown = nations.prefix(3).map(\.flag).joined(separator: " ")
        return nations.count > 3 ? "\(shown) +\(nations.count - 3)" : shown
    }
}

/// One line under the header when "My teams" has nothing on and every match is shown instead.
struct FallbackNote: View {
    var body: some View {
        Label("Nothing on for your teams, so here's every match.", systemImage: "globe")
            .font(Typeface.story(.footnote))
            .foregroundStyle(Theme.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Pick the countries to follow: their internationals, their home leagues (IPL, PSL, BBL…) and ICC events.
struct MyTeamsPicker: View {
    @Environment(\.dismiss) private var dismiss
    let favorites: FavoriteTeamsStore
    var onSave: () -> Void = {}
    @State private var selection: Set<String>

    init(favorites: FavoriteTeamsStore, onSave: @escaping () -> Void = {}) {
        self.favorites = favorites
        self.onSave = onSave
        _selection = State(initialValue: favorites.codes)
    }

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 10)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Pick the countries you follow. You'll see their matches, their home leagues (like the IPL for India or the PSL for Pakistan) and every ICC event.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)

                    section("Full members", CricketNation.all)
                    section("Associates", CricketNation.associates + CricketNation.moreAssociates)
                }
                .padding(16)
            }
            .background(PitchBackground())
            .navigationTitle("My teams")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        favorites.set(selection)
                        onSave()
                        dismiss()
                    }
                    .bold()
                    .disabled(selection.isEmpty)
                }
                if favorites.hasChosen {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
        .interactiveDismissDisabled(!favorites.hasChosen)
    }

    private func section(_ title: String, _ nations: [CricketNation]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(nations, id: \.code) { nation in
                    let isOn = selection.contains(nation.code)
                    Button {
                        if isOn { selection.remove(nation.code) } else { selection.insert(nation.code) }
                    } label: {
                        HStack(spacing: 8) {
                            Text(nation.flag).font(.title2)
                            Text(nation.name)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isOn ? Theme.gold : Theme.secondaryText)
                        }
                        .padding(12)
                        .background(isOn ? Theme.cardStrong : Theme.card, in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(isOn ? Theme.gold.opacity(0.6) : Theme.stroke))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
    }
}
