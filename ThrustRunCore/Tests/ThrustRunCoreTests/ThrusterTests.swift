import Testing
@testable import ThrustRunCore

private let frame = 1.0 / 60

private func runningState(_ tweak: (inout RunConfig) -> Void = { _ in }) -> RunState {
    var config = RunConfig()
    config.generatesTrack = false
    config.startTime = 1_000
    tweak(&config)
    var state = RunState(config: config, seed: 1)
    state.start()
    return state
}

private func settle(_ state: inout RunState, seconds: Double = 1) {
    for _ in 0..<Int(seconds * 60) { state.step(dt: frame, input: .none) }
}

/// Spends the meter down with jumps (20 each), landing between them.
private func drain(_ state: inout RunState, jumps: Int) {
    for _ in 0..<jumps {
        state.step(dt: frame, input: .jump)
        settle(&state)
    }
}

@Suite("Thruster meter")
struct ThrusterMeterTests {
    @Test func meterStartsFull() {
        let state = runningState()
        #expect(state.thrust == state.config.maxThrust)
        #expect(state.thrustFraction == 1)
    }

    @Test func jumpCosts20() {
        var state = runningState()
        state.step(dt: frame, input: .jump)
        #expect(state.thrust == 80)
    }

    @Test func groundDashIsFree() {
        var state = runningState()
        let events = state.step(dt: frame, input: .dashLeft)
        #expect(events.contains(.dashed(direction: -1)))
        #expect(state.thrust == 100)
    }

    @Test func midAirDashChangesLanesAndCosts15() {
        var state = runningState()
        state.step(dt: frame, input: .jump)
        for _ in 0..<6 { state.step(dt: frame, input: .none) }
        let events = state.step(dt: frame, input: .dashRight)
        #expect(events.contains(.airDashed(direction: 1)))
        #expect(state.thrust == 100 - 20 - 15)
        settle(&state, seconds: 0.25)
        #expect(state.car.lane == 2)
        #expect(state.car.isAirborne, "the jump arc carries on through the air dash")
        settle(&state)
        #expect(!state.car.isAirborne)
        #expect(state.car.lane == 2)
    }

    @Test func midAirDashKeepsTheFlipGoing() {
        var state = runningState()
        state.step(dt: frame, input: .jump)
        for _ in 0..<10 { state.step(dt: frame, input: .none) }
        let before = state.car.flipAngle(config: state.config)
        state.step(dt: frame, input: .dashLeft)
        for _ in 0..<5 { state.step(dt: frame, input: .none) }
        #expect(state.car.flipAngle(config: state.config) > before)
        #expect(state.car.height(config: state.config) > 0)
    }

    @Test func midAirDashDodgesAWallBeforeLanding() {
        var state = runningState()
        state.step(dt: frame, input: .jump)
        state.step(dt: frame, input: .none)
        state.track.addObstacle(.wall, lane: 1, z: state.distance + 20)
        state.step(dt: frame, input: .dashLeft)
        settle(&state)
        #expect(state.crashes == 0)
        #expect(state.car.lane == 0)
    }

    @Test func ringRefillsMeterAndAddsTime() {
        var state = runningState()
        drain(&state, jumps: 3)
        #expect(state.thrust == 40)
        let timeBefore = state.timeLeft
        state.track.addRing(lane: 1, z: state.distance + 5)
        settle(&state, seconds: 0.5)
        #expect(state.thrust == 55)
        #expect(abs(state.timeLeft - (timeBefore + 3 - 0.5)) < 1e-6)
    }

    @Test func refillIsCappedAtMax() {
        var state = runningState()
        state.step(dt: frame, input: .jump)
        settle(&state)
        #expect(state.thrust == 80)
        state.track.addRing(lane: 1, z: state.distance + 5)
        state.track.addRing(lane: 1, z: state.distance + 10)
        settle(&state, seconds: 0.5)
        #expect(state.ringsCollected == 2)
        #expect(state.thrust == state.config.maxThrust)
    }

    @Test func emptyMeterBlocksAJump() {
        var state = runningState()
        drain(&state, jumps: 5)
        #expect(state.thrust == 0)
        let events = state.step(dt: frame, input: .jump)
        #expect(events.contains(.blocked(.jump)))
        #expect(!state.car.isAirborne)
    }

    @Test func lowMeterBlocksAnAirDashButNotAGroundDash() {
        var state = runningState()
        drain(&state, jumps: 4)
        #expect(state.thrust == 20)
        state.step(dt: frame, input: .jump)
        #expect(state.thrust == 0)
        let airEvents = state.step(dt: frame, input: .dashLeft)
        #expect(airEvents.contains(.blocked(.dashLeft)))
        #expect(state.car.lane == 1)
        settle(&state)
        let groundEvents = state.step(dt: frame, input: .dashLeft)
        #expect(groundEvents.contains(.dashed(direction: -1)))
    }
}

@Suite("Boost")
struct BoostTests {
    @Test func boostMultipliesSpeedBy1_5() {
        var state = runningState()
        let events = state.step(dt: frame, input: .none, boosting: true)
        #expect(events.contains(.boostStarted))
        #expect(state.isBoosting)
        // Boost ramps in over boostRampUp (0.18 s) instead of snapping to 1.5x on the first frame.
        #expect(state.currentSpeed > state.speed)
        #expect(state.currentSpeed < state.speed * 1.5)
        for _ in 0..<12 { state.step(dt: frame, input: .none, boosting: true) }
        #expect(state.boostBlend == 1)
        #expect(abs(state.currentSpeed - state.speed * 1.5) < 1e-9)
    }

