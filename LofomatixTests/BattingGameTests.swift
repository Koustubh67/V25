import Foundation
import Testing
@testable import Lofomatix

private func setup(balls: Int = 6, wickets: Int = 2, seed: UInt64 = 42) -> GameSetup {
    GameSetup(kind: .superOver, title: "Test", balls: balls, wickets: wickets,
              team: .india, opponent: .pakistan, difficulty: .pro, seed: seed)
}

private func chase(target: Int, balls: Int = 6, wickets: Int = 2) -> GameSetup {
    var s = setup(balls: balls, wickets: wickets)
    s.kind = .live
    s.chaseTarget = target
    return s
}

private let goodLength = Delivery(length: .goodLength, line: .stumps, speedKph: 140, travelTime: 0.9, swing: 0, isSlowerBall: false)

private func event(_ result: ShotResult, id: Int = 1, ball: Int = 1) -> BallEvent {
    BallEvent(id: id, ball: ball, delivery: goodLength, shot: .drive, timing: .good, result: result,
              direction: 0, distance: 0.5, commentary: "")
}

/// Records `results` into the current innings, numbering legal balls the way the game does.
private func play(_ match: inout MatchGameState, _ results: [ShotResult]) {
    for result in results {
        let innings = match.current
        match.record(event(result, id: innings.nextDeliveryID, ball: innings.nextBall))
    }
}

private func toss(userWins: Bool, winnerBats: Bool) -> TossOutcome {
    TossOutcome(call: .heads, landed: userWins ? .heads : .tails, winnerBats: winnerBats)
}

@Suite("Batting engine")
struct BattingEngineTests {
    @Test("Timing windows (Pro)", arguments: [
        (0.0, ShotTiming.perfect), (0.05, .perfect), (-0.05, .perfect),
        (0.08, .good), (-0.11, .good),
        (0.15, .late), (-0.15, .early),
        (0.3, .missed), (-0.4, .missed),
    ])
    func timingWindows(offset: Double, expected: ShotTiming) {
        let engine = BattingEngine(difficulty: .pro, seed: 1)
        #expect(engine.timing(offset: offset) == expected)
    }

    @Test func easyWidensAndLegendNarrowsTheWindows() {
        #expect(BattingEngine(difficulty: .easy, seed: 1).timing(offset: 0.06) == .perfect)
        #expect(BattingEngine(difficulty: .pro, seed: 1).timing(offset: 0.06) == .good)
        #expect(BattingEngine(difficulty: .legend, seed: 1).timing(offset: 0.045) == .good)
    }

    @Test func sameSeedSameMatch() {
        var a = BattingEngine(difficulty: .pro, seed: 7)
        var b = BattingEngine(difficulty: .pro, seed: 7)
        for ball in 0..<12 {
            let da = a.nextDelivery(ballIndex: ball, totalBalls: 12)
            let db = b.nextDelivery(ballIndex: ball, totalBalls: 12)
            #expect(da == db)
            let ea = a.resolve(da, swing: (.loft, 0.02), id: ball + 1, ball: ball + 1, bowlingTeam: "PAK")
            let eb = b.resolve(db, swing: (.loft, 0.02), id: ball + 1, ball: ball + 1, bowlingTeam: "PAK")
            #expect(ea == eb)
        }
    }

    @Test func deliveriesStayPlayable() {
        for difficulty in GameDifficulty.allCases {
            var engine = BattingEngine(difficulty: difficulty, seed: 99)
            for ball in 0..<300 {
                let d = engine.nextDelivery(ballIndex: ball % 18, totalBalls: 18)
                #expect((0.62...1.4).contains(d.travelTime))
                #expect((-1...1).contains(d.swing))
            }
        }
    }

