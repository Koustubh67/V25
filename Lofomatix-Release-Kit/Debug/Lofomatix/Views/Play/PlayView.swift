import SwiftUI

/// The Play tab: a sunlit pitch with your player and theirs, team carousels, pace, then the formats as match
/// tickets and your records on the honours board.
struct PlayView: View {
    @Environment(AppContainer.self) private var container
    @Environment(AppCoordinator.self) private var coordinator
    @AppStorage("play.team") private var teamCode = CricketNation.india.code
    @AppStorage("play.opponent") private var opponentCode = CricketNation.pakistan.code
    @AppStorage("play.difficulty") private var difficultyRaw = GameDifficulty.pro.rawValue
    @Environment(LiveMatchesViewModel.self) private var live

    private var team: CricketNation { CricketNation.named(teamCode) ?? .india }
    private var opponent: CricketNation {
        let picked = CricketNation.named(opponentCode) ?? team.rival
        return picked == team ? team.rival : picked
    }
    private var difficulty: GameDifficulty { GameDifficulty(rawValue: difficultyRaw) ?? .pro }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    ScreenHeader(eyebrow: "Match day", title: "Play")

                    VStack(alignment: .leading, spacing: 16) {
                        PitchStage(team: team, opponent: opponent)
                        TeamCarousel(title: "Your side", selection: $teamCode, excluding: nil) { container.haptics.selection() }
                        TeamCarousel(title: "Opposition", selection: $opponentCode, excluding: team) { container.haptics.selection() }
                        PaceControl(selection: $difficultyRaw) { container.haptics.selection() }
                        Button {
                            coordinator.startGame(.superOver(team: team, opponent: opponent, difficulty: difficulty))
                        } label: {
                            Label("Play a Super Over", systemImage: "figure.cricket")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    }
                    .padding(.horizontal, 20)

                    liveChases

                    VStack(alignment: .leading, spacing: 12) {
                        SectionTitle("Formats")
                        Text("Toss, then both sides bat and bowl. Bowl them out cheap, then chase it down.")
                            .font(Typeface.story(.subheadline))
                            .foregroundStyle(Theme.secondaryText)
                        ForEach(formats, id: \.kind) { setup in
                            MatchTicket(
                                stubValue: "\(setup.balls / 6)",
                                stubLabel: setup.balls == 6 ? "Over" : "Overs",
                                tint: tint(setup.kind),
                                title: setup.title,
                                detail: "\(setup.formatLine) · you bat and bowl"
                            ) { coordinator.startGame(setup.replay()) }
                        }
                    }
                    .padding(.horizontal, 20)

                    HonoursBoardRecords(records: container.records.records, predictions: container.predictions.stats)
                        .padding(.horizontal, 20)
                }
                .padding(.bottom, 28)
            }
            .background(PitchBackground())
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var formats: [GameSetup] {
        [.superOver(team: team, opponent: opponent, difficulty: difficulty),
         .twoOvers(team: team, opponent: opponent, difficulty: difficulty),
         .deathOvers(team: team, opponent: opponent, difficulty: difficulty)]
    }

    private func tint(_ kind: ChaseKind) -> Color {
        switch kind {
        case .superOver: Theme.gold
        case .twoOvers: Theme.primary
        case .deathOvers: Theme.violet
        case .live: Theme.leather
        }
    }

    @ViewBuilder
    private var liveChases: some View {
        let chases = live.inPlay.compactMap { match in
            ChaseSetup.live(match, difficulty: difficulty).map { (match, $0) }
        }
        if !chases.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("Live chases")
                ForEach(chases, id: \.0.id) { match, setup in
                    MatchTicket(
                        stubValue: "\(setup.chaseTarget ?? 0)",
                        stubLabel: "To win",
                        tint: Theme.leather,
                        title: "\(setup.team.flag) \(match.title)",
                        detail: "\(setup.note ?? "") · \(setup.wickets) wickets in hand",
                        isLive: true
                    ) { coordinator.startGame(setup) }
                }
            }
            .padding(.horizontal, 20)
        }
    }
}

// MARK: - Stage

/// A sunlit pitch: turf stripes, the strip with its creases, your player and theirs facing up.
struct PitchStage: View {
    let team: CricketNation
    let opponent: CricketNation
    var height: CGFloat = 290

