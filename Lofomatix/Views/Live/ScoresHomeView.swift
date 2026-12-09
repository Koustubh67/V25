import SwiftUI

/// Home ("Today"): the floodlit board for the top match, the other live matches as a ticker, games, series
/// pennants, the fixture timeline and results. Each match appears once.
struct ScoresHomeView: View {
    @Environment(LiveMatchesViewModel.self) private var live
    @Environment(SeriesFeedViewModel.self) private var seriesFeed
    @Environment(AppContainer.self) private var container
    @Environment(AppCoordinator.self) private var coordinator
    @AppStorage("play.team") private var teamCode = CricketNation.india.code
    @AppStorage("play.opponent") private var opponentCode = CricketNation.pakistan.code
    @AppStorage("play.difficulty") private var difficultyRaw = GameDifficulty.pro.rawValue

    var body: some View {
        @Bindable var coordinator = coordinator

        NavigationStack(path: $coordinator.homePath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    VStack(alignment: .leading, spacing: 12) {
                        ScreenHeader(eyebrow: Date().formatted(.dateTime.weekday(.wide).day().month(.wide)), title: "Today") {
                            MyTeamsBar()
                        }
                        if live.isShowingEverythingAsFallback {
                            FallbackNote()
                                .padding(.horizontal, 20)
                        }
                    }

                    statusBanner

                    if let featured = live.featured {
                        NavigationLink(value: AppCoordinator.LiveRoute.match(featured.id)) {
                            FloodlitMatchBoard(match: featured)
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(featured.spokenSummary)
                        .accessibilityHint("Opens the match centre")
                        .padding(.horizontal, 16)
                    }

                    alsoLive
                    // The banner keeps its own top gap, so nothing moves while no ad is showing.
                    VStack(alignment: .leading, spacing: 0) {
                        gamesSection
                        BannerAdSlot(topPadding: 30)
                            .padding(.horizontal, 16)
                    }

                    if !seriesFeed.series.isEmpty {
                        seriesSection
                    }
                    if !upcoming.isEmpty {
                        upcomingSection
                    }
                    if !live.results.isEmpty {
                        resultsSection
                    }
                }
                .padding(.bottom, 28)
            }
            .background(PitchBackground())
            .toolbar(.hidden, for: .navigationBar)
            .liveDestinations()
            .refreshable {
                live.refresh()
                await seriesFeed.load(force: true)
            }
        }
    }

    // MARK: - Data (each match once)

    // `featuredID` is read once per list, not once per match (the closure would re-run it for every element).
    private var otherLive: [LiveMatch] {
        let featuredID = live.featured?.id
        return live.inPlay.filter { $0.id != featuredID }
    }
    private var upcoming: [LiveMatch] {
        let featuredID = live.featured?.id
        return live.upcoming.filter { $0.id != featuredID }
    }

    // MARK: - Sections

    @ViewBuilder
    private var statusBanner: some View {
        if live.matches.isEmpty {
            VStack(spacing: 12) {
                switch live.state {
                case .idle, .loading:
                    ProgressView().tint(Theme.primary)
                    Text("Checking the grounds…")
                        .font(Typeface.story(.subheadline))
                        .foregroundStyle(Theme.secondaryText)
                case .error(let message):
                    Image(systemName: "cloud.drizzle.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(Theme.sky)
                    Text("Scores unavailable")
                        .font(Typeface.title(.title3))
                    Text(message)
                        .font(Typeface.story(.subheadline))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.secondaryText)
                case .loaded:
                    StumpsMark()
                        .fill(Theme.leather.opacity(0.8))
                        .frame(width: 30, height: 38)
                    Text(live.hiddenCount > 0 ? "Nothing on for your teams" : "Covers are on")
                        .font(Typeface.title(.title3))
                    Text(live.hiddenCount > 0
                         ? "\(live.hiddenCount) other \(live.hiddenCount == 1 ? "match is" : "matches are") on around the world."
                         : "Live scores and scorecards appear here as soon as a match is on.")
                        .font(Typeface.story(.subheadline))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.secondaryText)
                    if live.hiddenCount > 0 {
                        Button("Show all matches") { live.favorites?.showAll = true }
                            .buttonStyle(SecondaryButtonStyle())
                            .frame(maxWidth: 240)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
            .padding(.horizontal, 20)
        }
    }

    @ViewBuilder
    private var alsoLive: some View {
        if !otherLive.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("Also live")
                    .padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(otherLive) { match in
                            NavigationLink(value: AppCoordinator.LiveRoute.match(match.id)) {
                                MatchTickerPill(match: match)
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    private var gamesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Play & learn", actionTitle: "All games") { coordinator.selectedTab = .play }
                .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    if let match = live.inPlay.first(where: { $0.playableChase != nil }),
                       let setup = ChaseSetup.live(match, difficulty: difficulty) {
                        GameTile(
                            eyebrow: "Live chase",
                            title: "Win it from here",
                            detail: setup.note ?? match.title,
                            style: .leather,
                            art: { AvatarBadge(code: setup.team.code, size: 52) }
                        ) { coordinator.startGame(setup) }
                    }
                    GameTile(
                        eyebrow: "Super Over",
                        title: "\(team.short) v \(opponent.short)",
                        detail: "Call the toss, then bat and bowl",
                        style: .turf,
                        art: {
                            // old: HStack(spacing: -14) — the two faces (and the first flag badge) overlapped.
                            HStack(spacing: 10) {
                                AvatarBadge(code: team.code, size: 46)
                                AvatarBadge(code: opponent.code, size: 46)
                            }
                        }
                    ) { coordinator.startGame(.superOver(team: team, opponent: opponent, difficulty: difficulty)) }
                    GameTile(
                        eyebrow: "Cricket IQ",
                        title: "Read the next ball",
                        detail: predictionDetail,
                        style: .sky,
                        art: {
                            HStack(spacing: -8) {
                                BallToken(label: "4", size: 30)
                                BallToken(label: "6", size: 34)
                                BallToken(label: "W", size: 30)
                            }
                        }
                    ) {
                        if let match = live.inPlay.first(where: { $0.status == .live && $0.hasBallByBall }) {
                            coordinator.homePath = [.match(match.id)]
                        } else {
                            coordinator.showMatches(.live)
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private var seriesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Series & leagues", actionTitle: "See all") { coordinator.showMatches(.series) }
                .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(seriesFeed.series.prefix(12)) { series in
                        NavigationLink(value: AppCoordinator.LiveRoute.series(series.id)) {
                            SeriesPennant(series: series)
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private var upcomingSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Coming up", actionTitle: "See all") { coordinator.showMatches(.upcoming) }
            FixtureTimeline(matches: Array(upcoming.prefix(4)), showsDay: true)
        }
        .padding(.horizontal, 20)
    }

    private var resultsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle("Results", actionTitle: "See all") { coordinator.showMatches(.results) }
            ResultList(matches: Array(live.results.prefix(3)))
        }
        .padding(.horizontal, 20)
    }

    // MARK: - Game settings shared with the Play tab

    private var team: CricketNation { CricketNation.named(teamCode) ?? .india }
    private var opponent: CricketNation {
        let picked = CricketNation.named(opponentCode) ?? team.rival
        return picked == team ? team.rival : picked
    }
    private var difficulty: GameDifficulty { GameDifficulty(rawValue: difficultyRaw) ?? .pro }

    private var predictionDetail: String {
        let stats = container.predictions.stats
        return stats.made == 0 ? "Test your cricket sense, ball by ball" : "\(stats.correct) of \(stats.made) read right"
    }
}

/// A game on Home: a coloured tile with its own art in the corner.
private struct GameTile<Art: View>: View {
    enum Style {
        case leather, turf, sky

        var colors: [Color] {
            switch self {
            // old: case .leather: [Theme.hex(0xC0442F), Theme.hex(0x7E2216)]
            // old: case .turf: [Theme.hex(0x2A8A57), Theme.hex(0x145234)]
            // old: case .sky: [Theme.hex(0x2A74CF), Theme.hex(0x123F7A)]
            case .leather: [Theme.active, Theme.hex(0xA22B2F)]
            case .turf: [Theme.success, Theme.hex(0x30744A)]
            case .sky: [Theme.accentBlueGrey, Theme.primary]
            }
        }
    }

    let eyebrow: String
    let title: String
    let detail: String
    let style: Style
    @ViewBuilder let art: () -> Art
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // The art gets its own row, so the label never fights it for width ("CRICK- ET IQ", "SUPER O…").
            VStack(alignment: .leading, spacing: 0) {
                art()
                Spacer(minLength: 8)
                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow(eyebrow, color: .white.opacity(0.85), style: .caption2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(title)
                        .font(Typeface.title(.headline))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(2, reservesSpace: true)
                }
            }
            .padding(14)
            .frame(width: 178, height: 178, alignment: .leading)
            .background(
                LinearGradient(colors: style.colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
            .overlay(alignment: .bottomTrailing) {
                StumpsMark()
                    .fill(.white.opacity(0.08))
                    .frame(width: 54, height: 70)
                    .offset(x: -10, y: 6)
                    .clipped()
                    .accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(eyebrow). \(title). \(detail)")
        .accessibilityAddTraits(.isButton)
    }
}

/// A gentle press: scales down a touch (no scale with Reduce Motion).
struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}