    @Test func perfectTimingNeverGetsYouOut() {
        var engine = BattingEngine(difficulty: .pro, seed: 3)
        for ball in 0..<500 {
            let d = engine.nextDelivery(ballIndex: ball % 12, totalBalls: 12)
            for shot in [ShotType.drive, .loft] {
                let e = engine.resolve(d, swing: (shot, 0.01), id: 1, ball: 1, bowlingTeam: "PAK")
                #expect(!e.result.isWicket)
                #expect(e.result.runs >= 1)
                if shot == .drive { #expect(e.result != .six) }
            }
        }
    }

    @Test func aWellTimedLoftUsuallyGoesForSix() {
        var engine = BattingEngine(difficulty: .pro, seed: 11)
        let full = Delivery(length: .full, line: .stumps, speedKph: 140, travelTime: 0.9, swing: 0, isSlowerBall: false)
        let fullToss = Delivery(length: .fullToss, line: .stumps, speedKph: 120, travelTime: 1.0, swing: 0, isSlowerBall: true)
        for d in [full, fullToss] {
            let sixes = (0..<400).filter { _ in engine.resolve(d, swing: (.loft, 0), id: 1, ball: 1, bowlingTeam: "PAK").result == .six }.count
            #expect(sixes > 300)
        }
    }

    @Test func aFullTossNeverHitsTheStumps() {
        var engine = BattingEngine(difficulty: .pro, seed: 4)
        let fullToss = Delivery(length: .fullToss, line: .stumps, speedKph: 120, travelTime: 1.0, swing: 0, isSlowerBall: true)
        for _ in 0..<200 {
            #expect(!engine.resolve(fullToss, swing: nil, id: 1, ball: 1, bowlingTeam: "PAK").result.isWicket)
        }
    }

    @Test func leavingWideBallsIsSafeButLeavingStraightOnesIsNot() {
        var engine = BattingEngine(difficulty: .pro, seed: 5)
        let wide = Delivery(length: .goodLength, line: .outsideOff, speedKph: 140, travelTime: 0.9, swing: 0, isSlowerBall: false)
        for _ in 0..<200 {
            let left = engine.resolve(wide, swing: nil, id: 1, ball: 1, bowlingTeam: "PAK")
            #expect(left.timing == .left)
            #expect(left.result == .dot)
        }
        let outs = (0..<200).filter { _ in engine.resolve(goodLength, swing: nil, id: 1, ball: 1, bowlingTeam: "PAK").result.isWicket }.count
        #expect(outs > 120)
    }

    @Test func commentaryNamesTheBowlingSide() {
        var engine = BattingEngine(difficulty: .pro, seed: 8)
        let d = engine.nextDelivery(ballIndex: 0, totalBalls: 6)
        let e = engine.resolve(d, swing: (.drive, 0), id: 1, ball: 1, bowlingTeam: "PAK")
        #expect(e.commentary.contains("PAK bowler"))
        #expect(e.overText == "0.1")
    }

    @Test func aWideIsOneExtraAndNotALegalBall() {
        var engine = BattingEngine(difficulty: .pro, seed: 8)
        let e = engine.wide(goodLength, id: 3, ball: 2, bowlingTeam: "IND")
        #expect(e.result == .wide)
        #expect(e.result.runs == 1)
        #expect(!e.isLegal)
        #expect(e.result.symbol == "wd")
        #expect(e.overText == "0.2")
        #expect(e.commentary.contains("IND bowler"))
    }

    @Test func theComputerBowlerSometimesBowlsWides() {
        var engine = BattingEngine(difficulty: .pro, seed: 12)
        let deliveries = (0..<1_000).map { engine.nextDelivery(ballIndex: $0 % 12, totalBalls: 12) }
        let wides = deliveries.filter(\.isWide)
        #expect((30...100).contains(wides.count))
        for d in wides {
            // Sprayed past the return crease on a real side, never a bouncer.
            #expect(d.line != .stumps)
            #expect(d.length != .bouncer)
            #expect(abs(d.arrivalLateral) > 0.8)
        }
    }

    @Test func leavingOrMissingAWideIsCalledWide() {
        var engine = BattingEngine(difficulty: .pro, seed: 13)
        for line in [DeliveryLine.legSide, .outsideOff] {
            let wide = Delivery(length: .full, line: line, speedKph: 140, travelTime: 0.9, swing: 0, isSlowerBall: false,
                                isWide: true)
            let left = engine.resolve(wide, swing: nil, stance: 0, id: 4, ball: 3, bowlingTeam: "PAK")
            #expect(left.result == .wide)
            #expect(!left.isLegal)
            #expect(left.ball == 3)
            // From guard it's out of reach: a swing misses, and it's still a wide.
            let swung = engine.resolve(wide, swing: (.drive, 0), stance: 0, id: 5, ball: 3, bowlingTeam: "PAK")
            #expect(swung.result == .wide)
            // Chased all the way across and hit well: not a wide any more.
            let stance = line == .legSide ? -BattingEngine.stanceLimit : BattingEngine.stanceLimit
            let chased = engine.resolve(wide, swing: (.drive, 0), stance: stance, id: 6, ball: 3, bowlingTeam: "PAK")
            #expect(chased.result != .wide)
            #expect(chased.isLegal)
        }
    }
}

@Suite("Innings")
struct InningsStateTests {
    private func innings(target: Int? = nil, balls: Int = 6, wickets: Int = 2) -> InningsState {
        InningsState(number: target == nil ? 1 : 2, batting: .india, bowling: .pakistan, userIsBatting: true,
                     maxBalls: balls, maxWickets: wickets, target: target)
    }

    @Test func widesAddARunButNotABall() {
        var state = innings()
        state.record(event(.wide, id: 1, ball: 1))
        state.record(event(.four, id: 2, ball: 1))
        #expect(state.runs == 5)
        #expect(state.extras == 1)
        #expect(state.batterRuns == 4)
        #expect(state.legalBalls == 1)
        #expect(state.wides == 1)
        #expect(state.nextBall == 2)
        #expect(state.nextDeliveryID == 3)
        #expect(state.thisOver.count == 2)
    }

