import Testing
@testable import ThrustRunCore

/// A run with no generated track, so each test places exactly what it needs.
private func emptyRun(_ tweak: (inout RunConfig) -> Void = { _ in }) -> RunState {
    var config = RunConfig()
    config.generatesTrack = false
    tweak(&config)
    var state = RunState(config: config, seed: 1)
    state.start()
    return state
}

/// Steps at 60 fps until the car passes \`z\` (plus a margin), returning every event.
@discardableResult
private func drive(_ state: inout RunState, past z: Double, first input: RunInput = .none) -> [RunEvent] {
    var events = state.step(dt: 1.0 / 60, input: input)
    while state.distance < z + 5, state.phase == .running {
        events += state.step(dt: 1.0 / 60, input: .none)
    }
    return events
}

@Suite("Lanes and dashing")
struct DashTests {
    @Test func dashRightMovesOneLaneRight() {
        var state = emptyRun()
        let events = state.step(dt: 1.0 / 60, input: .dashRight)
        for _ in 0..<30 { state.step(dt: 1.0 / 60, input: .none) }
        #expect(events.contains(.dashed(direction: 1)))
        #expect(state.car.lane == 2)
        #expect(state.car.action == .driving)
        #expect(state.car.lateralOffset(config: state.config) == state.config.laneWidth)
    }

    @Test func dashLeftMovesOneLaneLeft() {
        var state = emptyRun()
        state.step(dt: 1.0 / 60, input: .dashLeft)
        for _ in 0..<30 { state.step(dt: 1.0 / 60, input: .none) }
        #expect(state.car.lane == 0)
    }

    @Test func cannotDashOffTheTrack() {
        var state = emptyRun()
        state.step(dt: 1.0 / 60, input: .dashLeft)
        for _ in 0..<30 { state.step(dt: 1.0 / 60, input: .none) }
        let events = state.step(dt: 1.0 / 60, input: .dashLeft)
        #expect(state.car.lane == 0)
        #expect(events.isEmpty)
    }

    @Test func dashingAroundAWallAvoidsTheCrash() {
        var state = emptyRun()
        state.track.addObstacle(.wall, lane: 1, z: 20)
        let events = drive(&state, past: 20, first: .dashRight)
        #expect(state.crashes == 0)
        #expect(!events.contains(.crashed(.wall)))
    }
}

@Suite("Jumping")
struct JumpTests {
    @Test func jumpClearsALowBarrier() {
        var state = emptyRun()
        state.track.addObstacle(.lowBarrier, lane: 1, z: 10)
        let events = drive(&state, past: 10, first: .jump)
        #expect(events.contains(.jumped))
        #expect(state.crashes == 0)
    }

    @Test func jumpDoesNotClearAWall() {
        var state = emptyRun()
        state.track.addObstacle(.wall, lane: 1, z: 10)
        let events = drive(&state, past: 10, first: .jump)
        #expect(events.contains(.crashed(.wall)))
        #expect(state.crashes == 1)
    }

    @Test func lowBarrierCrashesWhenYouStayOnTheGround() {
        var state = emptyRun()
        state.track.addObstacle(.lowBarrier, lane: 1, z: 10)
        let events = drive(&state, past: 10)
        #expect(events.contains(.crashed(.lowBarrier)))
    }

    @Test func jumpDoesAFullBackflipAndLands() {
        var state = emptyRun()
        state.step(dt: 1.0 / 60, input: .jump)
        var peakHeight = 0.0
        var events: [RunEvent] = []
        for _ in 0..<60 {
            events += state.step(dt: 1.0 / 60, input: .none)
            peakHeight = max(peakHeight, state.car.height(config: state.config))
        }
        #expect(events.contains(.landed))
        #expect(state.car.action == .driving)
        #expect(peakHeight > 2.5)
        #expect(state.car.flipAngle(config: state.config) == 0)
    }
}

@Suite("Crashes, rings, and the clock")
struct ScoringTests {
    @Test func wallInYourLaneCostsTimeAndSpeed() {
        var state = emptyRun()
        state.track.addObstacle(.wall, lane: 1, z: 10)
        let speedBefore = state.speed
        drive(&state, past: 10)
        let expected = state.config.startTime - state.config.crashPenalty - state.elapsed
        #expect(abs(state.timeLeft - expected) < 1e-9)
        #expect(state.speed < speedBefore)
        #expect(state.track.obstacles.isEmpty, "a hit obstacle is removed so it can't hit twice")
    }

    @Test func wallInAnotherLaneIsHarmless() {
        var state = emptyRun()
        state.track.addObstacle(.wall, lane: 0, z: 10)
        state.track.addObstacle(.wall, lane: 2, z: 10)
        drive(&state, past: 10)
        #expect(state.crashes == 0)
    }

    @Test func ringAddsTime() {
        var state = emptyRun()
        state.track.addRing(lane: 1, z: 10)
        let events = drive(&state, past: 10)
        let expected = state.config.startTime + state.config.ringBonus - state.elapsed
        #expect(events.contains(.ringCollected))
        #expect(state.ringsCollected == 1)
        #expect(abs(state.timeLeft - expected) < 1e-9)
    }

    @Test func ringInAnotherLaneIsMissed() {
        var state = emptyRun()
        state.track.addRing(lane: 2, z: 10)
        drive(&state, past: 10)
        #expect(state.ringsCollected == 0)
    }

