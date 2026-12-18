/// One run of the game. Pure and deterministic: the same seed and inputs always give the same result.
public struct RunState: Sendable, Equatable {
    public let config: RunConfig
    public let seed: UInt64

    public private(set) var phase: RunPhase = .ready
    public private(set) var timeLeft: Double
    /// Base speed, which ramps over time and drops on a crash. Boost multiplies it; see currentSpeed.
    public private(set) var speed: Double
    public private(set) var distance = 0.0
    public private(set) var elapsed = 0.0
    public private(set) var car: Car
    /// Public so tests and tutorials can place items by hand.
    public var track: Track
    public private(set) var ringsCollected = 0
    public private(set) var crashes = 0
    /// Thruster meter, 0...config.maxThrust. Starts full.
    public private(set) var thrust: Double
    public private(set) var isBoosting = false
    private var boostWasHeld = false

    public init(config: RunConfig = RunConfig(), seed: UInt64) {
        self.config = config
        self.seed = seed
        timeLeft = config.startTime
        speed = config.startSpeed
        thrust = config.maxThrust
        car = Car(lane: config.centerLane)
        track = Track(seed: seed, firstRowZ: config.safeStart)
        if config.generatesTrack {
            track.generate(through: config.spawnAhead, speed: speed, config: config)
        }
    }

    /// Score is whole meters driven.
    public var score: Int { Int(distance) }

    /// How fast the world is moving right now, including boost.
    public var currentSpeed: Double { isBoosting ? speed * config.boostMultiplier : speed }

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

    /// Advances the run by \`dt\` seconds and returns what happened.
    /// \`boosting\` is whether the boost control is held this frame.
    @discardableResult
    public mutating func step(dt: Double, input: RunInput, boosting: Bool = false) -> [RunEvent] {
        guard phase == .running, dt > 0 else { return [] }
        var events: [RunEvent] = []

        apply(input, events: &events)
        updateBoost(held: boosting, dt: dt, events: &events)
        advanceCar(dt: dt, events: &events)

        speed = min(config.maxSpeed, speed + config.acceleration * dt)
        let previous = distance
        distance += currentSpeed * dt
        elapsed += dt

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
            track.generate(through: distance + config.spawnAhead, speed: speed, config: config)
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

        for obstacle in track.obstacles where passed(obstacle.z) && obstacle.lane == lane {
            if obstacle.kind == .lowBarrier && car.isAirborne { continue }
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
