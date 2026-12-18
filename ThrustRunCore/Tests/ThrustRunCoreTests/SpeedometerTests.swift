import Foundation
import Testing
@testable import ThrustRunCore

private let frame = 1.0 / 60

/// A run with no generated track, optionally starting partway into the run (for speed tiers).
/// `reachesTopQuickly` gets to top speed within a few meters, so the calibration anchors
/// (the default startSpeed) stay unchanged, unlike raising startSpeed to maxSpeed.
private func mphRun(
    startDistance: Double = 0,
    reachesTopQuickly: Bool = false,
    acceleration: Double? = nil
) -> RunState {
    var config = RunConfig()
    config.generatesTrack = false
    config.startTime = 1_000
    config.startDistance = startDistance
    if reachesTopQuickly { config.acceleration = 100_000 }
    if let acceleration { config.acceleration = acceleration }
    var state = RunState(config: config, seed: 1)
    state.start()
    if reachesTopQuickly {
        for _ in 0..<6 { state.step(dt: frame, input: .none) }
    }
    return state
}

private func mph(_ speed: Double, config: RunConfig = RunConfig()) -> Int {
    Speedometer.displayMilesPerHour(forSpeed: speed, config: config)
}

@Suite("Speedometer MPH calibration")
struct SpeedometerTests {
    @Test func anchorsMatchSupercarRange() {
        #expect(mph(0) == 0)
        #expect(mph(60) == 54)    // minSpeed
        #expect(mph(100) == 90)   // startSpeed, launch
        #expect(mph(300) == 204)  // maxSpeed, top cruise
        #expect(mph(450) == 290)  // maxSpeed * boostMultiplier, full boost
    }

    @Test func exactValuesFollowThePiecewiseLine() {
        let config = RunConfig()
        #expect(Speedometer.milesPerHour(forSpeed: 80, config: config) == 72)
        let at300 = Speedometer.milesPerHour(forSpeed: 300, config: config)
        #expect(abs(at300 - (90 + 200 * 200 / 350)) < 1e-9)
        #expect(Speedometer.milesPerHour(forSpeed: 100, config: config) == 90)
    }

    @Test(arguments: [-1.0, -300.0, Double.nan, .infinity, -.infinity])
    func unsafeSpeedsReadZero(speed: Double) {
        #expect(mph(speed) == 0)
    }

    @Test func higherTiersKeepClimbingPast290() {
        // Tier 4 top boosted speed: 300 * 1.6 * 1.5 = 720 m/s.
        #expect(mph(480) > 290)
        #expect(mph(720) > mph(480))
        var previous = mph(0)
        for speed in stride(from: 1.0, through: 1_000.0, by: 1.0) {
            let value = mph(speed)
            #expect(value >= previous)
            previous = value
        }
        #expect(mph(1_000) > mph(720))
    }

    @Test func runStartsAt90MPH() {
        #expect(mphRun().displayMilesPerHour == 90)
    }

    @Test func speedRampIsSmoothAndMonotonic() {
        // Default acceleration reaches top speed right at 10,000 m, where speed tier 1 begins.
        // A slightly faster ramp reaches top speed inside tier 0; the per-frame change stays well under 1 mph.
        var state = mphRun(acceleration: 8)
        var previous = state.displayMilesPerHour
        var biggestJump = 0
        // Run until top speed, staying inside speed tier 0 (a tier change steps the world speed up).
        while state.speed < state.config.maxSpeed, state.phase == .running {
            state.step(dt: frame, input: .none)
            let value = state.displayMilesPerHour
            #expect(value >= previous)
            biggestJump = max(biggestJump, value - previous)
            previous = value
        }
        #expect(state.speed == state.config.maxSpeed)
        #expect(state.progression.speedTier == 0)
        #expect(state.displayMilesPerHour == 204)
        // No visible jumps on the readout frame to frame.
        #expect(biggestJump <= 1)
    }

    @Test func boostBlendRampsReadoutSmoothlyUpAndDown() {
        var state = mphRun(reachesTopQuickly: true)
        #expect(state.speed == state.config.maxSpeed)
        #expect(state.progression.speedTier == 0)
        #expect(state.displayMilesPerHour == 204)
        var readings: [Int] = []
        for _ in 0..<30 {
            state.step(dt: frame, input: .none, boosting: true)
            readings.append(state.displayMilesPerHour)
        }
        #expect(state.boostBlend == 1)
        #expect(state.displayMilesPerHour == 290)
        for (a, b) in zip(readings, readings.dropFirst()) { #expect(b >= a) }
        #expect(Set(readings).count >= 5)  // passes through intermediate values, not a snap

        var down: [Int] = []
        for _ in 0..<40 {
            state.step(dt: frame, input: .none, boosting: false)
            down.append(state.displayMilesPerHour)
        }
        #expect(state.boostBlend == 0)
        #expect(state.displayMilesPerHour == 204)
        for (a, b) in zip(down, down.dropFirst()) { #expect(b <= a) }
        #expect(Set(down).count >= 5)
    }

    @Test func speedTiersRiseMonotonically() {
        var cruise: [Int] = []
        var boosted: [Int] = []
        for tier in 0...4 {
            let distance = Double(tier) * RunConfig().speedTierInterval + 100
            var state = mphRun(startDistance: distance, reachesTopQuickly: true)
            #expect(state.progression.speedTier == tier)
            #expect(state.speed == state.config.maxSpeed)
            cruise.append(state.displayMilesPerHour)
            state.warmUpBoostForTesting()
            boosted.append(state.displayMilesPerHour)
        }
        #expect(cruise[0] == 204)
        #expect(boosted[0] == 290)
        for (a, b) in zip(cruise, cruise.dropFirst()) { #expect(b > a) }
        for (a, b) in zip(boosted, boosted.dropFirst()) { #expect(b > a) }
        for (c, b) in zip(cruise, boosted) { #expect(b > c) }
    }

    @Test func crashDropsDisplayedMPHImmediately() {
        var state = mphRun(reachesTopQuickly: true)
        state.track.addObstacle(.wall, lane: state.config.centerLane, z: state.distance + 20)
        let before = state.displayMilesPerHour
        var crashed = false
        while !crashed, state.phase == .running {
            crashed = state.step(dt: frame, input: .none).contains(.crashed(.wall))
        }
        #expect(crashed)
        #expect(state.crashes == 1)
        // 300 -> 180 m/s: 90 + 80 * 200/350 = 135.7 -> 136 mph.
        #expect(before == 204)
        #expect(state.displayMilesPerHour == 136)
    }

    @Test func crashAtLaunchDropsToMinSpeedReadout() {
        var state = mphRun()
        state.track.addObstacle(.wall, lane: state.config.centerLane, z: state.distance + 20)
        var crashed = false
        while !crashed, state.phase == .running {
            crashed = state.step(dt: frame, input: .none).contains(.crashed(.wall))
        }
        #expect(crashed)
        // 100 * 0.6 = 60 m/s = minSpeed -> 54 mph.
        #expect(state.displayMilesPerHour == 54)
    }
}
