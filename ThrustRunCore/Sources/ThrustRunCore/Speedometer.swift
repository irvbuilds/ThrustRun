/// Converts the simulation's world speed (m/s) into the MPH the HUD shows.
///
/// Display only: gameplay movement speed is unchanged. The simulation runs at arcade speeds
/// (100–300 m/s, 450 m/s boosted, up to 720 m/s at the top speed tier), so converting m/s to mph
/// directly (x2.237) would read 224–1,600+ mph, far faster than the roadster looks on the road.
/// Instead the readout is anchored to a realistic supercar range:
/// - 0 m/s reads 0 mph, and speeds up to `startSpeed` scale linearly to `startMPH` (100 m/s -> 90 mph).
/// - From `startSpeed` up to the fully boosted `maxSpeed`, the readout rises linearly to `topBoostedMPH`
///   (300 m/s -> ~204 mph, 450 m/s -> 290 mph).
/// - Faster speeds (higher 10,000 m speed tiers) keep the same slope, so the readout keeps climbing
///   smoothly and never clamps.
public enum Speedometer: Sendable {
    /// Displayed MPH at the start speed (launch).
    public static let startMPH = 90.0
    /// Displayed MPH at top speed with full boost, on speed tier 0.
    public static let topBoostedMPH = 290.0

    /// Calibrated display speed in MPH for a world speed in m/s. Non-positive or non-finite input reads 0.
    public static func milesPerHour(forSpeed speed: Double, config: RunConfig) -> Double {
        guard speed.isFinite, speed > 0 else { return 0 }
        let start = config.startSpeed
        guard start.isFinite, start > 0 else { return 0 }
        if speed <= start {
            return speed * (startMPH / start)
        }
        let topBoosted = config.maxSpeed * config.boostMultiplier
        let span = topBoosted - start
        guard span.isFinite, span > 0 else { return startMPH }
        let slope = (topBoostedMPH - startMPH) / span
        return startMPH + (speed - start) * slope
    }

    /// `milesPerHour(forSpeed:config:)` rounded to the nearest whole MPH for the HUD.
    public static func displayMilesPerHour(forSpeed speed: Double, config: RunConfig) -> Int {
        Int(milesPerHour(forSpeed: speed, config: config).rounded())
    }
}

extension RunState {
    /// The MPH shown on the speedometer for the current world speed (speed tier and boost included).
    public var displayMilesPerHour: Int {
        Speedometer.displayMilesPerHour(forSpeed: currentSpeed, config: config)
    }
}
