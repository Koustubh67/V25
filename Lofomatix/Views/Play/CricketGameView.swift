import SwiftUI

/// Full-screen game: toss, both innings (you bat in one and bowl in the other), the innings break and the result.
struct CricketGameView: View {
    @State private var viewModel: CricketGameViewModel
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    /// New key with "get set" batting, so players who saw an older batting hint learn the two steps once.
    @AppStorage("play.getSetHintSeen") private var batHintSeen = false
    @AppStorage("play.bowlHintSeen") private var bowlHintSeen = false
    @State private var swipe: SwipeStroke?
    @State private var stadiumSize: CGSize = .zero

    init(viewModel: CricketGameViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        ZStack {
            PitchBackground()

            VStack(spacing: 8) {
                GameTopBar(viewModel: viewModel, onClose: close)

                swipeZone

                Group {
                    if viewModel.userIsBatting {
                        BattingControls(viewModel: viewModel) { batHintSeen = true }
                    } else {
                        BowlingControls(viewModel: viewModel) { bowlHintSeen = true }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                .disabled(viewModel.stage != .playing)
            }

            overlays
        }
        .animation(.spring(duration: 0.35), value: viewModel.stage)
        .animation(.easeInOut(duration: 0.2), value: viewModel.isOverBreak)
        .animation(.easeInOut(duration: 0.25), value: viewModel.userIsBatting)
        .preferredColorScheme(.light)
        .statusBarHidden()
        .task { viewModel.start() }
        .onDisappear { viewModel.stop() }
        .onChange(of: scenePhase) { _, phase in
            // Leaving the app mid-ball would be unfair; the game picks up again when you return.
            if phase != .active { viewModel.stop() } else { viewModel.start() }
        }
    }

    // MARK: - Stadium viewport

    /// The pitch and the strips under it: the whole area takes the batting gestures, so a thumb low on the screen
    /// reaches it. The shot buttons are not part of it.
    private var swipeZone: some View {
        VStack(spacing: 8) {
            stadium
                .clipShape(RoundedRectangle(cornerRadius: 22))
                .shadow(color: Theme.primary.opacity(0.18), radius: 12, y: 4)
                .padding(.horizontal, 12)
                .frame(maxHeight: .infinity)

            ThisOverStrip(viewModel: viewModel)
                .padding(.horizontal, 16)

            PlayersStrip(viewModel: viewModel)
                .padding(.horizontal, 12)

            CommentaryTicker(event: viewModel.commentary.first, compact: !viewModel.userIsBatting)
                .padding(.horizontal, 12)
        }
        .contentShape(Rectangle())
        .gesture(batGesture, including: viewModel.userIsBatting ? .all : .subviews)
        .overlay {
            // Only animates while a shot's streak is showing.
            TimelineView(.animation(minimumInterval: nil, paused: swipe?.shot == nil)) { timeline in
                if let swipe { SwipeTrail(stroke: swipe, now: timeline.date) }
            }
            .allowsHitTesting(false)
        }
    }

    private var stadium: some View {
        TimelineView(.animation(minimumInterval: nil, paused: viewModel.stage != .playing)) { timeline in
            let now = timeline.date
            let shake = shake(at: now)
            ZStack {
                PitchScene(state: viewModel.sceneState, now: now)
                    .scaleEffect(1 + shake.amount * 0.006) // so the edges never show while it shakes
                    .offset(shake.offset)
                if let celebration = viewModel.celebration, case .result(_, _, let contact) = viewModel.phase {
                    CelebrationLayer(celebration: celebration, elapsed: now.timeIntervalSince(contact),
                                     colors: celebrationColors)
                }
                ResultBanner(phase: viewModel.phase, now: now)

                if viewModel.isNoticeVisible(at: now), let notice = viewModel.notice {
                    NoticeBubble(notice: notice, now: now)
                }

                VStack {
                    Scorebug(viewModel: viewModel)
                        .padding(8)
                    if showHint {
                        HintBubble(text: viewModel.userIsBatting
                                   ? "**Get set:** slide left or right until the ring sits on the ball's mark. Then, as it arrives, **swipe up** to drive or **at an angle** to loft."
                                   : "Pick a length and line, then tap **BOWL** with the needle in the green.")
                    }
                    Spacer()
                    if viewModel.userIsBatting, viewModel.stage == .playing {
                        TimingBar(viewModel: viewModel, now: now)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 10)
                    }
                }

                if let count = viewModel.getSetCountdown(at: now) {
                    GetSetCard(count: count, lineUp: viewModel.lineUp,
                               overEnded: viewModel.isOverBreak ? viewModel.innings.map { $0.legalBalls / 6 } : nil)
                        .transition(.opacity)
                } else if viewModel.isOverBreak, let innings = viewModel.innings {
                    Text("End of over \(innings.legalBalls / 6)")
                        .font(.headline)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .transition(.opacity)
                }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { stadiumSize = $0 }
        }
    }

    /// Batting, in two steps that never mix. Get set: slide sideways and the batter follows the finger. Ball coming:
    /// swipe up to drive, at any angle to loft. The shot is played the moment the swipe is long enough to read (not
    /// when the finger lifts), so it times like the touch-down buttons.
    private var batGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if swipe?.touchStart != value.startLocation || swipe?.liftedAt != nil {
                    swipe = SwipeStroke(touchStart: value.startLocation, end: value.location)
                }
                guard var stroke = swipe else { return }
                stroke.end = value.location
                let swipeStart = stroke.touch.swipeStart
                switch stroke.touch.update(x: value.location.x, y: value.location.y,
                                           canMove: viewModel.canMoveBatter, canSwing: viewModel.shotButtonsActive) {
                case .move(let points):
                    // 1:1 with the finger at the batter's depth.
                    let pointsPerUnit = PitchGeometry(size: stadiumSize, camera: .batting).halfWidth(0.99)
                    if pointsPerUnit > 0 { viewModel.moveBatter(by: points / pointsPerUnit) }
                case .shot(let shot):
                    batHintSeen = true
                    viewModel.swing(shot)
                    stroke.start = CGPoint(x: swipeStart.x, y: swipeStart.y)
                    stroke.shot = shot
                    stroke.counted = viewModel.swingAt != nil
                    stroke.playedAt = Date()
                case nil:
                    break
                }
                swipe = stroke
            }
            .onEnded { _ in
                let lifted = Date()
                swipe?.liftedAt = lifted
                // Drop the streak once it has faded, so its animation stops.
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(SwipeTrail.fadeDuration + 0.05))
                    if swipe?.liftedAt == lifted { swipe = nil }
                }
            }
    }

    /// A six or a wicket shakes the picture for a moment.
    private func shake(at now: Date) -> (offset: CGSize, amount: Double) {
        guard case .result(_, _, let contact) = viewModel.phase, let celebration = viewModel.celebration,
              celebration != .four else { return (.zero, 0) }
        let t = now.timeIntervalSince(contact)
        guard t >= 0, t < 0.45 else { return (.zero, 0) }
        let amount = (celebration == .six ? 6.0 : 3.5) * (1 - t / 0.45)
        return (CGSize(width: sin(t * 75) * amount, height: cos(t * 58) * amount * 0.6), amount)
    }

    /// Confetti and the duck's cap: the batting side's colours, gold, white and boundary green.
    private var celebrationColors: [Color] {
        let kit = TeamKit.colors(viewModel.battingSide.code)
        return [kit.shirt, kit.trim, Theme.gold, .white, Color(red: 0.4, green: 0.95, blue: 0.55)]
    }

    private var showHint: Bool {
        guard viewModel.stage == .playing, let innings = viewModel.innings, innings.events.isEmpty else { return false }
        return innings.userIsBatting ? !batHintSeen : !bowlHintSeen
    }

    // MARK: - Overlays

    @ViewBuilder
    private var overlays: some View {
        switch viewModel.stage {
        case .toss:
            Color.black.opacity(0.5).ignoresSafeArea()
            TossCard(viewModel: viewModel, onClose: close)
                .padding(20)
                .transition(.scale.combined(with: .opacity))
        case .inningsBreak:
            Color.black.opacity(0.5).ignoresSafeArea()
            InningsBreakCard(viewModel: viewModel)
                .padding(20)
                .transition(.scale.combined(with: .opacity))
        case .finished:
            Color.black.opacity(0.55).ignoresSafeArea()
            // The banner sits under the card, well apart from its buttons.
            VStack(spacing: 0) {
                MatchOverCard(viewModel: viewModel, onPlayAgain: playAgain, onClose: close)
                BannerAdSlot(maxHeight: 60, topPadding: 16, labelColor: .white.opacity(0.85))
            }
            .padding(20)
            .transition(.scale.combined(with: .opacity))
        case .playing:
            EmptyView()
        }
    }

    private func playAgain() {
        viewModel.stop()
        viewModel = container.makeGameViewModel(setup: viewModel.setup.replay())
        viewModel.start()
    }

    private func close() {
        viewModel.stop()
        dismiss()
    }
}

