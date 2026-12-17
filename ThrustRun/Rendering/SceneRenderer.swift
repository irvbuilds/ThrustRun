import Foundation
import RealityKit
import ThrustRunCore

/// Mirrors a RunState into RealityKit entities. Reads the simulation, never changes it.
/// The car sits at the origin and the world scrolls toward it, which keeps coordinates small.
/// Real models come from ModelLibrary; the shapes in ScenePalette are used when a model is missing.
final class SceneRenderer {
    let root = Entity()
    var updates: EventSubscription?

    private let palette = ScenePalette()
    private let library = ModelLibrary()
    private let camera = PerspectiveCamera()
    private let carRoot = Entity()
    private let carPivot = Entity()
    private var car = CarVisual.placeholder(palette: ScenePalette())
    private var track: TrackVisual
    private var obstacleEntities: [Int: Entity] = [:]
    private var ringEntities: [Int: Entity] = [:]
    private var config = RunConfig()

    /// Height of the car's center of mass, the point the backflip turns around.
    private let pivotHeight: Float = 0.55
    private let wheelRadius: Float = 0.36
    private var wheelAngle: Float = 0
    private var lastDistance: Float = 0

    // Frame timing for the -logFPS debug switch.
    private let logsFPS = ProcessInfo.processInfo.arguments.contains("-logFPS")
    private var fpsFrames = 0
    private var fpsTime = 0.0
    private var fpsWorst = 0.0

    init() {
        track = TrackVisual.placeholder(palette: palette, config: config)
        buildEnvironment()
        buildCar()
        root.addChild(camera)
    }

    /// Loads the real models and swaps them in. Anything that fails to load keeps its placeholder.
    func loadModels() async {
        await library.loadAll()
        if let model = library.clone(.roadster) {
            car.body.removeFromParent()
            car = CarVisual.real(model)
            attachCarBody()
        }
        if let tile = library.clone(.trackStraight) {
            track.removeFromParent()
            track = TrackVisual.real(tile: tile)
        }
        rebuildTrack()
        for entity in obstacleEntities.values { entity.removeFromParent() }
        obstacleEntities.removeAll()
        for entity in ringEntities.values { entity.removeFromParent() }
        ringEntities.removeAll()
        print("[ThrustRun] models loaded \(library.templates.count)/\(ModelAsset.allCases.count), failed: \(library.failures.map(\.rawValue))")
        fflush(stdout)
    }

    func sync(_ state: RunState, dt: Double) {
        if state.config != config {
            config = state.config
            rebuildTrack()
        }
        let distance = Float(state.distance)
        let settled = state.phase != .running
        syncCar(state.car, settled: settled, travelled: distance - lastDistance)
        lastDistance = distance
        syncObstacles(state.track.obstacles, distance: distance)
        syncRings(state.track.rings, distance: distance, time: Float(state.elapsed))
        track.scroll(distance: distance)
        syncCamera(state)
        recordFrame(dt)
    }

    // MARK: - Per frame

    private func syncCar(_ carState: Car, settled: Bool, travelled: Float) {
        if settled {
            // The run ended mid-move: put the car level in its lane.
            carRoot.position = [Float(config.laneOffset(Double(carState.lane))), 0, 0]
            carPivot.orientation = simd_quatf(angle: 0, axis: [0, 1, 0])
            car.setThrusters(left: 0, right: 0, rear: 0)
            car.spinWheels(angle: wheelAngle)
            return
        }

        let x = Float(carState.lateralOffset(config: config))
        carRoot.position = [x, Float(carState.height(config: config)), 0]
        let flip = simd_quatf(angle: Float(carState.flipAngle(config: config)), axis: [1, 0, 0])
        let bank = simd_quatf(angle: Float(-carState.dashLean(config: config)) * 0.35, axis: [0, 0, 1])
        carPivot.orientation = flip * bank

        let lean = Float(carState.dashLean(config: config))
        // The thruster on the side opposite the dash fires and pushes the car across.
        car.setThrusters(left: max(0, lean), right: max(0, -lean), rear: carState.isAirborne ? 0.3 : 1)

        if travelled > 0, !carState.isAirborne {
            wheelAngle -= travelled / wheelRadius
            wheelAngle.formTruncatingRemainder(dividingBy: 2 * .pi)
        }
        car.spinWheels(angle: wheelAngle)
    }

    private func syncObstacles(_ obstacles: [Obstacle], distance: Float) {
        var live = Set<Int>()
        for obstacle in obstacles {
            live.insert(obstacle.id)
            let entity = obstacleEntities[obstacle.id] ?? {
                let made = makeObstacle(obstacle.kind)
                root.addChild(made)
                obstacleEntities[obstacle.id] = made
                return made
            }()
            entity.position.x = Float(config.laneOffset(Double(obstacle.lane)))
            entity.position.z = -(Float(obstacle.z) - distance)
        }
        for (id, entity) in obstacleEntities where !live.contains(id) {
            entity.removeFromParent()
            obstacleEntities[id] = nil
        }
    }

