/// Tuning for one run. Distances are meters, times are seconds, speeds are meters per second.
public struct RunConfig: Sendable, Equatable {
    public var laneCount = 3
    public var laneWidth = 3.0

    public var startTime = 30.0
    public var ringBonus = 3.0
    public var crashPenalty = 5.0

    public var startSpeed = 30.0
    public var maxSpeed = 90.0
    public var minSpeed = 20.0
    public var acceleration = 1.5
    public var crashSpeedFactor = 0.6

    public var dashDuration = 0.2
    public var jumpDuration = 0.8
    public var jumpHeight = 3.0

    /// No obstacles before this distance, so the player gets a moment to settle in.
    public var safeStart = 60.0
    public var spawnAhead = 220.0
    public var despawnBehind = 15.0
    /// Turn off to place obstacles by hand (tests, tutorials).
    public var generatesTrack = true

    public init() {}

    public var centerLane: Int { laneCount / 2 }

    public func isValid(lane: Int) -> Bool {
        (0..<laneCount).contains(lane)
    }

    /// Lateral position of a lane's center, with the middle lane at 0. Negative is left.
    public func laneOffset(_ lane: Double) -> Double {
        (lane - Double(laneCount - 1) / 2) * laneWidth
    }
}