extension CricketGameViewModel {
    /// What the pitch draws this frame.
    var sceneState: PitchSceneState {
        PitchSceneState(
            camera: userIsBatting ? .batting : .bowling,
            battingCode: battingSide.code,
            bowlingCode: bowlingSide.code,
            phase: phase,
            delivery: delivery,
            isWide: lastBowled?.isWide ?? false,
            swingAt: swingAt,
            swingShot: swingShot,
            runUpDuration: Self.runUpDuration,
            hitWindow: userIsBatting ? timingWindows.good : nil,
            aim: userIsBatting ? nil : (plan.aimLength, line.offset),
            batterShift: userIsBatting ? stance : 0,
            lineMarker: showsLineMarker
        )
    }
}

extension BowlingPlan {
    /// Where this plan pitches when it comes out right (for the aim marker).
    var aimLength: Double {
        switch self {
        case .yorker: DeliveryLength.yorker.pitchPoint
        case .goodLength, .slower: DeliveryLength.goodLength.pitchPoint
        case .bouncer: DeliveryLength.bouncer.pitchPoint
        }
    }

    var symbol: String {
        switch self {
        case .yorker: "arrow.down.to.line"
        case .goodLength: "scope"
        case .bouncer: "arrow.up.to.line"
        case .slower: "tortoise.fill"
        }
    }
}

extension DeliveryLine {
    var shortName: String {
        switch self {
        case .legSide: "Leg"
        case .stumps: "Stumps"
        case .outsideOff: "Off"
        }
    }
}

// MARK: - Header and scorebug

private struct GameTopBar: View {
    let viewModel: CricketGameViewModel
    let onClose: () -> Void

