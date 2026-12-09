import Foundation
import Testing
@testable import Lofomatix

/// Round 10 (PLAN.md §P.14): the umpire gives the right signal and the right decision, and the live next-ball game
/// (Cricket IQ) has no betting mechanics.
@Suite("Umpire signals and decisions")
struct FairPlayTests {
    @Test func everyResultGetsItsOwnSignal() {
        #expect(Figures.UmpireSignal.for(.four) == .four)
        #expect(Figures.UmpireSignal.for(.six) == .six)
        #expect(Figures.UmpireSignal.for(.wide) == .wide)
        #expect(Figures.UmpireSignal.for(.bowled) == .out)
        #expect(Figures.UmpireSignal.for(.lbw) == .out)
        #expect(Figures.UmpireSignal.for(.caught("long-on")) == .out)
        // Umpires don't signal dots or ordinary runs.
        #expect(Figures.UmpireSignal.for(.dot) == .none)
        #expect(Figures.UmpireSignal.for(.runs(1)) == .none)
        #expect(Figures.UmpireSignal.for(.runs(3)) == .none)
    }

    /// One arm held straight out at shoulder height is the no-ball signal. The four is a wave across the chest: the
    /// hand stays below the shoulder and in front of the body, and it moves.
    @Test func fourIsAWaveAcrossTheChestNotANoBall() {
        var xs: [CGFloat] = []
        for step in 0..<60 {
            let j = Figures.umpireJoints(.four, time: Double(step) / 60)
            #expect(j.rightHand.y - j.rightShoulder.y >= 0.07, "hand below the shoulder")
            #expect(j.rightHand.x <= j.rightShoulder.x + 0.15, "never stretched out to the side")
            #expect(j.rightHand.x >= j.leftShoulder.x - 0.12)
            xs.append(j.rightHand.x)
        }
        #expect((xs.max() ?? 0) - (xs.min() ?? 0) > 0.25, "sweeps across the body")
        // The other arm stays down.
        let still = Figures.umpireJoints(.four, time: 0)
        #expect(still.leftHand.y > still.leftShoulder.y + 0.2)
    }

    @Test func wideStretchesBothArmsAndSixRaisesThem() {
        let wide = Figures.umpireJoints(.wide, time: 0)
        #expect(abs(wide.leftHand.y - wide.leftShoulder.y) < 0.05 && abs(wide.rightHand.y - wide.rightShoulder.y) < 0.05)
        #expect(wide.leftHand.x < wide.leftShoulder.x - 0.2 && wide.rightHand.x > wide.rightShoulder.x + 0.2)
        let six = Figures.umpireJoints(.six, time: 0)
        #expect(six.leftHand.y < six.leftShoulder.y - 0.2 && six.rightHand.y < six.rightShoulder.y - 0.2)
        let out = Figures.umpireJoints(.out, time: 0)
        #expect(out.rightHand.y < out.rightShoulder.y - 0.2)
        #expect(out.leftHand.y > out.leftShoulder.y + 0.2, "one finger, one arm")
    }

    /// Caught behind needs an edge: a ball the batter missed is never given out caught, and the edge is shown as one.
    @Test func aMissIsNeverCaughtBehind() {
        let short = Delivery(length: .short, line: .outsideOff, speedKph: 138, travelTime: 0.9, swing: 0, isSlowerBall: false)
        var caught = 0
        for seed in 1...600 {
            var game = BattingEngine(difficulty: .pro, seed: UInt64(seed))
            let event = game.resolve(short, swing: (shot: .drive, offset: 0.6), id: 1, ball: 1, bowlingTeam: "AUS")
            if case .caught = event.result {
                caught += 1
                #expect(event.timing == .late, "shown as a thin edge, not MISSED")
                #expect(event.commentary.contains("edge"))
            } else {
                #expect(event.timing == .missed)
            }
        }
        #expect(caught > 0, "the edge path is exercised")
    }

    /// A straight ball that beat the bat without hitting the stumps says why it's not out.
    @Test func notOutStraightBallsAreExplained() {
        let straight = Delivery(length: .goodLength, line: .stumps, speedKph: 140, travelTime: 0.9, swing: 0, isSlowerBall: false)
        var explained = 0
        for seed in 1...300 {
            var game = BattingEngine(difficulty: .pro, seed: UInt64(seed))
            let event = game.resolve(straight, swing: nil, id: 1, ball: 1, bowlingTeam: "AUS")
            if event.result == .dot {
                #expect(event.commentary.contains("Not out") || event.commentary.contains("over the"))
                explained += 1
            }
        }
        #expect(explained > 0)
    }

    /// Cricket IQ is not a wager: every outcome counts the same, and stats hold no points.
    @Test @MainActor func cricketIQHasNoOddsOrPayouts() throws {
        let defaults = try #require(UserDefaults(suiteName: "fairplay.\(UUID().uuidString)"))
        let store = PredictionStore(defaults: defaults)
        store.record(PredictionResult(prediction: .wicket, actual: .wicket, ball: "3.1"))
        store.record(PredictionResult(prediction: .dot, actual: .dot, ball: "3.2"))
        #expect(store.stats == PredictionStats(made: 2, correct: 2, streak: 2, bestStreak: 2))
        // An older save with a points total still loads (the field is ignored).
        let old = Data(#"{"made":3,"correct":1,"points":50,"streak":0,"bestStreak":1}"#.utf8)
        defaults.set(old, forKey: PredictionStore.storageKey)
        #expect(PredictionStore(defaults: defaults).stats == PredictionStats(made: 3, correct: 1, streak: 0, bestStreak: 1))
    }

    @Test func introShowsAgainAfterThisUpdate() {
        #expect(OnboardingViewModel.completedKey == "onboarding.completed.v2")
    }
}
