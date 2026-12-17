public enum CarAction: Sendable, Equatable {
    case driving
    /// Sideways thruster burst from one lane to the next.
    case dashing(from: Int, to: Int, elapsed: Double)
    /// Jump with a full backflip.
    case airborne(elapsed: Double)
}

public struct Car: Sendable, Equatable {
    /// The lane the car is in or heading to.
    public internal(set) var lane: Int
    public internal(set) var action: CarAction = .driving

    public init(lane: Int) {
        self.lane = lane
    }

    public var isAirborne: Bool {
        if case .airborne = action { return true }
        return false
    }

    /// The lane that counts for collisions. A dash switches lanes halfway through.
    public func occupiedLane(config: RunConfig) -> Int {
        guard case let .dashing(from, to, elapsed) = action else { return lane }
        return elapsed / config.dashDuration < 0.5 ? from : to
    }

    /// Lateral position in meters, smoothed during a dash. Middle lane is 0.
    public func lateralOffset(config: RunConfig) -> Double {
        guard case let .dashing(from, to, elapsed) = action else {
            return config.laneOffset(Double(lane))
        }
        let t = min(1, elapsed / config.dashDuration)
        let eased = t * t * (3 - 2 * t)
        return config.laneOffset(Double(from) + Double(to - from) * eased)
    }

    /// Height above the road in meters.
    public func height(config: RunConfig) -> Double {
        guard case let .airborne(elapsed) = action else { return 0 }
        let t = min(1, elapsed / config.jumpDuration)
        return 4 * config.jumpHeight * t * (1 - t)
    }

    /// Backflip rotation in radians, 0 on the ground and a full turn by landing.
    public func flipAngle(config: RunConfig) -> Double {
        guard case let .airborne(elapsed) = action else { return 0 }
        return 2 * Double.pi * min(1, elapsed / config.jumpDuration)
    }

    /// Sideways tilt during a dash, -1...1, for renderers that bank the car.
    public func dashLean(config: RunConfig) -> Double {
        guard case let .dashing(from, to, elapsed) = action else { return 0 }
        let t = min(1, elapsed / config.dashDuration)
        return Double((to - from).signum()) * (4 * t * (1 - t))
    }
}
