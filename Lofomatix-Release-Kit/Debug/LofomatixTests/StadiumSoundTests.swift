import Testing
@testable import Lofomatix

/// The crowd and bat are synthesised on the phone, so check every sound is usable audio: finite, audible,
/// never clipping, and the murmur loops without a click.
@Suite("Stadium sound")
struct StadiumSoundTests {
    @Test(arguments: StadiumSynth.Sound.allCases)
    func everySoundIsCleanAudio(_ sound: StadiumSynth.Sound) {
        let samples = StadiumSynth.render(sound)
        #expect(samples.count > Int(StadiumSynth.sampleRate * 0.1), "at least a tenth of a second")
        let finite = samples.allSatisfy { $0.isFinite }
        #expect(finite)
        let peak = samples.map { abs($0) }.max() ?? 0
        #expect(peak <= 1, "no clipping (peak \(peak))")
        #expect(peak > 0.05, "audible (peak \(peak))")
    }

    @Test func sameSoundEveryTime() {
        #expect(StadiumSynth.render(.quack) == StadiumSynth.render(.quack))
    }

    @Test func theMurmurLoopsWithoutAClick() throws {
        let samples = StadiumSynth.render(.murmur)
        let first = try #require(samples.first), last = try #require(samples.last)
        // The jump from the last sample back to the first is no bigger than the loop's own sample-to-sample steps.
        let largestStep = zip(samples, samples.dropFirst()).map { abs($1 - $0) }.max() ?? 0
        #expect(abs(first - last) <= largestStep)
        #expect(Double(samples.count) / StadiumSynth.sampleRate == 6)
    }
}
