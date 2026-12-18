/// One run of the game. Pure and deterministic: the same seed and inputs always give the same result.
public struct RunState: Sendable, Equatable {
    public let config: RunConfig
    public let seed: UInt64

    public private(set) var phase: RunPhase = .ready
    public private(set) var timeLeft: Double
    /// Base speed, which ramps over time and drops on a crash. Speed tiers and boost multiply it; see currentSpeed.
    public private(set) var speed: Double
    public private(set) var distance: Double
    public private(set) var elapsed = 0.0
    public private(set) var car: Car
    /// Public so tests and tutorials can place items by hand.
    public var track: Track
    public private(set) var ringsCollected = 0
    public private(set) var crashes = 0
    /// Thruster meter, 0...config.maxThrust. Starts full.
    public private(set) var thrust: Double
    public private(set) var isBoosting = false
    /// Boost power, 0...1. Ramps up over config.boostRampUp while boosting and eases down over
    /// config.boostRampDown after release, so speed and effects never snap between normal and boost.
    public private(set) var boostBlend = 0.0
    private var boostWasHeld = false

    public init(config: RunConfig = RunConfig(), seed: UInt64) {
        self.config = config
        self.seed = seed
        timeLeft = config.startTime
        speed = config.startSpeed
        distance = max(0, config.startDistance)
        thrust = config.maxThrust
        car = Car(lane: config.centerLane)
        let progression = ProgressionState.evaluate(distance: distance, config: config)
        track = Track(seed: seed, firstRowZ: distance + config.safeStart)
        if config.generatesTrack {
            let spawnAhead = config.spawnAhead * progression.speedMultiplier
            track.generate(through: distance + spawnAhead, speed: speed * progression.speedMultiplier, config: config)
        }
    }

    /// Score is whole meters driven.
    public var score: Int { Int(distance) }

    /// Distance-driven progression (2,500 m obstacle tier, 7,500 m time-of-day, 10,000 m speed tier).
    public var progression: ProgressionState {
        ProgressionState.evaluate(distance: distance, config: config)
    }

    /// Screen-edge danger aura state driven by remaining clock time.
    public var dangerAura: DangerAuraState {
        DangerAuraState.evaluate(timeLeft: timeLeft, phase: phase)
    }

    /// Base speed scaled by the active 10,000 m speed tier (without boost).
    public var effectiveBaseSpeed: Double {
        speed * progression.speedMultiplier
    }

    /// How fast the world is moving right now, including speed tier and boost.
    public var currentSpeed: Double {
        effectiveBaseSpeed * (1 + (config.boostMultiplier - 1) * boostBlend)
    }

    /// Spawn horizon scaled with the active speed tier so warning time stays constant.
    public var effectiveSpawnAhead: Double {
        config.spawnAhead * progression.speedMultiplier
    }

    /// Thrust as 0...1, for meters and accessibility values.
    public var thrustFraction: Double { thrust / config.maxThrust }

    @discardableResult
    public mutating func start() -> [RunEvent] {
        guard phase == .ready else { return [] }
        phase = .running
        return [.started]
    }

    @discardableResult
    public mutating func pause() -> [RunEvent] {
        guard phase == .running else { return [] }
        phase = .paused
        return [.paused]
    }

    @discardableResult
    public mutating func resume() -> [RunEvent] {
        guard phase == .paused else { return [] }
        phase = .running
        return [.resumed]
    }

    /// Advances the run by `dt` seconds and returns what happened.
    /// `boosting` is whether the boost control is held this frame.
    @discardableResult
    public mutating func step(dt: Double, input: RunInput, boosting: Bool = false) -> [RunEvent] {
        guard phase == .running, dt > 0 else { return [] }
        var events: [RunEvent] = []
        let previousProgression = progression

        apply(input, events: &events)
        updateBoost(held: boosting, dt: dt, events: &events)
        updateBoostBlend(dt: dt)
        advanceCar(dt: dt, events: &events)

        speed = min(config.maxSpeed, speed + config.acceleration * dt)
        let previous = distance
        distance += currentSpeed * dt
        elapsed += dt

        let nextProgression = progression
        if nextProgression.timeOfDay.activePhase != previousProgression.timeOfDay.activePhase {
            events.append(.sceneryChanged(nextProgression.timeOfDay.activePhase))
        }
        if nextProgression.speedTier != previousProgression.speedTier {
            events.append(.speedTierChanged(nextProgression.speedTier))
        }

        resolveCollisions(between: previous, and: distance, events: &events)

        timeLeft -= dt
        if timeLeft <= 0 {
            timeLeft = 0
            phase = .over
            if isBoosting {
                isBoosting = false
                events.append(.boostEnded)
            }
            events.append(.ended)
        }

        if config.generatesTrack {
            track.generate(
                through: distance + effectiveSpawnAhead,
                speed: effectiveBaseSpeed,
                config: config
            )
        }
        track.prune(before: distance - config.despawnBehind)
        return events
    }

