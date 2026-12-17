/// A simple driver used for demos and automated checks. It sends the same inputs a swipe would.
public enum Autopilot {
    public static func decide(_ state: RunState) -> RunInput {
        guard state.phase == .running, state.car.action == .driving else { return .none }
        let config = state.config
        let lane = state.car.lane
        let here = state.distance
        let lookahead = state.speed * 0.8 + 8

        let threat = state.track.obstacles
            .filter { $0.lane == lane && $0.z > here && $0.z - here <= lookahead }
            .min { $0.z < $1.z }

        guard let threat else {
            return steerTowardRing(state, lookahead: lookahead * 1.5)
        }

        switch threat.kind {
        case .lowBarrier:
            let timeToReach = (threat.z - here) / state.speed
            let landsBeforeWall = !hasWall(in: lane, from: here, to: here + state.speed * config.jumpDuration, state)
            return timeToReach <= config.jumpDuration * 0.45 && landsBeforeWall ? .jump : .none
        case .wall:
            // Head for the nearest lane that's clear past the wall, even if it takes two dashes.
            let clearLanes = (0..<config.laneCount).filter { !hasWall(in: $0, from: here, to: threat.z + 10, state) }
            guard let target = clearLanes.min(by: { abs($0 - lane) < abs($1 - lane) }) else { return .none }
            let next = lane + (target < lane ? -1 : 1)
            let secondsToWall = (threat.z - here) / state.speed
            let stepIsSafe = !hasWall(in: next, from: here, to: here + state.speed * config.dashDuration, state)
            guard stepIsSafe, abs(target - lane) == 1 || secondsToWall > config.dashDuration * 1.6 else { return .none }
            return next < lane ? .dashLeft : .dashRight
        }
    }

    private static func hasWall(in lane: Int, from start: Double, to end: Double, _ state: RunState) -> Bool {
        state.track.obstacles.contains { $0.kind == .wall && $0.lane == lane && $0.z > start && $0.z <= end }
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
