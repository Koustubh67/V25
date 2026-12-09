import SwiftUI

/// First-launch intro (PLAN.md §P.11): live scores, the game, then "Follow your teams".
/// The anonymous sign-in runs underneath; `onFinish` fires after the teams are saved.
struct OnboardingView: View {
    typealias Page = OnboardingViewModel.Page

    @Environment(AppContainer.self) private var container
    @State private var model: OnboardingViewModel
    @State private var showsAllTeams = false
    /// `false` draws the current page without the swipe pager and scroll view (off-screen renders can't draw them).
    private let paged: Bool
    private let onFinish: () -> Void

    init(model: OnboardingViewModel, paged: Bool = true, onFinish: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.paged = paged
        self.onFinish = onFinish
    }

    var body: some View {
        @Bindable var model = model

        ZStack {
            PitchBackground()

            VStack(spacing: 0) {
                topBar

                if paged {
                    TabView(selection: $model.page) {
                        ForEach(Page.allCases) { page in
                            pageView(page).tag(page)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                } else {
                    pageView(model.page)
                }

                controls
            }
        }
        .sheet(isPresented: $showsAllTeams, onDismiss: model.reloadSelection) {
            MyTeamsPicker(favorites: model.favorites)
        }
    }

    // MARK: Chrome

    private var topBar: some View {
        HStack {
            HStack(spacing: 8) {
                StumpsMark().fill(Theme.leather).frame(width: 11, height: 14)
                Text("LOFOMATIX")
                    .font(Typeface.eyebrow(.caption))
                    .kerning(1.5)
                    .foregroundStyle(Theme.primary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Button("Skip") {
                withAnimation(.easeInOut) { model.skip() }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.secondaryText)
            // Keeps its space on the last page so the bar doesn't shift.
            .opacity(model.isLastPage ? 0 : 1)
            .disabled(model.isLastPage)
            .accessibilityHidden(model.isLastPage)
        }
        .frame(height: 44)
        .padding(.horizontal, 24)
    }

    private var controls: some View {
        VStack(spacing: 18) {
            OnboardingPageDots(count: Page.allCases.count, current: model.page.rawValue)

            Button(action: primaryAction) {
                Text(primaryTitle)
            }
            .buttonStyle(PrimaryButtonStyle())
            .opacity(isBlocked ? 0.45 : 1)
            .disabled(isBlocked)
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private var isBlocked: Bool { model.isLastPage && !model.canFinish }

    private var primaryTitle: String {
        guard model.isLastPage else { return "Next" }
        return model.canFinish ? "Let's go" : "Pick a team to start"
    }

    private func primaryAction() {
        if model.isLastPage {
            if model.finish() { onFinish() }
        } else {
            withAnimation(.easeInOut) { model.next() }
        }
    }

    // MARK: Pages

    private func pageView(_ page: Page) -> some View {
        GeometryReader { proxy in
            let content = VStack(spacing: 26) {
                art(page)
                    .frame(maxWidth: .infinity)
                    .frame(height: max(250, proxy.size.height * 0.58))
                copy(page)
            }
            .padding(.horizontal, 24)
            .frame(minHeight: proxy.size.height, alignment: .top)

            if paged {
                // Scrolls only when large text makes the page taller than the screen.
                ScrollView { content }
                    .scrollBounceBehavior(.basedOnSize)
            } else {
                content
            }
        }
    }

    @ViewBuilder
    private func art(_ page: Page) -> some View {
        switch page {
        case .live:
            OnboardingLiveArt()
        case .play:
            OnboardingPlayArt(team: model.heroTeam)
        case .teams:
            teamsArt
        }
    }

    private func copy(_ page: Page) -> some View {
        let text: (eyebrow: String, title: String, body: String) = switch page {
        case .live:
            ("LIVE SCORES", "Every match, live",
             "Internationals, ICC events and leagues from around the world, with scorecards and ball-by-ball commentary.")
        case .play:
            ("PLAY", "Bat, bowl, win it",
             "Call the toss, time your Drive or Loft, then bowl yorkers and bouncers to defend the total. In live matches, test your Cricket IQ: read the next ball.")
        case .teams:
            ("MY TEAMS", "Follow your teams",
             "You'll see their matches, their home leagues and every ICC event first. Change them any time in Profile.")
        }
        return VStack(spacing: 10) {
            Eyebrow(text.eyebrow)
            Text(text.title)
                .font(Typeface.title(.title))
                .foregroundStyle(Theme.ink)
                .minimumScaleFactor(0.8)
            Text(text.body)
                .font(Typeface.story(.callout))
                .foregroundStyle(Theme.secondaryText)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 520)
        .accessibilityElement(children: .combine)
    }

    // MARK: Teams page

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 5)

    private var teamsArt: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)

            VStack(spacing: 14) {
                Text("Tap the teams you follow")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondaryText)

                LazyVGrid(columns: gridColumns, spacing: 14) {
                    ForEach(CricketNation.all) { nation in
                        teamButton(nation)
                    }
                }
            }
            .padding(.vertical, 16)
            .padding(.horizontal, 10)
            .castShadow(RoundedRectangle(cornerRadius: 24), fill: Theme.card, color: Theme.primary.opacity(0.08), radius: 14, y: 4)
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(Theme.stroke))

            if !model.otherTeams.isEmpty {
                Text("Also following " + model.otherTeams.map { "\($0.flag) \($0.name)" }.joined(separator: ", "))
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }

            Button {
                model.saveSelectionForFullList()
                showsAllTeams = true
            } label: {
                Label("More countries", systemImage: "globe")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(Theme.primary)

            Spacer(minLength: 0)
        }
    }

    private func teamButton(_ nation: CricketNation) -> some View {
        let isOn = model.selection.contains(nation.code)
        return Button {
            withAnimation(.spring(duration: 0.25)) { model.toggle(nation.code) }
            container.haptics.selection()
        } label: {
            VStack(spacing: 5) {
                AvatarBadge(code: nation.code, size: 52)
                    .saturation(isOn ? 1 : 0.15)
                    .opacity(isOn ? 1 : 0.6)
                    .overlay(alignment: .topTrailing) {
                        if isOn {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white, Theme.primary)
                                .background(Circle().fill(.white).padding(2))
                                .offset(x: 4, y: -4)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                Text(nation.short)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(isOn ? Theme.ink : Theme.secondaryText)
            }
            .scaleEffect(isOn ? 1 : 0.94)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(nation.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Page art

/// Page 1: the floodlit board for a live chase, with another match's ticker pill tucked behind it.
struct OnboardingLiveArt: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            MatchTickerPill(match: OnboardingSamples.result)
                .rotationEffect(.degrees(-5))
                .shadow(color: Theme.primary.opacity(0.08), radius: 10, y: 3)
                .offset(x: 4, y: 0)

            FloodlitMatchBoard(match: OnboardingSamples.liveChase)
                .frame(maxWidth: 360)
                .padding(.top, 74)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Example: a live match with the score, the chase and the last six balls")
    }
}

/// Page 2: your player against the rival, in their kits, with the game's shot and bowling chips.
struct OnboardingPlayArt: View {
    let team: CricketNation

    var body: some View {
        VStack(spacing: 14) {
            // The Play tab's own stage, so the intro shows the real thing.
            GeometryReader { proxy in
                PitchStage(team: team, opponent: team.rival, height: proxy.size.height)
            }

            HStack(spacing: 8) {
                chip("Drive", systemImage: "arrow.up.right", color: Theme.primary)
                chip("Loft", systemImage: "arrow.up", color: Theme.leather)
                chip("Yorker", systemImage: "scope", color: Theme.gold)
            }
            .accessibilityHidden(true)
        }
        .animation(.spring(duration: 0.35), value: team.code)
    }

    private func chip(_ title: String, systemImage: String, color: Color) -> some View {
        Label(title, systemImage: systemImage)
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(color, in: Capsule())
    }
}

/// Page indicator: the current page is a wider teal capsule.
struct OnboardingPageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index == current ? Theme.primary : Theme.primary.opacity(0.18))
                    .frame(width: index == current ? 24 : 8, height: 8)
            }
        }
        .animation(.spring(duration: 0.3), value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(current + 1) of \(count)")
    }
}

