import AVFoundation
import Foundation

// MARK: - Synthesis

/// Stadium sounds made from scratch on the device, no recordings: crowd "voices" are noise shaped by vowel formants
/// with a babbling swell, applause is a stream of tiny noise bursts, whistles are gliding sines, the quack is a buzzy
/// sawtooth through a nasal formant, and the bat is a few fast-decaying tones. Pure and deterministic (seeded).
enum StadiumSynth {
    static let sampleRate = 44_100.0

    enum Sound: CaseIterable, Sendable {
        /// The crowd between balls; loops seamlessly.
        case murmur
        /// Bat on ball.
        case bat
        /// A four: cheer and applause.
        case cheer
        /// A six: a swelling roar, applause and whistles.
        case roar
        /// A wicket: the crowd's "oooh", then the fielding side's applause.
        case groan
        /// The duck.
        case quack
        /// Fire going up.
        case whoosh
    }

    static func render(_ sound: Sound) -> [Float] {
        switch sound {
        case .murmur: murmur()
        case .bat: bat()
        case .cheer: cheer()
        case .roar: roar()
        case .groan: groan()
        case .quack: quack()
        case .whoosh: whoosh()
        }
    }

    // MARK: Sounds

    private static func cheer() -> [Float] {
        crowd(duration: 2.3, seed: 11, peak: 0.85,
              vowel: { _ in (720, 1240) },
              voice: { t in envelope(t, attack: 0.12, hold: 0.8, release: 2.3) },
              clapsPerSecond: { t in t > 0.15 ? 55 * (1 - smooth((t - 1.2) / 1.1)) : 0 },
              whistles: [(0.35, 0.55, 2100)])
    }

    private static func roar() -> [Float] {
        crowd(duration: 3.3, seed: 23, peak: 0.95,
              vowel: { t in t < 0.5 ? (650, 1150) : (760, 1280) },
              voice: { t in envelope(t, attack: 0.3, hold: 1.8, release: 3.3) * (1 + 0.25 * smooth((t - 0.3) / 0.6)) },
              clapsPerSecond: { t in t > 0.35 ? 85 * (1 - smooth((t - 2.0) / 1.3)) : 0 },
              whistles: [(0.45, 0.6, 2300), (0.9, 0.5, 2600), (1.4, 0.55, 2000)])
    }

    private static func groan() -> [Float] {
        crowd(duration: 2.5, seed: 37, peak: 0.8,
              // "aah" sliding to "oooh".
              vowel: { t in
                  let u = smooth(t / 0.6)
                  return (720 - 370 * u, 1200 - 400 * u)
              },
              voice: { t in envelope(t, attack: 0.1, hold: 0.35, release: 1.5) },
              // The fielding side's applause comes in under it.
              clapsPerSecond: { t in t > 0.55 ? 38 * (1 - smooth((t - 1.6) / 0.9)) : 0 },
              whistles: [])
    }

    /// 6 s of low crowd noise with the odd clap; the end crossfades into the start so it loops without a seam.
    private static func murmur() -> [Float] {
        let loop = 6.0, fade = 1.0
        let long = crowd(duration: loop + fade, seed: 5, peak: 0.55,
                         vowel: { _ in (560, 1550) },
                         voice: { _ in 1 },
                         clapsPerSecond: { _ in 2.5 },
                         whistles: [], normalise: false)
        let n = Int(loop * sampleRate), f = Int(fade * sampleRate)
        var out = Array(long[0..<n])
        for i in 0..<f {
            let u = Double(i) / Double(f)
            // Equal-power: the head fades in while the tail (which runs on from the loop's end) fades out.
            out[i] = Float(Double(long[i]) * sin(u * .pi / 2) + Double(long[n + i]) * cos(u * .pi / 2))
        }
        return normalised(out, peak: 0.55)
    }