    var body: some View {
        let setup = viewModel.setup
        HStack {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                    .frame(width: 38, height: 38)
                    .background(Theme.card, in: Circle())
                    .overlay(Circle().stroke(Theme.stroke))
            }
            .accessibilityLabel("Quit game")
            Spacer()
            VStack(spacing: 1) {
                Text(setup.title)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                Text("\(setup.team.flag) \(setup.team.short) vs \(setup.opponent.short) \(setup.opponent.flag) · \(setup.difficulty.title)")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
            Spacer()
            Text(chip)
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(viewModel.userIsBatting ? Theme.primary : Theme.leather, in: Capsule())
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private var chip: String {
        guard let innings = viewModel.innings else { return viewModel.setup.formatLine.components(separatedBy: " · ").first ?? "" }
        let ball = min(innings.nextBall, innings.maxBalls)
        let role = innings.userIsBatting ? "Bat" : "Bowl"
        return "\(role) · \(ball)/\(innings.maxBalls)"
    }
}

/// Broadcast score strip at the top of the pitch.
private struct Scorebug: View {
    let viewModel: CricketGameViewModel

    var body: some View {
        let side = viewModel.battingSide
        let innings = viewModel.innings
        HStack(spacing: 10) {
            Text(side.flag)
                .font(.title3)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(side.short) \(innings?.scoreText ?? "0/0")")
                        .font(.title3.weight(.heavy).monospacedDigit())
                        .contentTransition(.numericText())
                    Text("(\(innings?.oversText ?? "0.0") ov)")
                        .font(.caption.monospacedDigit())
                        .opacity(0.85)
                }
                Text(line)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.goldContainer)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 0) {
                if let target = innings?.target {
                    Text("Target \(target)")
                        .font(.caption.weight(.heavy))
                    Text("RRR \(innings?.requiredRate.map { String(format: "%.1f", $0) } ?? "–")")
                        .font(.caption2.monospacedDigit())
                        .opacity(0.85)
                } else {
                    Text("1st innings")
                        .font(.caption.weight(.heavy))
                    Text("RR \(innings?.runRate.map { String(format: "%.1f", $0) } ?? "–")")
                        .font(.caption2.monospacedDigit())
                        .opacity(0.85)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Theme.primary.opacity(0.9), in: RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2)
                .fill(TeamKit.colors(side.code).trim)
                .frame(width: 4)
                .padding(.vertical, 8)
        }
        .animation(.snappy, value: innings?.runs)
        .accessibilityElement(children: .combine)
    }

    private var line: String {
        guard let innings = viewModel.innings else { return "" }
        if innings.target != nil { return innings.equation }
        let who = innings.userIsBatting ? "You're batting" : "You're bowling"
        return "\(who) · \(innings.wicketsLeft) wkt\(innings.wicketsLeft == 1 ? "" : "s") left"
    }
}

/// Where the ball is on its way to you, and the window where a swing scores.
private struct TimingBar: View {
    let viewModel: CricketGameViewModel
    let now: Date

    var body: some View {
        let windows = viewModel.timingWindows
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            if let delivery = viewModel.delivery {
                let span = delivery.travelTime + viewModel.timingMeterTail
                let x = { (t: Double) -> CGFloat in CGFloat(min(max(t / span, 0), 1)) * w }
                let arrival = delivery.travelTime
                ZStack(alignment: .leading) {
                    Capsule().fill(.black.opacity(0.45))
                    // Too early zone.
                    Capsule()
                        .fill(Theme.leather.opacity(0.35))
                        .frame(width: x(arrival - viewModel.earliestSwing))
                    Rectangle()
                        .fill(Color(red: 0.4, green: 0.95, blue: 0.55).opacity(0.55))
                        .frame(width: x(arrival + windows.good) - x(arrival - windows.good))
                        .offset(x: x(arrival - windows.good))
                    Rectangle()
                        .fill(Theme.gold)
                        .frame(width: max(3, x(arrival + windows.perfect) - x(arrival - windows.perfect)))
                        .offset(x: x(arrival - windows.perfect))
                    if let swing = swingTime {
                        Rectangle()
                            .fill(.white)
                            .frame(width: 3, height: h + 6)
                            .offset(x: x(swing) - 1.5)
                    }
                    Circle()
                        .fill(Theme.leather)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                        .frame(width: h + 4, height: h + 4)
                        .offset(x: x(ballTime ?? 0) - (h + 4) / 2)
                        .opacity(ballTime == nil ? 0.35 : 1)
                }
                .clipShape(Capsule().inset(by: -4))
            } else {
                Capsule().fill(.black.opacity(0.35))
            }
        }
        .frame(height: 12)
        .overlay(alignment: .topLeading) {
            Text(label)
                .font(.caption2.weight(.heavy))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 2)
                .offset(y: -16)
        }
        .accessibilityHidden(true)
    }

    private var ballTime: Double? {
        switch viewModel.phase {
        case .inFlight(let release): now.timeIntervalSince(release)
        case .result(_, let release, let contact): contact.timeIntervalSince(release)
        default: nil
        }
    }

    private var swingTime: Double? {
        guard let swingAt = viewModel.swingAt else { return nil }
        switch viewModel.phase {
        case .inFlight(let release), .result(_, let release, _): return swingAt.timeIntervalSince(release)
        default: return nil
        }
    }

    private var label: String {
        if viewModel.getSetUntil != nil { return "GET SET" }
        switch viewModel.phase {
        case .runUp: return "BOWLER RUNNING IN…"
        case .inFlight:
            guard let lineUp = viewModel.lineUp else { return "OUT OF REACH" }
            return lineUp >= BattingEngine.bestLineUp ? "IN LINE — SWIPE IN THE GREEN" : "SWIPE IN THE GREEN"
        default: return "TIMING"
        }
    }
}

