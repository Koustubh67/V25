import SwiftUI
import UIKit

// One form per state of a match (PLAN.md §P.12): the floodlit board (Home's top match), ticker pills (other live
// matches), scoreboard rows (lists of live matches), the fixture timeline (upcoming) and result lines (finished).

// MARK: - Shared helpers

extension LiveMatch {
    /// "T20 · Asia Cup" (format and series, whichever exist).
    var metaLine: String {
        [format, series].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
    }

    /// The winner, read from the result line ("New Zealand won by 6 wickets").
    var winningSide: TeamSide? {
        guard status == .completed else { return nil }
        let text = statusText.lowercased()
        guard text.contains("won") || text.contains("beat") else { return nil }
        if text.hasPrefix(home.name.lowercased()) || text.hasPrefix(home.short.lowercased() + " ") { return .home }
        if text.hasPrefix(away.name.lowercased()) || text.hasPrefix(away.short.lowercased() + " ") { return .away }
        return nil
    }

    /// What VoiceOver reads for a match row: status, both scores in words, the status line.
    var spokenSummary: String {
        let label: String = switch status {
        case .live: "Live"
        case .inningsBreak: "Innings break"
        case .upcoming: "Upcoming"
        case .completed: "Result"
        case .unknown: "Match"
        }
        var parts = [label]
        for side in [TeamSide.home, .away] {
            let scores = innings.filter { $0.team == side }.map(\.spoken)
            parts.append(scores.isEmpty ? team(side).name : "\(team(side).name) \(scores.joined(separator: " and "))")
        }
        if status == .upcoming, let startTime {
            parts.append("starts \(startTime.formatted(.dateTime.weekday(.wide).hour().minute()))")
        }
        if !statusText.isEmpty { parts.append(statusText) }
        return parts.joined(separator: ". ")
    }

    var homeKit: (shirt: Color, trim: Color) { TeamKit.colors(for: home) }
    var awayKit: (shirt: Color, trim: Color) { TeamKit.colors(for: away) }

    func kit(_ side: TeamSide) -> (shirt: Color, trim: Color) { side == .home ? homeKit : awayKit }
}

extension LiveInnings {
    var spoken: String {
        let score = wickets >= 10 ? "\(runs) all out" : "\(runs) for \(wickets)\(declared ? " declared" : "")"
        return balls > 0 ? "\(score) in \(oversText) overs" : score
    }
}

/// LIVE / BREAK / UPCOMING / RESULT. The live one pulses (unless Reduce Motion is on).
struct StatusBadge: View {
    let status: LiveMatchStatus
    var onDark = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.livePulse) private var livePulse

    var body: some View {
        HStack(spacing: 5) {
            if status == .live {
                Group {
                    if livePulse && !reduceMotion {
                        LivePulseDot()
                    } else {
                        Circle().fill(.white)
                    }
                }
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            }
            Text(status.badge)
                .font(Typeface.eyebrow(.caption2))
                .kerning(0.8)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(background, in: Capsule())
    }

    private var foreground: Color {
        switch status {
        case .live, .inningsBreak, .upcoming: .white
        case .completed, .unknown: onDark ? .white : Theme.ink
        }
    }

    private var background: Color {
        switch status {
        case .live: Theme.leather
        case .inningsBreak: Theme.violet
        case .upcoming: Theme.sky
        case .completed, .unknown: onDark ? Color.white.opacity(0.16) : Theme.quiet
        }
    }
}

/// The pulsing LIVE dot, run as a Core Animation layer animation: the system compositor fades it, so the app does no
/// work per frame. A SwiftUI `repeatForever` animation (or a symbol effect) re-rendered on the app's side 60–120 times a
/// second for as long as a live match was on screen, which kept Home and Play busy while idle.
struct LivePulseDot: UIViewRepresentable {
    func makeUIView(context: Context) -> PulseView { PulseView() }
    func updateUIView(_ view: PulseView, context: Context) {}

    final class PulseView: UIView {
        private static let key = "live.pulse"

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .white
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            layer.cornerRadius = min(bounds.width, bounds.height) / 2
        }

        // Layer animations are dropped when a view leaves the window (tab switches, navigation): add it back on return.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, layer.animation(forKey: Self.key) == nil else { return }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0.25
            fade.duration = 0.8
            fade.autoreverses = true
            fade.repeatCount = .infinity
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            fade.isRemovedOnCompletion = false
            layer.add(fade, forKey: Self.key)
        }
    }
}

extension EnvironmentValues {
    /// Off in off-screen renders (`ImageRenderer` can't draw UIKit views, so they get a still dot).
    @Entry var livePulse = true
}

// MARK: - Floodlit board (Home's top match)

