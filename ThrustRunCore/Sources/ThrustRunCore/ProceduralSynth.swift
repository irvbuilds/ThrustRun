import Foundation

/// Real-time procedural synthesizer. Pure Swift DSP with no allocation after `init`,
/// so it is safe to call from an audio render thread.
///
/// Not thread-safe by itself: the owner must make sure `setTargets`, `trigger`, and `render`
/// are never called concurrently (the app publishes targets through atomics and drains a
/// lock-free queue on the render thread before rendering).
public struct ProceduralSynth: Sendable {
    public let sampleRate: Double

    // Targets (set by the owner) and smoothed values (advanced per sample).
    private var target = Targets()
    private var enginePitch = 1.0
    private var engineGain = 0.0
    private var thrusterGain = 0.0
    private var musicGain = 0.0
    private var musicCutoff = 3_000.0
    private var dangerGain = 0.0
    private var dangerRate = 1.0
    private var outputGain = 0.0
    private var sfxLevel = 1.0
    private var sfxOutput = 0.0
    private var musicLevel = 1.0
    private var mood: MusicScaleMood = .warm
    private var pendingMood: MusicScaleMood = .warm
    private var tempoBPM = AudioMixState.baseTempoBPM

    // Engine hum
    private var engPhase1 = 0.0
    private var engPhase2 = 0.0
    private var windLP = 0.0
    // Boost roar
    private var roarLP = 0.0
    private var roarHP = 0.0
    private var subPhase = 0.0
    // Music
    private var stepClock = 0.0
    private var stepIndex = 0
    private var barIndex = 0
    private var bassPhase = 0.0
    private var bassFreq = 55.0
    private var bassEnv = 0.0
    private var arpPhase = 0.0
    private var arpFreq = 440.0
    private var arpEnv = 0.0
    private var padPhase1 = 0.0
    private var padPhase2 = 0.0
    private var kickPhase = 0.0
    private var kickEnv = 0.0
    private var hatEnv = 0.0
    private var hatHP = 0.0
    private var musicLP1 = 0.0
    private var musicLP2 = 0.0
    // Danger heartbeat
    private var heartClock = 0.0
    private var heartPhase = 0.0
    // One-shots
    private var voices = [Voice](repeating: Voice(), count: 10)
    // Noise
    private var rng: UInt32 = 0x9E37_79B9

    private struct Targets: Sendable {
        var enginePitch = 1.0
        var engineGain = 0.0
        var thrusterGain = 0.0
        var musicGain = 0.0
        var musicCutoff = 3_000.0
        var dangerGain = 0.0
        var dangerRate = 1.0
        var outputGain = 0.0
        var sfxLevel = 1.0
        var sfxOutput = 0.0
        var musicLevel = 1.0
        var tempoBPM = AudioMixState.baseTempoBPM
    }