private struct NoticeBubble: View {
    let notice: CricketGameViewModel.Notice
    let now: Date

    var body: some View {
        let age = now.timeIntervalSince(notice.at)
        let fade = 1 - max(0, (age - CricketGameViewModel.noticeDuration + 0.3) / 0.3)
        Label(notice.text, systemImage: notice.isWarning ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background((notice.isWarning ? Theme.leather : Theme.primary).opacity(0.92), in: Capsule())
            .scaleEffect(0.9 + 0.1 * min(1, age * 8))
            .opacity(fade)
            .offset(y: 30)
            .allowsHitTesting(false)
    }
}

private struct HintBubble: View {
    let text: LocalizedStringKey

    var body: some View {
        Text(text)
            .font(.footnote)
            .multilineTextAlignment(.center)
            .padding(10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 30)
            .allowsHitTesting(false)
    }
}

/// One touch on the swipe area, in its coordinates.
private struct SwipeStroke {
    /// Where the finger came down (tells one touch from the next).
    var touchStart: CGPoint
    /// Where the shot's swipe started (after any get-set slide); the streak is drawn from here.
    var start: CGPoint
    var end: CGPoint
    var touch: BatTouch
    /// The shot the swipe asked for, once it was long enough to read.
    var shot: ShotType?
    /// False when the shot didn't count (too early, or before the ball was bowled).
    var counted = false
    var playedAt: Date?
    var liftedAt: Date?

    init(touchStart: CGPoint, end: CGPoint) {
        self.touchStart = touchStart
        start = touchStart
        self.end = end
        touch = BatTouch(x: touchStart.x, y: touchStart.y)
    }
}

/// Before each ball the player faces: the countdown to the bowler's run-up and how well they're lined up.
private struct GetSetCard: View {
    let count: Int
    let lineUp: Double?
    /// The over that just ended, if one did.
    let overEnded: Int?

    var body: some View {
        VStack(spacing: 2) {
            if let overEnded {
                Text("End of over \(overEnded)")
                    .font(.caption.weight(.bold))
                    .opacity(0.85)
            }
            Text("GET SET")
                .font(.caption2.weight(.heavy))
                .kerning(1.5)
            Text("\(count)")
                .font(.system(size: 40, weight: .black, design: .rounded).monospacedDigit())
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy, value: count)
            Label(status.text, systemImage: status.symbol)
                .font(.caption.weight(.bold))
                .foregroundStyle(status.color)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Theme.primary.opacity(0.85), in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }

    private var status: (text: String, symbol: String, color: Color) {
        guard let lineUp else { return ("Too far — slide across", "arrow.left.and.right", Color(red: 1, green: 0.55, blue: 0.5)) }
        if lineUp >= BattingEngine.bestLineUp { return ("In line", "checkmark.circle.fill", Color(red: 0.5, green: 1, blue: 0.6)) }
        return ("Slide onto the ball's mark", "arrow.left.and.right", .white)
    }
}

/// A streak under a swipe that played a shot, tagged DRIVE or LOFT in the button's colour; fades once the finger lifts.
private struct SwipeTrail: View {
    let stroke: SwipeStroke
    let now: Date

    static let fadeDuration = 0.45
    /// Fades even if the finger stays down (or the system cancels the touch and it never "lifts").
    static let holdLimit = 0.8

