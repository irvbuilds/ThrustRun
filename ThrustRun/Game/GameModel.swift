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

    init() {}

    init(_ state: RunState) {
        tenthsLeft = Int((state.timeLeft * 10).rounded(.up))
        kilometersPerHour = Int(state.currentSpeed * 3.6)
        meters = state.score
        thrustPercent = Int((state.thrustFraction * 100).rounded())
        isBoosting = state.isBoosting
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

    /// Read by the renderer every frame; not observed, so it doesn't redraw SwiftUI.
    @ObservationIgnored private(set) var state: RunState
    @ObservationIgnored private var pendingInput: RunInput = .none
    @ObservationIgnored private let options: LaunchOptions
    @ObservationIgnored private let store: BestScoreStore
    @ObservationIgnored private var demoClock = 0.0
    /// The finger on the play area, if any. Holding still in the bottom half boosts.
    @ObservationIgnored private var touch: TouchTracker?

    init(options: LaunchOptions = .current, store: BestScoreStore = BestScoreStore()) {
        self.options = options
        self.store = store
        if options.resetBest { store.reset() }
        bestScore = store.best
        state = RunState(config: options.config, seed: options.seed ?? 1)
        if options.autostart { start() }
    }

    func start() {
        state = RunState(config: options.config, seed: options.seed ?? UInt64.random(in: 1...UInt64.max))
        state.start()
        pendingInput = .none
        touch = nil
        accessibilityBoost = false
        isNewBest = false
        demoClock = 0
        phase = .running
        hud = HUDReadout(state)
        log("start seed=\(state.seed)")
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
        pendingInput = .none
        phase = .paused
        log("paused")
    }

    func resume() {
        guard phase == .paused else { return }
        state.resume()
        phase = .running
        log("resumed")
    }

    func tick(dt: Double) {
        guard phase == .running else { return }
        if let pauseAfter = options.pauseAfter, state.elapsed >= pauseAfter, state.elapsed - dt < pauseAfter {
            pause()
            return
        }
        touch?.advance(by: dt)
        let input = nextInput(dt: dt)
        pendingInput = .none
        let held = touch?.isBoosting == true || accessibilityBoost
        let boosting = options.forceBoost || (options.autoplay ? Autopilot.wantsBoost(state) : held)
        // Clamp long frames (app switch, debugger) so one tick can't skip a whole row.
        let events = state.step(dt: min(dt, 1.0 / 20), input: input, boosting: boosting)
        for event in events { handle(event) }
        let readout = HUDReadout(state)
        if readout != hud { hud = readout }
    }

    private func nextInput(dt: Double) -> RunInput {
        if options.demoAirDash {
            // Jump, then fire an air dash 0.2 s later, every 3 s.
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
        case .ended:
            finish()
        case .started, .dashed, .airDashed, .jumped, .landed, .boostStarted, .boostEnded, .paused, .resumed:
            break
        }
    }

    private func finish() {
        lastScore = state.score
        isNewBest = lastScore > bestScore
        store.record(lastScore)
        bestScore = store.best
        touch = nil
        accessibilityBoost = false
        phase = .over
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
