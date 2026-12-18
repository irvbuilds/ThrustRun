import Foundation

/// Musical color of the soundtrack, chosen by the time of day.
public enum MusicScaleMood: String, Sendable, Equatable, CaseIterable {
    /// Warm major pentatonic: Sunset, Sunrise, Day.
    case warm
    /// Atmospheric Dorian minor: Dusk, Night, Dawn.
    case moody

    /// Scale steps in semitones above the root.
    public var semitones: [Int] {
        switch self {
        case .warm: [0, 2, 4, 7, 9]
        case .moody: [0, 2, 3, 5, 7, 9, 10]
        }
    }
}

/// A one-shot sound the synthesizer should play.
public enum AudioSFX: Sendable, Equatable {
    /// Lane change. `direction` is -1 for left, +1 for right; `airborne` is an air dash.
    case laneDash(direction: Int, airborne: Bool)
    case jump
    case landed
    /// `streak` counts consecutive rings without a crash, starting at 1.
    case ringCollected(streak: Int)
    case crash
    /// Entered a new time-of-day phase or speed tier.
    case milestone
    case runStarted
    case gameOver

    /// Pitch multiplier for a ring chime: +1 semitone per consecutive ring, capped at +7.
    public static func ringPitchRatio(streak: Int) -> Double {
        let steps = min(max(streak - 1, 0), 7)
        return pow(2.0, Double(steps) / 12.0)
    }
}

/// User audio preferences. Both default to on.
public struct AudioSettings: Sendable, Equatable {
    public var soundEffectsEnabled: Bool
    public var musicEnabled: Bool

    public init(soundEffectsEnabled: Bool = true, musicEnabled: Bool = true) {
        self.soundEffectsEnabled = soundEffectsEnabled
        self.musicEnabled = musicEnabled
    }
}

/// Everything the audio engine needs for one frame, derived purely from the run.
/// Continuous values are targets; the synthesizer smooths toward them per sample so nothing pops.
public struct AudioMixState: Sendable, Equatable {
    /// Engine whine pitch, 1.0 at the start speed, rising with `currentSpeed`.
    public var enginePitchRatio: Double = 1
    /// Engine and wind level, 0...1.
    public var engineGain: Double = 0
    /// Boost roar level, 0...1. Tracks `boostBlend`.
    public var thrusterGain: Double = 0
    public var musicTempoBPM: Double = AudioMixState.baseTempoBPM
    /// Low-pass cutoff for the music bus, in Hz.
    public var musicFilterCutoff: Double = 3_000
    public var musicScaleMood: MusicScaleMood = .warm
    /// Music level, 0...1.
    public var musicGain: Double = 0
    /// Danger heartbeat level, 0...1. Zero above 10 s and whenever the run isn't active.
    public var dangerPulseGain: Double = 0
    /// Danger heartbeat rate in beats per second.
    public var dangerPulseRateHz: Double = 0
    /// Master level for the continuous layers (engine, boost, music, heartbeat), 0...1.
    /// Zero on the start screen, pause, background, and game over.
    public var outputGain: Double = 0
    /// Level for one-shot effects, 0...1. Like `outputGain`, but stays up after game over so the
    /// game-over sting is heard while the music fades.
    public var sfxOutputGain: Double = 0
    public var soundEffectsEnabled = true
    public var musicEnabled = true
    /// One-shots caused by this frame's events, in order.
    public var sfxTriggers: [AudioSFX] = []

    public static let baseTempoBPM = 116.0
    public static let maxTempoBPM = 138.0

    public init() {}