    @Test func sixLegalBallsEndAnOverInnings() {
        var state = innings()
        for ball in 1...6 { state.record(event(.runs(1), id: ball, ball: ball)) }
        #expect(state.isComplete)
        #expect(state.oversText == "1.0")
        #expect(state.equation == "6/0 after 1.0 ov")
        state.record(event(.six, id: 7, ball: 7)) // ignored once complete
        #expect(state.runs == 6)
    }

    @Test func chaseEquationAndRates() {
        var state = innings(target: 10)
        state.record(event(.six, id: 1, ball: 1))
        #expect(state.runsNeeded == 4)
        #expect(state.equation == "Need 4 off 5 balls")
        #expect(state.requiredRate == 4.8)
        state.record(event(.four, id: 2, ball: 2))
        #expect(state.targetReached)
        #expect(state.isComplete)
        #expect(state.equation == "IND got there with 4 balls to spare")
    }

    @Test func allOut() {
        var state = innings(target: 18)
        state.record(event(.runs(1), id: 1, ball: 1))
        state.record(event(.bowled, id: 2, ball: 2))
        state.record(event(.caught("long-on"), id: 3, ball: 3))
        #expect(state.isComplete)
        #expect(state.wicketsLeft == 0)
        #expect(state.equation == "Fell 16 short")
    }
}

@Suite("Match: toss, two innings, result")
struct MatchGameStateTests {
    @Test("Toss decides who bats first", arguments: [
        (true, true, true), (true, false, false), (false, true, false), (false, false, true),
    ])
    func tossDecidesWhoBats(userWins: Bool, winnerBats: Bool, userBatsFirst: Bool) {
        let outcome = toss(userWins: userWins, winnerBats: winnerBats)
        #expect(outcome.userWon == userWins)
        #expect(outcome.userBatsFirst == userBatsFirst)
        let match = MatchGameState(setup: setup(), toss: outcome)
        #expect(match.current.userIsBatting == userBatsFirst)
        #expect(match.current.batting == (userBatsFirst ? .india : .pakistan))
        #expect(match.current.target == nil)
    }

    @Test func tossText() {
        #expect(toss(userWins: false, winnerBats: false).text(user: .india, opponent: .pakistan)
                == "Pakistan won the toss and chose to bowl")
    }

    @Test func inningsBreakSetsTheTarget() {
        var match = MatchGameState(setup: setup(), toss: toss(userWins: true, winnerBats: true))
        play(&match, [.six, .wide, .four, .dot, .runs(2), .bowled, .runs(1)])
        #expect(match.isInningsBreak)
        #expect(!match.isFinished)
        #expect(match.first.runs == 14)
        #expect(match.target == 15)
        play(&match, [.six]) // ignored during the break
        #expect(match.first.runs == 14)

        match.startSecondInnings()
        #expect(match.current.number == 2)
        #expect(match.current.batting == .pakistan)
        #expect(!match.current.userIsBatting)
        #expect(match.current.target == 15)
        #expect(match.userBatting?.runs == 14)
        #expect(match.userBowling?.number == 2)
    }

    @Test func defendingATotal() {
        var match = MatchGameState(setup: setup(), toss: toss(userWins: true, winnerBats: true))
        play(&match, [.six, .four, .dot, .dot, .runs(1), .dot]) // IND 11
        match.startSecondInnings()
        play(&match, [.four, .dot, .bowled, .runs(1), .dot, .runs(2)]) // PAK 7/1
        let result = try? #require(match.result)
        #expect(result?.outcome == .won)
        #expect(result?.winner == .india)
        #expect(result?.summary == "India won by 4 runs")
    }

    @Test func chasingItDown() {
        var match = MatchGameState(setup: setup(), toss: toss(userWins: true, winnerBats: false))
        play(&match, [.four, .dot, .runs(1), .dot, .dot, .dot]) // PAK 5
        match.startSecondInnings()
        #expect(match.current.userIsBatting)
        play(&match, [.dot, .caught("long-on"), .six])
        #expect(match.isFinished)
        #expect(match.result?.outcome == .won)
        #expect(match.result?.summary == "India won by 1 wicket (3 balls left)")
    }

