/// A simple driver used for demos and automated checks. It sends the same inputs a swipe would
/// and spends the thruster meter only when a free ground move won't do.
public enum Autopilot {
    public static func decide(_ state: RunState) -> RunInput {
        guard state.phase == .running, state.car.dash == nil else { return .none }
        return state.car.isAirborne ? decideInAir(state) : decideOnGround(state)
    }

    /// Hold boost when the meter has room to spare and the lane ahead is clear.
    public static func wantsBoost(_ state: RunState) -> Bool {
        guard state.phase == .running, !state.car.isAirborne, state.thrust > 45 else { return false }
        let here = state.distance
        // Use the base speed: with the boosted speed, boost pushed the lookahead out to an obstacle,
        // which stopped boost, which pulled the lookahead back in, so boost flickered every frame.
        let clearUntil = here + state.speed * 1.2 + 20
        return !state.track.obstacles.contains { $0.lane == state.car.lane && $0.z > here && $0.z <= clearUntil }
    }

    private static func decideOnGround(_ state: RunState) -> RunInput {
        let config = state.config
        let lane = state.car.lane
        let here = state.distance
        let speed = state.currentSpeed
        let lookahead = speed * 0.8 + 10

        let threat = state.track.obstacles
            .filter { $0.lane == lane && $0.z > here && $0.z - here <= lookahead }
            .min { $0.z < $1.z }

        guard let threat else {
            return steerTowardRing(state, lookahead: lookahead * 1.5)
        }

        switch threat.kind {
        case .lowBarrier:
            // A ground dash is free, so prefer it when a neighbor lane is clear.
            for target in [lane - 1, lane + 1] where config.isValid(lane: target) {
                if !hasObstacle(in: target, from: here, to: threat.z + 10, state) {
                    return target < lane ? .dashLeft : .dashRight
                }
            }
            let timeToReach = (threat.z - here) / speed
            guard timeToReach <= config.jumpDuration * 0.45, state.thrust >= config.jumpCost else { return .none }
            return .jump
        case .wall:
            // Head for the nearest lane that's clear past the wall, even if it takes two dashes.
            let clearLanes = (0..<config.laneCount).filter { !hasWall(in: $0, from: here, to: threat.z + 10, state) }
            guard let target = clearLanes.min(by: { abs($0 - lane) < abs($1 - lane) }) else { return .none }
            let next = lane + (target < lane ? -1 : 1)
            let secondsToWall = (threat.z - here) / speed
            let stepIsSafe = !hasWall(in: next, from: here, to: here + speed * config.dashDuration, state)
            guard stepIsSafe, abs(target - lane) == 1 || secondsToWall > config.dashDuration * 1.6 else { return .none }
            return next < lane ? .dashLeft : .dashRight
        }
    }

    /// Mid-air: if a wall is waiting before touchdown, use the air thrusters to change lanes.
    private static func decideInAir(_ state: RunState) -> RunInput {
        let config = state.config
        guard let airTime = state.car.airTime, state.thrust >= config.airDashCost else { return .none }
        let lane = state.car.lane
        let here = state.distance
        let landing = here + state.currentSpeed * (config.jumpDuration - airTime) + 10
        guard let wall = state.track.obstacles
            .filter({ $0.kind == .wall && $0.lane == lane && $0.z > here && $0.z <= landing })
            .min(by: { $0.z < $1.z }) else { return .none }
        for target in [lane - 1, lane + 1] where config.isValid(lane: target) {
            if !hasWall(in: target, from: here, to: wall.z + 10, state) {
                return target < lane ? .dashLeft : .dashRight
            }
        }
        return .none
    }

    private static func hasWall(in lane: Int, from start: Double, to end: Double, _ state: RunState) -> Bool {
        state.track.obstacles.contains { $0.kind == .wall && $0.lane == lane && $0.z > start && $0.z <= end }
    }

    private static func hasObstacle(in lane: Int, from start: Double, to end: Double, _ state: RunState) -> Bool {
        state.track.obstacles.contains { $0.lane == lane && $0.z > start && $0.z <= end }
    }

    private static func steerTowardRing(_ state: RunState, lookahead: Double) -> RunInput {
        let lane = state.car.lane
        let here = state.distance
        guard let ring = state.track.rings
            .filter({ $0.z > here && $0.z - here <= lookahead && $0.lane != lane })
            .min(by: { $0.z < $1.z }) else { return .none }
        let target = lane + (ring.lane > lane ? 1 : -1)
        let laneIsClear = !state.track.obstacles.contains { $0.lane == target && $0.z > here && $0.z <= ring.z }
        guard laneIsClear else { return .none }
        return target < lane ? .dashLeft : .dashRight
    }
}