    private static func bat() -> [Float] {
        var noise = Noise(seed: 3)
        let n = Int(0.18 * sampleRate)
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / sampleRate
            let tone = 0.6 * sin(2 * .pi * 1150 * t) * exp(-t / 0.028)
                + 0.35 * sin(2 * .pi * 2350 * t) * exp(-t / 0.014)
                + 0.4 * sin(2 * .pi * 640 * t) * exp(-t / 0.045)
            out[i] = Float(tone + 0.5 * noise.next() * exp(-t / 0.003))
        }
        return normalised(out, peak: 0.9)
    }

    /// Two quacks: a falling buzz through nasal formants.
    private static func quack() -> [Float] {
        let n = Int(0.48 * sampleRate)
        var out = [Float](repeating: 0, count: n)
        for start in [0.0, 0.24] {
            var low = Biquad.bandPass(f: 950, q: 4)
            var high = Biquad.bandPass(f: 2300, q: 5)
            var phase = 0.0
            let length = 0.16
            let first = Int(start * sampleRate)
            for i in 0..<Int(length * sampleRate) where first + i < n {
                let u = Double(i) / (length * sampleRate)
                let f0 = 310 - 80 * u
                phase += f0 / sampleRate
                let saw = 2 * (phase - floor(phase)) - 1
                let env = u < 0.06 ? u / 0.06 : pow(1 - u, 1.4)
                out[first + i] += Float((low.process(saw) + 0.6 * high.process(saw) + 0.08 * saw) * env)
            }
        }
        return normalised(out, peak: 0.85)
    }

    /// Noise through a band that sweeps up, over a low rumble.
    private static func whoosh() -> [Float] {
        var noise = Noise(seed: 17)
        let duration = 1.0
        let n = Int(duration * sampleRate)
        var band = Biquad.bandPass(f: 250, q: 1.4)
        var rumble = Biquad.lowPass(f: 140)
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / sampleRate
            if i % 64 == 0 { band.setBandPass(f: 250 * pow(12, min(1, t / 0.8)), q: 1.4) }
            let x = noise.next()
            out[i] = Float((band.process(x) + 0.6 * rumble.process(x)) * envelope(t, attack: 0.08, hold: 0.25, release: duration))
        }
        return normalised(out, peak: 0.8)
    }

    // MARK: Crowd voice

    /// Many voices: white noise shaped by two vowel formants (and a fixed third) with a slow babbling swell, plus
    /// applause (random short noise bursts) and the odd whistle.
    private static func crowd(
        duration: Double, seed: UInt64, peak: Double,
        vowel: (Double) -> (f1: Double, f2: Double),
        voice: (Double) -> Double,
        clapsPerSecond: (Double) -> Double,
        whistles: [(start: Double, length: Double, pitch: Double)],
        normalise: Bool = true
    ) -> [Float] {
        var noise = Noise(seed: seed)
        var clapNoise = Noise(seed: seed &+ 101)
        var dice = Noise(seed: seed &+ 202)
        let n = Int(duration * sampleRate)
        let start = vowel(0)
        var f1 = Biquad.bandPass(f: start.f1, q: 3)
        var f2 = Biquad.bandPass(f: start.f2, q: 4)
        var f3 = Biquad.bandPass(f: 2700, q: 5)
        var body = Biquad.lowPass(f: 380)
        var clapTone = Biquad.highPass(f: 900)
        let clapDecay = exp(-1 / (0.007 * sampleRate))
        var clap = 0.0
        let phases = (0..<3).map { _ in (dice.next() + 1) * .pi }
        var whistlePhases = [Double](repeating: 0, count: whistles.count)
        var out = [Float](repeating: 0, count: n)

        for i in 0..<n {
            let t = Double(i) / sampleRate
            if i % 64 == 0 {
                let v = vowel(t)
                f1.setBandPass(f: v.f1, q: 3)
                f2.setBandPass(f: v.f2, q: 4)
            }
            let x = noise.next()
            let babble = 1 + 0.22 * (sin(2 * .pi * 3.1 * t + phases[0]) + 0.7 * sin(2 * .pi * 4.9 * t + phases[1])
                + 0.5 * sin(2 * .pi * 7.3 * t + phases[2])) / 2.2
            var sample = (f1.process(x) + 0.75 * f2.process(x) + 0.35 * f3.process(x) + 0.12 * body.process(x))
                * babble * voice(t)

            // Applause: each clap is a 7 ms burst of bright noise.
            if (dice.next() + 1) / 2 < clapsPerSecond(t) / sampleRate {
                clap = max(clap, 0.55 + 0.45 * (dice.next() + 1) / 2)
            }
            clap *= clapDecay
            sample += 0.45 * clapTone.process(clapNoise.next()) * clap

            for (k, whistle) in whistles.enumerated() {
                let u = (t - whistle.start) / whistle.length
                guard u >= 0, u < 1 else { continue }
                let pitch = whistle.pitch * (1 + 0.18 * sin(.pi * u)) * (1 + 0.01 * sin(2 * .pi * 6 * t))
                whistlePhases[k] += pitch / sampleRate
                sample += 0.05 * sqrt(sin(.pi * u)) * sin(2 * .pi * whistlePhases[k])
            }
            out[i] = Float(sample)
        }
        return normalise ? normalised(out, peak: peak) : out
    }

    // MARK: Helpers

    /// 0→1 over `attack`, 1 until `hold`, then a smooth fall to 0 at `release` (all seconds from the start).
    static func envelope(_ t: Double, attack: Double, hold: Double, release: Double) -> Double {
        if t < attack { return smooth(t / attack) }
        if t < hold { return 1 }
        return 1 - smooth((t - hold) / max(0.001, release - hold))
    }

    static func smooth(_ x: Double) -> Double {
        let u = min(max(x, 0), 1)
        return u * u * (3 - 2 * u)
    }

    static func normalised(_ samples: [Float], peak: Double) -> [Float] {
        let top = samples.reduce(Float(0)) { max($0, abs($1)) }
        guard top > 0 else { return samples }
        let gain = Float(peak) / top
        return samples.map { $0 * gain }
    }

    /// xorshift64: fast, seeded, good enough for audio noise. `next()` is −1…1.
    struct Noise {
        private var state: UInt64

        init(seed: UInt64) { state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed &* 0x9E37_79B9_7F4A_7C15 }

        mutating func next() -> Double {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Double(state >> 11) / Double(1 << 53) * 2 - 1
        }
    }

    /// A two-pole filter (RBJ cookbook).
    struct Biquad {
        private var b0 = 0.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
        private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

        static func bandPass(f: Double, q: Double) -> Biquad {
            var filter = Biquad()
            filter.setBandPass(f: f, q: q)
            return filter
        }

        static func lowPass(f: Double, q: Double = 0.707) -> Biquad {
            var filter = Biquad()
            let (alpha, cosw, a0) = terms(f: f, q: q)
            filter.set(b0: (1 - cosw) / 2 / a0, b1: (1 - cosw) / a0, b2: (1 - cosw) / 2 / a0, a1: -2 * cosw / a0, a2: (1 - alpha) / a0)
            return filter
        }

        static func highPass(f: Double, q: Double = 0.707) -> Biquad {
            var filter = Biquad()
            let (alpha, cosw, a0) = terms(f: f, q: q)
            filter.set(b0: (1 + cosw) / 2 / a0, b1: -(1 + cosw) / a0, b2: (1 + cosw) / 2 / a0, a1: -2 * cosw / a0, a2: (1 - alpha) / a0)
            return filter
        }

        /// Constant 0 dB peak gain band-pass; keeps its state so the band can move while it runs.
        mutating func setBandPass(f: Double, q: Double) {
            let (alpha, cosw, a0) = Self.terms(f: f, q: q)
            set(b0: alpha / a0, b1: 0, b2: -alpha / a0, a1: -2 * cosw / a0, a2: (1 - alpha) / a0)
        }

        mutating func process(_ x: Double) -> Double {
            let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1
            x1 = x
            y2 = y1
            y1 = y
            return y
        }

        private mutating func set(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
            self.b0 = b0
            self.b1 = b1
            self.b2 = b2
            self.a1 = a1
            self.a2 = a2
        }

        private static func terms(f: Double, q: Double) -> (alpha: Double, cosw: Double, a0: Double) {
            let w0 = 2 * .pi * min(f, sampleRate * 0.45) / sampleRate
            let alpha = sin(w0) / (2 * q)
            return (alpha, cos(w0), 1 + alpha)
        }
    }
}

