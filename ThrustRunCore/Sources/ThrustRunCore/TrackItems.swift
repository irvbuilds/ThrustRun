public enum ObstacleKind: Sendable, Equatable, CaseIterable {
    /// Knee-high bar across one lane. Jump over it.
    case lowBarrier
    /// Tall block filling one lane. Dash around it; jumping doesn't clear it.
    case wall
}

public struct Obstacle: Identifiable, Sendable, Equatable {
    public let id: Int
    public let kind: ObstacleKind
    public let lane: Int
    /// Distance along the track.
    public let z: Double
}

public struct Ring: Identifiable, Sendable, Equatable {
    public let id: Int
    public let lane: Int
    public let z: Double
}