    private mutating func apply(_ input: RunInput, events: inout [RunEvent]) {
        switch input {
        case .none:
            break
        case .dashLeft, .dashRight:
            guard car.dash == nil else { return }
            let direction = input == .dashLeft ? -1 : 1
            let target = car.lane + direction
            guard config.isValid(lane: target) else { return }
            if car.isAirborne {
                guard spend(config.airDashCost) else {
                    events.append(.blocked(input))
                    return
                }
                events.append(.airDashed(direction: direction))
            } else {
                events.append(.dashed(direction: direction))
            }
            car.dash = Dash(from: car.lane, to: target, elapsed: 0)
            car.lane = target
        case .jump:
            guard !car.isAirborne else { return }
            guard spend(config.jumpCost) else {
                events.append(.blocked(input))
                return
            }
            car.airTime = 0
            events.append(.jumped)
        }
    }

    private mutating func spend(_ cost: Double) -> Bool {
        guard thrust >= cost else { return false }
        thrust -= cost
        return true
    }

    private mutating func updateBoost(held: Bool, dt: Double, events: inout [RunEvent]) {
        let wasBoosting = isBoosting
        if held, thrust > 0 {
            isBoosting = true
            thrust = max(0, thrust - config.boostDrainPerSecond * dt)
        } else {
            isBoosting = false
            // Pressing boost on an empty meter does nothing; report it once per press.
            if held, !boostWasHeld { events.append(.blocked(.none)) }
        }
        boostWasHeld = held
        if isBoosting, !wasBoosting { events.append(.boostStarted) }
        if !isBoosting, wasBoosting { events.append(.boostEnded) }
    }

    /// Puts boost at full power immediately, without advancing time or distance.
    mutating func warmUpBoostForTesting() {
        isBoosting = true
        boostWasHeld = true
        boostBlend = 1
    }

    private mutating func updateBoostBlend(dt: Double) {
        if isBoosting {
            boostBlend = min(1, boostBlend + dt / max(1e-6, config.boostRampUp))
        } else if boostBlend > 0 {
            boostBlend = max(0, boostBlend - dt / max(1e-6, config.boostRampDown))
        }
    }

    private mutating func advanceCar(dt: Double, events: inout [RunEvent]) {
        if var dash = car.dash {
            dash.elapsed += dt
            car.dash = dash.elapsed >= config.dashDuration ? nil : dash
        }
        if let airTime = car.airTime {
            let next = airTime + dt
            if next >= config.jumpDuration {
                car.airTime = nil
                events.append(.landed)
            } else {
                car.airTime = next
            }
        }
    }

    private mutating func resolveCollisions(between start: Double, and end: Double, events: inout [RunEvent]) {
        let lane = car.occupiedLane(config: config)
        // Swept test over the whole distance covered this frame, (start, end]. Items are hit at their
        // center plane, so checking the interval catches every item crossed, however long the frame:
        // at 450 m/s a 30 fps frame moves 15 m, and testing only the end position could step over one.
        let passed = { (z: Double) in z > start && z <= end }

        for obstacle in track.obstacles where passed(obstacle.z) {
            let obstacleLane = obstacle.occupiedLane(at: elapsed, laneCount: config.laneCount)
            guard obstacleLane == lane else { continue }
            switch obstacle.kind {
            case .lowBarrier, .sweeper:
                if car.isAirborne { continue }
            case .overheadBeam:
                if !car.isAirborne { continue }
            case .wall:
                break
            }
            track.removeObstacle(id: obstacle.id)
            timeLeft -= config.crashPenalty
            speed = max(config.minSpeed, speed * config.crashSpeedFactor)
            crashes += 1
            events.append(.crashed(obstacle.kind))
        }

        for ring in track.rings where passed(ring.z) && ring.lane == lane {
            track.removeRing(id: ring.id)
            timeLeft += config.ringBonus
            thrust = min(config.maxThrust, thrust + config.ringThrustRefill)
            ringsCollected += 1
            events.append(.ringCollected)
        }
    }
}
