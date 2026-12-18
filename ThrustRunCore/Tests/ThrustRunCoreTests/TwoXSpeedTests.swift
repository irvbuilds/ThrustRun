import Testing
@testable import ThrustRunCore

private let frame = 1.0 / 60

/// A hand-placed run already at top speed (300 m/s, 450 m/s boosted).
private func topSpeedRun(boosted: Bool = false) -> RunState {
    var config = RunConfig()
    config.generatesTrack = false
    config.startTime = 1_000
    config.startSpeed = config.maxSpeed
    var state = RunState(config: config, seed: 1)
    state.start()
    if boosted {
        // Boost ramps in over boostRampUp; start these full-power checks already at full boost.
        state.warmUpBoostForTesting()
    }
    return state
}

private func rowGaps(_ track: Track) -> [Double] {
    let rows = Set(track.obstacles.map(\.z) + track.rings.map(\.z)).sorted()
    return zip(rows.dropFirst(), rows).map { $0 - $1 }
}

@Suite("2x speed tuning")
struct TwoXSpeedTests {
    @Test func speedsAreDoubled() {
        let config = RunConfig()
        #expect(config.startSpeed == 100)
        #expect(config.maxSpeed == 300)
        #expect(config.maxSpeed * config.boostMultiplier == 450)
        #expect(config.minSpeed == 60)
    }

    @Test func rampReachesTopSpeedInTheSameTime() {
        var config = RunConfig()
        config.generatesTrack = false
        config.startTime = 1_000
        var state = RunState(config: config, seed: 1)
        state.start()
        let seconds = (state.config.maxSpeed - state.config.startSpeed) / state.config.acceleration
        #expect(abs(seconds - 50) < 1e-9)
        for _ in 0..<Int(50 * 60) { state.step(dt: frame, input: .none) }
        #expect(abs(state.speed - state.config.maxSpeed) < 1e-6)
    }

    @Test func safeStartGivesTheSameSettlingTime() {
        let config = RunConfig()
        #expect(config.safeStart / config.startSpeed >= 1.8 - 1e-9)
    }

    @Test func spawnHorizonKeepsTheSameWarningTime() {
        let config = RunConfig()
        #expect(config.spawnAhead == 800)
        #expect(config.spawnAhead / (config.maxSpeed * config.boostMultiplier) >= 1.75)
    }
}

@Suite("2x spacing and reaction time")
struct TwoXSpacingTests {
    @Test(arguments: [100.0, 200.0, 300.0])
    func rowsAreFarEnoughApartForABoostedJump(speed: Double) {
        let config = RunConfig()
        var track = Track(seed: 9, firstRowZ: 0)
        track.generate(through: 20_000, speed: speed, config: config)
        let boosted = speed * config.boostMultiplier
        let gaps = rowGaps(track)
        #expect(gaps.count > 20)
        // Time between rows while boosting stays at least rowGapSeconds.
        #expect(gaps.allSatisfy { $0 / boosted >= config.rowGapSeconds - 1e-9 })
        // A jump covers jumpDuration of boosted travel and must land before the next row.
        #expect(gaps.allSatisfy { $0 > boosted * config.jumpDuration })
    }

    @Test func generatedTrackKeepsRowsApartThroughAFullRun() {
        var config = RunConfig()
        config.startTime = 10_000
        var state = RunState(config: config, seed: 42)
        state.start()
        var rows: Set<Double> = []
        for _ in 0..<(60 * 90) {
            for item in state.track.obstacles { rows.insert(item.z) }
            for ring in state.track.rings { rows.insert(ring.z) }
            state.step(dt: frame, input: Autopilot.decide(state), boosting: Autopilot.wantsBoost(state))
        }
        let sorted = rows.sorted()
        let gaps = zip(sorted.dropFirst(), sorted).map { $0 - $1 }
        // Early rows are laid out for the slower speed of that moment; compare with the start speed.
        let startBoosted = config.startSpeed * config.boostMultiplier
        #expect(gaps.count > 30)
        #expect(gaps.allSatisfy { $0 > startBoosted * config.jumpDuration }, "smallest gap \(gaps.min() ?? 0)")
        #expect(gaps.allSatisfy { $0 >= config.minRowGap - 1e-6 })
    }

    @Test func boostedJumpOverABarrierLandsBeforeTheNextRow() {
        var state = topSpeedRun(boosted: true)
        let config = state.config
        let gap = config.maxSpeed * config.boostMultiplier * config.rowGapSeconds
        state.track.addObstacle(.lowBarrier, lane: 1, z: 60)
        state.track.addObstacle(.lowBarrier, lane: 1, z: 60 + gap)
        var jumped = false
        var events: [RunEvent] = []
        while state.distance < 60 + gap + 20 {
            // Jump so the car is mid-flip over the first barrier.
            let input: RunInput = (!jumped && 60 - state.distance <= state.currentSpeed * config.jumpDuration * 0.45) ? .jump : .none
            if input == .jump { jumped = true }
            events += state.step(dt: frame, input: input, boosting: true)
        }
        #expect(jumped)
        #expect(events.contains(.landed))
        #expect(state.crashes == 1, "only the second barrier, met on the ground, should hit")
        let landed = events.firstIndex(of: .landed)
        let crashed = events.firstIndex(of: .crashed(.lowBarrier))
        #expect(landed != nil && crashed != nil && landed! < crashed!, "landed before reaching the next row")
    }
}

