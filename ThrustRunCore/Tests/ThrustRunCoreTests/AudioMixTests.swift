import Foundation
import Testing
@testable import ThrustRunCore

private let frame = 1.0 / 60

private func run(startDistance: Double = 0, startTime: Double = 1_000) -> RunState {
    var config = RunConfig()
    config.generatesTrack = false
    config.startTime = startTime
    config.startDistance = startDistance
    var state = RunState(config: config, seed: 1)
    state.start()
    return state
}

private func mix(_ state: RunState, events: [RunEvent] = [], settings: AudioSettings = AudioSettings(), streak: Int = 0, foreground: Bool = true) -> AudioMixState {
    AudioMixState.make(state: state, events: events, settings: settings, ringStreak: streak, isForeground: foreground)
}

@Suite("Audio mix: engine and boost")
struct AudioMixEngineTests {
    @Test func enginePitchRisesSmoothlyWithSpeed() {
        var state = run()
        var previous = mix(state).enginePitchRatio
        let start = previous
        var maxStep = 0.0
        for _ in 0..<(60 * 60) {
            state.step(dt: frame, input: .none)
            let p = mix(state).enginePitchRatio
            #expect(p >= previous - 1e-9)
            maxStep = max(maxStep, p - previous)
            previous = p
        }
        #expect(start >= 0.99 && start <= 1.01, "pitch starts near 1.0, got \(start)")
        #expect(previous > start + 0.2, "pitch rises with speed: \(start) -> \(previous)")
        // Speed itself steps up at each 10,000 m tier; the synth glides its pitch toward the target.
        #expect(maxStep < 0.08, "pitch target step bounded by one speed tier, max step \(maxStep)")
    }

    @Test func boostRaisesPitchFurther() {
        var normal = run()
        var boosted = run()
        // Two seconds: boost fuel (100 at 30/s) still lasts.
        for _ in 0..<120 {
            normal.step(dt: frame, input: .none)
            boosted.step(dt: frame, input: .none, boosting: true)
        }
        #expect(boosted.boostBlend == 1)
        #expect(mix(boosted).enginePitchRatio > mix(normal).enginePitchRatio)
    }

    @Test func thrusterGainTracksBoostBlendWithoutJumps() {
        var state = run()
        var previous = 0.0
        var sawIntermediate = false
        for i in 0..<120 {
            let boosting = i < 60
            state.step(dt: frame, input: .none, boosting: boosting)
            let g = mix(state).thrusterGain
            #expect(abs(g - state.boostBlend) < 1e-12)
            #expect(abs(g - previous) < 0.2, "thruster gain jumped by \(abs(g - previous))")
            if g > 0.05 && g < 0.95 { sawIntermediate = true }
            previous = g
        }
        #expect(sawIntermediate)
        #expect(mix(state).thrusterGain == 0)
    }
}

@Suite("Audio mix: music")
struct AudioMixMusicTests {
    @Test func tempoStaysInRangeAndRisesWithTierAndBoost() {
        let t0 = mix(run(startDistance: 0))
        let t2 = mix(run(startDistance: 20_000))
        let t4 = mix(run(startDistance: 40_000))
        #expect(t0.musicTempoBPM == AudioMixState.baseTempoBPM)
        #expect(t2.musicTempoBPM > t0.musicTempoBPM)
        #expect(t4.musicTempoBPM > t2.musicTempoBPM)
        var boosted = run(startDistance: 45_000)
        for _ in 0..<30 { boosted.step(dt: frame, input: .none, boosting: true) }
        let b = mix(boosted)
        #expect(b.musicTempoBPM > t4.musicTempoBPM || b.musicTempoBPM == AudioMixState.maxTempoBPM)
        for d in stride(from: 0.0, through: 100_000, by: 1_250) {
            let m = mix(run(startDistance: d))
            #expect(m.musicTempoBPM >= 116 && m.musicTempoBPM <= 138)
        }
        #expect(b.musicTempoBPM <= 138)
    }

