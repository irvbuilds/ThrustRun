/// One run of the game. Pure and deterministic: the same seed and inputs always give the same result.
public struct RunState: Sendable, Equatable {
    public let config: RunConfig
    public let seed: UInt64

    public private(set) var phase: RunPhase = .ready
    public private(set) var timeLeft: Double
    public private(set) var speed: Double
    public private(set) var distance = 0.0
    public private(set) var elapsed = 0.0
    public private(set) var car: Car
    /// Public so tests and tutorials can place items by hand.
    public var track: Track
    public private(set) var ringsCollected = 0
    public private(set) var crashes = 0

    public init(config: RunConfig = RunConfig(), seed: UInt64) {
        self.config = config
        self.seed = seed
        timeLeft = config.startTime
        speed = config.startSpeed
        car = Car(lane: config.centerLane)
        track = Track(seed: seed, firstRowZ: config.safeStart)
        if config.generatesTrack {
            track.generate(through: config.spawnAhead, speed: speed, config: config)
        }
    }

    /// Score is whole meters driven.
    public var score: Int { Int(distance) }

    @discardableResult
    public mutating func start() -> [RunEvent] {
        guard phase == .ready else { return [] }
        phase = .running
        return [.started]
    }

    /// Advances the run by \`dt\` seconds and returns what happened.
    @discardableResult
    public mutating func step(dt: Double, input: RunInput) -> [RunEvent] {
        guard phase == .running, dt > 0 else { return [] }
        var events: [RunEvent] = []

        apply(input, events: &events)
        advanceCarAction(dt: dt, events: &events)

        speed = min(config.maxSpeed, speed + config.acceleration * dt)
        let previous = distance
        distance += speed * dt
        elapsed += dt

        resolveCollisions(between: previous, and: distance, events: &events)

        timeLeft -= dt
        if timeLeft <= 0 {
            timeLeft = 0
            phase = .over
            events.append(.ended)
        }

        if config.generatesTrack {
            track.generate(through: distance + config.spawnAhead, speed: speed, config: config)
        }
        track.prune(before: distance - config.despawnBehind)
        return events
    }

    private mutating func apply(_ input: RunInput, events: inout [RunEvent]) {
        guard car.action == .driving else { return }
        switch input {
        case .none:
            break
        case .dashLeft, .dashRight:
            let direction = input == .dashLeft ? -1 : 1
            let target = car.lane + direction
            guard config.isValid(lane: target) else { return }
            car.action = .dashing(from: car.lane, to: target, elapsed: 0)
            car.lane = target
            events.append(.dashed(direction: direction))
        case .jump:
            car.action = .airborne(elapsed: 0)
            events.append(.jumped)
        }
    }

    private mutating func advanceCarAction(dt: Double, events: inout [RunEvent]) {
        switch car.action {
        case .driving:
            break
        case let .dashing(from, to, elapsed):
            let next = elapsed + dt
            car.action = next >= config.dashDuration ? .driving : .dashing(from: from, to: to, elapsed: next)
        case let .airborne(elapsed):
            let next = elapsed + dt
            if next >= config.jumpDuration {
                car.action = .driving
                events.append(.landed)
            } else {
                car.action = .airborne(elapsed: next)
            }
        }
    }

    private mutating func resolveCollisions(between start: Double, and end: Double, events: inout [RunEvent]) {
        let lane = car.occupiedLane(config: config)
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
            ringsCollected += 1
            events.append(.ringCollected)
        }
    }
}