    var body: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(colors: [Theme.hex(0x4BAE74), Theme.hex(0x1E7B4A)], startPoint: .top, endPoint: .bottom)
            HStack(spacing: 0) {
                ForEach(0..<9, id: \.self) { index in
                    Rectangle().fill(.white.opacity(index.isMultiple(of: 2) ? 0.07 : 0))
                }
            }
            RadialGradient(colors: [.white.opacity(0.4), .clear], center: .top, startRadius: 0, endRadius: 280)
            StripShape()
                .fill(LinearGradient(colors: [Theme.hex(0xE4D3A2), Theme.hex(0xC9AE70)], startPoint: .top, endPoint: .bottom))
            CreaseLines()
                .stroke(.white.opacity(0.9), lineWidth: 2)

            HStack(alignment: .bottom, spacing: 0) {
                player(team, scale: 1)
                Text("VS")
                    .font(Typeface.title(.headline))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(Theme.leather))
                    .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 2))
                    .padding(.bottom, 92)
                player(opponent, scale: 0.86)
            }
            .padding(.horizontal, 8)
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .castShadow(RoundedRectangle(cornerRadius: 28, style: .continuous), fill: Theme.turf,
                    color: Theme.turf.opacity(0.25), radius: 16, y: 8)
        .animation(.spring(duration: 0.35), value: team.code)
        .animation(.spring(duration: 0.35), value: opponent.code)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(team.name) against \(opponent.name)")
    }

    private func player(_ nation: CricketNation, scale: CGFloat) -> some View {
        VStack(spacing: 4) {
            PlayerAvatar(code: nation.code, style: .full)
                .frame(height: (height - 40) * scale)
                .shadow(color: .black.opacity(0.25), radius: 6, y: 4)
                .id(nation.code)
                .transition(.scale(scale: 0.92).combined(with: .opacity))
            Text(nation.name.uppercased())
                .font(Typeface.eyebrow(.caption2))
                .kerning(1)
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.black.opacity(0.28), in: Capsule())
                .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity)
    }

    /// The pitch strip in perspective.
    private struct StripShape: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            let top = rect.minY + rect.height * 0.32
            path.move(to: CGPoint(x: rect.midX - rect.width * 0.08, y: top))
            path.addLine(to: CGPoint(x: rect.midX + rect.width * 0.08, y: top))
            path.addLine(to: CGPoint(x: rect.midX + rect.width * 0.2, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.midX - rect.width * 0.2, y: rect.maxY))
            path.closeSubpath()
            return path
        }
    }

    /// Popping creases at each end of the strip.
    private struct CreaseLines: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            let far = rect.minY + rect.height * 0.38
            path.move(to: CGPoint(x: rect.midX - rect.width * 0.12, y: far))
            path.addLine(to: CGPoint(x: rect.midX + rect.width * 0.12, y: far))
            let near = rect.maxY - rect.height * 0.12
            path.move(to: CGPoint(x: rect.midX - rect.width * 0.27, y: near))
            path.addLine(to: CGPoint(x: rect.midX + rect.width * 0.27, y: near))
            return path
        }
    }
}

// MARK: - Pickers

private struct TeamCarousel: View {
    let title: String
    @Binding var selection: String
    let excluding: CricketNation?
    let onChange: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Eyebrow(title, color: Theme.secondaryText)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(CricketNation.all.filter { $0 != excluding }) { nation in
                        let selected = selection == nation.code
                        Button {
                            withAnimation(.snappy) { selection = nation.code }
                            onChange()
                        } label: {
                            VStack(spacing: 4) {
                                AvatarBadge(code: nation.code, size: selected ? 54 : 44)
                                    .saturation(selected ? 1 : 0.4)
                                Text(nation.short)
                                    .font(.caption.weight(selected ? .heavy : .semibold))
                                    .foregroundStyle(selected ? Theme.ink : Theme.secondaryText)
                            }
                            .frame(width: 62, height: 80, alignment: .bottom)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(nation.name)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
        }
    }
}

