import SwiftUI

/// Match centre: a versus banner, then sliding Info · Live · Scorecard · Commentary tabs (pinned while scrolling).
/// The score stays in the navigation bar once the banner scrolls away.
struct MatchDetailView: View {
    @State private var viewModel: MatchDetailViewModel

    init(viewModel: MatchDetailViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        @Bindable var viewModel = viewModel

        Group {
            if let match = viewModel.match {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                        VersusBanner(match: match)
                            .padding(.horizontal, 16)
                            .padding(.top, 4)

                        Section {
                            Group {
                                switch viewModel.section {
                                case .info: MatchInfoSection(match: match)
                                case .live: LiveSection(viewModel: viewModel, match: match)
                                case .scorecard: ScorecardSection(match: match, scorecards: viewModel.scorecards)
                                case .commentary: CommentarySection(viewModel: viewModel)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 6)
                            .padding(.bottom, 28)
                        } header: {
                            PillTabs(items: MatchDetailViewModel.Section.allCases, selection: $viewModel.section, title: \.rawValue)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(Theme.pitch.opacity(0.97))
                        }
                    }
                }
            } else if viewModel.hasEnded {
                ContentUnavailableView("Match unavailable", systemImage: "sportscourt",
                                       description: Text("This match is no longer in the live feed."))
            } else if let error = viewModel.state.errorMessage {
                ContentUnavailableView("Can't load the match", systemImage: "wifi.exclamationmark", description: Text(error))
            } else {
                ProgressView().tint(Theme.primary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(PitchBackground())
        .navigationTitle(viewModel.match.map { "\($0.home.short) v \($0.away.short)" } ?? "Match")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if let match = viewModel.match {
                    CompactScoreTitle(match: match)
                }
            }
        }
        .task { await viewModel.observe() }
    }
}

// MARK: - Header

/// "IND 143/4 · PAK 175/6" in the navigation bar.
private struct CompactScoreTitle: View {
    let match: LiveMatch