    struct Voice: Sendable {
        enum Kind: Sendable { case dash, jump, land, ring, crash, milestone, start, gameOver }
        var active = false
        var kind = Kind.dash
        var t = 0.0
        var duration = 0.0
        var pan = 0.0
        var pitch = 1.0
        var phase1 = 0.0
        var phase2 = 0.0
        var lp = 0.0
        var hp = 0.0
    }

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate.isFinite && sampleRate > 1_000 ? sampleRate : 48_000
    }

    /// Sets the continuous targets. Non-finite values are ignored.
    public mutating func setTargets(_ mix: AudioMixState) {
        func ok(_ v: Double, _ fallback: Double) -> Double { v.isFinite ? v : fallback }
        target.enginePitch = min(3, max(0.25, ok(mix.enginePitchRatio, 1)))
        target.engineGain = clamp01(ok(mix.engineGain, 0))
        target.thrusterGain = clamp01(ok(mix.thrusterGain, 0))
        target.musicGain = clamp01(ok(mix.musicGain, 0))
        target.musicCutoff = min(16_000, max(120, ok(mix.musicFilterCutoff, 3_000)))
        target.dangerGain = clamp01(ok(mix.dangerPulseGain, 0))
        target.dangerRate = min(4, max(0.3, ok(mix.dangerPulseRateHz, 1)))
        target.outputGain = clamp01(ok(mix.outputGain, 0))
        target.sfxLevel = mix.soundEffectsEnabled ? 1 : 0
        target.sfxOutput = clamp01(ok(mix.sfxOutputGain, 0))
        target.musicLevel = mix.musicEnabled ? 1 : 0
        target.tempoBPM = min(200, max(60, ok(mix.musicTempoBPM, AudioMixState.baseTempoBPM)))
        pendingMood = mix.musicScaleMood
    }

    /// Starts a one-shot voice. Steals the oldest voice if all are busy.
    public mutating func trigger(_ sfx: AudioSFX) {
        var v = Voice()
        v.active = true
        switch sfx {
        case .laneDash(let direction, let airborne):
            v.kind = .dash
            v.duration = airborne ? 0.34 : 0.26
            v.pan = Double(direction.signum()) * 0.55
        case .jump:
            v.kind = .jump
            v.duration = 0.5
        case .landed:
            v.kind = .land
            v.duration = 0.22
        case .ringCollected(let streak):
            v.kind = .ring
            v.duration = 0.55
            v.pitch = AudioSFX.ringPitchRatio(streak: streak)
        case .crash:
            v.kind = .crash
            v.duration = 0.6
        case .milestone:
            v.kind = .milestone
            v.duration = 1.6
        case .runStarted:
            v.kind = .start
            v.duration = 0.7
        case .gameOver:
            v.kind = .gameOver
            v.duration = 1.3
        }
        var slot = voices.firstIndex { !$0.active }
        if slot == nil {
            var best = 0.0
            for (i, voice) in voices.enumerated() where voice.t / max(voice.duration, 1e-6) > best {
                best = voice.t / max(voice.duration, 1e-6)
                slot = i
            }
        }
        voices[slot ?? 0] = v
    }

    /// Number of one-shot voices currently sounding.
    public var activeVoiceCount: Int { voices.filter(\.active).count }

    /// Renders `frames` stereo samples, overwriting the buffers.
    public mutating func render(
        frames: Int,
        left: UnsafeMutablePointer<Float>,
        right: UnsafeMutablePointer<Float>
    ) {
        let sr = sampleRate
        let dt = 1.0 / sr
        // Smoothing coefficients (time constants in seconds).
        let kFast = coef(0.03)
        let kMid = coef(0.08)
        let kSlow = coef(0.25)
        let kFade = coef(0.18)

        for i in 0..<max(0, frames) {
            enginePitch += (target.enginePitch - enginePitch) * kMid
            engineGain += (target.engineGain - engineGain) * kSlow
            thrusterGain += (target.thrusterGain - thrusterGain) * kFast
            musicGain += (target.musicGain - musicGain) * kSlow
            musicCutoff += (target.musicCutoff - musicCutoff) * kSlow
            dangerGain += (target.dangerGain - dangerGain) * kMid
            dangerRate += (target.dangerRate - dangerRate) * kMid
            outputGain += (target.outputGain - outputGain) * kFade
            sfxLevel += (target.sfxLevel - sfxLevel) * kMid
            sfxOutput += (target.sfxOutput - sfxOutput) * kFade
            musicLevel += (target.musicLevel - musicLevel) * kMid
            tempoBPM += (target.tempoBPM - tempoBPM) * kSlow

            let white = noise()

            // --- Engine hum: detuned dual oscillators with a few harmonics + filtered wind.
            let f0 = 62.0 * enginePitch
            engPhase1 = advance(engPhase1, f0)
            engPhase2 = advance(engPhase2, f0 * 1.006 + 0.7)
            let whine = 0.5 * sine(engPhase1) + 0.22 * sine(engPhase1 * 2) + 0.08 * sine(engPhase1 * 3)
                + 0.35 * sine(engPhase2) + 0.12 * sine(engPhase2 * 3)
            let windCut = min(0.9, 0.05 + 0.12 * enginePitch)
            windLP += (white - windLP) * windCut
            let engine = (whine * 0.075 + windLP * 0.16) * engineGain

            // --- Boost roar: band-limited hiss + sub rumble.
            roarLP += (white - roarLP) * 0.35
            roarHP += (roarLP - roarHP) * 0.02
            let hiss = roarLP - roarHP
            subPhase = advance(subPhase, 41.0 + 9.0 * thrusterGain)
            let rumble = sine(subPhase) * 0.6 + sine(subPhase * 2) * 0.15
            let roar = (hiss * 0.55 + rumble * 0.28) * thrusterGain

            // --- Music sequencer.
            let stepDur = 60.0 / tempoBPM / 4.0
            stepClock += dt
            if stepClock >= stepDur {
                stepClock -= stepDur
                advanceStep()
            }
            let music = renderMusic(white: white)

            // --- Danger heartbeat: lub-dub.
            var heart = 0.0
            if dangerGain > 0.0005 || target.dangerGain > 0 {
                heartClock += dt * dangerRate
                if heartClock >= 1 {
                    heartClock -= 1
                    heartPhase = 0
                } else {
                    heartPhase += dt
                }
                let lub = thump(heartPhase)
                let dub = 0.7 * thump(heartPhase - 0.16)
                heart = (lub + dub) * 0.5 * dangerGain
            }

            // --- One-shots.
            var sfxL = 0.0
            var sfxR = 0.0
            for v in voices.indices where voices[v].active {
                let (l, r) = renderVoice(v, white: white)
                sfxL += l
                sfxR += r
            }

            let mono = (engine + roar + heart) * outputGain
            let l = mono + music * 0.98 * outputGain + sfxL * sfxLevel * sfxOutput
            let r = mono + music * 1.02 * outputGain + sfxR * sfxLevel * sfxOutput
            left[i] = Float(softClip(l))
            right[i] = Float(softClip(r))
        }
    }

    // MARK: Music

    private static let rootsWarm = [0, -3, -5, -7]
    private static let rootsMoody = [0, -2, -4, -5]

    private mutating func advanceStep() {
        let step = stepIndex
        stepIndex = (stepIndex + 1) % 16
        if stepIndex == 0 {
            barIndex = (barIndex + 1) % 4
            // Change scale only on a bar line so the harmony never jumps mid-phrase.
            mood = pendingMood
        }
        let rootSemi = (mood == .warm ? Self.rootsWarm : Self.rootsMoody)[barIndex]
        let root = 55.0 * pow(2.0, Double(rootSemi) / 12.0)

        // Bass: eighth notes, octave bounce.
        if step % 2 == 0 {
            bassFreq = (step % 4 == 2) ? root * 2 : root
            bassEnv = 1
        }
        // Arpeggio: 16ths walking up the scale.
        let scale = mood.semitones
        let degree = (step + barIndex * 2) % (scale.count * 2)
        let octave = degree / scale.count
        let semi = scale[degree % scale.count] + 12 * octave + rootSemi
        arpFreq = 440.0 * pow(2.0, Double(semi) / 12.0)
        arpEnv = 1
        // Drums
        if step % 4 == 0 {
            kickEnv = 1
            kickPhase = 0
        }
        if step % 4 == 2 { hatEnv = 1 }
    }

    private mutating func renderMusic(white: Double) -> Double {
        let sr = sampleRate
        bassEnv *= expDecay(0.22)
        arpEnv *= expDecay(0.16)
        kickEnv *= expDecay(0.18)
        hatEnv *= expDecay(0.045)

        bassPhase = advance(bassPhase, bassFreq)
        let bass = (sine(bassPhase) * 0.8 + sine(bassPhase * 2) * 0.18 + sine(bassPhase * 3) * 0.05) * bassEnv * 0.30

        arpPhase = advance(arpPhase, arpFreq)
        let arp = (sine(arpPhase) * 0.7 + sine(arpPhase * 2) * 0.12) * arpEnv * 0.075

        // Soft pad on the chord root and fifth, very quiet, gives warmth.
        padPhase1 = advance(padPhase1, bassFreq * 4)
        padPhase2 = advance(padPhase2, bassFreq * 6 * 1.002)
        let pad = (sine(padPhase1) + sine(padPhase2)) * 0.025

        // Kick: sine with a quick pitch drop.
        let kickFreq = 48.0 + 90.0 * kickEnv * kickEnv
        kickPhase = advance(kickPhase, kickFreq)
        let kick = sine(kickPhase) * kickEnv * 0.32

        let hpIn = white
        hatHP += (hpIn - hatHP) * 0.5
        let hat = (hpIn - hatHP) * hatEnv * 0.05

        let dry = bass + arp + pad + kick + hat
        // Two-pole low-pass.
        let fc = musicCutoff
        let a = 1 - exp(-2 * Double.pi * fc / sr)
        musicLP1 += (dry - musicLP1) * a
        musicLP2 += (musicLP1 - musicLP2) * a
        return musicLP2 * musicGain * musicLevel * 0.9
    }

    // MARK: Voices

    private mutating func renderVoice(_ index: Int, white: Double) -> (Double, Double) {
        var v = voices[index]
        let dt = 1.0 / sampleRate
        let x = v.t / v.duration // 0...1
        var mono = 0.0
        switch v.kind {
        case .dash:
            // Band-passed noise sweeping downward: air-thruster whoosh.
            let center = 0.55 - 0.4 * x
            v.lp += (white - v.lp) * center
            v.hp += (v.lp - v.hp) * 0.08
            let env = attackDecay(x, attack: 0.12)
            mono = (v.lp - v.hp) * env * 0.55
        case .jump:
            // Rising air jet.
            let f = 220.0 + 520.0 * x
            v.phase1 = advance(v.phase1, f)
            v.lp += (white - v.lp) * (0.15 + 0.5 * x)
            let env = attackDecay(x, attack: 0.15)
            mono = (sine(v.phase1) * 0.25 + v.lp * 0.6) * env * 0.4
        case .land:
            let f = 70.0 - 25.0 * x
            v.phase1 = advance(v.phase1, f)
            v.lp += (white - v.lp) * 0.2
            let env = exp(-x * 7)
            mono = (sine(v.phase1) * 0.9 + v.lp * 0.25) * env * 0.5
        case .ring:
            // Dual-harmonic bell: fundamental + octave + a gentle fifth shimmer.
            let f = 1_046.5 * v.pitch
            v.phase1 = advance(v.phase1, f)
            v.phase2 = advance(v.phase2, f * 2.0)
            let shimmer = v.phase1 * 3.0 + v.phase2 * 0.5
            let env = attackDecay(x, attack: 0.01) * exp(-x * 2.5)
            mono = (sine(v.phase1) * 0.6 + sine(v.phase2) * 0.25 * exp(-x * 3) + sine(shimmer + v.phase2 * 0.5) * 0.08) * env * 0.42
        case .crash:
            // Gritty low crunch with a pitch dip.
            let f = 110.0 * (1 - 0.6 * x) 
            v.phase1 = advance(v.phase1, f)
            v.lp += (white - v.lp) * (0.5 - 0.4 * x)
            let grit = tanh(v.lp * 3) 
            let env = exp(-x * 5)
            mono = (sine(v.phase1) * 0.6 + grit * 0.5) * env * 0.55
        case .milestone:
            // Warm major chord swell.
            let base = 329.63
            v.phase1 = advance(v.phase1, base)
            v.phase2 = advance(v.phase2, base * 1.2599)
            let third = sine(v.phase2)
            let fifth = sine(v.phase1 * 1.4983)
            let env = sin(Double.pi * min(1, x))
            mono = (sine(v.phase1) + third * 0.8 + fifth * 0.7) * env * env * 0.13
        case .start:
            let f = 180.0 + 300.0 * x
            v.phase1 = advance(v.phase1, f)
            let env = attackDecay(x, attack: 0.2)
            mono = (sine(v.phase1) * 0.5 + sine(v.phase1 * 1.5) * 0.2) * env * 0.3
        case .gameOver:
            // Gentle descending tone.
            let f = 392.0 * pow(2.0, -x * 0.6)
            v.phase1 = advance(v.phase1, f)
            v.phase2 = advance(v.phase2, f * 1.5)
            let env = attackDecay(x, attack: 0.03) * (1 - x)
            mono = (sine(v.phase1) * 0.6 + sine(v.phase2) * 0.25) * env * 0.4
        }
        v.t += dt
        if v.t >= v.duration { v.active = false }
        voices[index] = v
        let pan = min(1, max(-1, v.pan))
        let gl = sqrt(0.5 * (1 - pan))
        let gr = sqrt(0.5 * (1 + pan))
        return (mono * gl * 1.414, mono * gr * 1.414)
    }

    // MARK: Helpers

    @inline(__always) private func coef(_ seconds: Double) -> Double {
        1 - exp(-1.0 / (seconds * sampleRate))
    }

    @inline(__always) private func expDecay(_ seconds: Double) -> Double {
        exp(-1.0 / (seconds * sampleRate))
    }

    @inline(__always) private func advance(_ phase: Double, _ freq: Double) -> Double {
        var p = phase + freq / sampleRate
        if p >= 1 { p -= p.rounded(.down) }
        return p
    }

    @inline(__always) private func sine(_ phase: Double) -> Double {
        sin(2 * Double.pi * phase)
    }

    @inline(__always) private mutating func noise() -> Double {
        rng ^= rng << 13
        rng ^= rng >> 17
        rng ^= rng << 5
        return Double(rng) / Double(UInt32.max) * 2 - 1
    }

    @inline(__always) private func thump(_ t: Double) -> Double {
        guard t >= 0, t < 0.14 else { return 0 }
        let env = sin(Double.pi * t / 0.14)
        return sin(2 * Double.pi * 52 * t) * env * env
    }

    @inline(__always) private func attackDecay(_ x: Double, attack: Double) -> Double {
        if x < attack { return x / attack }
        return exp(-(x - attack) * 4)
    }

    @inline(__always) private func softClip(_ x: Double) -> Double {
        guard x.isFinite else { return 0 }
        // Linear below 0.7, smoothly saturating toward a ±0.98 ceiling.
        let a = abs(x)
        if a <= 0.7 { return x }
        let y = 0.7 + 0.28 * tanh((a - 0.7) / 0.28)
        return x < 0 ? -y : y
    }

    private func clamp01(_ x: Double) -> Double { min(1, max(0, x)) }
}