    private func makeObstacle(_ kind: ObstacleKind) -> Entity {
        let asset: ModelAsset = kind == .wall ? .wall : .lowBarrier
        if let model = library.clone(asset) {
            let wrapper = Entity()
            wrapper.addChild(model)
            return wrapper
        }
        return palette.makeObstacle(kind, laneWidth: Float(config.laneWidth))
    }

    private func syncRings(_ rings: [Ring], distance: Float, time: Float) {
        var live = Set<Int>()
        for ring in rings {
            live.insert(ring.id)
            let entity = ringEntities[ring.id] ?? {
                let made = makeRing()
                root.addChild(made)
                ringEntities[ring.id] = made
                return made
            }()
            entity.position = [Float(config.laneOffset(Double(ring.lane))), 1.6, -(Float(ring.z) - distance)]
            // Placeholder rings spin; the real ring has a fixed design, so it only bobs a little.
            if library.templates[.ring] == nil {
                entity.orientation = simd_quatf(angle: time * 2, axis: [0, 0, 1])
            } else {
                entity.position.y = 1.6 + 0.08 * sin(time * 3 + Float(ring.z))
            }
        }
        for (id, entity) in ringEntities where !live.contains(id) {
            entity.removeFromParent()
            ringEntities[id] = nil
        }
    }

    private func makeRing() -> Entity {
        if let model = library.clone(.ring) {
            let wrapper = Entity()
            wrapper.addChild(model)
            return wrapper
        }
        return palette.makeRing()
    }

    private func syncCamera(_ state: RunState) {
        let carX = Float(state.car.lateralOffset(config: config))
        let speedFraction = Float((state.speed - config.startSpeed) / max(1, config.maxSpeed - config.startSpeed))
        camera.camera.fieldOfViewInDegrees = 62 + 16 * speedFraction
        let eye = SIMD3<Float>(carX * 0.6, 4.2, 8.5)
        let target = SIMD3<Float>(carX * 0.8, 1.0, -14)
        camera.look(at: target, from: eye, relativeTo: nil)
    }

    private func recordFrame(_ dt: Double) {
        guard logsFPS, dt > 0 else { return }
        fpsFrames += 1
        fpsTime += dt
        fpsWorst = max(fpsWorst, dt)
        if fpsTime >= 2 {
            let fps = Double(fpsFrames) / fpsTime
            print(String(format: "[ThrustRun] fps %.1f, worst frame %.1f ms", fps, fpsWorst * 1000))
            fflush(stdout)
            fpsFrames = 0
            fpsTime = 0
            fpsWorst = 0
        }
    }

    // MARK: - Setup

    private func buildEnvironment() {
        let light = DirectionalLight()
        light.light.intensity = 4000
        light.look(at: .zero, from: [3, 8, 5], relativeTo: nil)
        root.addChild(light)
        let fill = DirectionalLight()
        fill.light.intensity = 1500
        fill.look(at: .zero, from: [-4, 3, 6], relativeTo: nil)
        root.addChild(fill)
        root.addChild(palette.makeBackdrop())
        track.attach(to: root)
    }

    private func rebuildTrack() {
        track.attach(to: root)
    }

    private func buildCar() {
        carPivot.position.y = pivotHeight
        carRoot.addChild(carPivot)
        attachCarBody()
        root.addChild(carRoot)
    }

    private func attachCarBody() {
        car.body.position.y = -pivotHeight
        carPivot.addChild(car.body)
    }
}

/// The car on screen, either the real model or the placeholder shapes.
@MainActor
private struct CarVisual {
    let body: Entity
    var wheels: [Entity] = []
    /// Flame attached to each thruster node, pointing along the node's local +Y (the exhaust direction).
    var leftFlame: Entity?
    var rightFlame: Entity?
    var rearFlame: Entity?
    var placeholderThrusters: [ModelEntity] = []

    static func placeholder(palette: ScenePalette) -> CarVisual {
        let (body, thrusters) = palette.makeRoadster()
        var visual = CarVisual(body: body)
        visual.placeholderThrusters = thrusters
        return visual
    }