    var body: some View {
        HStack(spacing: 8) {
            side(.home)
            Text("·").foregroundStyle(Theme.secondaryText)
            side(.away)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(match.spokenSummary)
        .accessibilityAddTraits(.isHeader)
    }

    private func side(_ side: TeamSide) -> some View {
        HStack(spacing: 4) {
            Text(match.team(side).short)
                .font(.subheadline.weight(match.battingSide == side ? .heavy : .semibold))
            if let score = match.scoreLine(for: side) {
                Text(score)
                    .font(Typeface.score(.headline))
                    .contentTransition(.numericText())
            }
        }
    }
}

/// Pavilion banner with each side's kit colour swept in from its edge, big scores either side.
private struct VersusBanner: View {
    let match: LiveMatch
    @ScaledMetric(relativeTo: .largeTitle) private var scoreSize: CGFloat = 40

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                StatusBadge(status: match.status, onDark: true)
                Text(match.metaLine)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.onPavilionSecondary)
                    .lineLimit(1)
            }

            HStack(alignment: .top, spacing: 6) {
                teamColumn(.home)
                Text("v")
                    .font(Typeface.story(.title3).italic())
                    .foregroundStyle(Theme.onPavilionSecondary)
                    .padding(.top, 34)
                teamColumn(.away)
            }

            if match.status == .upcoming, let start = match.startTime {
                Label(start.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()), systemImage: "calendar")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.goldLeaf)
            } else if !match.statusText.isEmpty {
                Text(match.statusText)
                    .font(Typeface.story(.callout, weight: .semibold))
                    .foregroundStyle(Theme.goldLeaf)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if match.status == .live, let innings = match.currentInnings, let target = innings.target {
                ChaseMeter(runs: innings.runs, target: target, ballsUsed: innings.balls,
                           ballsTotal: match.oversLimit.map { $0 * 6 }, runsTint: .white, onDark: true)
            }
        }
        .padding(.horizontal, 34)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                FloodlitBackground()
                EdgeSweep(leading: true)
                    .fill(LinearGradient(colors: [match.homeKit.shirt, match.homeKit.trim], startPoint: .top, endPoint: .bottom))
                EdgeSweep(leading: false)
                    .fill(LinearGradient(colors: [match.awayKit.shirt, match.awayKit.trim], startPoint: .top, endPoint: .bottom))
            }
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .castShadow(RoundedRectangle(cornerRadius: 28, style: .continuous), fill: Theme.pavilion,
                    color: Theme.pavilion.opacity(0.25), radius: 16, y: 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(match.spokenSummary)
    }

    private func teamColumn(_ side: TeamSide) -> some View {
        let team = match.team(side)
        let score = match.scoreLine(for: side)
        let batting = match.battingSide == side
        let alignment: HorizontalAlignment = side == .home ? .leading : .trailing
        return VStack(alignment: alignment, spacing: 3) {
            HStack(spacing: 6) {
                Text(team.flag).font(.title3)
                Text(team.short)
                    .font(Typeface.eyebrow(.headline))
                    .foregroundStyle(.white)
            }
            Text(team.name)
                .font(.caption)
                .foregroundStyle(Theme.onPavilionSecondary)
                .lineLimit(1)
            Text(score ?? (match.status == .upcoming ? "–" : "Yet to bat"))
                .font(score == nil ? .subheadline.weight(.semibold) : Typeface.scoreboard(size: scoreSize))
                .foregroundStyle(score == nil ? Theme.onPavilionSecondary : .white)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
                .animation(.snappy, value: score)
            if let overs = match.oversLine(for: side) {
                Text(overs)
                    .font(Typeface.score(.caption, weight: .semibold))
                    .foregroundStyle(Theme.onPavilionSecondary)
            }
            if batting {
                Text("BATTING")
                    .font(Typeface.eyebrow(.caption2))
                    .kerning(1)
                    .foregroundStyle(Theme.goldLeaf)
            }
        }
        .frame(maxWidth: .infinity, alignment: side == .home ? .leading : .trailing)
    }

    /// A slanted band of kit colour along one edge.
    private struct EdgeSweep: Shape {
        let leading: Bool

        func path(in rect: CGRect) -> Path {
            let top: CGFloat = 26
            let bottom: CGFloat = 10
            var path = Path()
            if leading {
                path.move(to: CGPoint(x: rect.minX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.minX + top, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.minX + bottom, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            } else {
                path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX - bottom, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            }
            path.closeSubpath()
            return path
        }
    }
}

// MARK: - Live

private struct LiveSection: View {
    let viewModel: MatchDetailViewModel
    let match: LiveMatch
    @Environment(AppCoordinator.self) private var coordinator
    @AppStorage("play.difficulty") private var difficultyRaw = GameDifficulty.pro.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if match.status.isInPlay {
                if let current = match.current, !current.batters.isEmpty {
                    AtTheCrease(current: current, kit: match.kit(match.battingSide ?? .home))
                }
                if let bowler = match.current?.bowler {
                    BowlerSpell(bowler: bowler)
                }
                RateFigures(match: match)
                if let recent = match.current?.recent, !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow("Recent balls", color: Theme.secondaryText)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Array(recent.enumerated()), id: \.offset) { _, ball in
                                    BallToken(label: ball, size: 32)
                                }
                            }
                        }
                    }
                }
            } else {
                Text(match.status == .upcoming
                     ? "The match hasn't started yet. Live scores, Cricket IQ and commentary begin with the first ball."
                     : "This match is over. The Scorecard and Commentary tabs have the full story.")
                    .font(Typeface.story(.body))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if viewModel.canPredict {
                CricketIQPanel(viewModel: viewModel)
            } else if match.status.isInPlay, !viewModel.hasBallByBall {
                Label("Scores refresh every minute. Ball-by-ball commentary and Cricket IQ are on matches our scorers cover.",
                      systemImage: "clock.arrow.circlepath")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }

            if let setup = ChaseSetup.live(match, difficulty: GameDifficulty(rawValue: difficultyRaw) ?? .pro) {
                ChaseStrip(setup: setup) { coordinator.startGame(setup) }
            }

            if !viewModel.commentary.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle("Latest", actionTitle: "All commentary") { viewModel.section = .commentary }
                    CommentaryTimeline(entries: Array(viewModel.commentary.prefix(5)), latestID: viewModel.latestEntryID)
                }
            }
        }
    }
}

