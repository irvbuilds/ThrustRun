import Foundation

public enum ObstacleKind: Sendable, Equatable, CaseIterable {
    /// Knee-high bar across one lane. Jump over it.
    case lowBarrier
    /// Tall block filling one lane. Dash around it; jumping doesn't clear it.
    case wall
    /// High gantry beam at jump height (unlocked at 10,000 m). Drive under it on the ground; jumping hits it.
    case overheadBeam
    /// Moving drone barrier that glides smoothly across lanes (unlocked at 20,000 m). Time the pass or jump over it.
    case sweeper
}

public struct Obstacle: Identifiable, Sendable, Equatable {
    public let id: Int
    public let kind: ObstacleKind
    public let lane: Int
    /// Distance along the track.
    public let z: Double
    /// Starting phase in radians for moving obstacles (`.sweeper`).
    public let sweepPhase: Double
    /// Angular speed in radians per second for moving obstacles (`.sweeper`).
    public let sweepFrequency: Double

    public init(
        id: Int,
        kind: ObstacleKind,
        lane: Int,
        z: Double,
        sweepPhase: Double = 0,
        sweepFrequency: Double = 0
    ) {
        self.id = id
        self.kind = kind
        self.lane = lane
        self.z = z
        self.sweepPhase = sweepPhase
        self.sweepFrequency = sweepFrequency
    }

    /// Continuous lane position in `0...(laneCount - 1)` at run time `time`.
    public func lateralLane(at time: Double, laneCount: Int) -> Double {
        guard kind == .sweeper, sweepFrequency != 0, laneCount > 1 else {
            return Double(lane)
        }
        let halfSpan = Double(laneCount - 1) / 2.0
        return halfSpan + halfSpan * sin(time * sweepFrequency + sweepPhase)
    }

    /// Discrete lane occupied for collision detection at run time `time`.
    public func occupiedLane(at time: Double, laneCount: Int) -> Int {
        guard laneCount > 0 else { return 0 }
        let raw = Int(lateralLane(at: time, laneCount: laneCount).rounded())
        return min(laneCount - 1, max(0, raw))
    }
}

public struct Ring: Identifiable, Sendable, Equatable {
    public let id: Int
    public let lane: Int
    public let z: Double
}
