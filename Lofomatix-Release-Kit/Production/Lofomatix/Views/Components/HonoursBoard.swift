import SwiftUI

// "Honours Board" design language (PLAN.md §P.12): cricket's own objects, each used once where it means something.
// Pavilion boards with gold-leaf lettering, scoreboard numerals, scorebook serif, kit stripes, stumps, the ball's seam.

// MARK: - Tokens

extension Theme {
    /// Deep pavilion navy: floodlit, broadcast moments (Home's top match, the match-centre banner).
    // old: static let pavilion = hex(0x00302F)
    static let pavilion = hex(0x17243A)            // --color-text
    // old: static let pavilionRaised = hex(0x0B4544)
    static let pavilionRaised = hex(0x123B79)      // --color-primary
    /// Gold-leaf lettering on pavilion and wood (≈ 8.5:1 on `pavilion`).
    static let goldLeaf = hex(0xF2C27B)
    static let onPavilionSecondary = Color.white.opacity(0.72)
    /// The wooden honours board (player records only).
    static let honoursWood = hex(0x5E2F16)
    static let honoursWoodDark = hex(0x3B1A09)
    /// Scorebook paper (scorecards only).
    static let paper = hex(0xFFFDF6)
    static let paperRule = hex(0x8FB3C9, 0.28)
    static let surface = Color.white
    // old: static let hairline = hex(0x0E1F1E, 0.08)
    static let hairline = hex(0x17243A, 0.08)
}

/// System families with expressive widths, so Dynamic Type keeps working.
enum Typeface {
    /// Screen titles: SF Pro Expanded, black.
    static func title(_ style: Font.TextStyle = .largeTitle) -> Font {
        .system(style, weight: .black).width(.expanded)
    }

    /// Eyebrows and section labels (use uppercase text with a little kerning).
    static func eyebrow(_ style: Font.TextStyle = .caption) -> Font {
        .system(style, weight: .heavy).width(.expanded)
    }

    /// Every score: SF Pro Compressed with tabular figures, like a scoreboard.
    static func score(_ style: Font.TextStyle, weight: Font.Weight = .heavy) -> Font {
        .system(style, weight: weight).width(.compressed).monospacedDigit()
    }

    /// Big scoreboard numerals; pair the size with `@ScaledMetric` so it follows Dynamic Type.
    static func scoreboard(size: CGFloat) -> Font {
        .system(size: size, weight: .heavy).width(.compressed).monospacedDigit()
    }

    /// Narrative text (commentary, results, status lines): New York, the scorebook voice.
    static func story(_ style: Font.TextStyle = .body, weight: Font.Weight = .regular) -> Font {
        .system(style, design: .serif, weight: weight)
    }
}

// MARK: - Text pieces

struct Eyebrow: View {
    let text: String
    var color: Color = Theme.gold
    var style: Font.TextStyle = .caption

    init(_ text: String, color: Color = Theme.gold, style: Font.TextStyle = .caption) {
        self.text = text
        self.color = color
        self.style = style
    }

    var body: some View {
        Text(text.uppercased())
            .font(Typeface.eyebrow(style))
            .kerning(1.2)
            .foregroundStyle(color)
    }
}

/// Root-screen header: eyebrow line over an Expanded title, with an optional accessory on the right.
struct ScreenHeader<Accessory: View>: View {
    let eyebrow: String
    let title: String
    let accessory: Accessory

    init(eyebrow: String, title: String, @ViewBuilder accessory: () -> Accessory) {
        self.eyebrow = eyebrow
        self.title = title
        self.accessory = accessory()
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Eyebrow(eyebrow)
                Text(title)
                    .font(Typeface.title())
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            accessory
                .padding(.bottom, 4)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
    }
}

extension ScreenHeader where Accessory == EmptyView {
    init(eyebrow: String, title: String) {
        self.init(eyebrow: eyebrow, title: title) { EmptyView() }
    }
}

/// Section heading with the app's mark: a set of stumps and bails.
struct SectionTitle: View {
    let title: String
    var actionTitle: String?
    var action: (() -> Void)?