    var body: some View {
        let fadeFrom = [stroke.liftedAt, stroke.playedAt?.addingTimeInterval(Self.holdLimit)].compactMap { $0 }.min()
        let fade = fadeFrom.map { 1 - min(1, max(0, now.timeIntervalSince($0)) / Self.fadeDuration) } ?? 1
        if let shot = stroke.shot, fade > 0 {
            ZStack {
                Canvas { context, _ in
                    var path = Path()
                    path.move(to: stroke.start)
                    path.addLine(to: stroke.end)
                    let glow = stroke.counted ? color(shot) : .white
                    context.stroke(path,
                                   with: .linearGradient(Gradient(colors: [glow.opacity(0), glow.opacity(0.75)]),
                                                         startPoint: stroke.start, endPoint: stroke.end),
                                   style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    context.stroke(path,
                                   with: .linearGradient(Gradient(colors: [.white.opacity(0), .white.opacity(0.95)]),
                                                         startPoint: stroke.start, endPoint: stroke.end),
                                   style: StrokeStyle(lineWidth: 5, lineCap: .round))
                }
                if stroke.counted {
                    Label(shot == .drive ? "DRIVE" : "LOFT", systemImage: symbol(shot))
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(color(shot), in: Capsule())
                        .shadow(color: .black.opacity(0.3), radius: 3, y: 2)
                        // Above the fingertip so the thumb doesn't hide it.
                        .position(x: stroke.end.x, y: max(18, stroke.end.y - 36))
                }
            }
            .opacity(fade)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func color(_ shot: ShotType) -> Color {
        shot == .drive ? Theme.primary : Theme.leather
    }

    private func symbol(_ shot: ShotType) -> String {
        if shot == .drive { return "arrow.up" }
        return stroke.end.x < stroke.start.x ? "arrow.up.left" : "arrow.up.right"
    }
}

// MARK: - Over strip, players, commentary

/// "This over" dots and wickets in hand.
private struct ThisOverStrip: View {
    let viewModel: CricketGameViewModel

    var body: some View {
        let innings = viewModel.innings
        let thisOver = innings?.thisOver ?? []
        let slots = max(6, thisOver.count)
        HStack(spacing: 5) {
            Text("This over")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.secondaryText)
            ForEach(0..<slots, id: \.self) { index in
                BallDot(symbol: index < thisOver.count ? thisOver[index].result.symbol : nil, size: 22)
            }
            Spacer(minLength: 6)
            let maxWickets = innings?.maxWickets ?? viewModel.setup.wickets
            let left = innings?.wicketsLeft ?? maxWickets
            HStack(spacing: 3) {
                ForEach(0..<maxWickets, id: \.self) { index in
                    Image(systemName: index < left ? "circle.fill" : "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(index < left ? Theme.primary : Theme.leather)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(left) wickets in hand")
        }
        .accessibilityElement(children: .contain)
    }
}

/// The batting side vs the bowling side, with who's who.
private struct PlayersStrip: View {
    let viewModel: CricketGameViewModel

    var body: some View {
        let innings = viewModel.innings
        let batting = viewModel.battingSide
        let bowling = viewModel.bowlingSide
        let userBats = viewModel.userIsBatting
        HStack(spacing: 8) {
            side(code: batting.code, name: batting.short, role: "BATTING", who: userBats ? "YOU" : "CPU",
                 line: innings.map(batterLine) ?? "–", leading: true)
            Text("vs")
                .font(.caption.weight(.heavy))
                .foregroundStyle(Theme.secondaryText)
            side(code: bowling.code, name: bowling.short, role: "BOWLING", who: userBats ? "CPU" : "YOU",
                 line: innings.map { "\($0.oversText)-\($0.runs)-\($0.wickets)" + ($0.wides > 0 ? " · \($0.wides)wd" : "") } ?? "–",
                 leading: false)
        }
        .accessibilityElement(children: .combine)
    }

    private func batterLine(_ innings: InningsState) -> String {
        let boundaries = [innings.fours > 0 ? "\(innings.fours)×4" : nil, innings.sixes > 0 ? "\(innings.sixes)×6" : nil].compactMap { $0 }
        let base = "\(innings.batterRuns) (\(innings.ballsFaced))"
        return boundaries.isEmpty ? base : base + " · " + boundaries.joined(separator: " ")
    }

    private func side(code: String, name: String, role: String, who: String, line: String, leading: Bool) -> some View {
        let color = TeamKit.colors(code).shirt
        let text = VStack(alignment: leading ? .leading : .trailing, spacing: 1) {
            HStack(spacing: 4) {
                if !leading { whoTag(who) }
                Text(role)
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(color)
                if leading { whoTag(who) }
            }
            Text(name)
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
            Text(line)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        return HStack(spacing: 8) {
            if leading {
                AvatarBadge(code: code, size: 42)
                text
                Spacer(minLength: 0)
            } else {
                Spacer(minLength: 0)
                text
                AvatarBadge(code: code, size: 42)
            }
        }
        .padding(8)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.stroke))
    }

    private func whoTag(_ who: String) -> some View {
        Text(who)
            .font(.system(size: 9, weight: .heavy))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(who == "YOU" ? Theme.gold : Theme.secondaryText, in: Capsule())
    }
}

/// One ball in the over tracker: empty, a run count, a wide or a wicket.
struct BallDot: View {
    let symbol: String?
    var size: CGFloat = 22

    var body: some View {
        Text(symbol ?? "")
            .font(.system(size: size * (symbol?.count ?? 1 > 1 ? 0.4 : 0.5), weight: .bold, design: .rounded))
            .foregroundStyle(symbol == nil ? .clear : symbol == "0" ? Theme.ink : .white)
            .frame(width: size, height: size)
            .background(color, in: Circle())
            .overlay(Circle().stroke(Theme.stroke.opacity(symbol == nil ? 2 : 0), lineWidth: 1))
    }

    private var color: Color {
        switch symbol {
        case nil: .clear
        case "W": Theme.leather
        case "6": Theme.gold
        case "4": Theme.turf
        case "0": Theme.quiet
        case "wd": Theme.violet
        default: Theme.primary
        }
    }
}

private struct CommentaryTicker: View {
    let event: BallEvent?
    var compact = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "mic.fill")
                .foregroundStyle(Theme.gold)
            if let event {
                (Text("\(event.overText)  ").bold().foregroundColor(Theme.gold) + Text(event.commentary))
                    .font(.footnote)
                    .lineLimit(compact ? 2 : 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(event.id)
                    .transition(.opacity)
            } else {
                Text("Here we go…")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minHeight: compact ? 34 : 48, alignment: .top)
        .padding(10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        .animation(.easeInOut(duration: 0.25), value: event?.id)
    }
}

// MARK: - Result banner

struct ResultBanner: View {
    let phase: PlayPhase
    let now: Date

    var body: some View {
        if case .result(let event, _, let contact) = phase {
            let elapsed = now.timeIntervalSince(contact)
            let pop = min(1, max(0, elapsed) * 5)
            let scale = 0.6 + 0.4 * pop + (pop >= 1 ? 0 : 0.15 * sin(pop * .pi))
            let isSix = event.result == .six
            // A six burns: fire-gradient letters, a hot glow and a flicker.
            let flicker = isSix ? 1 + 0.025 * sin(elapsed * 31) * sin(elapsed * 9) : 1
            VStack(spacing: 6) {
                Text(event.result.headline)
                    .font(.system(size: event.result.runs >= 4 || event.result.isWicket ? 46 : 30, weight: .black, design: .rounded))
                    .foregroundStyle(isSix ? AnyShapeStyle(Self.fire) : AnyShapeStyle(color(for: event.result)))
                    .shadow(color: isSix ? Color(red: 1, green: 0.45, blue: 0.05).opacity(0.95) : .black.opacity(0.6),
                            radius: isSix ? 14 : 6, y: isSix ? 0 : 3)
                    .shadow(color: .black.opacity(isSix ? 0.45 : 0), radius: 3, y: 2)
                    .scaleEffect(flicker)
                if case .caught(let who) = event.result {
                    Text("by \(who)")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 4)
                }
                if event.timing != .left, event.result != .wide {
                    Text(event.timing.label)
                        .font(.caption.weight(.heavy))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(timingColor(event.timing).opacity(0.85), in: Capsule())
                        .foregroundStyle(Theme.pitchDark)
                }
            }
            .scaleEffect(scale)
            .opacity(elapsed < 0 ? 0 : 1)
            .offset(y: -20)
            .allowsHitTesting(false)
        }
    }

    private static let fire = LinearGradient(
        colors: [Color(red: 1, green: 0.98, blue: 0.75), Color(red: 1, green: 0.82, blue: 0.25), Color(red: 1, green: 0.45, blue: 0.08)],
        startPoint: .top, endPoint: .bottom
    )

    private func color(for result: ShotResult) -> Color {
        switch result {
        case .six: Color(red: 1, green: 0.8, blue: 0.25)
        case .four: Color(red: 0.4, green: 0.95, blue: 0.55)
        case .bowled, .lbw, .caught: Color(red: 1, green: 0.35, blue: 0.3)
        case .wide: Color(red: 0.8, green: 0.75, blue: 1)
        default: .white
        }
    }

    private func timingColor(_ timing: ShotTiming) -> Color {
        switch timing {
        case .perfect: Theme.gold
        case .good: Theme.turf
        case .early, .late: Theme.sky
        case .missed, .left: Theme.leather
        }
    }
}

// MARK: - Controls

private struct BattingControls: View {
    let viewModel: CricketGameViewModel
    let onUse: () -> Void

    var body: some View {
        let active = viewModel.shotButtonsActive
        HStack(spacing: 12) {
            PressButton(title: "DRIVE", subtitle: "Along the ground · 1–4", symbol: "arrow.up", color: Theme.primary,
                        enabled: active) {
                onUse()
                viewModel.swing(.drive)
            }
            PressButton(title: "LOFT", subtitle: "In the air · 4 / 6, can be caught", symbol: "arrow.up.right", color: Theme.leather,
                        enabled: active) {
                onUse()
                viewModel.swing(.loft)
            }
        }
    }
}

private struct BowlingControls: View {
    @Bindable var viewModel: CricketGameViewModel
    let onUse: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(BowlingPlan.allCases) { plan in
                    Chip(title: plan.title, symbol: plan.symbol, selected: viewModel.plan == plan) {
                        viewModel.plan = plan
                    }
                }
            }
            HStack(spacing: 6) {
                Text("Line")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.secondaryText)
                ForEach(DeliveryLine.allCases, id: \.self) { line in
                    Chip(title: line.shortName, symbol: nil, selected: viewModel.line == line) {
                        viewModel.line = line
                    }
                }
            }
            Text(viewModel.plan.hint)
                .font(.caption2)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            BowlButton(viewModel: viewModel) {
                onUse()
                viewModel.bowl()
            }
        }
    }
}