// MARK: - Playback

/// Plays the stadium: the crowd's murmur on a loop and the one-off sounds over it. The sounds are rendered once, in
/// the background, the first time they're needed. Uses the ambient audio session: the silent switch mutes it and
/// the player's own music keeps playing.
@MainActor
final class StadiumSound {
    private let engine = AVAudioEngine()
    private let murmurNode = AVAudioPlayerNode()
    /// A few players in turn, so sounds can overlap (bat + roar + whoosh).
    private var voices: [AVAudioPlayerNode] = []
    private var nextVoice = 0
    private var buffers: [StadiumSynth.Sound: AVAudioPCMBuffer] = [:]
    private var loading: Task<Void, Never>?
    private var wantsMurmur = false
    private let format = AVAudioFormat(standardFormatWithSampleRate: StadiumSynth.sampleRate, channels: 1)

    func startMurmur() {
        wantsMurmur = true
        load()
        startMurmurIfReady()
    }

    func stopMurmur() {
        wantsMurmur = false
        guard !voices.isEmpty else { return }
        murmurNode.stop()
        voices.forEach { $0.stop() }
        if engine.isRunning { engine.pause() }
    }

    func play(_ sound: StadiumSynth.Sound, volume: Float = 1, after delay: Double = 0) {
        load()
        guard delay <= 0 else {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                self?.play(sound, volume: volume)
            }
            return
        }
        guard let buffer = buffers[sound], ensureRunning() else { return }
        let node = voices[nextVoice]
        nextVoice = (nextVoice + 1) % voices.count
        node.volume = volume
        node.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !node.isPlaying { node.play() }
    }

    // MARK: Setup

    private func load() {
        guard loading == nil else { return }
        loading = Task { [weak self] in
            let rendered = await Task.detached(priority: .userInitiated) {
                StadiumSynth.Sound.allCases.map { ($0, StadiumSynth.render($0)) }
            }.value
            self?.install(rendered)
        }
    }

    private func install(_ rendered: [(StadiumSynth.Sound, [Float])]) {
        guard let format else { return }
        for (sound, samples) in rendered {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
                  let channel = buffer.floatChannelData?[0] else { continue }
            buffer.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
            buffers[sound] = buffer
        }
        engine.attach(murmurNode)
        engine.connect(murmurNode, to: engine.mainMixerNode, format: format)
        murmurNode.volume = 0.25
        for _ in 0..<5 {
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            voices.append(node)
        }
        startMurmurIfReady()
    }

    private func startMurmurIfReady() {
        guard wantsMurmur, !murmurNode.isPlaying, let buffer = buffers[.murmur], ensureRunning() else { return }
        murmurNode.scheduleBuffer(buffer, at: nil, options: .loops)
        murmurNode.play()
    }

    /// Starts the engine if it isn't running. False until the sounds are loaded, or if audio isn't available.
    private func ensureRunning() -> Bool {
        guard !voices.isEmpty else { return false }
        if engine.isRunning { return true }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.ambient, options: [.mixWithOthers])
            try session.setActive(true)
            try engine.start()
            return true
        } catch {
            return false
        }
    }
}