    init(_ title: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.title = title
        self.actionTitle = actionTitle
        self.action = action
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            StumpsMark()
                .fill(Theme.leather)
                .frame(width: 11, height: 14)
                .accessibilityHidden(true)
            Text(title.uppercased())
                .font(Typeface.eyebrow(.subheadline))
                .kerning(1.1)
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let actionTitle, let action {
                Button(action: action) {
                    HStack(spacing: 4) {
                        Text(actionTitle)
                        Image(systemName: "arrow.right")
                            .font(.caption.weight(.bold))
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .foregroundStyle(Theme.primary)
            }
        }
        .frame(minHeight: 32)
    }
}

// MARK: - Marks and shapes

/// Three stumps with two bails: the app's signature mark.
struct StumpsMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let stump = rect.width * 0.22
        let gap = (rect.width - stump * 3) / 2
        let bail = max(1.5, rect.height * 0.13)
        let top = rect.minY + bail + rect.height * 0.08
        for index in 0..<3 {
            let x = rect.minX + CGFloat(index) * (stump + gap)
            path.addRoundedRect(in: CGRect(x: x, y: top, width: stump, height: rect.maxY - top),
                                cornerSize: CGSize(width: stump / 2, height: stump / 2))
        }
        let half = rect.width / 2 - 0.6
        path.addRoundedRect(in: CGRect(x: rect.minX, y: rect.minY, width: half, height: bail),
                            cornerSize: CGSize(width: bail / 2, height: bail / 2))
        path.addRoundedRect(in: CGRect(x: rect.midX + 0.6, y: rect.minY, width: half, height: bail),
                            cornerSize: CGSize(width: bail / 2, height: bail / 2))
        return path
    }
}

/// A team's colours as a slim vertical bar (shirt over trim).
struct KitStripe: View {
    let kit: (shirt: Color, trim: Color)
    var width: CGFloat = 4

    var body: some View {
        Capsule()
            .fill(LinearGradient(colors: [kit.shirt, kit.trim], startPoint: .top, endPoint: .bottom))
            .frame(width: width)
            .accessibilityHidden(true)
    }
}

/// Two sides' colours as a horizontal band (home | away).
struct KitBand: View {
    let home: (shirt: Color, trim: Color)
    let away: (shirt: Color, trim: Color)
    var height: CGFloat = 4

    var body: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [home.shirt, home.trim], startPoint: .leading, endPoint: .trailing)
            LinearGradient(colors: [away.trim, away.shirt], startPoint: .leading, endPoint: .trailing)
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A stitched seam, like the one on the ball: two fine lines with angled stitches.
struct SeamDivider: View {
    var color: Color = Theme.leather.opacity(0.4)

    var body: some View {
        Canvas { context, size in
            let mid = size.height / 2
            var lines = Path()
            lines.move(to: CGPoint(x: 0, y: mid - 2.5))
            lines.addLine(to: CGPoint(x: size.width, y: mid - 2.5))
            lines.move(to: CGPoint(x: 0, y: mid + 2.5))
            lines.addLine(to: CGPoint(x: size.width, y: mid + 2.5))
            context.stroke(lines, with: .color(color.opacity(0.7)), lineWidth: 0.6)
            var stitches = Path()
            var x: CGFloat = 4
            while x < size.width - 3 {
                stitches.move(to: CGPoint(x: x - 1.6, y: mid + 1.6))
                stitches.addLine(to: CGPoint(x: x + 1.6, y: mid - 1.6))
                x += 6
            }
            context.stroke(stitches, with: .color(color), lineWidth: 1)
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

/// A swallowtail pennant (series and leagues).
struct PennantShape: Shape {
    var notch: CGFloat = 16
    var radius: CGFloat = 14

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.height / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - notch, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY - r), radius: r)
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.minX + r, y: rect.minY), radius: r)
        path.closeSubpath()
        return path
    }
}

/// A match ticket: rounded, with two bites where the stub tears off.
struct TicketShape: Shape {
    var stubWidth: CGFloat = 86
    var biteRadius: CGFloat = 9
    var cornerRadius: CGFloat = 18

