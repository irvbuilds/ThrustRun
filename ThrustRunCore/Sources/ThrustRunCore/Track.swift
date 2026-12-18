/// The obstacles and rings ahead of the car, generated in rows from a seed.
public struct Track: Sendable, Equatable {
    public private(set) var obstacles: [Obstacle] = []
    public private(set) var rings: [Ring] = []

    private var rng: SeededRNG
    private var nextRowZ: Double
    private var nextID = 0
    /// If set, the next row completes a staggered slalom pair with this guaranteed open lane.
    private var pendingSlalomOpenLane: Int?

    public init(seed: UInt64, firstRowZ: Double) {
        rng = SeededRNG(seed: seed)
        nextRowZ = firstRowZ
    }

    @discardableResult
    public mutating func addObstacle(
        _ kind: ObstacleKind,
        lane: Int,
        z: Double,
        sweepPhase: Double = 0,
        sweepFrequency: Double = 0
    ) -> Obstacle {
        let obstacle = Obstacle(
            id: makeID(),
            kind: kind,
            lane: lane,
            z: z,
            sweepPhase: sweepPhase,
            sweepFrequency: sweepFrequency
        )
        obstacles.append(obstacle)
        return obstacle
    }

    @discardableResult
    public mutating func addRing(lane: Int, z: Double) -> Ring {
        let ring = Ring(id: makeID(), lane: lane, z: z)
        rings.append(ring)
        return ring
    }

    mutating func removeObstacle(id: Int) {
        obstacles.removeAll { $0.id == id }
    }

    mutating func removeRing(id: Int) {
        rings.removeAll { $0.id == id }
    }

    mutating func prune(before z: Double) {
        obstacles.removeAll { $0.z < z }
        rings.removeAll { $0.z < z }
    }

    /// Adds rows until the track reaches `limit`. Row spacing grows with speed so reaction time stays fair,
    /// and is measured at the boosted speed so a jump lands before the next row even while boosting.
    /// Every 2,500 m, difficulty tightens random slack and raises obstacle density while keeping every row passable.
    mutating func generate(through limit: Double, speed: Double, config: RunConfig) {
        while nextRowZ <= limit {
            let z = nextRowZ
            let progression = ProgressionState.evaluate(distance: z, config: config)
            let wasSlalomStart = addRow(at: z, progression: progression, config: config)
            let boosted = speed * config.boostMultiplier
            let baseGap = max(config.minRowGap, boosted * config.rowGapSeconds)
            if wasSlalomStart {
                // Paired chicane second row sits at exact minimum legal gap (zero extra slack).
                nextRowZ += baseGap
            } else {
                let slack = Self.gapSlack(forObstacleTier: progression.obstacleTier)
                nextRowZ += baseGap * (1 + rng.unit() * slack)
            }
        }
    }

    /// Random spacing slack above the minimum safe gap, tightening smoothly every 2,500 m.
    static func gapSlack(forObstacleTier tier: Int) -> Double {
        let reduced = 0.50 - Double(min(tier, 4)) * 0.075 - Double(max(0, tier - 4)) * 0.025
        return max(0.10, reduced)
    }

    /// Probability of placing multi-lane obstacles on a row, ramping smoothly every 2,500 m.
    static func multiLaneProbability(forObstacleTier tier: Int) -> Double {
        min(0.88, 0.50 + Double(max(0, tier)) * 0.09)
    }

    /// Probability of an obstacle-free ring row, dropping smoothly every 2,500 m.
    static func emptyRowProbability(forObstacleTier tier: Int) -> Double {
        max(0.05, 0.25 - Double(max(0, tier)) * 0.04)
    }

