import Testing
@testable import ThrustRunCore

private let frame = 1.0 / 60

private func run() -> RunState {
    var config = RunConfig()
    config.generatesTrack = false
    config.startTime = 1_000
    var state = RunState(config: config, seed: 1)
    state.start()
    return state
}

@Suite("Smooth boost ramp")
struct BoostRampTests {
    @Test func rampUpIsGradualAndReachesFullPowerWithinTwoTenths() {
        var state = run()
        var speeds: [Double] = []
        var elapsed = 0.0
        while state.boostBlend < 1, elapsed < 1 {
            state.step(dt: frame, input: .none, boosting: true)
            speeds.append(state.currentSpeed)
            elapsed += frame
        }
        #expect(state.boostBlend == 1)
        #expect(elapsed <= 0.2 + 1e-9, "full boost after \(elapsed) s")
        #expect(speeds.count >= 8, "ramp spans several frames")
        // Monotonic, and no single frame jumps more than a fraction of the full boost gain.
        let gain = state.effectiveBaseSpeed * (state.config.boostMultiplier - 1)
        for (a, b) in zip(speeds, speeds.dropFirst()) {
            #expect(b >= a - 1e-9)
            #expect(b - a < gain * 0.2, "single-frame jump \(b - a)")
        }
        #expect(abs(state.currentSpeed - state.effectiveBaseSpeed * state.config.boostMultiplier) < 1e-6)
    }

    @Test func releaseEasesDownWithoutCutout() {
        var state = run()
        for _ in 0..<20 { state.step(dt: frame, input: .none, boosting: true) }
        #expect(state.boostBlend == 1)
        var speeds: [Double] = []
        for _ in 0..<30 {
            state.step(dt: frame, input: .none, boosting: false)
            speeds.append(state.currentSpeed)
        }
        // The base speed keeps accelerating, so compare the boost share, not raw speed.
        var blends: [Double] = []
        state = run()
        for _ in 0..<20 { state.step(dt: frame, input: .none, boosting: true) }
        for _ in 0..<30 {
            state.step(dt: frame, input: .none, boosting: false)
            blends.append(state.boostBlend)
        }
        #expect(blends[0] > 0.9 && blends[0] < 1, "no instant drop on release: \(blends[0])")
        for (a, b) in zip(blends, blends.dropFirst()) {
            #expect(b <= a + 1e-9)
            #expect(a - b < 0.1, "single-frame blend drop \(a - b)")
        }
        #expect(state.boostBlend == 0)
        #expect(state.currentSpeed == state.speed)
    }

    @Test func runningOutOfFuelEasesDownSmoothly() {
        var state = run()
        for _ in 0..<(60 * 5) {
            state.step(dt: frame, input: .none, boosting: true)
            if !state.isBoosting { break }
        }
        #expect(state.thrust == 0)
        #expect(!state.isBoosting)
        #expect(state.boostBlend > 0.5, "blend decays instead of snapping off")
        let before = state.currentSpeed
        state.step(dt: frame, input: .none)
        #expect(state.currentSpeed < before)
        #expect(state.currentSpeed > state.speed)
    }

    @Test func blendNeverLeavesUnitRange() {
        var state = run()
        for i in 0..<600 {
            let boosting = (i / 25) % 2 == 0
            state.step(dt: frame, input: .none, boosting: boosting)
            #expect(state.boostBlend >= 0 && state.boostBlend <= 1)
            #expect(state.currentSpeed >= state.effectiveBaseSpeed - 1e-9)
            #expect(state.currentSpeed <= state.effectiveBaseSpeed * state.config.boostMultiplier + 1e-9)
        }
    }
}