/// The two batters as tiles; the striker's tile wears the batting side's colour.
private struct AtTheCrease: View {
    let current: LiveCurrent
    let kit: (shirt: Color, trim: Color)
    @ScaledMetric(relativeTo: .title) private var runsSize: CGFloat = 34

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("At the crease")
            HStack(alignment: .top, spacing: 10) {
                ForEach(current.batters.prefix(2)) { batter in
                    tile(batter)
                }
            }
            if let partnership = current.partnership {
                HStack(spacing: 8) {
                    Eyebrow("Partnership", color: Theme.secondaryText, style: .caption2)
                    Rectangle().fill(Theme.hairline).frame(height: 1)
                    Text("\(partnership.runs)")
                        .font(Typeface.score(.headline))
                    Text("off \(partnership.balls)")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Partnership \(partnership.runs) off \(partnership.balls) balls")
            }
        }
    }

    private func tile(_ batter: LiveBatter) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 5) {
                Text(batter.name)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                if batter.onStrike {
                    Image(systemName: "figure.cricket")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.leather)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(batter.runs)")
                    .font(Typeface.scoreboard(size: runsSize))
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.numericText())
                Text("(\(batter.balls))")
                    .font(Typeface.score(.subheadline, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
            }
            Text("4s \(batter.fours) · 6s \(batter.sixes) · SR \(batter.strikeRate)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(14)
        .padding(.top, batter.onStrike ? 3 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .overlay(alignment: .top) {
            if batter.onStrike {
                LinearGradient(colors: [kit.shirt, kit.trim], startPoint: .leading, endPoint: .trailing)
                    .frame(height: 4)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(batter.onStrike ? kit.shirt.opacity(0.45) : Theme.stroke))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(batter.name), \(batter.runs) off \(batter.balls) balls, \(batter.fours) fours, \(batter.sixes) sixes\(batter.onStrike ? ", on strike" : "")")
    }
}

/// The bowler's spell in the scorebook's shorthand: overs–maidens–runs–wickets.
private struct BowlerSpell: View {
    let bowler: LiveBowler

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Theme.leather)
                BallToken.BallSeam()
                    .stroke(.white.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [2, 1.6]))
                    .padding(2)
            }
            .frame(width: 26, height: 26)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Eyebrow("Bowling", color: Theme.secondaryText, style: .caption2)
                Text(bowler.name)
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text("\(bowler.oversText)–\(bowler.maidens)–\(bowler.runs)–\(bowler.wickets)")
                    .font(Typeface.score(.title3))
                    .foregroundStyle(Theme.ink)
                Text("Econ \(bowler.economy)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Theme.leather.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(bowler.name) bowling, \(bowler.oversText) overs, \(bowler.maidens) maidens, \(bowler.runs) runs, \(bowler.wickets) wickets")
    }
}

/// Current and required rates as scoreboard figures, with a comparison bar when chasing.
private struct RateFigures: View {
    let match: LiveMatch

