import SwiftUI

/// Home and Matches stacks: match centre and series screens.
struct LiveDestinations: ViewModifier {
    @Environment(AppContainer.self) private var container
    @Environment(LiveMatchesViewModel.self) private var live

    func body(content: Content) -> some View {
        content.navigationDestination(for: AppCoordinator.LiveRoute.self) { route in
            switch route {
            case .match(let id):
                MatchDetailView(viewModel: container.makeMatchDetailViewModel(matchID: id, initial: live.match(id: id)))
            case .series(let id):
                SeriesDetailView(viewModel: container.makeSeriesDetailViewModel(seriesID: id))
            }
        }
    }
}

extension View {
    func liveDestinations() -> some View {
        modifier(LiveDestinations())
    }
}

extension CricketSeries {
    /// Flags of the countries in the series (a globe for ICC events).
    var flagText: String {
        let codes = countries
        guard kind != .icc, !codes.isEmpty else { return kind == .icc ? "🌍" : "" }
        let nations = CricketNation.catalog.filter { codes.contains($0.code) }
        let shown = nations.prefix(4).map(\.flag).joined()
        return nations.count > 4 ? shown + "+" : shown
    }

    /// "3 ODI · 5 T20".
    var formatsText: String {
        [(test, "Test"), (odi, "ODI"), (t20, "T20")]
            .filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)" }
            .joined(separator: " · ")
    }

    /// How far through the series today is (0…1), when both dates are known.
    func progress(now: Date = Date()) -> Double? {
        guard let startDate, let endDate, endDate > startDate else { return nil }
        return min(max(now.timeIntervalSince(startDate) / endDate.timeIntervalSince(startDate), 0), 1)
    }
}

/// A series on Home: a swallowtail pennant in the series colour.
struct SeriesPennant: View {
    let series: CricketSeries

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(series.kind.badge)
                    .font(Typeface.eyebrow(.caption2))
                    .kerning(1)
                    .foregroundStyle(.white.opacity(0.9))
                if series.isOngoing() {
                    Text("ON NOW")
                        .font(Typeface.eyebrow(.caption2))
                        .kerning(1)
                        .foregroundStyle(Theme.goldLeaf)
                }
                Spacer(minLength: 0)
                Text(series.flagText)
                    .font(.caption)
                    .lineLimit(1)
            }
            Text(series.name)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
            if let dates = series.dateText {
                Text(dates)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.82))
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 30)
        .padding(.vertical, 12)
        .frame(width: 228, alignment: .leading)
        .background(
            PennantShape()
                .fill(LinearGradient(colors: [series.kind.tint, series.kind.tint.opacity(0.82)], startPoint: .leading, endPoint: .trailing))
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([series.name, series.isOngoing() ? "on now" : nil, series.dateText].compactMap { $0 }.joined(separator: ", "))
    }
}

/// A series in a list: a small pennant mark, name, dates and formats.
struct SeriesRow: View {
    let series: CricketSeries

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PennantShape(notch: 6, radius: 4)
                .fill(series.kind.tint)
                .frame(width: 24, height: 18)
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(series.name)
                        .font(.headline)
                        .foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    if series.isOngoing() {
                        Text("ON NOW")
                            .font(Typeface.eyebrow(.caption2))
                            .foregroundStyle(Theme.gold)
                    }
                }
                HStack(spacing: 6) {
                    Text([series.dateText, series.formatsText.isEmpty ? nil : series.formatsText].compactMap { $0 }.joined(separator: " · "))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(series.flagText)
                }
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Series grouped by kind (Matches tab → Series).
struct SeriesListSection: View {
    @Environment(SeriesFeedViewModel.self) private var seriesFeed