    static func real(_ model: Entity) -> CarVisual {
        var visual = CarVisual(body: model)
        for name in ["wheel_fl", "wheel_fr", "wheel_rl", "wheel_rr"] {
            if let wheel = model.findEntity(named: name) { visual.wheels.append(wheel) }
        }
        visual.leftFlame = flame(on: model.findEntity(named: "thruster_left"), length: 1.2)
        visual.rightFlame = flame(on: model.findEntity(named: "thruster_right"), length: 1.2)
        visual.rearFlame = flame(on: model.findEntity(named: "thruster_rear"), length: 1.8)
        return visual
    }

    /// A glowing cone whose base sits on the thruster and whose tip points along local +Y.
    private static func flame(on thruster: Entity?, length: Float) -> Entity? {
        guard let thruster else { return nil }
        var material = UnlitMaterial(color: .init(red: 0.35, green: 0.9, blue: 1, alpha: 1))
        material.blending = .transparent(opacity: 0.85)
        let cone = ModelEntity(mesh: .generateCone(height: length, radius: 0.16), materials: [material])
        cone.orientation = simd_quatf(angle: .pi, axis: [1, 0, 0])
        cone.position = [0, length / 2, 0]
        let holder = Entity()
        holder.addChild(cone)
        holder.isEnabled = false
        thruster.addChild(holder)
        return holder
    }

    func spinWheels(angle: Float) {
        let spin = simd_quatf(angle: angle, axis: [1, 0, 0])
        for wheel in wheels { wheel.orientation = spin }
    }

    /// Strengths are 0...1.
    func setThrusters(left: Float, right: Float, rear: Float) {
        if !placeholderThrusters.isEmpty {
            for thruster in placeholderThrusters {
                let side: Float = thruster.position.x < 0 ? -1 : 1
                let firing = side < 0 ? left : right
                thruster.scale = [1 + firing * 4, 1, 1]
                thruster.isEnabled = firing > 0.05
            }
            return
        }
        set(leftFlame, strength: left)
        set(rightFlame, strength: right)
        set(rearFlame, strength: rear)
    }

    private func set(_ flame: Entity?, strength: Float) {
        guard let flame else { return }
        flame.isEnabled = strength > 0.05
        flame.scale = [0.6 + 0.4 * strength, max(0.05, strength), 0.6 + 0.4 * strength]
    }
}

/// The road: a pool of real 20 m track tiles, or the placeholder road with lane markers and pylons.
@MainActor
private struct TrackVisual {
    static let tileLength: Float = 20

    private var tiles: [Entity] = []
    private var road: ModelEntity?
    private var laneMarkers: [ModelEntity] = []
    private var pylons: [ModelEntity] = []
    private let markerSpacing: Float = 12
    private let pylonSpacing: Float = 20

    static func placeholder(palette: ScenePalette, config: RunConfig) -> TrackVisual {
        var visual = TrackVisual()
        visual.road = palette.makeRoad(width: Float(config.laneWidth) * Float(config.laneCount) + 1)
        for _ in 0..<34 {
            for divider in 1..<config.laneCount {
                let marker = palette.makeLaneMarker()
                marker.position.x = Float(config.laneOffset(Double(divider) - 0.5))
                visual.laneMarkers.append(marker)
            }
        }
        let edge = Float(config.laneWidth) * Float(config.laneCount) / 2 + 1.2
        for _ in 0..<20 {
            for side: Float in [-1, 1] {
                let pylon = palette.makePylon()
                pylon.position.x = side * edge
                visual.pylons.append(pylon)
            }
        }
        return visual
    }

    /// 16 tiles of 20 m cover from 20 m behind the car to 300 m ahead.
    static func real(tile: Entity) -> TrackVisual {
        var visual = TrackVisual()
        visual.tiles = (0..<16).map { _ in tile.clone(recursive: true) }
        return visual
    }

    private var all: [Entity] { tiles + (road.map { [$0] } ?? []) + laneMarkers + pylons }

    func attach(to root: Entity) {
        for piece in all where piece.parent == nil { root.addChild(piece) }
    }

    func removeFromParent() {
        for piece in all { piece.removeFromParent() }
    }

    /// Pieces slide toward the camera and wrap around, so the road never shows a gap.
    func scroll(distance: Float) {
        scroll(tiles, perRow: 1, spacing: Self.tileLength, lead: Self.tileLength, distance: distance)
        scroll(laneMarkers, perRow: 2, spacing: markerSpacing, lead: markerSpacing, distance: distance)
        scroll(pylons, perRow: 2, spacing: pylonSpacing, lead: pylonSpacing, distance: distance)
    }

    private func scroll(_ pieces: [Entity], perRow: Int, spacing: Float, lead: Float, distance: Float) {
        guard !pieces.isEmpty else { return }
        let offset = distance.truncatingRemainder(dividingBy: spacing)
        for (index, piece) in pieces.enumerated() {
            piece.position.z = -(Float(index) * spacing - offset) + lead
        }
    }
}