    func path(in rect: CGRect) -> Path {
        let base = Path(roundedRect: rect, cornerRadius: cornerRadius, style: .continuous)
        let x = rect.minX + stubWidth
        var bites = Path()
        bites.addEllipse(in: CGRect(x: x - biteRadius, y: rect.minY - biteRadius, width: biteRadius * 2, height: biteRadius * 2))
        bites.addEllipse(in: CGRect(x: x - biteRadius, y: rect.maxY - biteRadius, width: biteRadius * 2, height: biteRadius * 2))
        return base.subtracting(bites)
    }
}

/// The perforation down a ticket's tear line.
struct Perforation: View {
    var color: Color = Theme.ink.opacity(0.18)

    var body: some View {
        Line()
            .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.1, 6]))
            .frame(width: 2)
            .accessibilityHidden(true)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.midX, y: rect.minY + 12))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - 12))
            return path
        }
    }
}

// MARK: - Ball tokens

/// A delivery as a cricket ball: coloured by outcome, with a faint seam. "0" is drawn as the scorebook's dot.
struct BallToken: View {
    let label: String
    var size: CGFloat = 28
    /// On pavilion: runs and dots become light glass so they don't vanish into the teal.
    var onDark = false

    var body: some View {
        let base = Self.style(for: label)
        let plain = base.fill == Theme.primary || label == "0" || label == "•"
        let style = onDark && plain ? (fill: Color.white.opacity(0.16), text: Color.white) : base
        ZStack {
            Circle().fill(style.fill)
            BallSeam()
                .stroke(style.text.opacity(0.25), style: StrokeStyle(lineWidth: max(0.8, size / 32), dash: [size / 14, size / 18]))
                .padding(size * 0.06)
            Text(Self.display(label))
                .font(.system(size: size * 0.44, weight: .heavy).width(.compressed))
                .foregroundStyle(style.text)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .padding(.horizontal, size * 0.08)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(label))
    }

    static func display(_ label: String) -> String {
        label == "0" ? "•" : label.uppercased() == "WD" || label.uppercased() == "NB" ? label.lowercased() : label.uppercased()
    }

    static func style(for label: String) -> (fill: Color, text: Color) {
        let value = label.uppercased()
        switch value {
        case "W": return (Theme.leather, .white)
        case "6": return (Theme.gold, .white)
        case "4": return (Theme.turf, .white)
        // old: case "0", "•": return (Theme.hex(0xDDE9E6), Theme.ink)
        case "0", "•": return (Theme.hex(0xE4E8EE), Theme.ink)
        default:
            if value == "WD" || value == "NB" || value.hasSuffix("B") { return (Theme.violet, .white) }
            return (Theme.primary, .white)
        }
    }

    static func spoken(_ label: String) -> String {
        switch label.uppercased() {
        case "W": "wicket"
        case "6": "six"
        case "4": "four"
        case "0", "•": "dot ball"
        case "WD": "wide"
        case "NB": "no ball"
        case "LB": "leg bye"
        case "B": "bye"
        case "1": "1 run"
        default: label.hasSuffix("b") ? "\(label.dropLast()) byes" : "\(label) runs"
        }
    }

    /// The seam: two curved rows of stitching across the ball.
    struct BallSeam: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            for offset in [-0.07, 0.07] {
                let x = rect.minX + rect.width * (0.3 + offset)
                path.move(to: CGPoint(x: x, y: rect.minY + rect.height * 0.08))
                path.addQuadCurve(to: CGPoint(x: x, y: rect.maxY - rect.height * 0.08),
                                  control: CGPoint(x: rect.minX + rect.width * (0.72 + offset), y: rect.midY))
            }
            return path
        }
    }
}

// MARK: - Surfaces

extension View {
    /// A soft drop shadow cast by a plain `shape` behind the view instead of by everything inside it. Under an opaque
    /// card it looks the same, but the blur is worked out for one static shape, so live score updates, the LIVE pulse
    /// and scrolling don't make the system re-blur the card's contents every frame.
    func castShadow<S: Shape>(_ shape: S, fill: Color = Theme.surface, color: Color, radius: CGFloat, y: CGFloat = 0) -> some View {
        background {
            shape.fill(fill).shadow(color: color, radius: radius, y: y)
        }
    }
}

