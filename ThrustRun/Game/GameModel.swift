import Foundation
import Observation
import SwiftUI
import ThrustRunCore

/// What the HUD shows, rounded so SwiftUI only redraws when a visible number changes.
struct HUDReadout: Equatable {
    var tenthsLeft = 0
    var kilometersPerHour = 0
    var meters = 0

    init() {}

    init(_ state: RunState) {
        tenthsLeft = Int((state.timeLeft * 10).rounded(.up))
        kilometersPerHour = Int(state.speed * 3.6)
        meters = state.score
    }

    var secondsLeft: Double { Double(tenthsLeft) / 10 }
}

/// Owns the current run and turns frame ticks and swipes into simulation steps.
@Observable
final class GameModel {
    private(set) var phase: RunPhase = .ready
    private(set) var hud = HUDReadout()
    private(set) var bestScore: Int
    private(set) var lastScore = 0
    private(set) var isNewBest = false
    private(set) var crashCount = 0
    private(set) var ringCount = 0

    /// Read by the renderer every frame; not observed, so it doesn't redraw SwiftUI.
    @ObservationIgnored private(set) var state: RunState
    @ObservationIgnored private var pendingInput: RunInput = .none
    @ObservationIgnored private let options: LaunchOptions
    @ObservationIgnored private let store: BestScoreStore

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
        isNewBest = false
        phase = .running
        hud = HUDReadout(state)
        log("start seed=\(state.seed)")
    }

    func send(_ input: RunInput) {
        guard phase == .running, input != .none else { return }
        pendingInput = input
    }

    func tick(dt: Double) {
        guard phase == .running else { return }
        let input = options.autoplay ? Autopilot.decide(state) : pendingInput
        pendingInput = .none
        // Clamp long frames (app switch, debugger) so one tick can't skip a whole row.
        let events = state.step(dt: min(dt, 1.0 / 20), input: input)
        for event in events { handle(event) }
        let readout = HUDReadout(state)
        if readout != hud { hud = readout }
    }

    private func handle(_ event: RunEvent) {
        log("\(event) lane=\(state.car.lane) meters=\(state.score) timeLeft=\(String(format: "%.1f", state.timeLeft))")
        switch event {
        case .ringCollected:
            ringCount += 1
            announce(String(localized: "Ring, plus 3 seconds"))
        case .crashed:
            crashCount += 1
            announce(String(localized: "Crash, minus 5 seconds"))
        case .ended:
            finish()
        case .started, .dashed, .jumped, .landed:
            break
        }
    }

    private func finish() {
        lastScore = state.score
        isNewBest = lastScore > bestScore
        store.record(lastScore)
        bestScore = store.best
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