    var body: some View {
        let crr = match.currentInnings?.runRate
        let rrr = match.requiredRunRate
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                if let crr { figure("Run rate", String(format: "%.2f", crr)) }
                if let rrr { divider; figure("Required", String(format: "%.2f", rrr), tint: rrr > (crr ?? 0) ? Theme.leather : Theme.turf) }
                if let target = match.target { divider; figure("Target", "\(target)") }
                if let needed = match.runsNeeded, let balls = match.ballsRemaining, match.status == .live {
                    divider; figure("Need", "\(needed)/\(balls)")
                }
            }
            if let crr, let rrr {
                let top = max(crr, rrr, 1)
                VStack(spacing: 6) {
                    bar("Scoring", crr / top, Theme.primary)
                    bar("Needed", rrr / top, rrr > crr ? Theme.leather : Theme.turf)
                }
                .accessibilityHidden(true)
            }
        }
    }

    private var divider: some View {
        Rectangle().fill(Theme.hairline).frame(width: 1, height: 34).padding(.horizontal, 12)
    }

    private func figure(_ label: String, _ value: String, tint: Color = Theme.ink) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Eyebrow(label, color: Theme.secondaryText, style: .caption2)
            Text(value)
                .font(Typeface.score(.title2))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
    }

    private func bar(_ label: String, _ fraction: Double, _ tint: Color) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 52, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.quiet)
                    Capsule().fill(tint).frame(width: proxy.size.width * min(max(fraction, 0), 1))
                }
            }
            .frame(height: 6)
        }
    }
}

/// Cricket IQ: read the next ball, with ball-shaped options on a sky panel. Settles when the next legal delivery
/// arrives. A test of cricket sense, not a wager: no odds, no payouts, every right read counts the same (PLAN.md §P.14).
struct CricketIQPanel: View {
    let viewModel: MatchDetailViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Eyebrow("Cricket IQ", color: .white.opacity(0.85), style: .caption2)
                    Text("Read the next ball")
                        .font(Typeface.title(.title3))
                        .foregroundStyle(.white)
                }
                Spacer(minLength: 8)
                if let stats = viewModel.predictions?.stats, stats.made > 0 {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("\(stats.accuracy)%")
                            .font(Typeface.score(.title))
                            .foregroundStyle(Theme.goldLeaf)
                            .contentTransition(.numericText())
                        Text("READ RIGHT")
                            .font(Typeface.eyebrow(.caption2))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(stats.accuracy) percent read right")
                }
            }

            HStack(spacing: 6) {
                ForEach(BallPrediction.allCases) { option in
                    optionButton(option)
                }
            }

            Group {
                if let pending = viewModel.pendingPrediction {
                    Text("Your read: **\(pending.title)**. Watch the bowler…")
                } else if let result = viewModel.lastPrediction {
                    if result.isCorrect {
                        Text("Well read — **\(result.actual.title)**!")
                            .foregroundStyle(Theme.goldLeaf)
                    } else {
                        Text("Not this time — it was **\(result.actual.title)**\(result.ball.map { " (\($0))" } ?? ""). Read the next one.")
                    }
                } else if let stats = viewModel.predictions?.stats, stats.made > 0 {
                    Text("\(stats.correct) of \(stats.made) read right · best run \(stats.bestStreak)")
                } else {
                    Text("Watch the field, the bowler and the batter, then pick what the next ball brings.")
                }
            }
            .font(Typeface.story(.footnote, weight: .medium))
            .foregroundStyle(.white.opacity(0.92))
            .animation(.easeInOut, value: viewModel.lastPrediction)
        }
        .padding(16)
        .background(
            // old: LinearGradient(colors: [Theme.hex(0x2A74CF), Theme.hex(0x123F7A)], startPoint: .topLeading, endPoint: .bottomTrailing),
            LinearGradient(colors: [Theme.accentBlueGrey, Theme.primary], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
    }

    private func optionButton(_ option: BallPrediction) -> some View {
        let selected = viewModel.pendingPrediction == option
        return Button {
            viewModel.predict(option)
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    Circle().fill(selected ? Theme.goldLeaf : Color.white.opacity(0.16))
                    BallToken.BallSeam()
                        .stroke((selected ? Theme.ink : Color.white).opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [3, 2.4]))
                        .padding(3)
                    Text(symbol(option))
                        .font(.system(size: 17, weight: .heavy).width(.compressed))
                        .foregroundStyle(selected ? Theme.ink : .white)
                }
                .frame(width: 48, height: 48)
                .overlay(Circle().stroke(.white.opacity(selected ? 0 : 0.3), lineWidth: 1))
                Text(option.title)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(option.title)
        .accessibilityHint("Your read for the next ball")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func symbol(_ option: BallPrediction) -> String {
        switch option {
        case .dot: "•"
        case .runs: "1-3"
        case .four: "4"
        case .six: "6"
        case .wicket: "W"
        }
    }
}