    @Test func moodAndFilterFollowTimeOfDay() {
        // Phase centers: sunset 0, dusk 7,500, night 15,000, dawn 22,500, sunrise 30,000, day 37,500.
        let expected: [(Double, TimeOfDayPhase, MusicScaleMood)] = [
            (1_000, .sunset, .warm), (8_000, .dusk, .moody), (15_500, .night, .moody),
            (23_000, .dawn, .moody), (30_500, .sunrise, .warm), (38_000, .day, .warm),
            (46_000, .sunset, .warm),
        ]
        for (distance, phase, mood) in expected {
            let state = run(startDistance: distance)
            #expect(state.progression.timeOfDay.activePhase == phase)
            #expect(mix(state).musicScaleMood == mood, "\(phase)")
        }
        let day = mix(run(startDistance: 38_000)).musicFilterCutoff
        let sunset = mix(run(startDistance: 1_000)).musicFilterCutoff
        let dusk = mix(run(startDistance: 8_000)).musicFilterCutoff
        let night = mix(run(startDistance: 15_500)).musicFilterCutoff
        #expect(day > sunset && sunset > dusk && dusk > night)
    }

    @Test func filterCrossfadesThroughTransition() {
        // Sunset segment ends at 7,500; transition spans the last 700 m.
        var last = mix(run(startDistance: 6_000)).musicFilterCutoff
        var changed = 0
        for d in stride(from: 6_800.0, to: 7_500.0, by: 25) {
            let c = mix(run(startDistance: d)).musicFilterCutoff
            #expect(c <= last + 1e-9)
            if c < last - 1e-9 { changed += 1 }
            last = c
        }
        #expect(changed > 10, "filter glides rather than stepping")
    }

    @Test func boostOpensFilter() {
        var state = run(startDistance: 15_500)
        let closed = mix(state).musicFilterCutoff
        for _ in 0..<30 { state.step(dt: frame, input: .none, boosting: true) }
        #expect(mix(state).musicFilterCutoff > closed * 1.5)
    }

    @Test func musicToggleIsCarriedThrough() {
        let m = mix(run(), settings: AudioSettings(soundEffectsEnabled: true, musicEnabled: false))
        #expect(!m.musicEnabled)
        #expect(m.soundEffectsEnabled)
        #expect(AudioSettings().musicEnabled && AudioSettings().soundEffectsEnabled)
    }
}

@Suite("Audio mix: danger heartbeat")
struct AudioMixDangerTests {
    private func at(timeLeft: Double) -> RunState {
        run(startTime: timeLeft)
    }

    @Test func silentAboveTenSeconds() {
        let m = mix(at(timeLeft: 12))
        #expect(m.dangerPulseGain == 0)
        #expect(m.dangerPulseRateHz == 0)
    }

    @Test func warningPulseAtTenSecondsAndCriticalIsStrongerAndFaster() {
        let warn = mix(at(timeLeft: 9))
        let late = mix(at(timeLeft: 3.5))
        let crit = mix(at(timeLeft: 2.5))
        let veryCrit = mix(at(timeLeft: 0.5))
        #expect(warn.dangerPulseGain > 0 && warn.dangerPulseRateHz > 0)
        #expect(late.dangerPulseGain > warn.dangerPulseGain)
        #expect(crit.dangerPulseGain >= 0.7 && crit.dangerPulseGain > late.dangerPulseGain)
        #expect(crit.dangerPulseRateHz > late.dangerPulseRateHz)
        #expect(veryCrit.dangerPulseGain >= crit.dangerPulseGain)
        #expect(veryCrit.dangerPulseRateHz >= crit.dangerPulseRateHz)
        #expect(veryCrit.dangerPulseGain <= 1)
    }

    @Test func silentWhenPausedOverOrBackground() {
        var paused = at(timeLeft: 2)
        paused.pause()
        #expect(mix(paused).dangerPulseGain == 0)
        #expect(mix(at(timeLeft: 2), foreground: false).dangerPulseGain == 0)
        var over = at(timeLeft: 0.05)
        over.step(dt: 0.1, input: .none)
        #expect(over.phase == .over)
        #expect(mix(over).dangerPulseGain == 0)
        let ready = RunState(config: RunConfig(), seed: 1)
        #expect(mix(ready).dangerPulseGain == 0)
    }
}

@Suite("Audio mix: output and events")
struct AudioMixEventTests {
    @Test func outputFadesWhenNotRunning() {
        var state = run()
        #expect(mix(state).outputGain == 1)
        #expect(mix(state).sfxOutputGain == 1)
        state.pause()
        #expect(mix(state).outputGain == 0)
        #expect(mix(state).sfxOutputGain == 0)
        state.resume()
        #expect(mix(state, foreground: false).outputGain == 0)
        #expect(mix(state, foreground: false).engineGain == 0)
    }