    @Test func boostCoversMoreGround() {
        var plain = runningState()
        var boosted = runningState()
        for _ in 0..<60 {
            plain.step(dt: frame, input: .none)
            boosted.step(dt: frame, input: .none, boosting: true)
        }
        #expect(boosted.distance > plain.distance * 1.45)
    }

    @Test func boostDrainsAbout30PerSecond() {
        var state = runningState()
        for _ in 0..<60 { state.step(dt: frame, input: .none, boosting: true) }
        #expect(abs(state.thrust - 70) < 0.01)
    }

    @Test func boostStopsWhenTheMeterIsEmpty() {
        var state = runningState()
        var events: [RunEvent] = []
        for _ in 0..<(60 * 4) { events += state.step(dt: frame, input: .none, boosting: true) }
        #expect(state.thrust == 0)
        #expect(!state.isBoosting)
        #expect(events.contains(.boostEnded))
        for _ in 0..<30 { state.step(dt: frame, input: .none) }
        #expect(state.boostBlend == 0)
        #expect(state.currentSpeed == state.speed)
    }

    @Test func pressingBoostOnEmptyIsBlockedOnce() {
        var state = runningState()
        for _ in 0..<(60 * 4) { state.step(dt: frame, input: .none, boosting: true) }
        state.step(dt: frame, input: .none)
        var events: [RunEvent] = []
        for _ in 0..<30 { events += state.step(dt: frame, input: .none, boosting: true) }
        #expect(events.filter { $0 == .blocked(.none) }.count == 1)
    }

    @Test func releasingBoostReturnsToBaseSpeed() {
        var state = runningState()
        for _ in 0..<12 { state.step(dt: frame, input: .none, boosting: true) }
        #expect(state.boostBlend == 1)
        let events = state.step(dt: frame, input: .none, boosting: false)
        #expect(events.contains(.boostEnded))
        // Boost eases out over boostRampDown (0.40 s): still above base speed right after release.
        #expect(state.currentSpeed > state.speed)
        for _ in 0..<30 { state.step(dt: frame, input: .none) }
        #expect(state.boostBlend == 0)
        #expect(state.currentSpeed == state.speed)
    }
}

@Suite("Pause")
struct PauseTests {
    @Test func pausedRunDoesNotAdvance() {
        var state = runningState()
        settle(&state, seconds: 0.5)
        #expect(state.pause() == [.paused])
        let frozen = state
        for _ in 0..<120 {
            #expect(state.step(dt: frame, input: .jump, boosting: true).isEmpty)
        }
        #expect(state == frozen)
        #expect(state.phase == .paused)
    }

    @Test func resumeContinuesTheRun() {
        var state = runningState()
        state.pause()
        #expect(state.resume() == [.resumed])
        let before = state.distance
        state.step(dt: frame, input: .none)
        #expect(state.distance > before)
    }

    @Test func pauseOnlyAppliesWhileRunning() {
        var ready = RunState(seed: 1)
        #expect(ready.pause().isEmpty)
        #expect(ready.phase == .ready)
        var state = runningState()
        #expect(state.resume().isEmpty)
    }
}

@Suite("Hyperspeed tuning")
struct HyperspeedTests {
    @Test func speedsAreInTheNewRange() {
        let config = RunConfig()
        #expect(config.startSpeed == 100)
        #expect(config.maxSpeed == 300)
    }

    @Test func speedRampStaysWithinBounds() {
        var state = runningState()
        var lowest = state.speed
        var highest = state.speed
        for _ in 0..<(60 * 90) {
            state.step(dt: frame, input: .none)
            lowest = min(lowest, state.speed)
            highest = max(highest, state.speed)
        }
        #expect(lowest >= state.config.startSpeed)
        #expect(highest == state.config.maxSpeed)
    }

    @Test func wallsAreBuiltWithEnoughWarningAtTopBoostedSpeed() {
        let config = RunConfig()
        let topSpeed = config.maxSpeed * config.boostMultiplier
        #expect(config.spawnAhead / topSpeed >= 1.5)
    }

    @Test func rowSpacingScalesWithSpeed() {
        let config = RunConfig()
        var slow = Track(seed: 9, firstRowZ: 0)
        var fast = Track(seed: 9, firstRowZ: 0)
        slow.generate(through: 3_000, speed: config.startSpeed, config: config)
        fast.generate(through: 3_000, speed: config.maxSpeed, config: config)
        func gaps(_ track: Track) -> [Double] {
            let rows = Set(track.obstacles.map(\.z) + track.rings.map(\.z)).sorted()
            return zip(rows.dropFirst(), rows).map { $0 - $1 }
        }
        #expect(gaps(fast).allSatisfy { $0 >= config.maxSpeed * 0.75 - 1e-6 }, "rows at top speed are at least 0.75 s apart, even boosted")
        #expect(gaps(fast).count < gaps(slow).count)
    }
}

@Suite("Autopilot meter use")
struct AutopilotMeterTests {
    @Test func autopilotSpendsTheMeterAndSurvives() {
        var config = RunConfig()
        config.startTime = 10_000
        var state = RunState(config: config, seed: 42)
        state.start()
        var events: [RunEvent] = []
        for _ in 0..<(60 * 90) {
            events += state.step(dt: frame, input: Autopilot.decide(state), boosting: Autopilot.wantsBoost(state))
        }
        #expect(events.contains(.boostStarted))
        #expect(state.thrust >= 0 && state.thrust <= config.maxThrust)
        let jumps = events.filter { $0 == .jumped }.count
        let blocked = events.filter { if case .blocked = $0 { return true } else { return false } }.count
        #expect(blocked == 0, "autopilot never asks for something it can't afford")
        #expect(state.crashes < 15, "crashes: \(state.crashes), jumps: \(jumps)")
    }
}
