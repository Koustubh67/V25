import SwiftUI
import Testing
import UIKit
@testable import Lofomatix

/// Renders the main screens off-screen. Always checks they render; with `TEST_RUNNER_SNAPSHOT_DIR=/some/dir`
/// on `xcodebuild test` the PNGs are written there for a visual check.
@Suite("Rendered screens", .serialized)
@MainActor
struct RenderedScreenTests {
    static let phone = CGSize(width: 393, height: 852)

    private func render<V: View>(_ view: V, _ name: String, size: CGSize = phone) -> UIImage? {
        // UIKit views don't render off-screen, so the LIVE dot is drawn still.
        let renderer = ImageRenderer(content: view.environment(\.livePulse, false).frame(width: size.width, height: size.height))
        renderer.scale = 2
        let image = renderer.uiImage
        if let image, let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] {
            try? image.pngData()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
        return image
    }

    private func nation(_ code: String) -> CricketNation {
        CricketNation.named(code) ?? .india
    }

    @Test func everyNationHasAnAvatar() {
        for nation in CricketNation.withAvatars {
            #expect(PlayerAvatar.image(code: nation.code, style: .full) != nil, "full avatar for \(nation.code)")
            #expect(PlayerAvatar.image(code: nation.code, style: .head) != nil, "head avatar for \(nation.code)")
        }
    }

    @Test func gameScreen() {
        let container = AppContainer.mock(signedIn: true)
        let setup = GameSetup.twoOvers(team: nation("PK"), opponent: nation("IN"), difficulty: .pro)
        let view = CricketGameView(viewModel: container.makeGameViewModel(setup: setup))
            .environment(container)
        #expect(render(view, "r5-game-toss") != nil)
    }

    /// The batter slid across the crease for a ball outside off: on guard (gold ring), in line (green), wrong way (red).
    @Test func lineUpFrames() {
        let t0 = Date(timeIntervalSinceReferenceDate: 1_000)
        let offside = Delivery(length: .full, line: .outsideOff, speedKph: 140, travelTime: 0.9, swing: 0.3, isSlowerBall: false)
        let frames: [(String, Double)] = [("guard", 0), ("in-line", offside.arrivalLateral), ("wrong-way", -BattingEngine.stanceLimit)]
        for (name, shift) in frames {
            let state = PitchSceneState(camera: .batting, battingCode: "IN", bowlingCode: "PK",
                                        phase: .inFlight(release: t0.addingTimeInterval(-0.84)), delivery: offside,
                                        hitWindow: 0.11, batterShift: shift)
            #expect(render(PitchScene(state: state, now: t0), "r14-lineup-\(name)", size: CGSize(width: 369, height: 470)) != nil)
        }
        // Get set: the bowler waits at his mark, the ball's line is marked on the crease, the batter slides onto it.
        for (name, shift) in [("guard", 0.0), ("in-line", offside.arrivalLateral)] {
            let state = PitchSceneState(camera: .batting, battingCode: "IN", bowlingCode: "PK", phase: .waiting,
                                        delivery: offside, hitWindow: 0.11, batterShift: shift, lineMarker: true)
            #expect(render(PitchScene(state: state, now: t0), "r15-getset-\(name)", size: CGSize(width: 369, height: 470)) != nil)
        }
    }