    @Test func lastBallLossAndTie() {
        // You bat first (they chose to bowl) and make 4; their wide doesn't use up the only ball.
        var lost = MatchGameState(setup: setup(balls: 1), toss: toss(userWins: false, winnerBats: false))
        play(&lost, [.four])
        lost.startSecondInnings()
        play(&lost, [.wide, .four, .six]) // the six comes after the chase is won: ignored
        #expect(lost.second?.runs == 5)
        #expect(lost.result?.outcome == .lost)
        #expect(lost.result?.summary == "Pakistan won by 2 wickets (off the last ball)")

        var tied = MatchGameState(setup: setup(balls: 1), toss: toss(userWins: false, winnerBats: true))
        play(&tied, [.four])
        tied.startSecondInnings()
        play(&tied, [.four])
        #expect(tied.result?.outcome == .tied)
        #expect(tied.result?.summary == "Match tied — 4 apiece")
    }

    @Test func liveChaseIsOneInnings() {
        var match = MatchGameState(chase: chase(target: 10))
        #expect(match.current.userIsBatting)
        #expect(match.current.target == 10)
        play(&match, [.six, .dot, .dot, .dot, .dot, .runs(2)])
        #expect(!match.isInningsBreak)
        #expect(match.isFinished)
        #expect(match.result?.outcome == .lost)
        #expect(match.result?.summary == "Pakistan won by 1 run")
    }

    @Test func liveChaseIsScaledToSixOvers() {
        var match = LiveDecodingTests.sampleMatch()
        match.innings.append(LiveInnings(number: 2, team: .home, runs: 60, wickets: 2, balls: 30, target: 181, declared: false))
        match.status = .live
        let setup = GameSetup.live(match, difficulty: .pro, seed: 1)
        // Need 121 off 90 → scaled to 36 balls.
        #expect(setup?.balls == 36)
        #expect(setup?.chaseTarget == 49)
        #expect(setup?.wickets == 5)
        #expect(setup?.team == .india)
        #expect(setup?.opponent == .pakistan)
        #expect(setup?.isMatch == false)
    }

    @Test func shortLiveChaseIsPlayedAsIs() {
        var match = LiveDecodingTests.sampleMatch()
        match.innings.append(LiveInnings(number: 2, team: .home, runs: 147, wickets: 8, balls: 102, target: 181, declared: false))
        match.status = .live
        let setup = GameSetup.live(match, difficulty: .pro, seed: 1)
        #expect(setup?.chaseTarget == 34)
        #expect(setup?.balls == 18)
        #expect(setup?.wickets == 2)
        #expect(setup?.note == "Live: IND need 34 off 18")
    }

    @Test func formatLines() {
        #expect(GameSetup.superOver(team: .india, opponent: .pakistan, difficulty: .pro).formatLine == "1 over a side · 2 wickets")
        #expect(GameSetup.deathOvers(team: .india, opponent: .pakistan, difficulty: .pro).formatLine == "3 overs a side · 4 wickets")
        #expect(chase(target: 20, balls: 18, wickets: 3).formatLine == "3 overs · 3 wickets in hand")
    }
}

@Suite("Bowling engine")
struct BowlingEngineTests {
    @Test func meterIsATriangleWaveCentredOnHalf() {
        for difficulty in GameDifficulty.allCases {
            let period = BowlingEngine.meterPeriod(difficulty)
            for step in 0..<200 {
                let t = Double(step) * 0.013
                let p = BowlingEngine.meterPosition(elapsed: t, difficulty: difficulty)
                #expect((0...1).contains(p))
                #expect(abs(p - BowlingEngine.meterPosition(elapsed: t + period, difficulty: difficulty)) < 1e-9)
            }
        }
        #expect(BowlingEngine.accuracy(position: 0.5) == 1)
        #expect(BowlingEngine.accuracy(position: 0) == 0)
        #expect(BowlingEngine.accuracy(position: 1) == 0)
    }

    @Test("Release quality", arguments: [
        (1.0, ReleaseQuality.perfect), (0.82, .perfect), (0.7, .good), (0.4, .loose), (0.1, .poor),
    ])
    func releaseQuality(accuracy: Double, expected: ReleaseQuality) {
        #expect(ReleaseQuality(accuracy: accuracy) == expected)
    }

    @Test func theBallComesOutAtThePickedLengthAndLine() {
        var engine = BowlingEngine(difficulty: .pro, seed: 1)
        for plan in BowlingPlan.allCases {
            for line in DeliveryLine.allCases {
                for accuracy in [1.0, 0.7, 0.4, 0.05] {
                    for _ in 0..<40 {
                        let ball = engine.bowl(plan, line: line, accuracy: accuracy)
                        #expect(ball.delivery.length == BowlingEngine.length(for: plan))
                        #expect(ball.delivery.line == line)
                        #expect(ball.delivery.isWide == ball.isWide)
                    }
                }
            }
        }
    }

    @Test func aWaywardReleaseIsEasierToHitButStaysAYorker() {
        var engine = BowlingEngine(difficulty: .pro, seed: 1)
        for _ in 0..<50 {
            let good = engine.bowl(.yorker, line: .stumps, accuracy: 1)
            #expect(good.delivery.length == .yorker)
            #expect(!good.isWide)
            let bad = engine.bowl(.yorker, line: .stumps, accuracy: 0.05)
            #expect(bad.delivery.length == .yorker)
            #expect(bad.difficulty < good.difficulty)
        }
    }

