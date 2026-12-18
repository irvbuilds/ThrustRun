/// A simple driver used for demos and automated checks. It sends the same inputs a swipe would
/// and spends the thruster meter only when a free ground move won't do.
public enum Autopilot {
    public static func decide(_ state: RunState) -> RunInput {
        guard state.phase == .running, state.car.dash == nil else { return .none }
        return state.car.isAirborne ? decideInAir(state) : decideOnGround(state)
    }

    /// Hold boost when the meter has room to spare and the lane ahead is clear of ground threats.
    public static func wantsBoost(_ state: RunState) -> Bool {
        guard state.phase == .running, !state.car.isAirborne, state.thrust > 45 else { return false }
        let here = state.distance
        let clearUntil = here + state.effectiveBaseSpeed * 1.2 + 40
        return !state.track.obstacles.contains { obstacle in
            guard obstacle.z > here && obstacle.z <= clearUntil else { return false }
            guard obstacle.kind != .overheadBeam else { return false }
            if obstacle.kind == .sweeper { return true }
            return obstacle.lane == state.car.lane
        }
    }

    private static func decideOnGround(_ state: RunState) -> RunInput {
        let config = state.config
        let lane = state.car.lane
        let here = state.distance
        let speed = state.currentSpeed
        let lookahead = speed * 0.8 + 20

        let threat = state.track.obstacles
            .filter { obstacle in
                guard obstacle.z > here && obstacle.z - here <= lookahead else { return false }
                guard obstacle.kind != .overheadBeam else { return false }
                return threatens(obstacle, lane: lane, state: state)
            }
            .min { $0.z < $1.z }

        guard let threat else {
            return steerTowardRing(state, lookahead: lookahead * 1.5)
        }

        switch threat.kind {
        case .overheadBeam:
            return .none
        case .lowBarrier:
            // A ground dash is free, so head for the nearest clear lane (even 2 lanes away) before spending thrust.
            let clearLanes = (0..<config.laneCount).filter { !hasGroundThreat(in: $0, from: here, to: threat.z + 20, state) }
            if let target = clearLanes.min(by: { abs($0 - lane) < abs($1 - lane) }) {
                let next = lane + (target < lane ? -1 : 1)
                let secondsToThreat = (threat.z - here) / speed
                let stepIsSafe = !hasWall(in: next, from: here, to: here + speed * config.dashDuration, state)
                if stepIsSafe && (abs(target - lane) == 1 || secondsToThreat > config.dashDuration * 1.6) {
                    return next < lane ? .dashLeft : .dashRight
                }
            }
            let timeToReach = (threat.z - here) / speed
            guard timeToReach <= config.jumpDuration * 0.45, state.thrust >= config.jumpCost else { return .none }
            return .jump
        case .sweeper:
            let timeToReach = (threat.z - here) / max(1, speed)
            let eta = state.elapsed + timeToReach
            let sweeperPos = threat.lateralLane(at: eta, laneCount: config.laneCount)
            // Pick the valid neighbor lane farthest from the sweeper's arrival position.
            let neighbors = [lane - 1, lane + 1]
                .filter { config.isValid(lane: $0) }
                .filter { !hasStaticGroundThreat(in: $0, from: here, to: threat.z + 20, state) }
                .sorted { abs(Double($0) - sweeperPos) > abs(Double($1) - sweeperPos) }
            if let best = neighbors.first, abs(Double(best) - sweeperPos) > 0.65 {
                return best < lane ? .dashLeft : .dashRight
            }
            // Otherwise backflip cleanly over the sweeper.
            guard timeToReach <= config.jumpDuration * 0.45, state.thrust >= config.jumpCost else { return .none }
            return .jump
        case .wall:
            // Head for the nearest lane that's clear past the wall, even if it takes two dashes.
            let clearLanes = (0..<config.laneCount).filter { !hasWall(in: $0, from: here, to: threat.z + 20, state) }
            guard let target = clearLanes.min(by: { abs($0 - lane) < abs($1 - lane) }) else { return .none }
            let next = lane + (target < lane ? -1 : 1)
            let secondsToWall = (threat.z - here) / speed
            let stepIsSafe = !hasWall(in: next, from: here, to: here + speed * config.dashDuration, state)
            guard stepIsSafe, abs(target - lane) == 1 || secondsToWall > config.dashDuration * 1.6 else { return .none }
            return next < lane ? .dashLeft : .dashRight
        }
    }

    /// Mid-air: if a wall or overhead beam is waiting before touchdown, use the air thrusters to change lanes.
    private static func decideInAir(_ state: RunState) -> RunInput {
        let config = state.config
        guard let airTime = state.car.airTime, state.thrust >= config.airDashCost else { return .none }
        let lane = state.car.lane
        let here = state.distance
        let landing = here + state.currentSpeed * (config.jumpDuration - airTime) + 20
        guard let hazard = state.track.obstacles
            .filter({ ($0.kind == .wall || $0.kind == .overheadBeam) && $0.lane == lane && $0.z > here && $0.z <= landing })
            .min(by: { $0.z < $1.z }) else { return .none }
        for target in [lane - 1, lane + 1] where config.isValid(lane: target) {
            if !hasAirHazard(in: target, from: here, to: hazard.z + 20, state) {
                return target < lane ? .dashLeft : .dashRight
            }
        }
        return .none
    }

    private static func threatens(_ obstacle: Obstacle, lane: Int, state: RunState) -> Bool {
        if obstacle.kind != .sweeper {
            return obstacle.lane == lane
        }
        let speed = max(1, state.currentSpeed)
        let eta = state.elapsed + (obstacle.z - state.distance) / speed
        for delta in [-0.08, 0.0, 0.08] {
            if obstacle.occupiedLane(at: eta + delta, laneCount: state.config.laneCount) == lane {
                return true
            }
        }
        return false
    }

    private static func hasWall(in lane: Int, from start: Double, to end: Double, _ state: RunState) -> Bool {
        state.track.obstacles.contains { $0.kind == .wall && $0.lane == lane && $0.z > start && $0.z <= end }
    }

    private static func hasAirHazard(in lane: Int, from start: Double, to end: Double, _ state: RunState) -> Bool {
        state.track.obstacles.contains {
            ($0.kind == .wall || $0.kind == .overheadBeam) && $0.lane == lane && $0.z > start && $0.z <= end
        }
    }

    private static func hasStaticGroundThreat(in lane: Int, from start: Double, to end: Double, _ state: RunState) -> Bool {
        state.track.obstacles.contains {
            ($0.kind == .wall || $0.kind == .lowBarrier) && $0.lane == lane && $0.z > start && $0.z <= end
        }
    }

    private static func hasGroundThreat(in lane: Int, from start: Double, to end: Double, _ state: RunState) -> Bool {
        state.track.obstacles.contains { obstacle in
            guard obstacle.kind != .overheadBeam, obstacle.z > start, obstacle.z <= end else { return false }
            return threatens(obstacle, lane: lane, state: state)
        }
    }

    private static func steerTowardRing(_ state: RunState, lookahead: Double) -> RunInput {
        let lane = state.car.lane
        let here = state.distance
        guard let ring = state.track.rings
            .filter({ $0.z > here && $0.z - here <= lookahead && $0.lane != lane })
            .min(by: { $0.z < $1.z }) else { return .none }
        let target = lane + (ring.lane > lane ? 1 : -1)
        let laneIsClear = !hasGroundThreat(in: target, from: here, to: ring.z, state)
        guard laneIsClear else { return .none }
        return target < lane ? .dashLeft : .dashRight
    }
}
