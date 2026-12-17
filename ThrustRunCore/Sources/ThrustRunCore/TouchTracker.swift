/// Classifies one finger on the play area as a swipe or a boost hold.
///
/// A touch in the bottom half that stays within \`holdSlop\` points for \`holdDelay\` seconds starts a boost,
/// which lasts until the finger lifts. A touch that moves past \`holdSlop\` first is a swipe and never boosts.
/// The top half only swipes. While boosting, sliding the same finger past \`swipeDistance\` still fires a dash.
/// Pure and UI-free: the view reports points, and the game loop reports time.
public struct TouchTracker: Sendable, Equatable {
    public struct Tuning: Sendable, Equatable {
        /// How long a still finger must rest before boost starts. Tune on device.
        public var holdDelay = 0.12
        /// How far (points) a finger may drift and still count as holding.
        public var holdSlop = 10.0
        /// How far (points) a finger must travel to count as a swipe.
        public var swipeDistance = 30.0

        public init() {}
    }

    public enum Mode: Sendable, Equatable {
        case pending
        case boosting
        case swiping
    }

    public let tuning: Tuning
    public let canBoost: Bool
    public private(set) var mode: Mode = .pending
    private var held = 0.0
    private var dx = 0.0
    private var dy = 0.0
    private var anchorX = 0.0
    private var anchorY = 0.0
    private var swipeFired = false

    /// \`startY\` is where the finger landed, in points from the top of a play area \`height\` points tall.
    public init(startY: Double, height: Double, tuning: Tuning = Tuning()) {
        self.tuning = tuning
        canBoost = startY >= height / 2
    }

    public var isBoosting: Bool { mode == .boosting }

    /// Time passes with the finger down.
    public mutating func advance(by dt: Double) {
        held += dt
        if mode == .pending, canBoost, held >= tuning.holdDelay, distance(dx, dy) <= tuning.holdSlop {
            mode = .boosting
        }
    }

    /// The finger moved to \`translation\` from where it landed. Returns a dash or jump the moment one is recognized.
    public mutating func move(dx: Double, dy: Double) -> RunInput {
        self.dx = dx
        self.dy = dy
        switch mode {
        case .pending:
            guard distance(dx, dy) > tuning.holdSlop else { return .none }
            mode = .swiping
            return fireSwipe()
        case .swiping:
            return fireSwipe()
        case .boosting:
            let input = RunInput(swipeDX: dx - anchorX, dy: dy - anchorY, minimumDistance: tuning.swipeDistance)
            if input != .none {
                anchorX = dx
                anchorY = dy
            }
            return input
        }
    }

    /// The finger lifted. Returns a swipe that hadn't fired yet, if any.
    public mutating func end(dx: Double, dy: Double) -> RunInput {
        let input = mode == .boosting ? RunInput.none : move(dx: dx, dy: dy)
        mode = .swiping
        swipeFired = true
        return input
    }

    private mutating func fireSwipe() -> RunInput {
        guard !swipeFired else { return .none }
        let input = RunInput(swipeDX: dx, dy: dy, minimumDistance: tuning.swipeDistance)
        if input != .none { swipeFired = true }
        return input
    }

    private func distance(_ x: Double, _ y: Double) -> Double {
        (x * x + y * y).squareRoot()
    }
}