    @Test func widesOnlyGoTheWayTheBowlerAimed() {
        var engine = BowlingEngine(difficulty: .pro, seed: 4)
        var sideways = 0
        for _ in 0..<400 {
            // At the stumps: never a wide, however bad the release.
            #expect(!engine.bowl(.yorker, line: .stumps, accuracy: 0.05).isWide)
            #expect(!engine.bowl(.goodLength, line: .stumps, accuracy: 0.05).isWide)
            // A clean release is never a wide.
            #expect(!engine.bowl(.goodLength, line: .legSide, accuracy: 1).isWide)
            for line in [DeliveryLine.legSide, .outsideOff] {
                let ball = engine.bowl(.goodLength, line: line, accuracy: 0.05)
                guard ball.isWide else { continue }
                sideways += 1
                #expect(ball.delivery.line == line)
                #expect((ball.delivery.arrivalLateral > 0) == (line == .outsideOff))
            }
        }
        #expect(sideways > 0)
    }

    @Test func slowerBallsAreSlower() {
        var engine = BowlingEngine(difficulty: .pro, seed: 2)
        for _ in 0..<50 {
            let slower = engine.bowl(.slower, line: .stumps, accuracy: 0.9)
            let quick = engine.bowl(.goodLength, line: .stumps, accuracy: 0.9)
            #expect(slower.delivery.speedKph < quick.delivery.speedKph)
            #expect(slower.delivery.travelTime > quick.delivery.travelTime)
        }
    }

    @Test func computerSwingsLandInTheBattingWindows() {
        var engine = BowlingEngine(difficulty: .pro, seed: 3)
        let batting = BattingEngine(difficulty: .pro, seed: 3)
        for _ in 0..<300 {
            let ball = engine.bowl(BowlingPlan.allCases.randomElement()!, line: .stumps, accuracy: Double.random(in: 0...1))
            if let swing = engine.batterSwing(at: ball, aggression: 0.6, windows: batting) {
                #expect(abs(swing.offset) < BattingEngine.edgeWindow * 1.6)
            }
        }
    }

    /// Good bowling should, on average, cost fewer runs than bad bowling.
    @Test func accurateBowlingConcedesLess() {
        func runsPerBall(accuracy: Double) -> Double {
            var bowling = BowlingEngine(difficulty: .pro, seed: 21)
            var batting = BattingEngine(difficulty: .pro, seed: 21)
            var innings = InningsState(number: 1, batting: .pakistan, bowling: .india, userIsBatting: false,
                                       maxBalls: 10_000, maxWickets: 10_000, target: nil)
            var runs = 0
            for i in 0..<1_500 {
                let ball = bowling.bowl(.yorker, line: .stumps, accuracy: accuracy)
                if ball.isWide { runs += 1; continue }
                let swing = bowling.batterSwing(at: ball, aggression: BowlingEngine.aggression(innings: innings), windows: batting)
                let e = batting.resolve(ball.delivery, swing: swing, id: i + 1, ball: i + 1, bowlingTeam: "IND")
                innings.record(e)
                runs += e.result.runs
            }
            return Double(runs) / 1_500
        }
        #expect(runsPerBall(accuracy: 1) + 0.5 < runsPerBall(accuracy: 0.1))
    }

    @Test func theComputerChasesHarderWhenItNeedsMore() {
        var easy = InningsState(number: 2, batting: .pakistan, bowling: .india, userIsBatting: false, maxBalls: 6, maxWickets: 2, target: 4)
        var hard = InningsState(number: 2, batting: .pakistan, bowling: .india, userIsBatting: false, maxBalls: 6, maxWickets: 2, target: 30)
        easy.record(event(.dot))
        hard.record(event(.dot))
        #expect(BowlingEngine.aggression(innings: hard) > BowlingEngine.aggression(innings: easy))
    }
}

@Suite("Game view model")
@MainActor
struct CricketGameViewModelTests {
    @Test func aMatchStartsWithTheTossAndALiveChaseStartsBatting() {
        let match = CricketGameViewModel(setup: setup())
        #expect(match.stage == .toss)
        #expect(match.innings == nil)
        let live = CricketGameViewModel(setup: chase(target: 12))
        #expect(live.stage == .playing)
        #expect(live.innings?.target == 12)
        #expect(live.userIsBatting)
    }

    @Test func pressingBeforeTheBallIsBowledWarnsInsteadOfSwinging() {
        let vm = CricketGameViewModel(setup: chase(target: 12))
        vm.swing(.loft)
        #expect(vm.swingAt == nil)
        #expect(vm.notice?.text == "Wait for the bowler to let it go")
    }
}