private struct Chip: View {
    let title: String
    let symbol: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.caption2) }
                Text(title)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(selected ? .white : Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(selected ? Theme.leather : Theme.card, in: Capsule())
            .overlay(Capsule().stroke(selected ? .clear : Theme.stroke))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Tap to let the ball go: the needle's position on the meter decides how well it comes out.
private struct BowlButton: View {
    let viewModel: CricketGameViewModel
    let action: () -> Void

    @State private var isPressed = false

    var body: some View {
        let enabled = viewModel.canBowl
        VStack(spacing: 6) {
            HStack {
                Label("BOWL", systemImage: "figure.cricket")
                    .font(.title3.weight(.heavy))
                Spacer()
                Text(enabled ? "Tap with the needle in the green" : "Waiting for the next ball…")
                    .font(.caption2.weight(.semibold))
                    .opacity(0.85)
            }
            TimelineView(.animation(minimumInterval: nil, paused: !enabled)) { timeline in
                AccuracyMeter(position: viewModel.meterPosition(at: timeline.date))
            }
            .frame(height: 16)
        }
        .foregroundStyle(Theme.pitchDark)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Theme.leather.opacity(enabled ? 1 : 0.55), in: RoundedRectangle(cornerRadius: 18))
        .scaleEffect(isPressed ? 0.97 : 1)
        .animation(.easeOut(duration: 0.08), value: isPressed)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !isPressed else { return }
                    isPressed = true
                    action()
                }
                .onEnded { _ in isPressed = false }
        )
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }
}

