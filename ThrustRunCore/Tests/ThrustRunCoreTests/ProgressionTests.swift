import Testing
@testable import ThrustRunCore

private let frame = 1.0 / 60

@Suite("2,500 m obstacle difficulty ramp")
struct ObstacleDifficultyTests {
    @Test(arguments: [
        (0.0, 0),
        (2_499.9, 0),
        (2_500.0, 1),
        (5_000.0, 2),
        (7_500.0, 3),
        (10_000.0, 4),
        (12_500.0, 5),
    ])
    func obstacleTierAdvancesEvery2500Meters(distance: Double, expectedTier: Int) {
        let state = ProgressionState.evaluate(distance: distance, config: RunConfig())
        #expect(state.obstacleTier == expectedTier)
    }

    @Test func spacingSlackTightensAndDensityRampsMonotonically() {
        var previousSlack = Double.greatestFiniteMagnitude
        var previousMulti = -1.0
        var previousEmpty = 2.0
        for tier in 0...6 {
            let slack = Track.gapSlack(forObstacleTier: tier)
            let multi = Track.multiLaneProbability(forObstacleTier: tier)
            let empty = Track.emptyRowProbability(forObstacleTier: tier)
            #expect(slack <= previousSlack)
            #expect(slack >= 0.10)
            #expect(multi >= previousMulti)
            #expect(empty <= previousEmpty)
            #expect(empty >= 0.05)
            previousSlack = slack
            previousMulti = multi
            previousEmpty = empty
        }
    }

    @Test(arguments: [UInt64(1), 7, 42, 99, 2026])
    func everyRowAcrossAllTiersRemainsPassableAndFairlySpaced(seed: UInt64) {
        let config = RunConfig()
        var track = Track(seed: seed, firstRowZ: config.safeStart)
        let speed = config.maxSpeed
        let boosted = speed * config.boostMultiplier
        track.generate(through: 35_000, speed: speed, config: config)

        let rows = Dictionary(grouping: track.obstacles, by: \.z)
        #expect(rows.count > 40)

        for (_, items) in rows {
            let wallLanes = Set(items.filter { $0.kind == .wall }.map(\.lane))
            #expect(wallLanes.count < config.laneCount, "walls blocked every lane at z=(z)")

            // At least one lane must be passable on the ground (not wall, not lowBarrier) OR all non-wall lanes are jumpable.
            let groundBlocked = Set(items.filter { $0.kind == .wall || $0.kind == .lowBarrier }.map(\.lane))
            let hasGroundPass = groundBlocked.count < config.laneCount
            let allJumpable = items.allSatisfy { $0.kind == .lowBarrier || $0.kind == .sweeper }
            #expect(hasGroundPass || allJumpable, "unpassable row at z=(z): (items)")
        }

        let sortedZ = Set(track.obstacles.map(\.z) + track.rings.map(\.z)).sorted()
        let gaps = zip(sortedZ.dropFirst(), sortedZ).map { $0 - $1 }
        let minAllowed = max(config.minRowGap, boosted * config.rowGapSeconds)
        #expect(gaps.allSatisfy { $0 >= minAllowed - 1e-6 }, "smallest gap (gaps.min() ?? 0) < (minAllowed)")
    }
}

@Suite("7,500 m time-of-day scenery cycle")
struct TimeOfDayCycleTests {
    @Test(arguments: [
        (0.0, TimeOfDayPhase.sunset, 0),
        (7_499.9, TimeOfDayPhase.sunset, 0),
        (7_500.0, TimeOfDayPhase.dusk, 0),
        (15_000.0, TimeOfDayPhase.night, 0),
        (22_500.0, TimeOfDayPhase.dawn, 0),
        (30_000.0, TimeOfDayPhase.sunrise, 0),
        (37_500.0, TimeOfDayPhase.day, 0),
        (45_000.0, TimeOfDayPhase.sunset, 1),
        (52_500.0, TimeOfDayPhase.dusk, 1),
        (90_000.0, TimeOfDayPhase.sunset, 2),
    ])
    func phasesAndWraparoundMatchExactMilestones(distance: Double, expectedPhase: TimeOfDayPhase, expectedCycle: Int) {
        let config = RunConfig()
        let sample = ProgressionState.evaluate(distance: distance, config: config).timeOfDay
        #expect(sample.activePhase == expectedPhase)
        #expect(sample.from == expectedPhase)
        #expect(sample.to == expectedPhase.next)
        #expect(sample.cycleIndex == expectedCycle)
    }