@Suite("Swipe to bat")
struct SwipeToBatTests {
    // Screen points: y grows downwards, so "up the pitch" is negative dy.

    @Test func straightUpDrives() {
        #expect(ShotType.forSwipe(dx: 0, dy: -60) == .drive)
        // A thumb drifts a little; still a drive inside the 30° cone.
        #expect(ShotType.forSwipe(dx: 25, dy: -60) == .drive)
        #expect(ShotType.forSwipe(dx: -25, dy: -60) == .drive)
    }

    @Test func eitherAngleLofts() {
        #expect(ShotType.forSwipe(dx: 45, dy: -45) == .loft)
        #expect(ShotType.forSwipe(dx: -45, dy: -45) == .loft)
        #expect(ShotType.forSwipe(dx: 60, dy: -40) == .loft)
    }

    @Test func aFlatSwipeLofts() {
        // The batter is only moved during get set, so while the ball is coming a flat swipe is still a shot.
        #expect(ShotType.forSwipe(dx: 60, dy: 0) == .loft)
        #expect(ShotType.forSwipe(dx: -60, dy: -10) == .loft)
    }

    @Test func swipesBackDownPlayNothing() {
        #expect(ShotType.forSwipe(dx: 0, dy: 60) == nil)
        #expect(ShotType.forSwipe(dx: 30, dy: 60) == nil)
        #expect(ShotType.forSwipe(dx: -30, dy: 60) == nil)
    }

    @Test func aShortSwipeDoesNotCountYet() {
        #expect(ShotType.forSwipe(dx: 0, dy: 0) == nil)
        #expect(ShotType.forSwipe(dx: 0, dy: -(ShotType.swipeDistance - 1)) == nil)
        #expect(ShotType.forSwipe(dx: 0, dy: -ShotType.swipeDistance) == .drive)
    }

    @Test func theConeEdgesAreWhereTheyShouldBe() {
        func swipe(degreesFromUp: Double) -> ShotType? {
            let radians = degreesFromUp * .pi / 180
            return ShotType.forSwipe(dx: 80 * sin(radians), dy: -80 * cos(radians))
        }
        #expect(swipe(degreesFromUp: ShotType.driveCone - 1) == .drive)
        #expect(swipe(degreesFromUp: ShotType.driveCone + 1) == .loft)
        #expect(swipe(degreesFromUp: ShotType.loftLimit - 1) == .loft)
        #expect(swipe(degreesFromUp: ShotType.loftLimit + 1) == nil)
    }
}

@Suite("Get set, then swipe")
struct BatTouchTests {
    @Test func duringGetSetTheFingerOnlyMovesTheBatter() {
        var touch = BatTouch(x: 100, y: 300)
        #expect(touch.update(x: 112, y: 300, canMove: true, canSwing: false) == .move(12))
        #expect(touch.update(x: 105, y: 302, canMove: true, canSwing: false) == .move(-7))
        // Even a big upward swipe is not a shot while getting set.
        #expect(touch.update(x: 105, y: 220, canMove: true, canSwing: false) == nil)
        #expect(!touch.isDone)
    }

    @Test func whenTheBallIsComingASwipeIsAlwaysAShot() {
        var up = BatTouch(x: 100, y: 300)
        #expect(up.update(x: 100, y: 290, canMove: false, canSwing: true) == nil)
        #expect(up.update(x: 101, y: 270, canMove: false, canSwing: true) == .shot(.drive))
        #expect(up.update(x: 160, y: 270, canMove: false, canSwing: true) == nil) // one shot per touch
        #expect(up.isDone)

        var sideways = BatTouch(x: 100, y: 300)
        #expect(sideways.update(x: 140, y: 298, canMove: false, canSwing: true) == .shot(.loft))
    }

    @Test func aTouchHeldFromGetSetMeasuresTheSwipeFromWhereGetSetEnded() {
        var touch = BatTouch(x: 100, y: 300)
        #expect(touch.update(x: 130, y: 260, canMove: true, canSwing: false) == .move(30))
        // The bowler runs in; the finger hasn't moved since, so nothing is played yet.
        #expect(touch.update(x: 130, y: 260, canMove: false, canSwing: true) == nil)
        #expect(touch.update(x: 131, y: 230, canMove: false, canSwing: true) == .shot(.drive))
    }

    @Test func betweenBallsNothingCounts() {
        var touch = BatTouch(x: 100, y: 300)
        #expect(touch.update(x: 100, y: 200, canMove: false, canSwing: false) == nil)
        #expect(!touch.isDone)
    }
}

@Suite("Lining up")
struct LineUpTests {
    private let offside = Delivery(length: .goodLength, line: .outsideOff, speedKph: 140, travelTime: 0.9, swing: 0,
                                   isSlowerBall: false)