private struct AccuracyMeter: View {
    /// 0…1, 0.5 = dead centre; nil when not aiming.
    let position: Double?

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            ZStack(alignment: .leading) {
                Capsule().fill(.black.opacity(0.3))
                zone(width: 0.72, color: Theme.gold.opacity(0.55), w: w)
                zone(width: 0.45, color: Color(red: 0.55, green: 0.9, blue: 0.5).opacity(0.75), w: w)
                zone(width: 0.18, color: Color(red: 0.3, green: 1, blue: 0.45), w: w)
                if let position {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(.white)
                        .frame(width: 5, height: h + 6)
                        .shadow(color: .black.opacity(0.4), radius: 2)
                        .offset(x: CGFloat(position) * w - 2.5)
                }
            }
        }
    }

    private func zone(width: Double, color: Color, w: CGFloat) -> some View {
        Rectangle()
            .fill(color)
            .frame(width: CGFloat(width) * w)
            .offset(x: CGFloat((1 - width) / 2) * w)
    }
}

/// Fires on touch-down (not touch-up) so the swing lands exactly when the finger does.
struct PressButton: View {
    let title: String
    let subtitle: String
    let symbol: String
    let color: Color
    var enabled = true
    let action: () -> Void

    @State private var isPressed = false

    var body: some View {
        VStack(spacing: 4) {
            Label(title, systemImage: symbol)
                .font(.title3.weight(.heavy))
            Text(subtitle)
                .font(.caption2.weight(.semibold))
                .opacity(0.85)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(Theme.pitchDark)
        .frame(maxWidth: .infinity, minHeight: 74)
        .padding(.horizontal, 6)
        .background(color.opacity(enabled ? 1 : 0.55), in: RoundedRectangle(cornerRadius: 18))
        .scaleEffect(isPressed ? 0.95 : 1)
        .animation(.easeOut(duration: 0.08), value: isPressed)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !isPressed else { return }
                    isPressed = true
                    action()
                }
                .onEnded { _ in isPressed = false }
        )
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }
}

// MARK: - Toss

private struct TossCard: View {
    let viewModel: CricketGameViewModel
    let onClose: () -> Void

    var body: some View {
        let setup = viewModel.setup
        VStack(spacing: 16) {
            Text("THE TOSS")
                .font(.caption.weight(.heavy))
                .kerning(1.5)
                .foregroundStyle(Theme.primary)
            HStack(spacing: 14) {
                team(setup.team, tag: "YOU")
                Text("vs")
                    .font(.headline)
                    .foregroundStyle(Theme.secondaryText)
                team(setup.opponent, tag: "CPU")
            }
            Text(setup.formatLine + " · " + setup.difficulty.title)
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)

            TimelineView(.animation(minimumInterval: nil, paused: viewModel.tossStep != .flipping)) { timeline in
                Coin(face: viewModel.tossLanded ?? viewModel.tossCall ?? .heads,
                     spin: viewModel.tossStep == .flipping ? timeline.date.timeIntervalSinceReferenceDate : nil)
            }
            .frame(width: 92, height: 92)

            switch viewModel.tossStep {
            case .call:
                Text("Call it!")
                    .font(.title3.bold())
                HStack(spacing: 12) {
                    ForEach(TossCall.allCases) { call in
                        Button(call.title) { viewModel.callToss(call) }
                            .buttonStyle(PrimaryButtonStyle())
                    }
                }
            case .flipping:
                Text("You called \(viewModel.tossCall?.title ?? "")…")
                    .font(.title3.bold())
                    .frame(height: 52)
            case .landed:
                Text("It's \(viewModel.tossLanded?.title ?? "")!")
                    .font(.title3.bold())
                if let toss = viewModel.toss {
                    Text(toss.text(user: setup.team, opponent: setup.opponent))
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.secondaryText)
                    Text(toss.userBatsFirst ? "You bat first" : "You bowl first")
                        .font(.headline)
                        .foregroundStyle(Theme.leather)
                    Button("Start match") { viewModel.beginMatch() }
                        .buttonStyle(PrimaryButtonStyle())
                } else {
                    Text("You won the toss! Bat or bowl?")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.primary)
                    HStack(spacing: 12) {
                        Button("Bat first") { viewModel.elect(bat: true) }
                            .buttonStyle(PrimaryButtonStyle())
                        Button("Bowl first") { viewModel.elect(bat: false) }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                }
            }
            Button("Not now", action: onClose)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(24)
        .frame(maxWidth: 420)
        .background(Theme.pitchDark, in: RoundedRectangle(cornerRadius: 26))
        .overlay(RoundedRectangle(cornerRadius: 26).stroke(Theme.gold.opacity(0.4)))
        .animation(.snappy, value: viewModel.tossStep)
    }

    private func team(_ nation: CricketNation, tag: String) -> some View {
        VStack(spacing: 4) {
            AvatarBadge(code: nation.code, size: 64)
            Text(nation.short)
                .font(.headline)
            Text(tag)
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(tag == "YOU" ? Theme.gold : Theme.secondaryText, in: Capsule())
        }
        .frame(maxWidth: .infinity)
    }
}

private struct Coin: View {
    let face: TossCall
    /// Seconds (any epoch) while spinning; nil when still.
    let spin: Double?

    var body: some View {
        let angle = spin.map { ($0 * 900).truncatingRemainder(dividingBy: 360) } ?? 0
        let showingBack = angle > 90 && angle < 270
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [Color(red: 1, green: 0.86, blue: 0.45), Color(red: 0.78, green: 0.55, blue: 0.15)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle()
                .stroke(Color(red: 0.6, green: 0.4, blue: 0.1), lineWidth: 4)
                .padding(6)
            Text(spin == nil ? (face == .heads ? "H" : "T") : (showingBack ? "T" : "H"))
                .font(.system(size: 38, weight: .black, design: .rounded))
                .foregroundStyle(Color(red: 0.5, green: 0.32, blue: 0.05))
                .scaleEffect(x: showingBack ? -1 : 1)
        }
        .rotation3DEffect(.degrees(angle), axis: (x: 1, y: 0, z: 0))
        .offset(y: spin == nil ? 0 : -CGFloat(abs(sin((spin ?? 0) * 2.4))) * 18)
        .shadow(color: .black.opacity(0.25), radius: 6, y: 4)
        .accessibilityLabel(spin == nil ? face.title : "Coin in the air")
    }
}