    @Test func timerReachingZeroEndsTheRun() {
        var state = emptyRun { $0.startTime = 1 }
        var events: [RunEvent] = []
        for _ in 0..<120 { events += state.step(dt: 1.0 / 60, input: .none) }
        #expect(state.phase == .over)
        #expect(state.timeLeft == 0)
        #expect(events.filter { $0 == .ended }.count == 1)

        let frozen = state
        #expect(state.step(dt: 1.0 / 60, input: .jump).isEmpty)
        #expect(state == frozen)
    }

    @Test func crashThatEmptiesTheClockEndsTheRun() {
        var state = emptyRun { $0.startTime = 3 }
        state.track.addObstacle(.wall, lane: 1, z: 5)
        drive(&state, past: 5)
        #expect(state.phase == .over)
    }

    @Test func nothingMovesBeforeStart() {
        var state = RunState(seed: 1)
        #expect(state.step(dt: 1, input: .dashLeft).isEmpty)
        #expect(state.distance == 0)
        #expect(state.phase == .ready)
    }
}

@Suite("Speed and distance")
struct SpeedTests {
    @Test func speedRampsUpOverTime() {
        var state = emptyRun()
        let start = state.speed
        for _ in 0..<60 { state.step(dt: 1.0 / 60, input: .none) }
        #expect(abs(state.speed - (start + state.config.acceleration)) < 1e-6)
    }

    @Test func speedIsCappedAtMax() {
        var state = emptyRun { $0.startTime = 1_000 }
        for _ in 0..<(60 * 120) { state.step(dt: 1.0 / 60, input: .none) }
        #expect(state.speed == state.config.maxSpeed)
    }

    @Test func distanceIsTheScore() {
        var state = emptyRun()
        for _ in 0..<60 { state.step(dt: 1.0 / 60, input: .none) }
        #expect(state.distance > 30)
        #expect(state.score == Int(state.distance))
    }
}

@Suite("Track generation")
struct TrackTests {
    @Test func sameSeedBuildsTheSameTrack() {
        #expect(RunState(seed: 42).track == RunState(seed: 42).track)
    }

    @Test func differentSeedsBuildDifferentTracks() {
        #expect(RunState(seed: 1).track.obstacles != RunState(seed: 2).track.obstacles)
    }

    @Test func noObstaclesInTheSafeStart() {
        let state = RunState(seed: 7)
        #expect(state.track.obstacles.allSatisfy { $0.z >= state.config.safeStart })
        #expect(!state.track.obstacles.isEmpty)
    }

    @Test(arguments: [UInt64(1), 2, 3, 99, 12_345])
    func wallsNeverBlockEveryLane(seed: UInt64) {
        var config = RunConfig()
        config.startTime = 10_000
        var state = RunState(config: config, seed: seed)
        state.start()
        var seenRows: [Double: Set<Int>] = [:]
        for _ in 0..<(60 * 60) {
            for wall in state.track.obstacles where wall.kind == .wall {
                seenRows[wall.z, default: []].insert(wall.lane)
            }
            state.step(dt: 1.0 / 60, input: .none)
        }
        #expect(seenRows.count > 10)
        #expect(seenRows.values.allSatisfy { $0.count < config.laneCount })
    }

    @Test func passedItemsAreRemoved() {
        var config = RunConfig()
        config.startTime = 1_000
        var state = RunState(config: config, seed: 5)
        state.start()
        for _ in 0..<(60 * 20) { state.step(dt: 1.0 / 60, input: .none) }
        let cutoff = state.distance - config.despawnBehind
        #expect(state.track.obstacles.allSatisfy { $0.z >= cutoff })
        #expect(state.track.rings.allSatisfy { $0.z >= cutoff })
    }
}

@Suite("Swipe mapping")
struct SwipeTests {
    @Test func horizontalSwipesDash() {
        #expect(RunInput(swipeDX: -80, dy: 10) == .dashLeft)
        #expect(RunInput(swipeDX: 80, dy: -10) == .dashRight)
    }

    @Test func upwardSwipeJumps() {
        #expect(RunInput(swipeDX: 5, dy: -90) == .jump)
    }

    @Test func downwardAndTinySwipesDoNothing() {
        #expect(RunInput(swipeDX: 0, dy: 90) == .none)
        #expect(RunInput(swipeDX: 10, dy: -10) == .none)
    }
}

@Suite("Autopilot")
struct AutopilotTests {
    private func crashes(seed: UInt64, autopilot: Bool) -> (crashes: Int, rings: Int) {
        var config = RunConfig()
        config.startTime = 10_000
        var state = RunState(config: config, seed: seed)
        state.start()
        for _ in 0..<(60 * 60) {
            state.step(dt: 1.0 / 60, input: autopilot ? Autopilot.decide(state) : .none)
        }
        return (state.crashes, state.ringsCollected)
    }

    @Test(arguments: [UInt64(1), 42, 2026])
    func autopilotDodgesMostObstacles(seed: UInt64) {
        let idle = crashes(seed: seed, autopilot: false)
        let auto = crashes(seed: seed, autopilot: true)
        #expect(idle.crashes > 10)
        #expect(auto.crashes * 4 < idle.crashes, "autopilot \(auto.crashes) vs idle \(idle.crashes)")
    }
}