    @Test func inLineIsEasiestAndTooFarIsOutOfReach() {
        #expect(BattingEngine.lineUpScale(gap: 0) == BattingEngine.bestLineUp)
        #expect(BattingEngine.lineUpScale(gap: -BattingEngine.inLineGap) == BattingEngine.bestLineUp)
        #expect(abs(BattingEngine.lineUpScale(gap: 0.45)! - 1) < 1e-9)
        #expect(abs(BattingEngine.lineUpScale(gap: -BattingEngine.reachGap)! - 0.6) < 1e-9)
        #expect(BattingEngine.lineUpScale(gap: BattingEngine.reachGap + 0.01) == nil)
    }

    @Test func aBatterWhoNeverMovesCanReachEveryBall() {
        // The widest ball is a line offset plus full swing; it must stay in reach from guard and not much harder.
        for line in DeliveryLine.allCases {
            for swing in stride(from: -0.6, through: 0.6, by: 0.1) {
                let d = Delivery(length: .full, line: line, speedKph: 140, travelTime: 0.9, swing: swing, isSlowerBall: false)
                let scale = BattingEngine.lineUpScale(gap: d.arrivalLateral)
                #expect(scale != nil && scale! >= 0.79, "\(line) swing \(swing)")
            }
        }
    }

    @Test func gettingInLineTurnsALateShotIntoAGoodOne() {
        var engine = BattingEngine(difficulty: .pro, seed: 3)
        // 0.14 s late is outside the normal good window (0.11 s)…
        #expect(engine.resolve(offside, swing: (.drive, 0.14), id: 1, ball: 1, bowlingTeam: "PAK").timing == .late)
        // …but inside it when the batter has moved across to the ball.
        let lined = engine.resolve(offside, swing: (.drive, 0.14), stance: offside.arrivalLateral, id: 2, ball: 2,
                                   bowlingTeam: "PAK")
        #expect(lined.timing == .good)
    }

    @Test func movingTheWrongWayMisses() {
        var engine = BattingEngine(difficulty: .pro, seed: 3)
        let event = engine.resolve(offside, swing: (.loft, 0), stance: -BattingEngine.stanceLimit, id: 1, ball: 1,
                                   bowlingTeam: "PAK")
        #expect(event.timing == .missed)
        #expect(!event.result.isWicket) // outside off: beaten, not out
    }
}

@Suite("Getting set")
@MainActor
struct GetSetTests {
    /// Starts a live chase and waits for the first "get set".
    private func gettingSet() async throws -> CricketGameViewModel {
        let vm = CricketGameViewModel(setup: chase(target: 12))
        vm.start()
        for _ in 0..<100 where vm.getSetUntil == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(vm.getSetUntil != nil)
        return vm
    }

    @Test func everyBallStartsWithGetSetAndTheLineMarked() async throws {
        let vm = try await gettingSet()
        defer { vm.stop() }
        #expect(vm.phase == .waiting) // the bowler waits at his mark
        #expect(vm.delivery != nil)
        #expect(vm.showsLineMarker)
        #expect(vm.stance == 0) // on guard
        let start = vm.getSetUntil!.addingTimeInterval(-CricketGameViewModel.getSetDuration)
        #expect(vm.getSetCountdown(at: start) == 4)
        #expect(vm.getSetCountdown(at: start.addingTimeInterval(3.5)) == 1)
        #expect(CricketGameViewModel.getSetDuration >= 4) // owner asked for 4–5 s to get ready
    }

    @Test func theBatterMovesWithinTheCreaseWhileGettingSet() async throws {
        let vm = try await gettingSet()
        defer { vm.stop() }
        vm.moveBatter(by: 0.3)
        #expect(abs(vm.stance - 0.3) < 1e-9)
        vm.moveBatter(by: 5)
        #expect(vm.stance == BattingEngine.stanceLimit)
        vm.moveBatter(by: -5)
        #expect(vm.stance == -BattingEngine.stanceLimit)
        // Lining up is live: right on the ball's line is the best it gets.
        vm.moveBatter(by: vm.delivery!.arrivalLateral - vm.stance)
        #expect(vm.lineUp == BattingEngine.bestLineUp)
    }

    @Test func noMovingOutsideGetSet() {
        let toss = CricketGameViewModel(setup: setup())
        #expect(toss.stage == .toss)
        toss.moveBatter(by: 0.3)
        #expect(toss.stance == 0)

        // Playing, but not started: no get set yet.
        let chaseVM = CricketGameViewModel(setup: chase(target: 12))
        #expect(!chaseVM.canMoveBatter)
        chaseVM.moveBatter(by: 0.3)
        #expect(chaseVM.stance == 0)
    }
}