/// "Can you win it from here?": the live equation as a game, in the live-chase colour.
private struct ChaseStrip: View {
    let setup: ChaseSetup
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                AvatarBadge(code: setup.team.code, size: 50)
                VStack(alignment: .leading, spacing: 2) {
                    Eyebrow("Your turn", color: Theme.goldLeaf, style: .caption2)
                    Text("Can you win it from here?")
                        .font(.headline)
                        .foregroundStyle(.white)
                    if let note = setup.note {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(Theme.goldLeaf)
            }
            .padding(14)
            .background(
                // old: LinearGradient(colors: [Theme.hex(0xC0442F), Theme.hex(0x7E2216)], startPoint: .leading, endPoint: .trailing),
                LinearGradient(colors: [Theme.active, Theme.hex(0xA22B2F)], startPoint: .leading, endPoint: .trailing),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("Play this chase. \(setup.note ?? "")")
    }
}

// MARK: - Commentary

private struct CommentarySection: View {
    let viewModel: MatchDetailViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                ForEach(MatchDetailViewModel.CommentaryFilter.allCases) { filter in
                    let isOn = viewModel.commentaryFilter == filter
                    Button {
                        withAnimation(.snappy) { viewModel.commentaryFilter = filter }
                    } label: {
                        Text(filter.rawValue)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isOn ? Color.white : Theme.ink)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(isOn ? Theme.ink : Theme.surface, in: Capsule())
                            .overlay(Capsule().stroke(isOn ? Color.clear : Theme.stroke))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }

            let entries = viewModel.filteredCommentary
            if entries.isEmpty {
                Text(!viewModel.hasBallByBall
                     ? "Ball-by-ball commentary isn't available for this match. Follow the score on Live and the full card on Scorecard."
                     : viewModel.commentary.isEmpty
                     ? "Commentary appears here once play starts."
                     : "Nothing here yet.")
                    .font(Typeface.story(.body))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            } else {
                CommentaryTimeline(entries: entries, latestID: viewModel.latestEntryID,
                                   marksOvers: viewModel.commentaryFilter == .all)
            }
        }
    }
}

/// Newest first, with a stitched "End of over" marker wherever the over changes.
struct CommentaryTimeline: View {
    let entries: [CommentaryEntry]
    let latestID: String?
    var marksOvers = true

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                if marksOvers, index > 0, let over = Self.endedOver(newer: entries[index - 1], older: entry) {
                    HStack(spacing: 10) {
                        SeamDivider()
                        Text("END OF OVER \(over)")
                            .font(Typeface.eyebrow(.caption2))
                            .kerning(1)
                            .foregroundStyle(Theme.leather)
                            .fixedSize()
                        SeamDivider()
                    }
                    .padding(.vertical, 8)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("End of over \(over)")
                }
                CommentaryEntryRow(entry: entry, isLatest: entry.id == latestID)
            }
        }
    }

    /// The over (1-based) that finished between two entries, from ball numbers like "17.6" → "18.1".
    static func endedOver(newer: CommentaryEntry, older: CommentaryEntry) -> Int? {
        guard let newerOver = overIndex(newer.ball), let olderOver = overIndex(older.ball), newerOver != olderOver else { return nil }
        return olderOver + 1
    }

    private static func overIndex(_ ball: String?) -> Int? {
        guard let ball, let whole = ball.split(separator: ".").first else { return nil }
        return Int(whole)
    }
}

