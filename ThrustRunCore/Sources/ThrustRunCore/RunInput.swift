public enum RunInput: Sendable, Equatable {
    case none
    case dashLeft
    case dashRight
    case jump

    /// Maps a swipe in screen points (y grows downward) to an input.
    public init(swipeDX dx: Double, dy: Double, minimumDistance: Double = 30) {
        guard max(abs(dx), abs(dy)) >= minimumDistance else {
            self = .none
            return
        }
        if abs(dx) > abs(dy) {
            self = dx < 0 ? .dashLeft : .dashRight
        } else {
            self = dy < 0 ? .jump : .none
        }
    }
}

public enum RunEvent: Sendable, Equatable {
    case started
    case dashed(direction: Int)
    case jumped
    case landed
    case ringCollected
    case crashed(ObstacleKind)
    case ended
}

public enum RunPhase: Sendable, Equatable {
    case ready
    case running
    case over
}