@Suite("Celebrations")
struct CelebrationTests {
    /// An innings with `results` recorded in order, the last one being the ball just played.
    private func innings(_ results: [ShotResult], wickets: Int = 10) -> InningsState {
        var innings = InningsState(number: 1, batting: .india, bowling: .pakistan, userIsBatting: true,
                                   maxBalls: 60, maxWickets: wickets, target: nil)
        for result in results {
            innings.record(event(result, id: innings.nextDeliveryID, ball: innings.nextBall))
        }
        return innings
    }

    private func celebration(_ results: [ShotResult]) -> Celebration? {
        let innings = innings(results)
        return Celebration(event: innings.events[innings.events.count - 1], innings: innings)
    }

    @Test func boundariesCelebrate() {
        #expect(celebration([.six]) == .six)
        #expect(celebration([.dot, .four]) == .four)
    }

    @Test func quietBallsDoNot() {
        #expect(celebration([.dot]) == nil)
        #expect(celebration([.runs(2)]) == nil)
        #expect(celebration([.wide]) == nil)
    }

    @Test func firstBallOutIsAGoldenDuck() throws {
        let moment = try #require(celebration([.bowled]))
        #expect(moment == .out(runs: 0, balls: 1))
        #expect(moment.isDuck && moment.isGoldenDuck)
        #expect(moment.duckSign == "GOLDEN DUCK!")
    }

    @Test func outWithoutScoringIsADuck() throws {
        let moment = try #require(celebration([.dot, .dot, .lbw]))
        #expect(moment == .out(runs: 0, balls: 3))
        #expect(moment.isDuck && !moment.isGoldenDuck)
        #expect(moment.duckSign == "DUCK!")
    }

    @Test func outAfterScoringShowsTheScore() throws {
        let moment = try #require(celebration([.four, .runs(1), .caught("Babar")]))
        #expect(moment == .out(runs: 5, balls: 3))
        #expect(!moment.isDuck)
        #expect(moment.duckSign == "OUT for 5")
    }

    @Test func theNewBatterStartsFromNothing() {
        // The first batter made 10; the next one faces two balls and goes for 0.
        #expect(celebration([.six, .four, .bowled, .dot, .caught("Rizwan")]) == .out(runs: 0, balls: 2))
        // A wide is an extra, not the batter's run or a ball faced.
        #expect(celebration([.bowled, .wide, .lbw]) == .out(runs: 0, balls: 1))
    }

    @Test func anEventNotYetRecordedStillCounts() {
        // The view can ask before the innings shows the ball.
        let before = innings([.runs(2)])
        let wicket = event(.bowled, id: before.nextDeliveryID, ball: before.nextBall)
        #expect(Celebration(event: wicket, innings: before) == .out(runs: 2, balls: 2))
    }

    @Test func bigMomentsStayOnScreenLonger() {
        #expect(Celebration.six.duration > CricketGameViewModel.resultDuration)
        #expect(Celebration.four.duration > CricketGameViewModel.resultDuration)
        #expect(Celebration.out(runs: 0, balls: 1).duration > CricketGameViewModel.resultDuration)
        #expect(Celebration.six.duckSign == nil)
    }
}

@Suite("Game records")
@MainActor
struct GameRecordTests {
    @Test func recordsAccumulateAndPersist() throws {
        let defaults = try #require(UserDefaults(suiteName: "test.records.\(UUID().uuidString)"))
        let store = GameRecordStore(defaults: defaults)

        // Bat first, make 10, defend it with a wicket.
        var won = MatchGameState(setup: setup(balls: 1), toss: toss(userWins: true, winnerBats: true))
        play(&won, [.six])
        won.startSecondInnings()
        play(&won, [.bowled])
        #expect(won.result?.outcome == .won)
        #expect(store.add(won))

        // Bowl first, lose the chase.
        var lost = MatchGameState(setup: setup(balls: 1), toss: toss(userWins: true, winnerBats: false))
        play(&lost, [.six])
        lost.startSecondInnings()
        play(&lost, [.four])
        #expect(!store.add(lost))

        let r = store.records
        #expect(r.played == 2)
        #expect(r.won == 1)
        #expect(r.sixes == 1)
        #expect(r.fours == 1)
        #expect(r.wickets == 1)
        #expect(r.currentStreak == 0)
        #expect(r.bestStreak == 1)
        #expect(r.highestScore == 6)
        #expect(GameRecordStore(defaults: defaults).records == r)
    }

    @Test func recordsFromOlderBuildsStillLoad() throws {
        let old = #"{"played":3,"won":2,"sixes":4,"fours":1,"currentStreak":1,"bestStreak":2,"highestScore":18}"#
        let records = try JSONDecoder().decode(GameRecords.self, from: Data(old.utf8))
        #expect(records.played == 3)
        #expect(records.highestScore == 18)
        #expect(records.wickets == 0)
    }
}