struct FloodlitMatchBoard: View {
    let match: LiveMatch
    @ScaledMetric(relativeTo: .largeTitle) private var scoreSize: CGFloat = 38

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                StatusBadge(status: match.status, onDark: true)
                Text(match.metaLine)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.onPavilionSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.onPavilionSecondary)
            }

            VStack(spacing: 12) {
                teamLine(.home)
                teamLine(.away)
            }

            if match.status == .upcoming, let start = match.startTime {
                Label(start.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()), systemImage: "calendar")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.goldLeaf)
            } else if !match.statusText.isEmpty {
                Text(match.statusText)
                    .font(Typeface.story(.callout, weight: .semibold))
                    .foregroundStyle(Theme.goldLeaf)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if match.status == .live, let innings = match.currentInnings, let target = innings.target {
                ChaseMeter(runs: innings.runs, target: target, ballsUsed: innings.balls,
                           ballsTotal: match.oversLimit.map { $0 * 6 }, runsTint: .white, onDark: true)
            }

            if let recent = match.current?.recent, !recent.isEmpty {
                HStack(spacing: 6) {
                    Eyebrow("Last \(min(recent.count, 6))", color: Theme.onPavilionSecondary, style: .caption2)
                        .padding(.trailing, 4)
                    ForEach(Array(recent.suffix(6).enumerated()), id: \.offset) { _, ball in
                        BallToken(label: ball, size: 26, onDark: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(18)
        .background {
            FloodlitBackground()
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .castShadow(RoundedRectangle(cornerRadius: 26, style: .continuous), fill: Theme.pavilion,
                    color: Theme.pavilion.opacity(0.28), radius: 18, y: 8)
    }

    private func teamLine(_ side: TeamSide) -> some View {
        let team = match.team(side)
        let score = match.scoreLine(for: side)
        let batting = match.battingSide == side
        return HStack(spacing: 12) {
            KitStripe(kit: match.kit(side), width: 5)
                .frame(height: 34)
            Text(team.flag)
                .font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(team.name.uppercased())
                    .font(Typeface.eyebrow(.subheadline))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if batting {
                    Text("BATTING")
                        .font(Typeface.eyebrow(.caption2))
                        .kerning(1)
                        .foregroundStyle(Theme.goldLeaf)
                }
            }
            Spacer(minLength: 8)
            if let score {
                Text(score)
                    .font(Typeface.scoreboard(size: scoreSize))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                if let overs = match.oversLine(for: side) {
                    Text(overs)
                        .font(Typeface.score(.caption, weight: .semibold))
                        .foregroundStyle(Theme.onPavilionSecondary)
                }
            } else if match.status != .upcoming {
                Text("Yet to bat")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.onPavilionSecondary)
            }
        }
        .opacity(match.status.isInPlay && !batting && score == nil ? 0.8 : 1)
        .animation(.snappy, value: score)
    }
}

// MARK: - Ticker pill (other live matches on Home)

struct MatchTickerPill: View {
    let match: LiveMatch

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            KitBand(home: match.homeKit, away: match.awayKit, height: 4)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    StatusBadge(status: match.status)
                    Text(match.format)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.secondaryText)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 10) {
                    side(.home)
                    Text("v")
                        .font(Typeface.story(.caption).italic())
                        .foregroundStyle(Theme.secondaryText)
                    side(.away)
                }
                Text(match.statusText)
                    .font(Typeface.story(.caption, weight: .medium))
                    .foregroundStyle(match.status == .live ? Theme.gold : Theme.secondaryText)
                    .lineLimit(2, reservesSpace: true)
            }
            .padding(12)
        }
        .frame(width: 238, alignment: .leading)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.stroke))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(match.spokenSummary)
    }

    private func side(_ side: TeamSide) -> some View {
        let team = match.team(side)
        return HStack(spacing: 4) {
            Text(team.flag).font(.subheadline)
            Text(team.short)
                .font(.caption.weight(match.battingSide == side ? .heavy : .semibold))
                .lineLimit(1)
            Text(match.scoreLine(for: side) ?? "–")
                .font(Typeface.score(.headline))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

// MARK: - Scoreboard row (lists of live matches)

struct ScoreboardRow: View {
    let match: LiveMatch
    var showsSeries = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                StatusBadge(status: match.status)
                Text(showsSeries ? match.metaLine : [match.format, match.venue].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · "))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Theme.secondaryText.opacity(0.6))
            }
            teamLine(.home)
            teamLine(.away)
            if !match.statusText.isEmpty {
                Text(match.statusText)
                    .font(Typeface.story(.subheadline, weight: .medium))
                    .foregroundStyle(match.status == .live ? Theme.gold : Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(match.spokenSummary)
    }

    private func teamLine(_ side: TeamSide) -> some View {
        let team = match.team(side)
        let batting = match.battingSide == side
        return HStack(spacing: 10) {
            KitStripe(kit: match.kit(side))
                .frame(height: 22)
            Text(team.flag).font(.title3)
            Text(team.name)
                .font(.headline.weight(batting ? .heavy : .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if batting {
                Circle()
                    .fill(Theme.leather)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 6)
            if let score = match.scoreLine(for: side) {
                Text(score)
                    .font(Typeface.score(.title2))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
                if let overs = match.oversLine(for: side) {
                    Text(overs)
                        .font(Typeface.score(.caption, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .opacity(match.status.isInPlay && !batting && match.scoreLine(for: side) == nil ? 0.7 : 1)
    }
}

// MARK: - Fixture timeline (upcoming)

struct FixtureTimelineRow: View {
    let match: LiveMatch
    var isFirst = false
    var isLast = false
    /// Show the weekday under the time (lists that aren't grouped by day).
    var showsDay = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .trailing, spacing: 1) {
                Text(timeText)
                    .font(Typeface.score(.title3))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if showsDay, let start = match.startTime {
                    Text(start.formatted(.dateTime.weekday(.abbreviated).day()))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .frame(width: 62, alignment: .trailing)

            rail

            VStack(alignment: .leading, spacing: 5) {
                matchup
                    .fixedSize(horizontal: false, vertical: true)
                Text([match.format, match.series, match.venue].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
            }
            .padding(.top, 2)
            .padding(.bottom, isLast ? 4 : 22)
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(match.spokenSummary)
    }

    private var timeText: String {
        guard let start = match.startTime else { return "TBC" }
        return start.formatted(date: .omitted, time: .shortened)
    }

    private var matchup: Text {
        Text("\(match.home.flag) \(match.home.name)").font(.headline)
            + Text("  v  ").font(Typeface.story(.subheadline).italic()).foregroundColor(Theme.secondaryText)
            + Text("\(match.away.flag) \(match.away.name)").font(.headline)
    }

    private var rail: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(isFirst ? Color.clear : Theme.primary.opacity(0.2))
                    .frame(width: 2, height: 9)
                Rectangle()
                    .fill(isLast ? Color.clear : Theme.primary.opacity(0.2))
                    .frame(width: 2)
                    .frame(maxHeight: .infinity)
            }
            Circle()
                .fill(Theme.pitch)
                .overlay(Circle().stroke(Theme.primary, lineWidth: 2.5))
                .frame(width: 12, height: 12)
                .padding(.top, 4)
        }
        .frame(width: 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityHidden(true)
    }
}

/// Upcoming fixtures on one rail.
struct FixtureTimeline: View {
    let matches: [LiveMatch]
    var showsDay = false

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(matches.enumerated()), id: \.element.id) { index, match in
                NavigationLink(value: AppCoordinator.LiveRoute.match(match.id)) {
                    FixtureTimelineRow(match: match, isFirst: index == 0, isLast: index == matches.count - 1, showsDay: showsDay)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Result line (finished matches)

struct ResultLine: View {
    let match: LiveMatch
    var showsSeries = true

    var body: some View {
        let winner = match.winningSide
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if winner != nil {
                    Image(systemName: "trophy.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.gold)
                        .accessibilityHidden(true)
                }
                Text(match.statusText.isEmpty ? match.title : match.statusText)
                    .font(Typeface.story(.headline, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            HStack(spacing: 16) {
                score(.home, isWinner: winner == .home)
                score(.away, isWinner: winner == .away)
                Spacer(minLength: 0)
            }
            if showsSeries, !match.metaLine.isEmpty {
                Text(match.metaLine)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(match.spokenSummary)
    }

    private func score(_ side: TeamSide, isWinner: Bool) -> some View {
        let team = match.team(side)
        return HStack(spacing: 5) {
            Text(team.flag).font(.subheadline)
            Text(team.short)
                .font(.subheadline.weight(isWinner ? .heavy : .medium))
                .foregroundStyle(isWinner ? Theme.ink : Theme.secondaryText)
            if let line = match.scoreLine(for: side) {
                Text(line)
                    .font(Typeface.score(.headline, weight: isWinner ? .heavy : .semibold))
                    .foregroundStyle(isWinner ? Theme.ink : Theme.secondaryText)
                    .lineLimit(1)
            }
        }
    }
}

/// Result lines on the page, divided by hairlines (no card).
struct ResultList: View {
    let matches: [LiveMatch]
    var showsSeries = true

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(matches.enumerated()), id: \.element.id) { index, match in
                if index > 0 {
                    Rectangle().fill(Theme.hairline).frame(height: 1)
                }
                NavigationLink(value: AppCoordinator.LiveRoute.match(match.id)) {
                    ResultLine(match: match, showsSeries: showsSeries)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Live matches on one board per competition (Matches tab, series screen).
struct CompetitionBoards: View {
    let matches: [LiveMatch]
    var groupBySeries = true

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(groups, id: \.title) { group in
                VStack(alignment: .leading, spacing: 8) {
                    if groupBySeries {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(Theme.leather)
                                .frame(width: 3, height: 14)
                            Text(group.title)
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(Theme.ink.opacity(0.8))
                                .lineLimit(1)
                        }
                        .accessibilityAddTraits(.isHeader)
                    }
                    BoardList(items: group.matches) { match in
                        NavigationLink(value: AppCoordinator.LiveRoute.match(match.id)) {
                            ScoreboardRow(match: match, showsSeries: !groupBySeries)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var groups: [(title: String, matches: [LiveMatch])] {
        guard groupBySeries else { return [("", matches)] }
        var order: [String] = []
        var buckets: [String: [LiveMatch]] = [:]
        for match in matches {
            let key = match.series?.isEmpty == false ? match.series! : "Other matches"
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(match)
        }
        return order.map { ($0, buckets[$0] ?? []) }
    }
}
