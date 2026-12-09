import SwiftUI

/// Full scorecard on scorebook paper: one page per innings (latest open), ruled batting and bowling tables,
/// dismissals in italic serif, and the fall of wickets as a rail.
struct ScorecardSection: View {
    let match: LiveMatch
    let scorecards: [InningsScorecard]
    @State private var expanded: Set<Int> = []
    @State private var didSetDefault = false

    var body: some View {
        if scorecards.isEmpty {
            // No detailed card from the feed: the innings totals we do have.
            VStack(alignment: .leading, spacing: 12) {
                if match.innings.isEmpty {
                    Text(match.status == .upcoming ? "The scorecard opens with the first ball." : "No scorecard yet.")
                        .font(Typeface.story(.body))
                        .foregroundStyle(Theme.secondaryText)
                } else {
                    ForEach(match.innings) { innings in
                        HStack(spacing: 10) {
                            KitStripe(kit: match.kit(innings.team)).frame(height: 22)
                            Text("\(match.team(innings.team).flag) \(match.team(innings.team).name)")
                                .font(.headline)
                            Spacer()
                            Text(innings.scoreText)
                                .font(Typeface.score(.title3))
                            Text("(\(innings.oversText))")
                                .font(Typeface.score(.caption, weight: .medium))
                                .foregroundStyle(Theme.secondaryText)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(match.team(innings.team).name) \(innings.spoken)")
                    }
                    Text("The detailed scorecard isn't available from this feed.")
                        .font(Typeface.story(.footnote))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ScorebookPaper())
        } else {
            VStack(spacing: 14) {
                ForEach(scorecards) { card in
                    InningsPage(
                        match: match,
                        card: card,
                        totals: match.innings.first { $0.number == card.number },
                        isExpanded: expanded.contains(card.number)
                    ) {
                        withAnimation(.snappy) {
                            if expanded.contains(card.number) {
                                expanded.remove(card.number)
                            } else {
                                expanded.insert(card.number)
                            }
                        }
                    }
                }
            }
            .onAppear {
                if !didSetDefault, let last = scorecards.last {
                    expanded = [last.number]
                    didSetDefault = true
                }
            }
        }
    }
}

/// Warm paper with faint blue rules, like a printed scorebook page.
private struct ScorebookPaper: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(Theme.paper)
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Theme.paperRule, lineWidth: 1)
            )
            .shadow(color: Theme.tertiary.opacity(0.06), radius: 10, y: 3)
    }
}