/// Floodlit pavilion: deep teal, two floodlight glows, faint mowing stripes.
struct FloodlitBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.pavilionRaised, Theme.pavilion], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [.white.opacity(0.16), .clear], center: .topLeading, startRadius: 0, endRadius: 240)
            RadialGradient(colors: [.white.opacity(0.10), .clear], center: .topTrailing, startRadius: 0, endRadius: 200)
            MowingStripes(count: 10, vertical: true).fill(.white.opacity(0.022))
        }
        .accessibilityHidden(true)
    }
}

/// Mowing stripes: every other one of `count` equal bands, top to bottom (or left to right when `vertical`).
/// One shape, so a page background is a single drawing rather than a stack of views.
struct MowingStripes: Shape {
    let count: Int
    var vertical = false

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard count > 0 else { return path }
        let band = (vertical ? rect.width : rect.height) / CGFloat(count)
        for index in stride(from: 0, to: count, by: 2) {
            let offset = CGFloat(index) * band
            path.addRect(vertical
                         ? CGRect(x: rect.minX + offset, y: rect.minY, width: band, height: rect.height)
                         : CGRect(x: rect.minX, y: rect.minY + offset, width: rect.width, height: band))
        }
        return path
    }
}

/// Rows on one ruled surface, separated by hairlines (one board per group, not a card per row).
struct BoardList<Item: Identifiable, Row: View>: View {
    let items: [Item]
    var cornerRadius: CGFloat = 20
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Rectangle()
                        .fill(Theme.hairline)
                        .frame(height: 1)
                        .padding(.leading, 16)
                }
                row(item)
            }
        }
        .castShadow(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                    color: Theme.primary.opacity(0.05), radius: 10, y: 3)
        .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).stroke(Theme.stroke))
    }
}

// MARK: - Tabs