    @Test func transitionBlendsSmoothlyBeforeEachBoundaryAndResetsAtBoundary() {
        let config = RunConfig()
        let span = config.sceneryTransitionSpan
        let boundary = config.sceneryPhaseInterval

        let steady = TimeOfDaySample.sample(distance: boundary - span - 10, phaseInterval: boundary, transitionSpan: span)
        #expect(steady.from == .sunset)
        #expect(steady.to == .dusk)
        #expect(steady.blend == 0)

        var previous = 0.0
        for step in 1...10 {
            let d = (boundary - span) + (Double(step) / 11.0) * span
            let sample = TimeOfDaySample.sample(distance: d, phaseInterval: boundary, transitionSpan: span)
            #expect(sample.from == .sunset)
            #expect(sample.to == .dusk)
            #expect(sample.blend > previous)
            #expect(sample.blend < 1.0)
            previous = sample.blend
        }

        let afterBoundary = TimeOfDaySample.sample(distance: boundary, phaseInterval: boundary, transitionSpan: span)
        #expect(afterBoundary.from == .dusk)
        #expect(afterBoundary.to == .night)
        #expect(afterBoundary.blend == 0)
    }

    @Test func crossing7500MetersEmitsSceneryChangedEvent() {
        var config = RunConfig()
        config.generatesTrack = false
        config.startDistance = 7_495
        config.startTime = 30
        var state = RunState(config: config, seed: 1)
        state.start()

        var events: [RunEvent] = []
        for _ in 0..<20 {
            events += state.step(dt: frame, input: .none)
        }
        #expect(state.distance >= 7_500)
        #expect(events.contains(.sceneryChanged(.dusk)))
    }
}

@Suite("10,000 m speed tiers and obstacle variety")
struct SpeedTierAndVarietyTests {
    @Test(arguments: [
        (0.0, 0, 1.00),
        (9_999.0, 0, 1.00),
        (10_000.0, 1, 1.15),
        (20_000.0, 2, 1.30),
        (30_000.0, 3, 1.45),
        (40_000.0, 4, 1.60),
        (80_000.0, 4, 1.60),
    ])
    func speedTierAndMultiplierScaleAndCapCleanly(distance: Double, expectedTier: Int, expectedMultiplier: Double) {
        let state = ProgressionState.evaluate(distance: distance, config: RunConfig())
        #expect(state.speedTier == expectedTier)
        #expect(abs(state.speedMultiplier - expectedMultiplier) < 1e-9)
    }

    @Test func currentSpeedAndSpawnHorizonScaleWithSpeedTier() {
        var config = RunConfig()
        config.generatesTrack = false
        config.startDistance = 20_000
        let state = RunState(config: config, seed: 1)
        #expect(state.progression.speedTier == 2)
        #expect(abs(state.currentSpeed - config.startSpeed * 1.30) < 1e-6)
        #expect(abs(state.effectiveSpawnAhead - config.spawnAhead * 1.30) < 1e-6)
    }

    @Test func crossing10000MetersEmitsSpeedTierChangedEvent() {
        var config = RunConfig()
        config.generatesTrack = false
        config.startDistance = 9_995
        config.startTime = 30
        var state = RunState(config: config, seed: 1)
        state.start()

        var events: [RunEvent] = []
        for _ in 0..<20 {
            events += state.step(dt: frame, input: .none)
        }
        #expect(state.distance >= 10_000)
        #expect(events.contains(.speedTierChanged(1)))
    }

    @Test func obstacleVarietyUnlocksAt10000And20000Meters() {
        let config = RunConfig()
        var track = Track(seed: 42, firstRowZ: config.safeStart)
        track.generate(through: 45_000, speed: config.startSpeed, config: config)

        let tier0 = track.obstacles.filter { $0.z < 10_000 }
        let tier1 = track.obstacles.filter { $0.z >= 10_000 && $0.z < 20_000 }
        let tier2 = track.obstacles.filter { $0.z >= 20_000 }

        #expect(!tier0.isEmpty)
        #expect(tier0.allSatisfy { $0.kind == .wall || $0.kind == .lowBarrier })

        #expect(tier1.contains { $0.kind == .overheadBeam }, "Tier 1 should spawn overhead beams")
        #expect(!tier1.contains { $0.kind == .sweeper }, "Tier 1 should not spawn sweepers yet")

        #expect(tier2.contains { $0.kind == .sweeper }, "Tier 2 should unlock moving sweepers")
        #expect(tier2.filter { $0.kind == .sweeper }.allSatisfy { $0.sweepFrequency > 0 })
    }

    @Test func overheadBeamIsSafeOnGroundAndHitsWhenJumping() {
        var config = RunConfig()
        config.generatesTrack = false
        config.startTime = 30

        // Grounded pass: safe!
        var grounded = RunState(config: config, seed: 1)
        grounded.start()
        grounded.track.addObstacle(.overheadBeam, lane: 1, z: 20)
        for _ in 0..<30 { grounded.step(dt: frame, input: .none) }
        #expect(grounded.crashes == 0)

        // Airborne pass: crashes into the overhead beam!
        var jumping = RunState(config: config, seed: 1)
        jumping.start()
        jumping.track.addObstacle(.overheadBeam, lane: 1, z: 20)
        var events = jumping.step(dt: frame, input: .jump)
        for _ in 0..<30 { events += jumping.step(dt: frame, input: .none) }
        #expect(jumping.crashes == 1)
        #expect(events.contains(.crashed(.overheadBeam)))
    }

