import Foundation
import RealityKit
import ThrustRunCore

/// Mirrors a RunState into RealityKit entities. Reads the simulation, never changes it.
/// The car sits at the origin and the world scrolls toward it, which keeps coordinates small.
/// Swap the placeholder meshes in ScenePalette for real models later; nothing else needs to change.
final class SceneRenderer {
    let root = Entity()
    var updates: EventSubscription?

    private let palette = ScenePalette()
    private let camera = PerspectiveCamera()
    private let carRoot = Entity()
    private let carPivot = Entity()
    private var sideThrusters: [ModelEntity] = []
    private var obstacleEntities: [Int: ModelEntity] = [:]
    private var ringEntities: [Int: ModelEntity] = [:]
    private var laneMarkers: [ModelEntity] = []
    private var pylons: [ModelEntity] = []
    private var config = RunConfig()

    private let markerSpacing: Float = 12
    private let markerCount = 34
    private let pylonSpacing: Float = 20
    private let pylonCount = 20

    init() {
        buildEnvironment()
        buildCar()
        root.addChild(camera)
    }

    func sync(_ state: RunState) {
        if state.config != config {
            config = state.config
            rebuildTrack()
        }
        let distance = Float(state.distance)
        syncCar(state.car)
        syncObstacles(state.track.obstacles, distance: distance)
        syncRings(state.track.rings, distance: distance, time: Float(state.elapsed))
        scroll(laneMarkers, perRow: config.laneCount - 1, spacing: markerSpacing, distance: distance)
        scroll(pylons, perRow: 2, spacing: pylonSpacing, distance: distance)
        syncCamera(state)
    }

    // MARK: - Per frame

    private func syncCar(_ car: Car) {
        let x = Float(car.lateralOffset(config: config))
        carRoot.position = [x, Float(car.height(config: config)), 0]
        let flip = simd_quatf(angle: Float(car.flipAngle(config: config)), axis: [1, 0, 0])
        let bank = simd_quatf(angle: Float(-car.dashLean(config: config)) * 0.35, axis: [0, 0, 1])
        carPivot.orientation = flip * bank

        let lean = Float(car.dashLean(config: config))
        for thruster in sideThrusters {
            let side: Float = thruster.position.x < 0 ? -1 : 1
            // The thruster on the side opposite the dash fires.
            let firing = max(0, -side * lean)
            thruster.scale = [1 + firing * 4, 1, 1]
            thruster.isEnabled = firing > 0.05
        }
    }

    private func syncObstacles(_ obstacles: [Obstacle], distance: Float) {
        var live = Set<Int>()
        for obstacle in obstacles {
            live.insert(obstacle.id)
            let entity = obstacleEntities[obstacle.id] ?? {
                let made = palette.makeObstacle(obstacle.kind, laneWidth: Float(config.laneWidth))
                root.addChild(made)
                obstacleEntities[obstacle.id] = made
                return made
            }()
            entity.position = [Float(config.laneOffset(Double(obstacle.lane))), entity.position.y, -(Float(obstacle.z) - distance)]
        }
        for (id, entity) in obstacleEntities where !live.contains(id) {
            entity.removeFromParent()
            obstacleEntities[id] = nil
        }
    }

    private func syncRings(_ rings: [Ring], distance: Float, time: Float) {
        var live = Set<Int>()
        for ring in rings {
            live.insert(ring.id)
            let entity = ringEntities[ring.id] ?? {
                let made = palette.makeRing()
                root.addChild(made)
                ringEntities[ring.id] = made
                return made
            }()
            entity.position = [Float(config.laneOffset(Double(ring.lane))), 1.6, -(Float(ring.z) - distance)]
            entity.orientation = simd_quatf(angle: time * 2, axis: [0, 0, 1])
        }
        for (id, entity) in ringEntities where !live.contains(id) {
            entity.removeFromParent()
            ringEntities[id] = nil
        }
    }

    /// Repeating roadside pieces, stored row by row, slide toward the camera and wrap around.
    private func scroll(_ markers: [ModelEntity], perRow: Int, spacing: Float, distance: Float) {
        let offset = distance.truncatingRemainder(dividingBy: spacing)
        for (index, marker) in markers.enumerated() {
            let row = Float(index / max(1, perRow))
            marker.position.z = -(row * spacing - offset) + spacing
        }
    }

    private func syncCamera(_ state: RunState) {
        let carX = Float(state.car.lateralOffset(config: config))
        let speedFraction = Float((state.speed - config.startSpeed) / max(1, config.maxSpeed - config.startSpeed))
        camera.camera.fieldOfViewInDegrees = 62 + 16 * speedFraction
        let eye = SIMD3<Float>(carX * 0.6, 4.2, 8.5)
        let target = SIMD3<Float>(carX * 0.8, 1.0, -14)
        camera.look(at: target, from: eye, relativeTo: nil)
    }

    // MARK: - Setup

    private func buildEnvironment() {
        let light = DirectionalLight()
        light.light.intensity = 2500
        light.look(at: .zero, from: [3, 8, 5], relativeTo: nil)
        root.addChild(light)
        root.addChild(palette.makeBackdrop())
    }

    private func rebuildTrack() {
        for entity in laneMarkers + pylons { entity.removeFromParent() }
        root.children.first(where: { $0.name == "road" })?.removeFromParent()

        let road = palette.makeRoad(width: Float(config.laneWidth) * Float(config.laneCount) + 1)
        road.name = "road"
        root.addChild(road)

        laneMarkers = []
        for _ in 0..<markerCount {
            for divider in 1..<config.laneCount {
                let marker = palette.makeLaneMarker()
                marker.position.x = Float(config.laneOffset(Double(divider) - 0.5))
                root.addChild(marker)
                laneMarkers.append(marker)
            }
        }

        pylons = []
        let edge = Float(config.laneWidth) * Float(config.laneCount) / 2 + 1.2
        for _ in 0..<pylonCount {
            for side: Float in [-1, 1] {
                let pylon = palette.makePylon()
                pylon.position.x = side * edge
                root.addChild(pylon)
                pylons.append(pylon)
            }
        }
    }

    private func buildCar() {
        carPivot.position.y = 0.55
        carRoot.addChild(carPivot)
        let (body, thrusters) = palette.makeRoadster()
        body.position.y = -0.55
        carPivot.addChild(body)
        sideThrusters = thrusters
        root.addChild(carRoot)
    }
}