    /// Builds the mix for `state`. `events` are the events produced by the latest step.
    /// `ringStreak` is the streak before these events; use `AudioMixState.ringStreak(after:startingFrom:)` to advance it.
    public static func make(
        state: RunState,
        events: [RunEvent] = [],
        settings: AudioSettings = AudioSettings(),
        ringStreak: Int = 0,
        isForeground: Bool = true
    ) -> AudioMixState {
        var mix = AudioMixState()
        let config = state.config
        let running = state.phase == .running && isForeground

        // Engine pitch: 1.0 at the start speed up to ~1.75 at the fastest boosted top tier.
        let topTier = 1 + Double(config.maxSpeedTier) * config.speedTierStep
        let slowest = config.startSpeed
        let fastest = max(slowest + 1, config.maxSpeed * topTier * config.boostMultiplier)
        let speedT = clamp01((state.currentSpeed - slowest) / (fastest - slowest))
        mix.enginePitchRatio = 1 + 0.75 * speedT

        let boost = clamp01(state.boostBlend)
        mix.engineGain = running ? 1 : 0
        mix.thrusterGain = running ? boost : 0

        // Tempo: 116 BPM at tier 0, +2.5 per speed tier, up to +6 at full boost, capped at 138.
        let tier = Double(max(0, state.progression.speedTier))
        mix.musicTempoBPM = min(maxTempoBPM, baseTempoBPM + tier * 2.5 + boost * 6)

        // Filter and mood follow the time of day, crossfading through the transition span.
        let tod = state.progression.timeOfDay
        let fromCutoff = cutoff(for: tod.from)
        let toCutoff = cutoff(for: tod.to)
        let blend = clamp01(tod.blend)
        let baseCutoff = fromCutoff + (toCutoff - fromCutoff) * blend
        // Boost opens the filter up by as much as 1.8x.
        mix.musicFilterCutoff = min(12_000, baseCutoff * (1 + 0.8 * boost))
        mix.musicScaleMood = mood(for: blend >= 0.5 ? tod.to : tod.from)

        mix.musicGain = running ? 1 : 0
        mix.outputGain = running ? 1 : 0
        mix.sfxOutputGain = (running || (state.phase == .over && isForeground)) ? 1 : 0
        mix.soundEffectsEnabled = settings.soundEffectsEnabled
        mix.musicEnabled = settings.musicEnabled

        let danger = isForeground ? state.dangerAura : .none
        switch danger {
        case .none:
            mix.dangerPulseGain = 0
            mix.dangerPulseRateHz = 0
        case .warning(let urgency):
            let u = clamp01(urgency)
            mix.dangerPulseGain = 0.22 + 0.18 * u
            mix.dangerPulseRateHz = 1.0 + 0.4 * u
        case .critical(let urgency):
            let u = clamp01(urgency)
            mix.dangerPulseGain = 0.7 + 0.3 * u
            mix.dangerPulseRateHz = 1.8 + 0.6 * u
        }

        var streak = max(0, ringStreak)
        for event in events {
            switch event {
            case .started:
                streak = 0
                mix.sfxTriggers.append(.runStarted)
            case .dashed(let direction):
                mix.sfxTriggers.append(.laneDash(direction: direction, airborne: false))
            case .airDashed(let direction):
                mix.sfxTriggers.append(.laneDash(direction: direction, airborne: true))
            case .jumped:
                mix.sfxTriggers.append(.jump)
            case .landed:
                mix.sfxTriggers.append(.landed)
            case .ringCollected:
                streak += 1
                mix.sfxTriggers.append(.ringCollected(streak: streak))
            case .crashed:
                streak = 0
                mix.sfxTriggers.append(.crash)
            case .sceneryChanged, .speedTierChanged:
                mix.sfxTriggers.append(.milestone)
            case .ended:
                mix.sfxTriggers.append(.gameOver)
            case .blocked, .boostStarted, .boostEnded, .paused, .resumed:
                break
            }
        }
        return mix
    }

    /// Ring streak after `events`: +1 per ring, reset to 0 by a crash or a new run.
    public static func ringStreak(after events: [RunEvent], startingFrom streak: Int) -> Int {
        var result = max(0, streak)
        for event in events {
            switch event {
            case .ringCollected: result += 1
            case .crashed, .started: result = 0
            default: break
            }
        }
        return result
    }

    public static func mood(for phase: TimeOfDayPhase) -> MusicScaleMood {
        switch phase {
        case .sunset, .sunrise, .day: .warm
        case .dusk, .night, .dawn: .moody
        }
    }

    /// Resting music low-pass cutoff per phase, before boost.
    public static func cutoff(for phase: TimeOfDayPhase) -> Double {
        switch phase {
        case .day: 4_200
        case .sunrise: 3_600
        case .sunset: 3_200
        case .dawn: 1_600
        case .dusk: 1_300
        case .night: 950
        }
    }

    private static func clamp01(_ x: Double) -> Double {
        x.isFinite ? min(1, max(0, x)) : 0
    }
}
