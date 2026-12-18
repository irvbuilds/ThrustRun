/// Six realistic time-of-day phases, looping every 45,000 m (6 × 7,500 m).
public enum TimeOfDayPhase: Int, CaseIterable, Sendable, Equatable {
    case sunset = 0
    case dusk = 1
    case night = 2
    case dawn = 3
    case sunrise = 4
    case day = 5

    public var next: TimeOfDayPhase {
        TimeOfDayPhase(rawValue: (rawValue + 1) % Self.allCases.count) ?? .sunset
    }

    public var displayName: String {
        switch self {
        case .sunset: "SUNSET"
        case .dusk: "DUSK"
        case .night: "NIGHT"
        case .dawn: "DAWN"
        case .sunrise: "SUNRISE"
        case .day: "DAY"
        }
    }
}

/// Interpolated time-of-day state at a given track distance.
public struct TimeOfDaySample: Sendable, Equatable {
    /// The phase currently active at this distance.
    public let from: TimeOfDayPhase
    /// The upcoming phase we transition toward near the end of the segment.
    public let to: TimeOfDayPhase
    /// Smoothstep blend factor in 0...1. Zero throughout most of the phase, ramping 0 -> 1
    /// across the final `transitionSpan` meters before the next boundary.
    public let blend: Double
    /// Which full 45,000 m cycle the player is on (0 for 0..<45,000 m, 1 for 45,000..<90,000 m, ...).
    public let cycleIndex: Int

    public var activePhase: TimeOfDayPhase { from }

    public static func sample(distance: Double, phaseInterval: Double, transitionSpan: Double) -> TimeOfDaySample {
        let safeDistance = max(0, distance)
        let interval = max(1, phaseInterval)
        let count = TimeOfDayPhase.allCases.count
        let totalPhaseSteps = Int(safeDistance / interval)
        let phaseIndex = totalPhaseSteps % count
        let cycleIndex = totalPhaseSteps / count
        let from = TimeOfDayPhase(rawValue: phaseIndex) ?? .sunset
        let to = from.next

        let withinSegment = safeDistance - Double(totalPhaseSteps) * interval
        let clampedSpan = min(interval, max(0, transitionSpan))
        let transitionStart = interval - clampedSpan

        let blend: Double
        if clampedSpan > 0, withinSegment > transitionStart {
            let t = min(1, max(0, (withinSegment - transitionStart) / clampedSpan))
            blend = t * t * (3 - 2 * t)
        } else {
            blend = 0
        }

        return TimeOfDaySample(from: from, to: to, blend: blend, cycleIndex: cycleIndex)
    }
}

/// Distance-driven progression: obstacle difficulty every 2,500 m, time-of-day every 7,500 m,
/// and speed tier + obstacle variety every 10,000 m.
public struct ProgressionState: Sendable, Equatable {
    public let obstacleTier: Int
    public let speedTier: Int
    public let speedMultiplier: Double
    public let timeOfDay: TimeOfDaySample

    public static func evaluate(distance: Double, config: RunConfig) -> ProgressionState {
        let safeDistance = max(0, distance)
        let obstacleTier = max(0, Int(safeDistance / max(1, config.obstacleTierInterval)))
        let rawSpeedTier = max(0, Int(safeDistance / max(1, config.speedTierInterval)))
        let speedTier = min(config.maxSpeedTier, rawSpeedTier)
        let speedMultiplier = 1.0 + Double(speedTier) * config.speedTierStep
        let timeOfDay = TimeOfDaySample.sample(
            distance: safeDistance,
            phaseInterval: config.sceneryPhaseInterval,
            transitionSpan: config.sceneryTransitionSpan
        )
        return ProgressionState(
            obstacleTier: obstacleTier,
            speedTier: speedTier,
            speedMultiplier: speedMultiplier,
            timeOfDay: timeOfDay
        )
    }
}

/// Screen-edge danger aura driven by the remaining clock while actively playing.
public enum DangerAuraState: Sendable, Equatable {
    case none
    /// 3.0 < timeLeft <= 10.0 seconds. `urgency` ramps 0 -> 1 as time approaches 3.0 s.
    case warning(urgency: Double)
    /// 0.0 < timeLeft <= 3.0 seconds. `urgency` ramps 0 -> 1 as time approaches 0.0 s.
    case critical(urgency: Double)

    public static let warningThreshold = 10.0
    public static let criticalThreshold = 3.0

    public static func evaluate(timeLeft: Double, phase: RunPhase) -> DangerAuraState {
        guard phase == .running, timeLeft > 0 else { return .none }
        if timeLeft <= criticalThreshold {
            let urgency = min(1, max(0, (criticalThreshold - timeLeft) / criticalThreshold))
            return .critical(urgency: urgency)
        }
        if timeLeft <= warningThreshold {
            let urgency = min(1, max(0, (warningThreshold - timeLeft) / (warningThreshold - criticalThreshold)))
            return .warning(urgency: urgency)
        }
        return .none
    }

    public var isActive: Bool {
        if case .none = self { return false }
        return true
    }

    public var isCritical: Bool {
        if case .critical = self { return true }
        return false
    }
}