/// Easy / Pro / Legend with pace bars.
private struct PaceControl: View {
    @Binding var selection: String
    let onChange: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Eyebrow("Pace", color: Theme.secondaryText)
            HStack(spacing: 8) {
                ForEach(Array(GameDifficulty.allCases.enumerated()), id: \.element) { index, level in
                    let isOn = selection == level.rawValue
                    Button {
                        withAnimation(.snappy) { selection = level.rawValue }
                        onChange()
                    } label: {
                        HStack(spacing: 8) {
                            HStack(alignment: .bottom, spacing: 2) {
                                ForEach(0..<3, id: \.self) { bar in
                                    Capsule()
                                        .fill(bar <= index ? (isOn ? Theme.goldLeaf : Theme.leather) : (isOn ? Color.white.opacity(0.3) : Theme.quiet))
                                        .frame(width: 3, height: 6 + CGFloat(bar) * 4)
                                }
                            }
                            Text(level.title)
                                .font(.subheadline.weight(.bold))
                        }
                        .foregroundStyle(isOn ? Color.white : Theme.ink)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(isOn ? Theme.ink : Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(isOn ? Color.clear : Theme.stroke))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(level.title) pace")
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
    }
}

// MARK: - Tickets

/// A format as a match ticket: the stub carries the big number, the perforation, then the details.
private struct MatchTicket: View {
    let stubValue: String
    let stubLabel: String
    let tint: Color
    let title: String
    let detail: String
    var isLive = false
    let action: () -> Void

    private let stubWidth: CGFloat = 84

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    Text(stubValue)
                        .font(Typeface.scoreboard(size: 40))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(stubLabel.uppercased())
                        .font(Typeface.eyebrow(.caption2))
                        .foregroundStyle(.white.opacity(0.85))
                }
                .padding(.horizontal, 6)
                .frame(width: stubWidth)
                .frame(maxHeight: .infinity)
                .background(tint)

                Perforation()

                VStack(alignment: .leading, spacing: 4) {
                    if isLive {
                        StatusBadge(status: .live)
                    }
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(2)
                }
                .padding(.leading, 12)
                .padding(.vertical, 14)
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.trailing, 16)
            }
            .frame(minHeight: 92)
            .background(Theme.surface)
            .clipShape(TicketShape(stubWidth: stubWidth))
            .castShadow(TicketShape(stubWidth: stubWidth), color: Theme.primary.opacity(0.06), radius: 8, y: 3)
            .overlay(TicketShape(stubWidth: stubWidth).stroke(Theme.stroke))
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(isLive ? "Live. " : "")\(title). \(detail)")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Records

/// The player's records in gold leaf on a wooden honours board.
struct HonoursBoardRecords: View {
    let records: GameRecords
    let predictions: PredictionStats

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 10) {
                StumpsMark().fill(Theme.goldLeaf).frame(width: 11, height: 14)
                Text("HONOURS BOARD")
                    .font(Typeface.eyebrow(.subheadline))
                    .kerning(2.4)
                    .foregroundStyle(Theme.goldLeaf)
                StumpsMark().fill(Theme.goldLeaf).frame(width: 11, height: 14)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Honours board: your records")
            .accessibilityAddTraits(.isHeader)

            gilt

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 16) {
                entry("\(records.played)", "Played")
                entry("\(records.won)", "Won")
                entry("\(records.bestStreak)", "Win streak")
                entry("\(records.highestScore)", "Top score")
                entry("\(records.sixes)", "Sixes")
                entry("\(records.wickets)", "Wickets")
            }

            gilt

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 16) {
                // Cricket IQ (reading the next ball in live matches).
                entry("\(predictions.correct)", "Balls read")
                entry("\(predictions.accuracy)%", "Read right")
                entry("\(predictions.bestStreak)", "Best run")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 22)
        .background {
            ZStack {
                LinearGradient(colors: [Theme.honoursWood, Theme.honoursWoodDark], startPoint: .top, endPoint: .bottom)
                WoodGrain()
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .strokeBorder(Theme.goldLeaf.opacity(0.4), lineWidth: 1)
                .padding(6)
        )
        .castShadow(RoundedRectangle(cornerRadius: 22, style: .continuous), fill: Theme.honoursWoodDark,
                    color: Theme.honoursWoodDark.opacity(0.3), radius: 14, y: 6)
    }

    private var gilt: some View {
        Rectangle()
            .fill(LinearGradient(colors: [.clear, Theme.goldLeaf.opacity(0.6), .clear], startPoint: .leading, endPoint: .trailing))
            .frame(height: 1)
    }

    private func entry(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(Typeface.scoreboard(size: 30))
                .foregroundStyle(Theme.goldLeaf)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label.uppercased())
                .font(Typeface.eyebrow(.caption2))
                .kerning(0.6)
                .foregroundStyle(.white.opacity(0.78))
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value)")
    }

    /// Faint wavy grain lines across the board.
    private struct WoodGrain: View {
        var body: some View {
            Canvas { context, size in
                for line in 0..<14 {
                    let y = CGFloat(line) / 14 * size.height + 4
                    let amplitude = 2 + CGFloat(line % 4)
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: y))
                    var x: CGFloat = 0
                    while x <= size.width {
                        x += 8
                        path.addLine(to: CGPoint(x: x, y: y + sin((x + CGFloat(line) * 37) / 46) * amplitude))
                    }
                    context.stroke(path, with: .color(.white.opacity(line.isMultiple(of: 3) ? 0.05 : 0.03)), lineWidth: 1)
                }
            }
            .accessibilityHidden(true)
        }
    }
}