    /// The big moments as the player sees them: the scene, the celebration over it and the banner on top.
    @Test func celebrationFrames() {
        let t0 = Date(timeIntervalSinceReferenceDate: 3_000)
        let delivery = Delivery(length: .goodLength, line: .stumps, speedKph: 142, travelTime: 0.9, swing: 0.2, isSlowerBall: false)
        func ball(_ result: ShotResult, _ shot: ShotType?, _ timing: ShotTiming, direction: Double, distance: Double) -> BallEvent {
            BallEvent(id: 1, ball: 1, delivery: delivery, shot: shot, timing: timing, result: result,
                      direction: direction, distance: distance, commentary: "")
        }
        let six = ball(.six, .loft, .perfect, direction: 0.3, distance: 1.3)
        let four = ball(.four, .drive, .good, direction: -0.4, distance: 1.1)
        let bowled = ball(.bowled, nil, .left, direction: 0, distance: 0)
        let caught = ball(.caught("long-on"), .loft, .early, direction: -0.2, distance: 0.9)
        let kit = TeamKit.colors("IN")
        let colors = [kit.shirt, kit.trim, Theme.gold, Color.white, Color(red: 0.4, green: 0.95, blue: 0.55)]
        let frames: [(String, BallEvent, Celebration, Double)] = [
            ("six-early", six, .six, 0.25),
            ("six-blaze", six, .six, 0.7),
            ("six-embers", six, .six, 1.6),
            ("four-burst", four, .four, 0.3),
            ("four-falling", four, .four, 1.1),
            ("duck-walks-on", bowled, .out(runs: 0, balls: 3), 0.7),
            ("duck", bowled, .out(runs: 0, balls: 3), 1.5),
            ("golden-duck", bowled, .out(runs: 0, balls: 1), 1.5),
            ("out-for-23", caught, .out(runs: 23, balls: 11), 1.5),
            ("duck-walks-off", bowled, .out(runs: 0, balls: 3), 2.4),
        ]
        for (name, event, celebration, elapsed) in frames {
            let contact = t0.addingTimeInterval(-elapsed)
            let phase = PlayPhase.result(event, release: contact.addingTimeInterval(-0.85), contact: contact)
            let state = PitchSceneState(camera: .batting, battingCode: "IN", bowlingCode: "PK", phase: phase, delivery: delivery,
                                        swingAt: event.shot == nil ? nil : contact, swingShot: event.shot, hitWindow: 0.11)
            let view = ZStack {
                PitchScene(state: state, now: t0)
                CelebrationLayer(celebration: celebration, elapsed: elapsed, colors: colors)
                ResultBanner(phase: phase, now: t0)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
            #expect(render(view, "r16-\(name)", size: CGSize(width: 369, height: 470)) != nil)
        }
    }

    /// Key moments of a ball from both cameras, so the players' actions can be checked by eye.
    @Test func pitchFrames() {
        let t0 = Date(timeIntervalSinceReferenceDate: 1_000)
        let delivery = Delivery(length: .goodLength, line: .stumps, speedKph: 142, travelTime: 0.9, swing: 0.2, isSlowerBall: false)
        let yorker = Delivery(length: .yorker, line: .stumps, speedKph: 145, travelTime: 0.85, swing: 0, isSlowerBall: false)
        let six = BallEvent(id: 1, ball: 1, delivery: delivery, shot: .loft, timing: .perfect, result: .six,
                            direction: 0.3, distance: 1.3, commentary: "")
        let bowled = BallEvent(id: 1, ball: 1, delivery: yorker, shot: nil, timing: .left, result: .bowled,
                               direction: 0, distance: 0, commentary: "")
        let caught = BallEvent(id: 1, ball: 1, delivery: delivery, shot: .loft, timing: .early, result: .caught("long-on"),
                               direction: -0.2, distance: 0.9, commentary: "")
        func state(_ camera: PitchSceneState.Camera, _ phase: PlayPhase, _ d: Delivery? = nil, swing: Date? = nil,
                   shot: ShotType? = nil) -> PitchSceneState {
            PitchSceneState(camera: camera, battingCode: camera == .batting ? "IN" : "AU", bowlingCode: camera == .batting ? "PK" : "IN",
                            phase: phase, delivery: d, swingAt: swing, swingShot: shot,
                            hitWindow: camera == .batting ? 0.11 : nil, aim: camera == .bowling ? (0.95, 0) : nil)
        }
        let release = t0.addingTimeInterval(-0.5)
        let frames: [(String, PitchSceneState, Date)] = [
            ("bat-1-runup", state(.batting, .runUp(start: t0.addingTimeInterval(-0.55))), t0),
            ("bat-2-delivery-stride", state(.batting, .runUp(start: t0.addingTimeInterval(-0.95))), t0),
            ("bat-3-in-flight", state(.batting, .inFlight(release: release), delivery), t0),
            ("bat-4-loft", state(.batting, .result(six, release: t0.addingTimeInterval(-1.1), contact: t0.addingTimeInterval(-0.2)),
                                 delivery, swing: t0.addingTimeInterval(-0.2), shot: .loft), t0),
            ("bat-5-six-signal", state(.batting, .result(six, release: t0.addingTimeInterval(-2.0), contact: t0.addingTimeInterval(-1.1)),
                                       delivery, swing: t0.addingTimeInterval(-1.1), shot: .loft), t0),
            ("bowl-1-aiming", state(.bowling, .aiming(start: t0.addingTimeInterval(-0.3))), t0),
            ("bowl-2-gather", state(.bowling, .runUp(start: t0.addingTimeInterval(-0.8)), yorker), t0),
            ("bowl-3-release", state(.bowling, .inFlight(release: t0.addingTimeInterval(-0.08)), yorker), t0),
            ("bowl-4-bowled", state(.bowling, .result(bowled, release: t0.addingTimeInterval(-1.2), contact: t0.addingTimeInterval(-0.35)),
                                    yorker), t0),
            ("bowl-5-caught", state(.bowling, .result(caught, release: t0.addingTimeInterval(-2.0), contact: t0.addingTimeInterval(-1.1)),
                                    delivery, swing: t0.addingTimeInterval(-1.1), shot: .loft), t0),
        ]
        for (name, scene, now) in frames {
            #expect(render(PitchScene(state: scene, now: now), "r5-scene-\(name)", size: CGSize(width: 369, height: 470)) != nil)
        }
    }

    /// The umpire's signal for every kind of ball, from both cameras, 1.2 s after contact (signals start at 0.6 s).
    @Test func umpireSignals() {
        let t0 = Date(timeIntervalSinceReferenceDate: 2_000)
        let delivery = Delivery(length: .goodLength, line: .stumps, speedKph: 140, travelTime: 0.9, swing: 0, isSlowerBall: false)
        let results: [(String, ShotResult, ShotType?, ShotTiming)] = [
            ("dot", .dot, .drive, .early), ("single", .runs(1), .drive, .good), ("two", .runs(2), .drive, .good),
            ("four", .four, .drive, .perfect), ("six", .six, .loft, .perfect), ("caught", .caught("long-on"), .loft, .early),
            ("lbw", .lbw, nil, .left), ("bowled", .bowled, nil, .left), ("wide", .wide, nil, .left),
        ]
        for camera in [PitchSceneState.Camera.batting, .bowling] {
            for (name, result, shot, timing) in results {
                let event = BallEvent(id: 1, ball: 1, delivery: delivery, shot: shot, timing: timing, result: result,
                                      direction: 0.4, distance: result == .six ? 1.3 : 0.9, commentary: "")
                let state = PitchSceneState(camera: camera, battingCode: "IN", bowlingCode: "AU",
                                            phase: .result(event, release: t0.addingTimeInterval(-2.1), contact: t0.addingTimeInterval(-1.2)),
                                            delivery: delivery, isWide: result == .wide,
                                            swingAt: shot == nil ? nil : t0.addingTimeInterval(-1.2), swingShot: shot)
                let tag = camera == .batting ? "bat" : "bowl"
                #expect(render(PitchScene(state: state, now: t0), "r10-umpire-\(tag)-\(name)", size: CGSize(width: 369, height: 470)) != nil)
            }
        }
    }

    /// The live next-ball panel (Cricket IQ): fresh, a read waiting for the ball, and after a right read.
    @Test func cricketIQPanel() {
        let defaults = UserDefaults(suiteName: "render.iq.\(UUID().uuidString)")!
        func entry(_ id: String, _ kind: CommentaryKind, runs: Int? = nil) -> CommentaryEntry {
            CommentaryEntry(id: id, ball: "17.\(id.suffix(1))", kind: kind, runs: runs, text: "x", at: nil, innings: 2)
        }
        let fresh = MatchDetailViewModel(matchID: "m1", initial: LiveDecodingTests.sampleMatch(),
                                         repository: MockLiveScoreRepository(), predictions: PredictionStore(defaults: defaults))
        let waiting = MatchDetailViewModel(matchID: "m2", initial: LiveDecodingTests.sampleMatch(),
                                           repository: MockLiveScoreRepository(), predictions: PredictionStore(defaults: defaults))
        waiting.apply([entry("c1", .dot)])
        waiting.predict(.four)
        let settled = MatchDetailViewModel(matchID: "m3", initial: LiveDecodingTests.sampleMatch(),
                                           repository: MockLiveScoreRepository(), predictions: PredictionStore(defaults: defaults))
        settled.apply([entry("c1", .dot)])
        settled.predict(.four)
        settled.apply([entry("c2", .four, runs: 4), entry("c1", .dot)])
        let view = ZStack(alignment: .top) {
            PitchBackground()
            VStack(spacing: 14) {
                CricketIQPanel(viewModel: fresh)
                CricketIQPanel(viewModel: waiting)
                CricketIQPanel(viewModel: settled)
            }
            .padding(16)
        }
        #expect(render(view, "r10-cricket-iq") != nil)
    }

    @Test func playerFigures() {
        let kits = ["IN", "PK", "AU", "EN", "ZA", "WI"]
        let sheet = Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.13, green: 0.42, blue: 0.2)))
            let poses: [BatterPose] = [.stance, .backlift, .driveContact, .driveFinish, .loftContact, .loftFinish, .leave, .out]
            for (i, pose) in poses.enumerated() {
                Figures.batter(context, base: CGPoint(x: 50 + CGFloat(i) * 92, y: 190), height: 150, facing: 1, pose: pose,
                               kit: .team(kits[i % kits.count]))
            }
            for (i, arm) in [0.0, 0.5, 0.8, 1.0, 1.4, 1.85].enumerated() {
                var a = Figures.BowlerAnim()
                a.arm = arm * .pi
                a.frontArm = arm > 0.3 ? 1 : 0
                a.pull = arm >= 1 ? 1 : 0
                a.follow = arm > 1 ? min(1, (arm - 1) / 0.85) : 0
                a.lean = arm >= 1 ? 0.6 : 0
                a.ballInHand = arm <= 1
                Figures.bowler(context, base: CGPoint(x: 60 + CGFloat(i) * 120, y: 400), height: 150, anim: a,
                               towardCamera: i % 2 == 0, kit: .team(kits[(i + 1) % kits.count]))
            }
            Figures.keeper(context, base: CGPoint(x: 80, y: 600), height: 150, rise: 0, kit: .team("NZ"))
            Figures.umpire(context, base: CGPoint(x: 220, y: 600), height: 150, signal: .six, time: 0)
            Figures.umpire(context, base: CGPoint(x: 360, y: 600), height: 150, signal: .out, time: 0)
            Figures.umpire(context, base: CGPoint(x: 500, y: 600), height: 150, signal: .wide, time: 0, towardCamera: false)
            Figures.nonStriker(context, base: CGPoint(x: 640, y: 600), height: 150, kit: .team("SC"))
        }
        #expect(render(sheet, "r5-figures", size: CGSize(width: 760, height: 640)) != nil)
    }

    @Test func playStageAndHonoursBoard() {
        let hero = ZStack(alignment: .top) {
            PitchBackground()
            VStack(spacing: 16) {
                PitchStage(team: nation("AU"), opponent: nation("EN"))
                HonoursBoardRecords(records: GameRecords(), predictions: PredictionStats(made: 12, correct: 7, streak: 2, bestStreak: 4))
            }
            .padding(16)
        }
        #expect(render(hero, "r8-play-stage") != nil)
    }

    @Test func playerCards() {
        let cards = ZStack(alignment: .top) {
            PitchBackground()
            VStack(spacing: 16) {
                PlayerCard(username: "CoverDrive99", countryCode: "IN", kitCode: "IN") {}
                PlayerCard(username: "BaggyGreen", countryCode: "AU", kitCode: "AU") {}
            }
            .padding(16)
        }
        #expect(render(cards, "r8-player-cards") != nil)
    }

    @Test func guestSetupScreen() {
        let container = AppContainer.mock()
        let view = GuestSetupView().environment(SessionViewModel(auth: container.auth, users: container.users))
        #expect(render(view, "r5-guest-setup") != nil)
    }

    @Test func onboardingPages() {
        let container = AppContainer.mock()
        let defaults = UserDefaults(suiteName: "render.onboarding.\(UUID().uuidString)")!
        let favorites = FavoriteTeamsStore(defaults: defaults, regionCode: "IN")
        for page in OnboardingViewModel.Page.allCases {
            let model = OnboardingViewModel(favorites: favorites, defaults: defaults)
            model.page = page
            if page == .teams {
                model.toggle("AU")
                model.toggle("NP")
            }
            let view = OnboardingView(model: model, paged: false) {}.environment(container)
            #expect(render(view, "r7-onboarding-\(page.rawValue + 1)") != nil)
            #expect(render(view, "r7-onboarding-\(page.rawValue + 1)-se", size: CGSize(width: 375, height: 667)) != nil)
        }
    }

    /// One of each match form, so they can be compared by eye (none should look like another).
    @Test func matchForms() {
        let live = LiveDecodingTests.sampleMatch()
        let forms = ZStack(alignment: .top) {
            PitchBackground()
            VStack(alignment: .leading, spacing: 14) {
                MyTeamsBarPreview()
                FloodlitMatchBoard(match: live)
                MatchTickerPill(match: MockLiveScoreRepository.result)
                BoardList(items: [live]) { ScoreboardRow(match: $0) }
                FixtureTimelineRow(match: MockLiveScoreRepository.tourOpener, isFirst: true, isLast: true, showsDay: true)
                ResultLine(match: MockLiveScoreRepository.result)
            }
            .padding(16)
        }
        #expect(render(forms, "r8-match-forms", size: CGSize(width: 393, height: 1100)) != nil)

        let series = ZStack(alignment: .top) {
            PitchBackground()
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    SeriesPennant(series: MockSeriesRepository.series[0])
                    SeriesPennant(series: MockSeriesRepository.series[3])
                }
                BoardList(items: Array(MockSeriesRepository.series.prefix(3))) { SeriesRow(series: $0) }
                DayHeading(day: Date())
                HStack(spacing: 6) {
                    ForEach(["0", "1", "2", "4", "6", "W", "wd", "nb", "lb"], id: \.self) { BallToken(label: $0, size: 34) }
                }
                SeamDivider()
            }
            .padding(16)
        }
        #expect(render(series, "r8-series-and-marks") != nil)
    }
}

/// The My teams bar needs the live feed in the environment.
private struct MyTeamsBarPreview: View {
    let feed: LiveMatchesViewModel = {
        let defaults = UserDefaults(suiteName: "render.\(UUID().uuidString)")!
        let favorites = FavoriteTeamsStore(defaults: defaults, regionCode: "IN")
        favorites.set(["IN", "PK", "AU"])
        return LiveMatchesViewModel(repository: MockLiveScoreRepository(), favorites: favorites)
    }()

    var body: some View {
        MyTeamsBar()
            .environment(feed)
            .environment(AppCoordinator())
    }
}