    @Test func gameOverKeepsStingAudibleWhileMusicFades() {
        var state = run(startTime: 0.05)
        let events = state.step(dt: 0.1, input: .none)
        #expect(state.phase == .over)
        let m = mix(state, events: events)
        #expect(m.outputGain == 0)
        #expect(m.sfxOutputGain == 1)
        #expect(m.sfxTriggers.contains(.gameOver))
    }

    @Test func eventsMapToSoundEffects() {
        let state = run()
        let events: [RunEvent] = [
            .started, .dashed(direction: -1), .airDashed(direction: 1), .jumped, .landed,
            .sceneryChanged(.dusk), .speedTierChanged(1), .blocked(.jump), .boostStarted, .boostEnded,
            .paused, .resumed, .ended,
        ]
        let triggers = mix(state, events: events).sfxTriggers
        #expect(triggers == [
            .runStarted, .laneDash(direction: -1, airborne: false), .laneDash(direction: 1, airborne: true),
            .jump, .landed, .milestone, .milestone, .gameOver,
        ])
    }

    @Test func ringStreakRaisesPitchAndCrashResetsIt() {
        let state = run()
        let events: [RunEvent] = [.ringCollected, .ringCollected, .jumped, .ringCollected, .crashed(.wall), .ringCollected]
        let triggers = mix(state, events: events).sfxTriggers
        #expect(triggers == [
            .ringCollected(streak: 1), .ringCollected(streak: 2), .jump, .ringCollected(streak: 3),
            .crash, .ringCollected(streak: 1),
        ])
        #expect(AudioMixState.ringStreak(after: events, startingFrom: 0) == 1)
        #expect(AudioMixState.ringStreak(after: [.ringCollected], startingFrom: 4) == 5)
        #expect(AudioMixState.ringStreak(after: [.started], startingFrom: 4) == 0)

        var last = 0.0
        for streak in 1...12 {
            let r = AudioSFX.ringPitchRatio(streak: streak)
            #expect(r >= last)
            last = r
        }
        #expect(AudioSFX.ringPitchRatio(streak: 1) == 1)
        #expect(abs(AudioSFX.ringPitchRatio(streak: 2) - pow(2, 1.0 / 12)) < 1e-12)
        #expect(AudioSFX.ringPitchRatio(streak: 50) == pow(2, 7.0 / 12))
    }

    @Test func streakCarriesAcrossFrames() {
        let state = run()
        let first = mix(state, events: [.ringCollected], streak: 0).sfxTriggers
        #expect(first == [.ringCollected(streak: 1)])
        let next = mix(state, events: [.ringCollected], streak: 1).sfxTriggers
        #expect(next == [.ringCollected(streak: 2)])
    }
}

@Suite("Procedural synth")
struct ProceduralSynthTests {
    private func render(_ synth: inout ProceduralSynth, frames: Int) -> ([Float], [Float]) {
        var l = [Float](repeating: 0, count: frames)
        var r = [Float](repeating: 0, count: frames)
        l.withUnsafeMutableBufferPointer { lp in
            r.withUnsafeMutableBufferPointer { rp in
                synth.render(frames: frames, left: lp.baseAddress!, right: rp.baseAddress!)
            }
        }
        return (l, r)
    }

    private func checkBounded(_ samples: [Float], _ label: String) -> Float {
        var peak: Float = 0
        for s in samples {
            #expect(s.isFinite, "\(label): non-finite sample")
            #expect(s >= -1 && s <= 1, "\(label): sample out of range \(s)")
            peak = max(peak, abs(s))
        }
        return peak
    }

    @Test func silentWhenOutputIsZero() {
        var synth = ProceduralSynth(sampleRate: 48_000)
        synth.setTargets(AudioMixState())
        let (l, r) = render(&synth, frames: 4_800)
        #expect(checkBounded(l, "idle") == 0)
        #expect(r.allSatisfy { $0 == 0 })
    }

