/// Tuning for one run. Distances are meters, times are seconds, speeds are meters per second.
public struct RunConfig: Sendable, Equatable {
    public var laneCount = 3
    public var laneWidth = 3.0

    public var startTime = 30.0
    public var ringBonus = 3.0
    public var crashPenalty = 5.0

    /// 2x tuning. World speeds in m/s; the HUD shows a calibrated MPH readout (see Speedometer).
    /// The ramp still reaches the top in 50 s.
    public var startSpeed = 100.0
    public var maxSpeed = 300.0
    public var minSpeed = 60.0
    public var acceleration = 4.0
    public var crashSpeedFactor = 0.6

    public var dashDuration = 0.18
    public var jumpDuration = 0.75
    public var jumpHeight = 3.0

    /// Thruster meter, 0...maxThrust. Ground lane changes are free.
    public var maxThrust = 100.0
    public var jumpCost = 20.0
    public var airDashCost = 15.0
    public var boostDrainPerSecond = 30.0
    public var ringThrustRefill = 15.0
    public var boostMultiplier = 1.5
    /// Seconds for boost to ramp from off to full power. Brisk, so the surge feels punchy.
    public var boostRampUp = 0.18
    /// Seconds for boost to ease from full power back to normal after release or an empty meter.
    public var boostRampDown = 0.40

    /// Distance progression tuning.
    public var startDistance = 0.0
    public var obstacleTierInterval = 2_500.0
    public var sceneryPhaseInterval = 7_500.0
    public var sceneryTransitionSpan = 700.0
    public var speedTierInterval = 10_000.0
    public var speedTierStep = 0.15
    public var maxSpeedTier = 4

    /// No obstacles before this distance, so the player gets a moment to settle in (1.8 s at the start speed).
    public var safeStart = 180.0
    /// How far ahead the track is built. At top boosted speed (450 m/s) that's about 1.8 s of warning.
    public var spawnAhead = 800.0
    /// Rows are spaced in seconds of travel at the boosted speed, so a jump (jumpDuration) always lands
    /// before the next row, even at 450 m/s. Each gap is this long, times a random 1...1.5.
    public var rowGapSeconds = 0.9
    /// Shortest gap between rows, in meters.
    public var minRowGap = 56.0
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
