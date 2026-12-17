/// A sideways thruster burst from one lane to the next.
public struct Dash: Sendable, Equatable {
    public let from: Int
    public let to: Int
    public internal(set) var elapsed: Double
}

/// A summary of what the car is doing. A car can dash and be airborne at the same time.
public enum CarAction: Sendable, Equatable {
    case driving
    case dashing(from: Int, to: Int, elapsed: Double)
    case airborne(elapsed: Double)
}

public struct Car: Sendable, Equatable {
    /// The lane the car is in or heading to.
    public internal(set) var lane: Int
    public internal(set) var dash: Dash?
    /// Seconds since takeoff, or nil on the ground.
    public internal(set) var airTime: Double?

    public init(lane: Int) {
        self.lane = lane
    }

    public var action: CarAction {
        if let dash { return .dashing(from: dash.from, to: dash.to, elapsed: dash.elapsed) }
        if let airTime { return .airborne(elapsed: airTime) }
        return .driving
    }

    public var isAirborne: Bool { airTime != nil }
    public var isDashing: Bool { dash != nil }

    /// The lane that counts for collisions. A dash switches lanes halfway through.
    public func occupiedLane(config: RunConfig) -> Int {
        guard let dash else { return lane }
        return dash.elapsed / config.dashDuration < 0.5 ? dash.from : dash.to
    }

    /// Lateral position in meters, smoothed during a dash. Middle lane is 0.
    public func lateralOffset(config: RunConfig) -> Double {
        guard let dash else { return config.laneOffset(Double(lane)) }
        let t = min(1, dash.elapsed / config.dashDuration)
        let eased = t * t * (3 - 2 * t)
        return config.laneOffset(Double(dash.from) + Double(dash.to - dash.from) * eased)
    }

    /// Height above the road in meters.
    public func height(config: RunConfig) -> Double {
        guard let airTime else { return 0 }
        let t = min(1, airTime / config.jumpDuration)
        return 4 * config.jumpHeight * t * (1 - t)
    }

    /// Backflip rotation in radians, 0 on the ground and a full turn by landing.
    public func flipAngle(config: RunConfig) -> Double {
        guard let airTime else { return 0 }
        return 2 * Double.pi * min(1, airTime / config.jumpDuration)
    }

    /// Sideways tilt during a dash, -1...1, for renderers that bank the car.
    public func dashLean(config: RunConfig) -> Double {
        guard let dash else { return 0 }
        let t = min(1, dash.elapsed / config.dashDuration)
        return Double((dash.to - dash.from).signum()) * (4 * t * (1 - t))
    }
}
