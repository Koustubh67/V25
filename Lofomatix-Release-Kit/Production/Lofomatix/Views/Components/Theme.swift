import SwiftUI

/// App colours. 9 Dec 2026: trying the owner's new palette (PLAN.md §P.21). The previous "Daylight Pavilion"
/// values (deep teal, brick red, amber gold on mint) are kept in `// old:` comments until the owner decides.
/// Token names predate the light theme: `chalk` = primary text, `pitchDark` = content on coloured fills,
/// `pitch` = page surface.
enum Theme {
    static func hex(_ value: UInt32, _ opacity: Double = 1) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
              blue: Double(value & 0xFF) / 255, opacity: opacity)
    }

    // MARK: New palette (owner's CSS variables)
    static let active = hex(0xE83E43)          // --color-active
    static let accent = hex(0xF28C28)          // --color-accent
    static let success = hex(0x45A66A)         // --color-success
    static let accentBlueGrey = hex(0x3C6376)  // --color-accent-blue-grey
    static let accentGreen = hex(0x79B652)     // --color-accent-green

    // MARK: Tokens used by the screens

    /// Brand primary (buttons, tab tint, highlights).
    // old: static let primary = hex(0x004343)
    static let primary = hex(0x123B79)                  // --color-primary
    // old: static let primaryContainer = hex(0xCDEBE6)
    static let primaryContainer = hex(0xDEE4EC)         // primary tint (not in the palette)
    /// Main text.
    // old: static let ink = hex(0x0E1F1E)
    static let ink = hex(0x17243A)                      // --color-text

    // old: static let pitch = hex(0xEFFCFB)
    static let pitch = hex(0xFFFFFF)                    // --color-background
    static let pitchDark = Color.white
    // old: static let turf = hex(0x1E7B4A)
    static let turf = success
    static let chalk = ink
    // old: static let leather = hex(0xA83425)
    static let leather = active
    // old: static let gold = hex(0x904D00)
    static let gold = accent
    // old: static let goldContainer = hex(0xFFDCC3)
    static let goldContainer = hex(0xFCE2C9)            // accent tint (not in the palette)
    // old: static let tertiary = hex(0x5E2F16)
    static let tertiary = secondaryText
    // old: static let sky = hex(0x1565C0)
    static let sky = accentBlueGrey
    // old: static let violet = hex(0x6750A4)
    static let violet = accentGreen

    // old: static let card = Color.white
    static let card = hex(0xF5F7FA)                     // --color-card
    // old: static let cardStrong = hex(0xE2F5F1)
    static let cardStrong = hex(0xE7EBF2)               // primary tint (not in the palette)
    // old: static let stroke = hex(0x0E1F1E, 0.09)
    static let stroke = hex(0x17243A, 0.09)
    // old: static let secondaryText = hex(0x0E1F1E, 0.62)
    static let secondaryText = hex(0x5B5C5E)            // --color-text-secondary
    /// Dot balls and other quiet chips.
    // old: static let quiet = hex(0x0E1F1E, 0.10)
    static let quiet = hex(0x17243A, 0.10)

    static let cornerRadius: CGFloat = 18

    static func color(for outcome: BallOutcome) -> Color {
        switch outcome {
        case .six: gold
        case .four: turf
        case .wicket: leather
        case .dot: quiet
        case .freeHit: sky
        case .skipped: violet
        }
    }
}

/// Page background: plain page colour with faint mowing stripes.
struct PitchBackground: View {
    var body: some View {
        ZStack {
            // old: LinearGradient(colors: [Theme.hex(0xF4FFFD), Theme.hex(0xE3F4F0)], startPoint: .top, endPoint: .bottom)
            Theme.pitch
            MowingStripes(count: 14, vertical: false).fill(Theme.primary.opacity(0.018))
        }
        .ignoresSafeArea()
    }
}

struct CardModifier: ViewModifier {
    var highlighted = false

    func body(content: Content) -> some View {
        content
            .padding(16)
            .castShadow(RoundedRectangle(cornerRadius: Theme.cornerRadius), fill: highlighted ? Theme.cardStrong : Theme.card,
                        color: Theme.primary.opacity(0.06), radius: 10, y: 3)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cornerRadius)
                    .stroke(highlighted ? Theme.primary.opacity(0.5) : Theme.stroke, lineWidth: 1)
            )
    }
}

extension View {
    func cardStyle(highlighted: Bool = false) -> some View {
        modifier(CardModifier(highlighted: highlighted))
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = Theme.primary

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Theme.pitchDark)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(color.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 14))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Theme.chalk)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.card.opacity(configuration.isPressed ? 0.5 : 1), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.stroke))
    }
}

/// "450 🪙"-style wallet chip.
struct CoinBadge: View {
    let coins: Int

    var body: some View {
        Label("\(coins)", systemImage: "circle.hexagongrid.fill")
            .labelStyle(.titleAndIcon)
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(Theme.gold)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Theme.card, in: Capsule())
            .accessibilityLabel("\(coins) coins")
    }
}

struct StarRow: View {
    let stars: Int
    var maxStars = 3
    var size: CGFloat = 14

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<maxStars, id: \.self) { index in
                Image(systemName: index < stars ? "star.fill" : "star")
                    .font(.system(size: size))
                    .foregroundStyle(index < stars ? Theme.gold : Theme.quiet)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stars) of \(maxStars) stars")
    }
}

/// Full-screen error with retry.
struct ErrorStateView: View {
    let title: String
    let message: String
    var retryTitle = "Try again"
    let onRetry: () -> Void
    var onClose: (() -> Void)?

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "cloud.rain.fill")
                .font(.system(size: 48))
                .foregroundStyle(Theme.sky)
            Text(title)
                .font(.title2.bold())
            Text(message)
                .font(.body)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.secondaryText)
            Button(retryTitle, action: onRetry)
                .buttonStyle(PrimaryButtonStyle())
            if let onClose {
                Button("Close", action: onClose)
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(24)
    }
}