/// Sliding pill tabs (match centre).
struct PillTabs<Item: Hashable & Identifiable>: View {
    let items: [Item]
    @Binding var selection: Item
    let title: (Item) -> String
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let isOn = item == selection
                Button {
                    withAnimation(.snappy(duration: 0.28)) { selection = item }
                } label: {
                    Text(title(item))
                        .font(.subheadline.weight(isOn ? .bold : .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(isOn ? Color.white : Theme.ink.opacity(0.72))
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background {
                            if isOn {
                                Capsule()
                                    .fill(Theme.primary)
                                    .matchedGeometryEffect(id: "pill", in: namespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(4)
        .background(Theme.surface, in: Capsule())
        .overlay(Capsule().stroke(Theme.stroke))
    }
}

/// Underline tabs with counts (Matches).
struct UnderlineTabs<Item: Hashable & Identifiable>: View {
    let items: [Item]
    @Binding var selection: Item
    let title: (Item) -> String
    let count: (Item) -> Int
    @Namespace private var namespace

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 22) {
                ForEach(items) { item in
                    let isOn = item == selection
                    let number = count(item)
                    Button {
                        withAnimation(.snappy(duration: 0.28)) { selection = item }
                    } label: {
                        VStack(spacing: 7) {
                            HStack(spacing: 5) {
                                Text(title(item))
                                    .font(.headline.weight(isOn ? .heavy : .semibold))
                                    .foregroundStyle(isOn ? Theme.ink : Theme.secondaryText)
                                if number > 0 {
                                    Text("\(number)")
                                        .font(.caption2.weight(.heavy).monospacedDigit())
                                        .foregroundStyle(isOn ? Color.white : Theme.ink.opacity(0.7))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(isOn ? Theme.leather : Theme.quiet, in: Capsule())
                                }
                            }
                            ZStack {
                                if isOn {
                                    Capsule()
                                        .fill(Theme.leather)
                                        .matchedGeometryEffect(id: "underline", in: namespace)
                                }
                            }
                            .frame(height: 3)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(number > 0 ? "\(title(item)), \(number)" : title(item))
                    .accessibilityAddTraits(isOn ? [.isSelected, .isButton] : .isButton)
                }
            }
            .padding(.horizontal, 20)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.hairline).frame(height: 1).offset(y: -0.5)
        }
    }
}

// MARK: - Chase meter

/// The chase at a glance: runs made against the target, balls used against the balls available.
struct ChaseMeter: View {
    let runs: Int
    let target: Int
    let ballsUsed: Int
    let ballsTotal: Int?
    var runsTint: Color = Theme.primary
    var onDark = false

    var body: some View {
        VStack(spacing: 8) {
            bar("Runs", value: "\(runs) of \(target)", fraction: Double(runs) / Double(max(target, 1)), tint: runsTint)
            if let ballsTotal, ballsTotal > 0 {
                bar("Balls", value: "\(ballsUsed) of \(ballsTotal)", fraction: Double(ballsUsed) / Double(ballsTotal),
                    tint: onDark ? Theme.goldLeaf : Theme.gold)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func bar(_ label: String, value: String, fraction: Double, tint: Color) -> some View {
        HStack(spacing: 10) {
            Text(label.uppercased())
                .font(Typeface.eyebrow(.caption2))
                .kerning(0.6)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(onDark ? Theme.onPavilionSecondary : Theme.secondaryText)
                .frame(width: 56, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(onDark ? Color.white.opacity(0.14) : Theme.quiet)
                    Capsule()
                        .fill(tint)
                        .frame(width: proxy.size.width * min(max(fraction, 0), 1))
                }
            }
            .frame(height: 6)
            Text(value)
                .font(Typeface.score(.caption, weight: .bold))
                .foregroundStyle(onDark ? Color.white : Theme.ink)
                .frame(minWidth: 64, alignment: .trailing)
        }
    }
}

// MARK: - Team colours for any side

extension TeamKit {
    private static let nationKits: Set<String> = ["IN", "PK", "AU", "EN", "ZA", "NZ", "LK", "BD", "AF", "WI", "ZW", "IE",
                                                   "SC", "NL", "NP", "AE", "US", "OM", "NA", "CA"]

    /// Club colours for franchise and domestic sides (no kit of their own): picked from the team's name, so a side
    /// keeps its colour across launches.
    private static let clubPalette: [(UInt32, UInt32)] = [
        (0x7A1F5C, 0xF2A7CF), (0x1F4E8C, 0x8EC5FF), (0xB4461B, 0xFFC48C), (0x2E6B30, 0xB8E07A),
        (0x4B2A84, 0xC9B3FF), (0x0F6E73, 0x7FE0D6), (0x8C1C24, 0xF5A3A8), (0x6B5310, 0xE8D27A),
    ]

    static func colors(for team: LiveTeam) -> (shirt: Color, trim: Color) {
        if let code = nationCode(team), nationKits.contains(code) {
            return colors(code)
        }
        let pick = clubPalette[stableIndex(team.name, count: clubPalette.count)]
        return (Theme.hex(pick.0), Theme.hex(pick.1))
    }

    /// The nation code behind a feed team ("GB" → England, West Indies and Scotland by name).
    static func nationCode(_ team: LiveTeam) -> String? {
        let name = team.name.lowercased()
        if name.hasPrefix("west indies") { return "WI" }
        if name.hasPrefix("england") { return "EN" }
        if name.hasPrefix("scotland") { return "SC" }
        guard let code = team.code?.uppercased(), code.count == 2 else { return nil }
        return code == "GB" ? "EN" : code
    }

    /// djb2 over the lowercased name (Swift's `hashValue` changes every launch).
    static func stableIndex(_ text: String, count: Int) -> Int {
        var hash: UInt64 = 5381
        for byte in text.lowercased().utf8 {
            hash = (hash &* 33) &+ UInt64(byte)
        }
        return Int(hash % UInt64(max(count, 1)))
    }
}

extension SeriesKind {
    /// Pennant colour per kind of series.
    var tint: Color {
        switch self {
        case .icc: Theme.gold
        case .multiNation: Theme.sky
        case .bilateral: Theme.primary
        case .league: Theme.violet
        case .domestic: Theme.turf
        case .other: Theme.tertiary
        }
    }
}