    @Test func allLayersAndOneShotsStayBoundedAndAudible() {
        var synth = ProceduralSynth(sampleRate: 48_000)
        var state = run(startDistance: 15_500, startTime: 2)
        for _ in 0..<30 { state.step(dt: frame, input: .none, boosting: true) }
        let m = mix(state)
        #expect(m.dangerPulseGain > 0)
        synth.setTargets(m)
        let all: [AudioSFX] = [
            .laneDash(direction: -1, airborne: false), .laneDash(direction: 1, airborne: true), .jump, .landed,
            .ringCollected(streak: 1), .ringCollected(streak: 8), .crash, .milestone, .runStarted, .gameOver,
        ]
        for sfx in all { synth.trigger(sfx) }
        var peak: Float = 0
        var sumSquares = 0.0
        var clipped = 0
        var count = 0
        // Render 12 s in 512-frame blocks, cycling phases and toggling boost.
        for block in 0..<Int(12 * 48_000 / 512) {
            if block % 90 == 0 {
                let d = Double((block / 90) % 6) * 7_500 + 1_000
                var s = run(startDistance: d, startTime: block % 180 == 0 ? 2 : 20)
                if block % 4 == 0 { for _ in 0..<30 { s.step(dt: frame, input: .none, boosting: true) } }
                synth.setTargets(mix(s))
            }
            if block % 40 == 0 { synth.trigger(all[(block / 40) % all.count]) }
            let (l, r) = render(&synth, frames: 512)
            peak = max(peak, checkBounded(l, "block \(block)"), checkBounded(r, "block \(block)"))
            for s in l { sumSquares += Double(s * s); if abs(s) >= 0.999 { clipped += 1 }; count += 1 }
        }
        let rms = sqrt(sumSquares / Double(count))
        #expect(peak > 0.05, "synth is audible, peak \(peak)")
        #expect(rms > 0.01 && rms < 0.5, "reasonable loudness, rms \(rms)")
        #expect(clipped == 0, "no hard clipping, \(clipped) samples at full scale")
    }

    @Test func nonFiniteTargetsAreIgnored() {
        var synth = ProceduralSynth(sampleRate: 48_000)
        var m = mix(run())
        m.enginePitchRatio = .nan
        m.musicFilterCutoff = .infinity
        m.thrusterGain = .nan
        m.musicTempoBPM = .nan
        synth.setTargets(m)
        let (l, _) = render(&synth, frames: 48_000)
        #expect(checkBounded(l, "nan") > 0)
    }

    @Test func oneShotVoicesFinish() {
        var synth = ProceduralSynth(sampleRate: 44_100)
        var m = AudioMixState()
        m.sfxOutputGain = 1
        synth.setTargets(m)
        synth.trigger(.laneDash(direction: 1, airborne: false))
        synth.trigger(.ringCollected(streak: 3))
        #expect(synth.activeVoiceCount == 2)
        _ = render(&synth, frames: 44_100)
        #expect(synth.activeVoiceCount == 0)
    }

    @Test func dashIsPannedTowardItsDirection() {
        func energy(direction: Int) -> (Double, Double) {
            var synth = ProceduralSynth(sampleRate: 48_000)
            var m = AudioMixState()
            m.sfxOutputGain = 1
            synth.setTargets(m)
            _ = render(&synth, frames: 4_800) // let fades settle
            synth.trigger(.laneDash(direction: direction, airborne: false))
            let (l, r) = render(&synth, frames: 24_000)
            return (l.reduce(0) { $0 + Double($1 * $1) }, r.reduce(0) { $0 + Double($1 * $1) })
        }
        let (ll, lr) = energy(direction: -1)
        let (rl, rr) = energy(direction: 1)
        #expect(ll > lr * 1.5, "left dash louder on the left")
        #expect(rr > rl * 1.5, "right dash louder on the right")
    }

    @Test func fadesAreSmoothOnPause() {
        var synth = ProceduralSynth(sampleRate: 48_000)
        var state = run()
        synth.setTargets(mix(state))
        _ = render(&synth, frames: 48_000)
        state.pause()
        synth.setTargets(mix(state))
        let (l, _) = render(&synth, frames: 48_000)
        var maxDelta: Float = 0
        for i in 1..<l.count { maxDelta = max(maxDelta, abs(l[i] - l[i - 1])) }
        #expect(maxDelta < 0.1, "no clicks while fading, max delta \(maxDelta)")
        let tail = l.suffix(4_800).map { abs($0) }.max() ?? 0
        #expect(tail < 0.001, "silent after pause fade, \(tail)")
    }
}