private struct CommentaryEntryRow: View {
    let entry: CommentaryEntry
    let isLatest: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 4) {
                if let marker {
                    BallToken(label: marker, size: 32)
                } else {
                    Image(systemName: "text.bubble.fill")
                        .font(.body)
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 32, height: 32)
                }
                if let ball = entry.ball {
                    Text(ball)
                        .font(Typeface.score(.caption, weight: .semibold))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .frame(width: 40)

            Text(entry.text)
                .font(Typeface.story(.subheadline, weight: isHighlight ? .semibold : .regular))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
        }
        .padding(.vertical, 10)
        .padding(.leading, isHighlight ? 12 : 4)
        .padding(.trailing, 12)
        .background {
            if isHighlight {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(tint.opacity(0.08))
            } else if isLatest {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface.opacity(0.75))
            }
        }
        .overlay(alignment: .leading) {
            if isHighlight {
                Capsule().fill(tint).frame(width: 3).padding(.vertical, 12)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([entry.ball.map { "Ball \($0)" }, marker.map(BallToken.spoken), entry.text].compactMap { $0 }.joined(separator: ". "))
    }

    private var isHighlight: Bool { entry.kind == .wicket || entry.kind == .six || entry.kind == .four }

    private var tint: Color {
        switch entry.kind {
        case .wicket: Theme.leather
        case .six: Theme.gold
        default: Theme.turf
        }
    }

    private var marker: String? {
        switch entry.kind {
        case .info: nil
        case .wicket: "W"
        case .six: "6"
        case .four: "4"
        case .wide: "wd"
        case .noball: "nb"
        case .bye: entry.runs.map { "\($0)b" } ?? "b"
        case .dot: "0"
        case .run: entry.runs.map(String.init) ?? "1"
        }
    }
}

// MARK: - Info

private struct MatchInfoSection: View {
    let match: LiveMatch

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .center, spacing: 8) {
                teamFace(match.home)
                Text("v")
                    .font(Typeface.story(.title2).italic())
                    .foregroundStyle(Theme.secondaryText)
                teamFace(match.away)
            }
            .padding(.top, 4)

            VStack(spacing: 0) {
                let rows = notes
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 {
                        Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 48)
                    }
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: row.symbol)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.primary)
                            .frame(width: 34, height: 34)
                            .background(Theme.primaryContainer, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Eyebrow(row.label, color: Theme.secondaryText, style: .caption2)
                            Text(row.value)
                                .font(Typeface.story(.body))
                                .foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 11)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var notes: [(symbol: String, label: String, value: String)] {
        var rows: [(String, String, String)] = []
        if let series = match.series { rows.append(("trophy.fill", "Series", series)) }
        if !match.format.isEmpty {
            rows.append(("sportscourt.fill", "Format", match.oversLimit.map { "\(match.format) · \($0) overs a side" } ?? match.format))
        }
        if let start = match.startTime {
            rows.append(("calendar", "Starts", start.formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute())))
        }
        if let venue = match.venue { rows.append(("mappin.and.ellipse", "Venue", venue)) }
        if let toss = match.toss { rows.append(("circle.lefthalf.filled", "Toss", toss)) }
        if !match.statusText.isEmpty { rows.append(("text.quote", "Status", match.statusText)) }
        return rows.map { (symbol: $0.0, label: $0.1, value: $0.2) }
    }

    private func teamFace(_ team: LiveTeam) -> some View {
        VStack(spacing: 8) {
            if let code = TeamKit.nationCode(team), PlayerAvatar.image(code: code, style: .head) != nil {
                AvatarBadge(code: code, size: 72)
            } else {
                Text(team.flag)
                    .font(.system(size: 44))
                    .frame(width: 72, height: 72)
                    .background(Circle().fill(TeamKit.colors(for: team).shirt.opacity(0.14)))
                    .overlay(Circle().stroke(TeamKit.colors(for: team).shirt, lineWidth: 3))
            }
            Text(team.name)
                .font(.subheadline.weight(.bold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