private struct InningsPage: View {
    let match: LiveMatch
    let card: InningsScorecard
    let totals: LiveInnings?
    let isExpanded: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    KitStripe(kit: match.kit(card.team), width: 5)
                        .frame(height: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(match.team(card.team).flag) \(match.team(card.team).name)")
                            .font(.headline)
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                        Text(ordinal(card.number).uppercased())
                            .font(Typeface.eyebrow(.caption2))
                            .kerning(1)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    Spacer(minLength: 6)
                    if let totals {
                        Text(totals.scoreText)
                            .font(Typeface.score(.title2))
                            .foregroundStyle(Theme.ink)
                        Text("(\(totals.oversText))")
                            .font(Typeface.score(.caption, weight: .medium))
                            .foregroundStyle(Theme.secondaryText)
                    }
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                        .foregroundStyle(Theme.secondaryText)
                }
                .padding(16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(match.team(card.team).name), \(ordinal(card.number))\(totals.map { ", \($0.spoken)" } ?? "")")
            .accessibilityHint(isExpanded ? "Collapses the innings" : "Expands the innings")

            if isExpanded {
                VStack(alignment: .leading, spacing: 0) {
                    battingTable
                    if let extras = card.extras {
                        ruledRow {
                            Text("Extras").font(.subheadline.weight(.semibold))
                            Text(extras.breakdown).font(Typeface.story(.caption).italic()).foregroundStyle(Theme.secondaryText)
                            Spacer()
                            Text("\(extras.total)").font(Typeface.score(.headline))
                        }
                    }
                    if let totals {
                        ruledRow(emphasis: true) {
                            Text("Total").font(.subheadline.weight(.heavy))
                            Text("\(totals.wickets) wkts, \(totals.oversText) ov")
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                            Spacer()
                            Text("\(totals.runs)").font(Typeface.score(.title3))
                        }
                    }
                    if !card.yetToBat.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Eyebrow("Yet to bat", color: Theme.secondaryText, style: .caption2)
                            Text(card.yetToBat.joined(separator: ", "))
                                .font(Typeface.story(.footnote))
                                .foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                    if !card.fallOfWickets.isEmpty {
                        WicketRail(wickets: card.fallOfWickets)
                            .padding(.vertical, 12)
                    }
                    if !card.bowling.isEmpty {
                        SeamDivider()
                            .padding(.horizontal, 16)
                            .padding(.vertical, 4)
                        bowlingTable
                    }
                }
                .padding(.bottom, 10)
            }
        }
        .background(ScorebookPaper())
    }

    // MARK: Tables

    private var battingTable: some View {
        VStack(spacing: 0) {
            header(["Batter", "R", "B", "4s", "6s", "SR"])
            ForEach(card.batting) { batter in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(batter.name)
                            .font(.subheadline.weight(batter.isNotOut ? .bold : .medium))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                        Text(batter.isNotOut ? "not out" : batter.dismissal)
                            .font(Typeface.story(.caption).italic())
                            .foregroundStyle(batter.isNotOut ? Theme.gold : Theme.secondaryText)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    figure("\(batter.runs)", bold: true)
                    figure("\(batter.balls)")
                    figure("\(batter.fours)")
                    figure("\(batter.sixes)")
                    figure(batter.strikeRate, width: 50, muted: true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .overlay(alignment: .top) { rule }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(batter.name), \(batter.runs) off \(batter.balls), \(batter.isNotOut ? "not out" : batter.dismissal)")
            }
        }
    }

    private var bowlingTable: some View {
        VStack(spacing: 0) {
            header(["Bowler", "O", "M", "R", "W", "Econ"])
            ForEach(card.bowling) { bowler in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(bowler.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                        if bowler.wides + bowler.noballs > 0 {
                            Text([bowler.wides > 0 ? "\(bowler.wides) wd" : nil, bowler.noballs > 0 ? "\(bowler.noballs) nb" : nil]
                                .compactMap { $0 }.joined(separator: ", "))
                                .font(Typeface.story(.caption).italic())
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    figure(bowler.oversText)
                    figure("\(bowler.maidens)")
                    figure("\(bowler.runs)")
                    figure("\(bowler.wickets)", bold: true)
                    figure(bowler.economy, width: 50, muted: true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .overlay(alignment: .top) { rule }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(bowler.name), \(bowler.oversText) overs, \(bowler.runs) runs, \(bowler.wickets) wickets")
            }
        }
    }

    private func header(_ titles: [String]) -> some View {
        HStack(spacing: 0) {
            Text(titles[0].uppercased())
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(titles.dropFirst().dropLast(), id: \.self) { title in
                Text(title.uppercased()).frame(width: 34, alignment: .trailing)
            }
            Text(titles.last?.uppercased() ?? "").frame(width: 50, alignment: .trailing)
        }
        .font(Typeface.eyebrow(.caption2))
        .foregroundStyle(Theme.secondaryText)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Theme.paperRule.opacity(0.35))
        .accessibilityHidden(true)
    }

    private func figure(_ text: String, width: CGFloat = 34, bold: Bool = false, muted: Bool = false) -> some View {
        Text(text)
            .font(Typeface.score(.subheadline, weight: bold ? .heavy : .medium))
            .foregroundStyle(muted ? Theme.secondaryText : Theme.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: width, alignment: .trailing)
    }

    private var rule: some View {
        Rectangle().fill(Theme.paperRule).frame(height: 1)
    }

    private func ruledRow<Content: View>(emphasis: Bool = false, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            content()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(emphasis ? Theme.paperRule.opacity(0.25) : Color.clear)
        .overlay(alignment: .top) { rule }
    }

    private func ordinal(_ number: Int) -> String {
        switch number {
        case 1: "1st innings"
        case 2: "2nd innings"
        case 3: "3rd innings"
        default: "\(number)th innings"
        }
    }
}

/// Fall of wickets as stations on a line: score at the fall, the batter, the over.
private struct WicketRail: View {
    let wickets: [FallOfWicket]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow("Fall of wickets", color: Theme.secondaryText, style: .caption2)
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(wickets.enumerated()), id: \.element.id) { index, wicket in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 0) {
                                Circle()
                                    .fill(Theme.leather)
                                    .frame(width: 10, height: 10)
                                Rectangle()
                                    .fill(index == wickets.count - 1 ? Color.clear : Theme.leather.opacity(0.3))
                                    .frame(height: 2)
                            }
                            Text("\(wicket.runs)-\(wicket.wickets)")
                                .font(Typeface.score(.headline))
                                .foregroundStyle(Theme.ink)
                            Text(wicket.name)
                                .font(Typeface.story(.caption).italic())
                                .foregroundStyle(Theme.secondaryText)
                                .lineLimit(1)
                            if let balls = wicket.balls {
                                Text("\(Overs.text(balls: balls)) ov")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                        .frame(width: 112, alignment: .leading)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(wicket.runs) for \(wicket.wickets), \(wicket.name)")
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }
}
