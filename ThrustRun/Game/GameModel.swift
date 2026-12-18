import Foundation
import Observation
import SwiftUI
import ThrustRunCore

/// What the HUD shows, rounded so SwiftUI only redraws when a visible number changes.
struct HUDReadout: Equatable {
    var tenthsLeft = 0
    var kilometersPerHour = 0
    var meters = 0
    /// Thruster meter, 0...100.
    var thrustPercent = 100
    var isBoosting = false
    var dangerAura: DangerAuraState = .none
    var timeOfDay: TimeOfDayPhase = .sunset
    var speedTier = 0

    init() {}

    init(_ state: RunState) {
        tenthsLeft = Int((state.timeLeft * 10).rounded(.up))
        kilometersPerHour = Int(state.currentSpeed * 3.6)
        meters = state.score
        thrustPercent = Int((state.thrustFraction * 100).rounded())
        isBoosting = state.isBoosting
        dangerAura = state.dangerAura
        let prog = state.progression
        timeOfDay = prog.timeOfDay.activePhase
        speedTier = prog.speedTier
    }

    var secondsLeft: Double { Double(tenthsLeft) / 10 }
}

/// Owns the current run and turns frame ticks, swipes, and the boost button into simulation steps.
@Observable
final class GameModel {
    private(set) var phase: RunPhase = .ready
    private(set) var hud = HUDReadout()
    private(set) var bestScore: Int
    private(set) var lastScore = 0
    private(set) var isNewBest = false
    private(set) var crashCount = 0
    private(set) var ringCount = 0
    /// Bumps when the meter can't pay for an action; the HUD flashes and a haptic plays.
    private(set) var blockedCount = 0
    /// Boost toggled on with the VoiceOver "Boost" action.
    private(set) var accessibilityBoost = false
    /// Brief milestone callout toast shown when entering a new time-of-day phase or speed tier.
    private(set) var calloutText: String?

    /// Read by the renderer every frame; not observed, so it doesn't redraw SwiftUI.
    @ObservationIgnored private(set) var state: RunState
    @ObservationIgnored private var pendingInput: RunInput = .none
    @ObservationIgnored private let options: LaunchOptions
    @ObservationIgnored private let store: BestScoreStore
    @ObservationIgnored private var demoClock = 0.0
    @ObservationIgnored private var calloutRemaining = 0.0
    /// The finger on the play area, if any. Holding still in the bottom half boosts.
    @ObservationIgnored private var touch: TouchTracker?
    /// Procedural audio. Nil in previews/tests that don't want audio.
    @ObservationIgnored let audio: GameAudio?
    @ObservationIgnored let audioSettings: AudioSettingsStore
    /// Consecutive rings without a crash, for the rising ring chime.
    @ObservationIgnored private var ringStreak = 0
    /// False while the app is inactive or backgrounded.
    @ObservationIgnored private var isForeground = true

    init(
        options: LaunchOptions = .current,
        store: BestScoreStore = BestScoreStore(),
        audio: GameAudio? = GameAudio(),
        audioSettings: AudioSettingsStore = AudioSettingsStore()
    ) {
        self.options = options
        self.store = store
        self.audio = audio
        self.audioSettings = audioSettings
        if options.resetBest { store.reset() }
        bestScore = store.best
        state = RunState(config: options.config, seed: options.seed ?? 1)
        audio?.onInterruptionBegan = { [weak self] in self?.pause() }
        audio?.start()
        publishAudio()
        if options.autostart { start() }
    }

    // MARK: Audio

    /// Sends the current mix to the audio engine. Called after every simulation step and state change.
    private func publishAudio(events: [RunEvent] = []) {
        guard let audio else { return }
        let mix = AudioMixState.make(
            state: state,
            events: events,
            settings: audioSettings.settings,
            ringStreak: ringStreak,
            isForeground: isForeground
        )
        ringStreak = AudioMixState.ringStreak(after: events, startingFrom: ringStreak)
        audio.publish(mix)
    }

    /// Re-publishes the mix after a Sound Effects or Music toggle changes.
    func audioSettingsChanged() {
        publishAudio()
    }

    func setForeground(_ foreground: Bool) {
        isForeground = foreground
        if foreground {
            audio?.resumeEngineIfNeeded()
        } else {
            pause()
        }
        publishAudio()
        if !foreground { audio?.suspend() }
    }

    func start() {
        state = RunState(config: options.config, seed: options.seed ?? UInt64.random(in: 1...UInt64.max))
        state.start()
        pendingInput = .none
        touch = nil
        accessibilityBoost = false
        isNewBest = false
        demoClock = 0
        calloutText = nil
        calloutRemaining = 0
        ringStreak = 0
        phase = .running
        hud = HUDReadout(state)
        audio?.resumeEngineIfNeeded()
        publishAudio(events: [.started])
        if options.config.startDistance >= options.config.sceneryPhaseInterval {
            let prog = state.progression
            let phaseName = prog.timeOfDay.activePhase.displayName
            if prog.speedTier > 0 {
                showCallout("\(phaseName) · TIER \(prog.speedTier + 1)")
            } else {
                showCallout(phaseName)
            }
        }
        log("start seed=\(state.seed) startDistance=\(Int(options.config.startDistance))")
    }

