import SwiftUI

extension LifelineType {
    /// SF Symbol for each lifeline (UI-only mapping, kept out of the Model layer).
    var symbolName: String {
        switch self {
        case .fiftyFifty: "rectangle.on.rectangle.angled"
        case .dugoutPoll: "person.3.fill"
        case .freeHit: "shield.lefthalf.filled"
        case .superSub: "arrow.triangle.2.circlepath"
        }
    }

    var shortTitle: String {
        switch self {
        case .fiftyFifty: "DRS"
        case .dugoutPoll: "Dugout"
        case .freeHit: "Free Hit"
        case .superSub: "Super Sub"
        }
    }
}

/// Row of lifeline buttons with remaining counts.
struct LifelineBar: View {
    struct Item: Identifiable {
        let type: LifelineType
        let count: Int
        let isEnabled: Bool
        let isActive: Bool
        var id: LifelineType { type }
    }

    let items: [Item]
    let usedThisMatch: Int
    let onUse: (LifelineType) -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                ForEach(items) { item in
                    Button {
                        onUse(item.type)
                    } label: {
                        VStack(spacing: 4) {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: item.type.symbolName)
                                    .font(.title3)
                                    .frame(width: 44, height: 44)
                                    .background(item.isActive ? Theme.gold.opacity(0.3) : Theme.card, in: Circle())
                                    .overlay(Circle().stroke(item.isActive ? Theme.gold : Theme.stroke))
                                Text("\(item.count)")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(Theme.pitchDark)
                                    .padding(4)
                                    .background(Theme.gold, in: Circle())
                                    .offset(x: 6, y: -4)
                            }
                            Text(item.type.shortTitle)
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(Theme.chalk)
                        .opacity(item.isEnabled || item.isActive ? 1 : 0.35)
                    }
                    .buttonStyle(.plain)
                    .disabled(!item.isEnabled)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("\(item.type.title), \(item.count) left. \(item.type.summary)")
                }
            }
            Text("Lifelines used: \(usedThisMatch)/\(ModeRules.maxLifelinesPerMatch)")
                .font(.caption2)
                .foregroundStyle(Theme.secondaryText)
        }
    }
}

#Preview {
    LifelineBar(
        items: LifelineType.allCases.map { .init(type: $0, count: 2, isEnabled: $0 != .superSub, isActive: $0 == .freeHit) },
        usedThisMatch: 1,
        onUse: { _ in }
    )
    .padding()
    .background(Theme.pitch)
}