    @Test func sweeperOscillatesDeterministicallyAndCanBeDodgedOrJumped() {
        let sweeper = Obstacle(id: 1, kind: .sweeper, lane: 1, z: 25, sweepPhase: 0, sweepFrequency: .pi)
        #expect(abs(sweeper.lateralLane(at: 0, laneCount: 3) - 1.0) < 1e-9)
        #expect(abs(sweeper.lateralLane(at: 0.5, laneCount: 3) - 2.0) < 1e-9)
        #expect(abs(sweeper.lateralLane(at: 1.5, laneCount: 3) - 0.0) < 1e-9)
        #expect(sweeper.occupiedLane(at: 0.5, laneCount: 3) == 2)
        #expect(sweeper.occupiedLane(at: 1.5, laneCount: 3) == 0)

        var config = RunConfig()
        config.generatesTrack = false
        config.startTime = 30

        // Grounded hit when sweeper is in center lane (phase = 0, freq = 0.01 keeps it near lane 1).
        var hit = RunState(config: config, seed: 1)
        hit.start()
        hit.track.addObstacle(.sweeper, lane: 1, z: 15, sweepPhase: 0, sweepFrequency: 0.01)
        var hitEvents: [RunEvent] = []
        for _ in 0..<25 { hitEvents += hit.step(dt: frame, input: .none) }
        #expect(hit.crashes == 1)
        #expect(hitEvents.contains(.crashed(.sweeper)))

        // Airborne backflip clears the sweeper cleanly.
        var cleared = RunState(config: config, seed: 1)
        cleared.start()
        cleared.track.addObstacle(.sweeper, lane: 1, z: 15, sweepPhase: 0, sweepFrequency: 0.01)
        cleared.step(dt: frame, input: .jump)
        for _ in 0..<25 { cleared.step(dt: frame, input: .none) }
        #expect(cleared.crashes == 0)
    }
}

@Suite("Low-time red danger aura")
struct DangerAuraTests {
    @Test func inactiveAboveTenSecondsAndWhenNotRunning() {
        #expect(DangerAuraState.evaluate(timeLeft: 10.01, phase: .running) == .none)
        #expect(DangerAuraState.evaluate(timeLeft: 30.0, phase: .running) == .none)
        #expect(DangerAuraState.evaluate(timeLeft: 5.0, phase: .ready) == .none)
        #expect(DangerAuraState.evaluate(timeLeft: 2.0, phase: .paused) == .none)
        #expect(DangerAuraState.evaluate(timeLeft: 1.0, phase: .over) == .none)
        #expect(DangerAuraState.evaluate(timeLeft: 0.0, phase: .running) == .none)
    }

    @Test func warningActivatesAtTenSecondsAndRampsToThreeSeconds() {
        let atTen = DangerAuraState.evaluate(timeLeft: 10.0, phase: .running)
        let atMid = DangerAuraState.evaluate(timeLeft: 6.5, phase: .running)
        let nearThree = DangerAuraState.evaluate(timeLeft: 3.1, phase: .running)

        guard case .warning(let u1) = atTen,
              case .warning(let u2) = atMid,
              case .warning(let u3) = nearThree else {
            Issue.record("Expected warning states for 10.0, 6.5, 3.1")
            return
        }
        #expect(abs(u1 - 0.0) < 1e-9)
        #expect(abs(u2 - 0.5) < 1e-9)
        #expect(u3 > 0.95 && u3 < 1.0)
        #expect(atTen.isActive && !atTen.isCritical)
    }

    @Test func criticalActivatesAtThreeSecondsAndRampsToZero() {
        let atThree = DangerAuraState.evaluate(timeLeft: 3.0, phase: .running)
        let atMid = DangerAuraState.evaluate(timeLeft: 1.5, phase: .running)
        let nearZero = DangerAuraState.evaluate(timeLeft: 0.3, phase: .running)

        guard case .critical(let u1) = atThree,
              case .critical(let u2) = atMid,
              case .critical(let u3) = nearZero else {
            Issue.record("Expected critical states for 3.0, 1.5, 0.3")
            return
        }
        #expect(abs(u1 - 0.0) < 1e-9)
        #expect(abs(u2 - 0.5) < 1e-9)
        #expect(abs(u3 - 0.9) < 1e-9)
        #expect(atThree.isActive && atThree.isCritical)
    }
}