    func send(_ input: RunInput) {
        guard phase == .running, input != .none else { return }
        pendingInput = input
    }

    // MARK: Touch: swipe anywhere, hold the bottom half to boost

    func touchMoved(startY: Double, height: Double, dx: Double, dy: Double) {
        guard phase == .running else { return }
        if touch == nil { touch = TouchTracker(startY: startY, height: height) }
        send(touch?.move(dx: dx, dy: dy) ?? .none)
    }

    func touchEnded(dx: Double, dy: Double) {
        let input = touch?.end(dx: dx, dy: dy) ?? .none
        touch = nil
        send(input)
    }

    /// VoiceOver can't hold, so its "Boost" action toggles boost instead.
    func toggleAccessibilityBoost() {
        guard phase == .running else { return }
        accessibilityBoost.toggle()
        announce(accessibilityBoost ? String(localized: "Boost on") : String(localized: "Boost off"))
    }

    func pause() {
        guard phase == .running else { return }
        state.pause()
        touch = nil
        accessibilityBoost = false
        phase = .paused
        hud = HUDReadout(state)
        publishAudio()
        log("paused")
    }

    func resume() {
        guard phase == .paused else { return }
        state.resume()
        phase = .running
        hud = HUDReadout(state)
        audio?.resumeEngineIfNeeded()
        publishAudio()
        log("resumed")
    }

    func tick(dt: Double) {
        guard phase == .running else { return }
        let clamped = min(dt, 0.05)
        touch?.advance(by: clamped)
        if calloutRemaining > 0 {
            calloutRemaining = max(0, calloutRemaining - clamped)
            if calloutRemaining == 0 {
                calloutText = nil
            }
        }
        let input = nextInput(dt: clamped)
        let boosting = options.forceBoost || accessibilityBoost || (touch?.isBoosting ?? false)
            || (options.autoplay && Autopilot.wantsBoost(state))
        pendingInput = .none
        let events = state.step(dt: clamped, input: input, boosting: boosting)
        for event in events { handle(event) }
        publishAudio(events: events)
        let next = HUDReadout(state)
        if next != hud { hud = next }
        if let pauseAt = options.pauseAfter, state.elapsed >= pauseAt { pause() }
    }

    private func nextInput(dt: Double) -> RunInput {
        if options.demoAirDash {
            let before = demoClock.truncatingRemainder(dividingBy: 3)
            demoClock += dt
            let now = demoClock.truncatingRemainder(dividingBy: 3)
            if now < before { return .jump }
            if before < 0.2, now >= 0.2 { return state.car.lane == 0 ? .dashRight : .dashLeft }
        }
        return options.autoplay ? Autopilot.decide(state) : pendingInput
    }

    private func handle(_ event: RunEvent) {
        log("\(event) lane=\(state.car.lane) meters=\(state.score) speed=\(Int(state.currentSpeed)) thrust=\(Int(state.thrust)) timeLeft=\(String(format: "%.1f", state.timeLeft))")
        switch event {
        case .ringCollected:
            ringCount += 1
            announce(String(localized: "Ring, plus 3 seconds"))
        case .crashed:
            crashCount += 1
            announce(String(localized: "Crash, minus 5 seconds"))
        case .blocked:
            blockedCount += 1
        case .sceneryChanged(let phase):
            showCallout("\(phase.displayName) · \(formatKm(state.distance))")
        case .speedTierChanged(let tier):
            showCallout("SPEED TIER \(tier + 1) · \(formatKm(state.distance))")
        case .ended:
            finish()
        case .started, .dashed, .airDashed, .jumped, .landed, .boostStarted, .boostEnded, .paused, .resumed:
            break
        }
    }

    private func showCallout(_ text: String) {
        calloutText = text
        calloutRemaining = 2.6
    }

    private func formatKm(_ meters: Double) -> String {
        let km = meters / 1000.0
        if abs(km - km.rounded()) < 0.05 {
            return "\(Int(km.rounded())) KM"
        }
        return String(format: "%.1f KM", km)
    }

    private func finish() {
        lastScore = state.score
        isNewBest = lastScore > bestScore
        store.record(lastScore)
        bestScore = store.best
        touch = nil
        accessibilityBoost = false
        calloutText = nil
        calloutRemaining = 0
        phase = .over
        publishAudio()
        announce(String(localized: "Time's up. \(lastScore) meters."))
    }

    private func announce(_ message: String) {
        AccessibilityNotification.Announcement(message).post()
    }

    private func log(_ message: @autoclosure () -> String) {
        guard options.logEvents else { return }
        print("[ThrustRun] t=\(String(format: "%.2f", state.elapsed)) \(message())")
        fflush(stdout)
    }
}