    var body: some View {
        if !seriesFeed.isAvailable {
            note("Series and leagues need the live-score service, which isn't set up in this build.")
        } else if seriesFeed.series.isEmpty {
            switch seriesFeed.state {
            case .idle, .loading:
                ProgressView().tint(Theme.primary).frame(maxWidth: .infinity).padding(.vertical, 40)
            case .error(let message):
                note(message)
            case .loaded:
                note(seriesFeed.all.isEmpty
                     ? "No series scheduled right now."
                     : "No series for your teams right now. Switch to All to see every series.")
            }
        } else {
            VStack(alignment: .leading, spacing: 22) {
                ForEach(seriesFeed.grouped, id: \.kind) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            PennantShape(notch: 5, radius: 3)
                                .fill(group.kind.tint)
                                .frame(width: 16, height: 12)
                            Text(group.kind.title.uppercased())
                                .font(Typeface.eyebrow(.caption))
                                .kerning(1)
                                .foregroundStyle(Theme.ink.opacity(0.8))
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)
                        BoardList(items: group.series) { series in
                            NavigationLink(value: AppCoordinator.LiveRoute.series(series.id)) {
                                SeriesRow(series: series)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Typeface.story(.subheadline))
            .foregroundStyle(Theme.secondaryText)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
    }
}

/// One series: a pennant header with how far in we are, then live, upcoming (timeline by day) and results.
struct SeriesDetailView: View {
    @State private var viewModel: SeriesDetailViewModel
    @Environment(LiveMatchesViewModel.self) private var live

    init(viewModel: SeriesDetailViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        let matches = viewModel.matches(overlay: live.allMatches)
        let inPlay = matches.filter { $0.status.isInPlay }
        let upcoming = matches.filter { $0.status == .upcoming || $0.status == .unknown }
        let results = matches.filter { $0.status == .completed }.sorted { ($0.startTime ?? .distantPast) > ($1.startTime ?? .distantPast) }

        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let series = viewModel.series {
                    SeriesBanner(series: series, played: results.count, total: max(series.matchCount, matches.count))
                }

                if matches.isEmpty {
                    switch viewModel.state {
                    case .idle, .loading:
                        ProgressView().tint(Theme.primary).frame(maxWidth: .infinity).padding(.vertical, 40)
                    case .error(let message):
                        ContentUnavailableView("Can't load this series", systemImage: "wifi.exclamationmark", description: Text(message))
                    case .loaded:
                        ContentUnavailableView("No fixtures yet", systemImage: "calendar",
                                               description: Text("The schedule for this series hasn't been published."))
                    }
                }

                if !inPlay.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionTitle("Live")
                        CompetitionBoards(matches: inPlay, groupBySeries: false)
                    }
                }
                if !upcoming.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionTitle("Fixtures")
                        let calendar = Calendar.current
                        let days = Dictionary(grouping: upcoming) { calendar.startOfDay(for: $0.startTime ?? .distantFuture) }
                        ForEach(days.keys.sorted(), id: \.self) { day in
                            DayHeading(day: day)
                            FixtureTimeline(matches: days[day] ?? [])
                        }
                    }
                }
                if !results.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        SectionTitle("Results")
                        ResultList(matches: results, showsSeries: false)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(PitchBackground())
        .navigationTitle(viewModel.series?.name ?? "Series")
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.load() }
        .refreshable { await viewModel.load() }
    }
}

/// Series header: a full-width pennant with the name, dates, formats and a date-span bar.
private struct SeriesBanner: View {
    let series: CricketSeries
    let played: Int
    let total: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(series.kind.title.uppercased())
                    .font(Typeface.eyebrow(.caption2))
                    .kerning(1)
                    .foregroundStyle(.white.opacity(0.9))
                if series.isOngoing() {
                    Text("ON NOW")
                        .font(Typeface.eyebrow(.caption2))
                        .foregroundStyle(Theme.goldLeaf)
                }
                Spacer(minLength: 0)
                Text(series.flagText)
            }
            Text(series.name)
                .font(Typeface.title(.title2))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            Text([series.dateText, series.formatsText.isEmpty ? nil : series.formatsText].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.85))

            if let progress = series.progress() {
                VStack(alignment: .leading, spacing: 5) {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.22))
                            Capsule().fill(.white).frame(width: max(6, proxy.size.width * progress))
                        }
                    }
                    .frame(height: 6)
                    Text(played > 0 && total > 0 ? "\(played) of \(total) played" : progress >= 1 ? "Finished" : progress > 0 ? "Under way" : "Starts soon")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
                .padding(.trailing, 28)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 40)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            PennantShape(notch: 26, radius: 22)
                .fill(LinearGradient(colors: [series.kind.tint, series.kind.tint.opacity(0.78)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: series.kind.tint.opacity(0.25), radius: 14, y: 6)
        )
    }
}