@Suite("No tunneling at high speed")
struct TunnelingTests {
    @Test(arguments: [1.0 / 30, 1.0 / 20, 1.0 / 10])
    func wallsAreHitAt450MetersPerSecond(dt: Double) {
        for offset in stride(from: 0.5, through: 44.0, by: 0.5) {
            var state = topSpeedRun(boosted: true)
            #expect(abs(state.currentSpeed - 450) < 1)
            state.track.addObstacle(.wall, lane: 1, z: offset)
            var steps = 0
            while state.distance < offset + 30, steps < 200 {
                state.step(dt: dt, input: .none, boosting: true)
                steps += 1
            }
            #expect(state.crashes == 1, "wall at \(offset) m with dt \(dt): crashes \(state.crashes)")
        }
    }

    @Test(arguments: [1.0 / 30, 1.0 / 20, 1.0 / 10])
    func ringsAreCollectedAt450MetersPerSecond(dt: Double) {
        for offset in stride(from: 0.5, through: 44.0, by: 0.5) {
            var state = topSpeedRun(boosted: true)
            state.track.addRing(lane: 1, z: offset)
            var steps = 0
            while state.distance < offset + 30, steps < 200 {
                state.step(dt: dt, input: .none, boosting: true)
                steps += 1
            }
            #expect(state.ringsCollected == 1, "ring at \(offset) m with dt \(dt)")
        }
    }

    @Test func severalItemsInOneLongFrameAllCount() {
        var state = topSpeedRun(boosted: true)
        state.track.addRing(lane: 1, z: 10)
        state.track.addObstacle(.wall, lane: 1, z: 25)
        state.track.addRing(lane: 1, z: 40)
        let events = state.step(dt: 0.1, input: .none, boosting: true)
        #expect(state.distance > 40)
        #expect(state.ringsCollected == 2)
        #expect(state.crashes == 1)
        #expect(events.contains(.crashed(.wall)))
    }

    @Test func barrierClearedInTheAirDoesNotHitAfterLanding() {
        var state = topSpeedRun()
        // Barrier near the top of the flip, so the car lands well past it.
        state.track.addObstacle(.lowBarrier, lane: 1, z: 0.375 * 300)
        state.step(dt: frame, input: .jump)
        var events: [RunEvent] = []
        for _ in 0..<90 { events += state.step(dt: frame, input: .none) }
        #expect(events.contains(.landed))
        #expect(state.crashes == 0)
    }
}

@Suite("Autopilot at 2x speed")
struct TwoXAutopilotTests {
    @Test(arguments: [UInt64(1), 7, 42, 2026])
    func autopilotSurvivesAt2xSpeed(seed: UInt64) {
        var config = RunConfig()
        config.startTime = 10_000
        var state = RunState(config: config, seed: seed)
        state.start()
        var idle = state
        for _ in 0..<(60 * 90) {
            state.step(dt: frame, input: Autopilot.decide(state), boosting: Autopilot.wantsBoost(state))
            idle.step(dt: frame, input: .none)
        }
        #expect(state.speed == config.maxSpeed)
        #expect(state.crashes <= 2, "seed \(seed): autopilot crashed \(state.crashes) times, idle \(idle.crashes)")
        #expect(state.crashes * 4 < idle.crashes)
    }

    @Test func autopilotReaches450AndSurvives() {
        var config = RunConfig()
        config.startTime = 10_000
        var state = RunState(config: config, seed: 42)
        state.start()
        var topSeen = 0.0
        for _ in 0..<(60 * 90) {
            state.step(dt: frame, input: Autopilot.decide(state), boosting: Autopilot.wantsBoost(state))
            topSeen = max(topSeen, state.currentSpeed)
        }
        #expect(topSeen > 440, "top speed seen \(topSeen)")
        #expect(state.crashes <= 2, "crashes \(state.crashes)")
    }

    @Test func longFramesAt30FpsDoNotTunnelWithTheAutopilot() {
        var config = RunConfig()
        config.startTime = 10_000
        var fine = RunState(config: config, seed: 7)
        var coarse = fine
        fine.start()
        coarse.start()
        for _ in 0..<(30 * 60) {
            coarse.step(dt: 1.0 / 30, input: Autopilot.decide(coarse), boosting: Autopilot.wantsBoost(coarse))
        }
        for _ in 0..<(60 * 60) {
            fine.step(dt: frame, input: Autopilot.decide(fine), boosting: Autopilot.wantsBoost(fine))
        }
        #expect(coarse.crashes <= 2, "30 fps autopilot crashes \(coarse.crashes)")
        #expect(fine.crashes <= 2, "60 fps autopilot crashes \(fine.crashes)")
    }
}