// MARK: - Innings break

private struct InningsBreakCard: View {
    let viewModel: CricketGameViewModel

    var body: some View {
        if let match = viewModel.match {
            let first = match.first
            let target = first.runs + 1
            let chasing = first.bowling
            VStack(spacing: 14) {
                Text("INNINGS BREAK")
                    .font(.caption.weight(.heavy))
                    .kerning(1.5)
                    .foregroundStyle(Theme.primary)
                HStack(spacing: 10) {
                    AvatarBadge(code: first.batting.code, size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(first.batting.short) \(first.scoreText)")
                            .font(.title.weight(.heavy).monospacedDigit())
                        Text("\(first.oversText) overs · \(first.fours)×4 · \(first.sixes)×6\(first.wides > 0 ? " · \(first.wides) wides" : "")")
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                HStack(spacing: 5) {
                    ForEach(first.events) { event in
                        BallDot(symbol: event.result.symbol, size: 20)
                    }
                }
                Text("\(chasing.flag) \(chasing.short) need \(target) off \(first.maxBalls) balls")
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                Text(first.userIsBatting ? "Now you bowl. Defend \(first.runs)!" : "Now you bat. Chase \(target)!")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.leather)
                Button(first.userIsBatting ? "Start bowling" : "Start batting") { viewModel.startSecondInnings() }
                    .buttonStyle(PrimaryButtonStyle())
            }
            .padding(24)
            .frame(maxWidth: 420)
            .background(Theme.pitchDark, in: RoundedRectangle(cornerRadius: 26))
            .overlay(RoundedRectangle(cornerRadius: 26).stroke(Theme.gold.opacity(0.4)))
        }
    }
}

// MARK: - Match over

private struct MatchOverCard: View {
    let viewModel: CricketGameViewModel
    let onPlayAgain: () -> Void
    let onClose: () -> Void

    var body: some View {
        let result = viewModel.result
        VStack(spacing: 14) {
            Text(title(result?.outcome))
                .font(.system(size: 32, weight: .black, design: .rounded))
                .foregroundStyle(result?.outcome == .won ? Theme.gold : Theme.chalk)
            if let result {
                Text(result.summary)
                    .font(.headline)
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
            }
            if let match = viewModel.match {
                VStack(spacing: 6) {
                    ForEach(match.innings, id: \.number) { innings in
                        HStack {
                            Text("\(innings.batting.flag) \(innings.batting.short)")
                                .font(.subheadline.weight(.bold))
                            if innings.userIsBatting {
                                Text("YOU")
                                    .font(.system(size: 9, weight: .heavy))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Theme.gold, in: Capsule())
                            }
                            Spacer()
                            Text("\(innings.scoreText) (\(innings.oversText))")
                                .font(.subheadline.weight(.heavy).monospacedDigit())
                        }
                    }
                }
                .padding(12)
                .background(Theme.cardStrong, in: RoundedRectangle(cornerRadius: 14))

                if viewModel.isNewHighScore {
                    Label("New personal best!", systemImage: "trophy.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Theme.gold)
                }

                if let batting = match.userBatting {
                    statRow("Your batting", [
                        ("\(batting.batterRuns)", "Runs"), ("\(batting.ballsFaced)", "Balls"), ("\(batting.fours)", "4s"),
                        ("\(batting.sixes)", "6s"), (String(format: "%.0f", batting.strikeRate), "SR"),
                    ])
                }
                if let bowling = match.userBowling {
                    statRow("Your bowling", [
                        (bowling.oversText, "Overs"), ("\(bowling.runs)", "Runs"), ("\(bowling.wickets)", "Wkts"),
                        ("\(bowling.dots)", "Dots"), ("\(bowling.wides)", "Wides"),
                    ])
                }
            }

            Button("Play again", action: onPlayAgain)
                .buttonStyle(PrimaryButtonStyle())
            HStack(spacing: 12) {
                ShareLink(item: viewModel.shareText) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(SecondaryButtonStyle())
                Button("Done", action: onClose)
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(22)
        .frame(maxWidth: 440)
        .background(Theme.pitchDark, in: RoundedRectangle(cornerRadius: 26))
        .overlay(RoundedRectangle(cornerRadius: 26).stroke(Theme.gold.opacity(0.4)))
    }

    private func title(_ outcome: GameResult.Outcome?) -> String {
        switch outcome {
        case .won: "YOU WON! 🏆"
        case .tied: "TIED!"
        case .lost: "YOU LOST"
        case nil: "MATCH OVER"
        }
    }

    private func statRow(_ title: String, _ stats: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.caption2.weight(.heavy))
                .foregroundStyle(Theme.secondaryText)
            HStack {
                ForEach(Array(stats.enumerated()), id: \.offset) { _, stat in
                    VStack(spacing: 1) {
                        Text(stat.0)
                            .font(.headline.monospacedDigit())
                        Text(stat.1)
                            .font(.caption2)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }
}
