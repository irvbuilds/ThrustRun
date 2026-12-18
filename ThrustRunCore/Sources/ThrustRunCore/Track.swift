/// The obstacles and rings ahead of the car, generated in rows from a seed.
public struct Track: Sendable, Equatable {
    public private(set) var obstacles: [Obstacle] = []
    public private(set) var rings: [Ring] = []

    private var rng: SeededRNG
    private var nextRowZ: Double
    private var nextID = 0

    public init(seed: UInt64, firstRowZ: Double) {
        rng = SeededRNG(seed: seed)
        nextRowZ = firstRowZ
    }

    @discardableResult
    public mutating func addObstacle(_ kind: ObstacleKind, lane: Int, z: Double) -> Obstacle {
        let obstacle = Obstacle(id: makeID(), kind: kind, lane: lane, z: z)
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

    /// Adds rows until the track reaches \`limit\`. Row spacing grows with speed so reaction time stays fair,
    /// and is measured at the boosted speed so a jump lands before the next row even while boosting.
    mutating func generate(through limit: Double, speed: Double, config: RunConfig) {
        while nextRowZ <= limit {
            addRow(at: nextRowZ, config: config)
            let boosted = speed * config.boostMultiplier
            let gap = max(config.minRowGap, boosted * config.rowGapSeconds) * (1 + rng.unit() * 0.5)
            nextRowZ += gap
        }
    }

    private mutating func addRow(at z: Double, config: RunConfig) {
        let lanes = Array(0..<config.laneCount)
        let roll = rng.unit()
        var blocked: Set<Int> = []

        if roll < 0.4 {
            // Walls in one or two lanes, never all of them, so a dash always gets through.
            let count = rng.int(in: 1...max(1, config.laneCount - 1))
            for lane in rng.shuffled(lanes).prefix(count) {
                addObstacle(.wall, lane: lane, z: z)
                blocked.insert(lane)
            }
        } else if roll < 0.75 {
            let count = rng.int(in: 1...config.laneCount)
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
    }

    private mutating func makeID() -> Int {
        defer { nextID += 1 }
        return nextID
    }
}