/// Illustration data for page 1 (made up; never shown as a real match).
enum OnboardingSamples {
    static let liveChase = LiveMatch(
        id: "onboarding-live",
        title: "India vs Pakistan",
        series: nil,
        venue: nil,
        format: "T20",
        status: .live,
        statusText: "India need 34 runs from 18 balls",
        startTime: nil,
        updatedAt: nil,
        priority: 0,
        maxOvers: 20,
        home: LiveTeam(name: "India", short: "IND", code: "IN"),
        away: LiveTeam(name: "Pakistan", short: "PAK", code: "PK"),
        innings: [
            LiveInnings(number: 1, team: .away, runs: 172, wickets: 6, balls: 120, target: nil, declared: false),
            LiveInnings(number: 2, team: .home, runs: 139, wickets: 4, balls: 102, target: 173, declared: false),
        ],
        current: LiveCurrent(batters: [], bowler: nil, recent: ["1", "4", "0", "W", "6", "2"], partnership: nil)
    )

    static let result = LiveMatch(
        id: "onboarding-result",
        title: "Australia vs England",
        series: nil,
        venue: nil,
        format: "ODI",
        status: .completed,
        statusText: "Australia won by 5 wickets",
        startTime: nil,
        updatedAt: nil,
        priority: 0,
        maxOvers: 50,
        home: LiveTeam(name: "Australia", short: "AUS", code: "AU"),
        away: LiveTeam(name: "England", short: "ENG", code: "GB"),
        innings: [
            LiveInnings(number: 1, team: .away, runs: 286, wickets: 9, balls: 300, target: nil, declared: false),
            LiveInnings(number: 2, team: .home, runs: 287, wickets: 5, balls: 281, target: 287, declared: false),
        ],
        current: nil
    )
}

#Preview {
    let container = AppContainer.mock()
    OnboardingView(model: OnboardingViewModel(favorites: container.favorites)) {}
        .environment(container)
        .preferredColorScheme(.light)
}