    /// Returns true if this row opened a staggered slalom pair so the next row uses tight chicane spacing.
    private mutating func addRow(at z: Double, progression: ProgressionState, config: RunConfig) -> Bool {
        let lanes = Array(0..<config.laneCount)
        let obstacleTier = progression.obstacleTier
        let speedTier = progression.speedTier
        var blocked: Set<Int> = []

        // Complete a queued staggered slalom / chicane pair first.
        if let openLane = pendingSlalomOpenLane {
            pendingSlalomOpenLane = nil
            for lane in lanes where lane != openLane {
                addObstacle(.wall, lane: lane, z: z)
                blocked.insert(lane)
            }
            if rng.unit() < 0.55 {
                addRing(lane: openLane, z: z)
            }
            return false
        }

        let emptyChance = Self.emptyRowProbability(forObstacleTier: obstacleTier)
        let roll = rng.unit()

        if roll >= 1.0 - emptyChance {
            if !lanes.isEmpty {
                addRing(lane: lanes[rng.int(in: 0...(lanes.count - 1))], z: z)
            }
            return false
        }

        let activeRoll = roll / (1.0 - emptyChance)
        let multiBias = Self.multiLaneProbability(forObstacleTier: obstacleTier)

        // Tier 2 (20,000 m+): unlock moving sweeper drone barriers.
        if speedTier >= 2, activeRoll < 0.16 {
            let phase = rng.unit() * 2.0 * .pi
            let freq = 1.6 + rng.unit() * 0.7
            addObstacle(.sweeper, lane: config.centerLane, z: z, sweepPhase: phase, sweepFrequency: freq)
            if rng.unit() < 0.35 {
                let ringLane = lanes[rng.int(in: 0...(lanes.count - 1))]
                addRing(lane: ringLane, z: z)
            }
            return false
        }

        // Tier 1+ (10,000 m+): unlock overhead low-clearance beams and staggered slalom pairs.
        if speedTier >= 1 {
            if activeRoll < 0.32 {
                let beamCount = (config.laneCount > 1 && rng.unit() < multiBias) ? 2 : 1
                for lane in rng.shuffled(lanes).prefix(min(beamCount, config.laneCount)) {
                    addObstacle(.overheadBeam, lane: lane, z: z)
                    blocked.insert(lane)
                }
                // At higher obstacle tiers, optionally pair an overhead beam with a wall in a separate lane,
                // always leaving grounded clearance under the beam(s).
                let remaining = lanes.filter { !blocked.contains($0) }
                if obstacleTier >= 4, remaining.count >= 2, rng.unit() < 0.45 {
                    let wallLane = remaining[rng.int(in: 0...(remaining.count - 1))]
                    addObstacle(.wall, lane: wallLane, z: z)
                    blocked.insert(wallLane)
                }
                let ringCandidates = lanes.filter { !blocked.contains($0) }
                let beamLanes = lanes.filter { blocked.contains($0) }
                if !ringCandidates.isEmpty, rng.unit() < 0.45 {
                    addRing(lane: ringCandidates[rng.int(in: 0...(ringCandidates.count - 1))], z: z)
                } else if !beamLanes.isEmpty, rng.unit() < 0.35 {
                    addRing(lane: beamLanes[rng.int(in: 0...(beamLanes.count - 1))], z: z)
                }
                return false
            }

            if config.laneCount >= 3, activeRoll < 0.46 {
                let openFirst = lanes[rng.int(in: 0...(lanes.count - 1))]
                let neighbors = [openFirst - 1, openFirst + 1].filter { config.isValid(lane: $0) }
                let openSecond = neighbors[rng.int(in: 0...(neighbors.count - 1))]
                for lane in lanes where lane != openFirst {
                    addObstacle(.wall, lane: lane, z: z)
                    blocked.insert(lane)
                }
                if rng.unit() < 0.45 {
                    addRing(lane: openFirst, z: z)
                }
                pendingSlalomOpenLane = openSecond
                return true
            }
        }

        // Classic walls and low barriers (all tiers; density scales with obstacleTier).
        if activeRoll < 0.58 {
            let maxWalls = max(1, config.laneCount - 1)
            let count = (maxWalls >= 2 && rng.unit() < multiBias) ? maxWalls : 1
            for lane in rng.shuffled(lanes).prefix(count) {
                addObstacle(.wall, lane: lane, z: z)
                blocked.insert(lane)
            }
        } else {
            let maxBarriers = config.laneCount
            let count: Int
            if maxBarriers >= 3, obstacleTier >= 1, rng.unit() < min(0.18, Double(obstacleTier) * 0.04) {
                count = maxBarriers
            } else if maxBarriers >= 2, rng.unit() < multiBias {
                count = 2
            } else {
                count = 1
            }
            for lane in rng.shuffled(lanes).prefix(count) {
                addObstacle(.lowBarrier, lane: lane, z: z)
                blocked.insert(lane)
            }
        }

        let free = lanes.filter { !blocked.contains($0) }
        let ringChance = blocked.isEmpty ? 1.0 : 0.4
        if !free.isEmpty, rng.unit() < ringChance {
            addRing(lane: free[rng.int(in: 0...(free.count - 1))], z: z)
        }
        return false
    }

    private mutating func makeID() -> Int {
        defer { nextID += 1 }
        return nextID
    }
}
