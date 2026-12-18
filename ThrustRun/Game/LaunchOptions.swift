import Foundation
import ThrustRunCore

/// Debug switches read from launch arguments, so the simulator can be driven without touch input.
///
///     -autostart          skip the start screen
///     -autoplay           let the autopilot drive and boost (sends the same inputs as swipes and the boost button)
///     -startTime 8        seconds on the clock at the start
///     -startDistance 7500 starting track distance in meters (for testing time-of-day & speed tiers)
///     -seed 42            fixed track
///     -resetBest          clear the saved best score
///     -logEvents          print run events to stdout
///     -pauseAfter 6       pause the run after this many seconds, as if the pause button were tapped
///     -forceBoost         hold boost for the whole run
///     -demoAirDash        every 3 s, jump and then dash mid-air (for screenshots of the air thrusters)
struct LaunchOptions {
    var autostart = false
    var autoplay = false
    var resetBest = false
    var logEvents = false
    var demoAirDash = false
    /// Debug: boost is held for the whole run (screenshots of the rear jets).
    var forceBoost = false
    var pauseAfter: Double?
    var seed: UInt64?
    var config = RunConfig()

    static let current = LaunchOptions(arguments: ProcessInfo.processInfo.arguments)

    init(arguments: [String] = []) {
        #if DEBUG
        autostart = arguments.contains("-autostart")
        autoplay = arguments.contains("-autoplay")
        resetBest = arguments.contains("-resetBest")
        logEvents = arguments.contains("-logEvents")
        demoAirDash = arguments.contains("-demoAirDash")
        forceBoost = arguments.contains("-forceBoost")
        if let value = Self.value(after: "-seed", in: arguments), let seed = UInt64(value) {
            self.seed = seed
        }
        if let value = Self.value(after: "-startTime", in: arguments), let time = Double(value), time > 0 {
            config.startTime = time
        }
        if let value = Self.value(after: "-startDistance", in: arguments), let dist = Double(value), dist >= 0 {
            config.startDistance = dist
        }
        if let value = Self.value(after: "-pauseAfter", in: arguments), let time = Double(value), time > 0 {
            pauseAfter = time
        }
        #endif
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }
}
