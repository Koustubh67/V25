import SwiftUI

enum MatchListFilter: String, CaseIterable, Identifiable {
    case live = "Live"
    case upcoming = "Upcoming"
    case results = "Results"
    case series = "Series"

    var id: String { rawValue }
}

/// The Matches tab: live matches on a board per competition, fixtures on a timeline by day, results as lines,
/// series by kind. For the player's teams or everyone.
struct MatchesView: View {
    @Environment(LiveMatchesViewModel.self) private var live
    @Environment(SeriesFeedViewModel.self) private var seriesFeed
    @Environment(AppContainer.self) private var container
    @Environment(AppCoordinator.self) private var coordinator

    var body: some View {
        @Bindable var coordinator = coordinator

        NavigationStack(path: $coordinator.matchesPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ScreenHeader(eyebrow: "Fixtures & results", title: "Matches") {
                        MyTeamsBar()
                    }

                    UnderlineTabs(items: MatchListFilter.allCases, selection: $coordinator.matchFilter,
                                  title: \.rawValue, count: count(for:))

                    VStack(alignment: .leading, spacing: 18) {
                        if live.isShowingEverythingAsFallback, coordinator.matchFilter != .series {
                            FallbackNote()
                        }
                        content(for: coordinator.matchFilter)
                    }
                    .padding(.horizontal, 20)
                    .animation(.easeInOut(duration: 0.2), value: coordinator.matchFilter)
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

    @ViewBuilder
    private func content(for filter: MatchListFilter) -> some View {
        switch filter {
        case .series:
            SeriesListSection()
        case .live:
            if live.inPlay.isEmpty { empty } else { CompetitionBoards(matches: live.inPlay) }
        case .upcoming:
            if live.upcoming.isEmpty {
                empty
            } else {
                ForEach(live.upcomingByDay, id: \.day) { group in
                    VStack(alignment: .leading, spacing: 12) {
                        DayHeading(day: group.day)
                        FixtureTimeline(matches: group.matches)
                    }
                }
            }
        case .results:
            if live.results.isEmpty { empty } else { ResultList(matches: live.results) }
        }
    }

    private func matches(for filter: MatchListFilter) -> [LiveMatch] {
        switch filter {
        case .live: live.inPlay
        case .upcoming: live.upcoming
        case .results: live.results
        case .series: []
        }
    }

    private func count(for filter: MatchListFilter) -> Int {
        filter == .series ? seriesFeed.series.count : matches(for: filter).count
    }

    @ViewBuilder
    private var empty: some View {
        VStack(spacing: 12) {
            if case .error(let message) = live.state {
                Image(systemName: "cloud.drizzle.fill").font(.system(size: 34)).foregroundStyle(Theme.sky)
                Text(message)
                    .font(Typeface.story(.subheadline))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.secondaryText)
            } else if live.state == .loading || live.state == .idle {
                ProgressView().tint(Theme.primary)
            } else {
                StumpsMark()
                    .fill(Theme.leather.opacity(0.8))
                    .frame(width: 26, height: 34)
                Text(emptyText)
                    .font(Typeface.story(.body))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.secondaryText)
                if live.hiddenCount > 0, live.favorites?.showAll == false {
                    Button("Show all teams") { live.favorites?.showAll = true }
                        .buttonStyle(SecondaryButtonStyle())
                        .frame(maxWidth: 220)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private var emptyText: String {
        switch coordinator.matchFilter {
        case .live: "No match in play right now."
        case .upcoming: "No fixtures scheduled yet."
        case .results: "No recent results."
        case .series: ""
        }
    }
}

/// A calendar-leaf day heading: "FRI" over a big "11", with the month beside it.
struct DayHeading: View {
    let day: Date

    var body: some View {
        HStack(spacing: 12) {
            if day == .distantFuture {
                Text("Date to be confirmed")
                    .font(Typeface.eyebrow(.subheadline))
                    .foregroundStyle(Theme.ink)
            } else {
                VStack(spacing: 0) {
                    Text(day.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                        .font(Typeface.eyebrow(.caption2))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 2)
                        .background(Theme.leather)
                    Text(day.formatted(.dateTime.day()))
                        .font(Typeface.score(.title2))
                        .foregroundStyle(Theme.ink)
                        .padding(.vertical, 2)
                }
                .frame(width: 46)
                .background(Theme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.stroke))
                VStack(alignment: .leading, spacing: 1) {
                    Text(relativeName)
                        .font(.headline)
                        .foregroundStyle(Theme.ink)
                    Text(day.formatted(.dateTime.month(.wide).year()))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day == .distantFuture ? "Date to be confirmed" : day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityAddTraits(.isHeader)
    }

    private var relativeName: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInTomorrow(day) { return "Tomorrow" }
        return day.formatted(.dateTime.weekday(.wide))
    }
}
