import CoreGraphics
import Foundation
import RealityKit
import UIKit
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
    private let effects = SpeedEffects()
    private let sunset = SunsetScenery()
    private var sunsetActive = false
    private let backdrop = Entity()
    private var headlightSpots: [SpotLight] = []
    private var headlightFill: PointLight?
    private var glowPlanes: [(entity: ModelEntity, kind: GlowKind, baseOpacity: Float)] = []

    private enum GlowKind { case headPool, tailPool, tailHalo }
    private var lastHeadlightLevel: Int = -1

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
    // Scroll-rate probe for -logFPS: follows one obstacle and compares how fast it moves with sim speed.
    private var probeID: Int?
    private var probeStartZ: Float = 0
    private var probeTime = 0.0
    private var simMeters = 0.0

    init() {
        track = TrackVisual.placeholder(palette: palette, config: config)
        buildEnvironment()
        buildCar()
        buildCarLights()
        effects.attach(to: root)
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
        if let tile = library.clone(.trackSunsetStraight) {
            track.removeFromParent()
            // The sunset tile is centered on its pivot (Z -10...+10); the old tile runs Z -20...0.
            track = TrackVisual.real(tile: tile, zOffset: -10)
            sunsetActive = true
        } else if let tile = library.clone(.trackStraight) {
            track.removeFromParent()
            track = TrackVisual.real(tile: tile)
        }
        if sunsetActive {
            backdrop.isEnabled = false
            if let arch = library.templates[.archSunset] {
                effects.useArchModel(arch)
            }
            sunset.buildRocks(library: library)
            if let environment = library.sunsetEnvironment {
                sunset.applyImageBasedLight(environment, to: root, intensityExponent: 0)
            }
            sunset.refreshReceivers(sceneRoot: root)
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
        // Only a finished run settles the car; a paused one freezes mid-move.
        let settled = state.phase == .over
        let blend = Float(state.phase == .over ? 0 : state.boostBlend)
        syncCar(state.car, settled: settled, boostBlend: blend, travelled: distance - lastDistance)
        lastDistance = distance
        syncObstacles(state.track.obstacles, distance: distance, elapsed: state.elapsed)
        track.scroll(distance: distance)
        effects.update(distance: distance, speed: Float(state.currentSpeed), speedFraction: speedFraction(state), boostBlend: blend)
        var nightAccent: Float = 0
        if sunsetActive {
            sunset.scroll(distance: distance)
            let tod = sunset.updateTimeOfDay(state.progression.timeOfDay)
            nightAccent = tod.nightAccent
            effects.setNightAccent(tod.nightAccent)
            updateCarLights(intensity: tod.nightAccent)
        }
        syncRings(state.track.rings, distance: distance, time: Float(state.elapsed), nightAccent: nightAccent)
        car.updateRearJets(blend: state.phase == .running ? blend : 0, time: Float(state.elapsed))
        syncCamera(state)
        recordFrame(dt, state: state)
    }

    // MARK: - Per frame

    private func syncCar(_ carState: Car, settled: Bool, boostBlend: Float, travelled: Float) {
        car.setBoostGlow(boostBlend > 0.5 && !settled)
        if settled {
            // The run ended mid-move: put the car level in its lane.
            carRoot.position = [Float(config.laneOffset(Double(carState.lane))), 0, 0]
            carPivot.orientation = simd_quatf(angle: 0, axis: [0, 1, 0])
            car.setSideThrusters(left: 0, right: 0)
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
        // Air dashes use the same side thrusters. The rear nozzles fire only while boosting (see RearJets).
        car.setSideThrusters(left: max(0, lean), right: max(0, -lean))

        if travelled > 0, !carState.isAirborne {
            wheelAngle -= travelled / wheelRadius
            wheelAngle.formTruncatingRemainder(dividingBy: 2 * .pi)
        }
        car.spinWheels(angle: wheelAngle)
    }

    private func syncObstacles(_ obstacles: [Obstacle], distance: Float, elapsed: Double) {
        var live = Set<Int>()
        for obstacle in obstacles {
            live.insert(obstacle.id)
            let entity = obstacleEntities[obstacle.id] ?? {
                let made = makeObstacle(obstacle.kind)
                if sunsetActive { sunset.attachReceiver(to: made) }
                root.addChild(made)
                obstacleEntities[obstacle.id] = made
                return made
            }()
            let lanePos = obstacle.lateralLane(at: elapsed, laneCount: config.laneCount)
            entity.position.x = Float(config.laneOffset(lanePos))
            entity.position.z = -(Float(obstacle.z) - distance)
        }
        for (id, entity) in obstacleEntities where !live.contains(id) {
            entity.removeFromParent()
            obstacleEntities[id] = nil
        }
    }

    private func makeObstacle(_ kind: ObstacleKind) -> Entity {
        switch kind {
        case .wall:
            if let model = library.clone(.wall) {
                let wrapper = Entity()
                wrapper.addChild(model)
                return wrapper
            }
        case .lowBarrier:
            if let model = library.clone(.lowBarrier) {
                let wrapper = Entity()
                wrapper.addChild(model)
                return wrapper
            }
        case .overheadBeam, .sweeper:
            break
        }
        return palette.makeObstacle(kind, laneWidth: Float(config.laneWidth))
    }

    /// Real headlights: two warm-white spotlights from the front corners, a soft fill just ahead of the
    /// bumper, and feathered gradient glows (road pool, lens-free tail bloom and red road reflection).
    /// The old flat translucent cones are gone.
    private func buildCarLights() {
        for side: Float in [-0.72, 0.72] {
            let spot = SpotLight()
            spot.light.color = .init(red: 1.0, green: 0.96, blue: 0.88, alpha: 1)
            spot.light.intensity = 0
            spot.light.innerAngleInDegrees = 26
            spot.light.outerAngleInDegrees = 60
            spot.light.attenuationRadius = 85
            // Spotlights shine down local -Z, the car's forward axis. Pitch down about 8 degrees onto the road.
            spot.position = [side, 0.07, -2.0]
            spot.orientation = simd_quatf(angle: -3.5 * .pi / 180, axis: [1, 0, 0])
            spot.isEnabled = false
            carPivot.addChild(spot)
            headlightSpots.append(spot)
        }

        let fill = PointLight()
        fill.light.color = .init(red: 1.0, green: 0.95, blue: 0.86, alpha: 1)
        fill.light.intensity = 0
        fill.light.attenuationRadius = 22
        fill.position = [0, 0.35, -3.4]
        fill.isEnabled = false
        carPivot.addChild(fill)
        headlightFill = fill

        if let pool = Self.glowTexture(kind: .headPool) {
            var material = UnlitMaterial(texture: pool)
            material.blending = .transparent(opacity: 0.0)
            let plane = ModelEntity(mesh: .generatePlane(width: 7.2, depth: 26), materials: [material])
            plane.position = [0, -0.52, -14.5]
            plane.isEnabled = false
            carPivot.addChild(plane)
            glowPlanes.append((plane, .headPool, 0.14))
        }
        if let tail = Self.glowTexture(kind: .tailPool) {
            var material = UnlitMaterial(texture: tail)
            material.blending = .transparent(opacity: 0.0)
            let plane = ModelEntity(mesh: .generatePlane(width: 4.2, depth: 5.5), materials: [material])
            plane.position = [0, -0.52, 4.2]
            plane.isEnabled = false
            carPivot.addChild(plane)
            glowPlanes.append((plane, .tailPool, 0.55))
        }
        if let halo = Self.glowTexture(kind: .tailHalo) {
            var material = UnlitMaterial(texture: halo)
            material.blending = .transparent(opacity: 0.0)
            for side: Float in [-0.62, 0.62] {
                // Upright, facing the camera behind the car.
                // generatePlane(width:height:) is vertical, facing +Z toward the camera behind the car.
                let quad = ModelEntity(mesh: .generatePlane(width: 1.9, height: 1.9), materials: [material])
                quad.position = [side, -0.05, 2.45]
                quad.isEnabled = false
                carPivot.addChild(quad)
                glowPlanes.append((quad, .tailHalo, 1.0))
            }
        }
    }

    private func updateCarLights(intensity: Float) {
        let night = min(1, max(0, intensity))
        let level = Int((night * 20).rounded())
        guard level != lastHeadlightLevel else { return }
        lastHeadlightLevel = level
        let active = night > 0.06
        let strength = active ? night : 0

        for spot in headlightSpots {
            spot.isEnabled = active
            spot.light.intensity = 9_000_000 * strength
        }
        if let fill = headlightFill {
            fill.isEnabled = active
            fill.light.intensity = 30_000 * strength
        }
        for glow in glowPlanes {
            glow.entity.isEnabled = active
            guard active, var model = glow.entity.components[ModelComponent.self] else { continue }
            guard let texture = Self.glowTexture(kind: glow.kind) else { continue }
            var material = UnlitMaterial(texture: texture)
            material.blending = .transparent(opacity: .init(floatLiteral: glow.baseOpacity * strength))
            model.materials = [material]
            glow.entity.components.set(model)
        }
    }

    private static var glowCache: [Int: TextureResource] = [:]

    /// Soft gradient textures whose alpha reaches 0 well before the quad edge, so no border is visible.
    private static func glowTexture(kind: GlowKind) -> TextureResource? {
        let key: Int
        switch kind {
        case .headPool: key = 0
        case .tailPool: key = 1
        case .tailHalo: key = 2
        }
        if let cached = glowCache[key] { return cached }
        let size = 256
        guard let context = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        func falloff(_ t: Float) -> Float {
            let x = min(1, max(0, t))
            let c = cos(x * .pi / 2)
            return c * c
        }

        for py in 0..<size {
            for px in 0..<size {
                let u = (Float(px) + 0.5) / Float(size) * 2 - 1   // -1...1 across
                let v = (Float(py) + 0.5) / Float(size)          // 0...1 along
                var alpha: Float = 0
                var color: (Float, Float, Float) = (1, 0.96, 0.88)
                switch kind {
                case .headPool:
                    // Bright near the bumper (v small), stretching forward and fading out before the far edge.
                    let along = falloff(v / 0.92)
                    let spread = 0.30 + 0.62 * v
                    let across = falloff(abs(u) / spread)
                    let nearFade = min(1, v / 0.06)
                    alpha = along * across * nearFade
                case .tailPool:
                    let dx = u / 0.85
                    let dy = (v - 0.35) / 0.32
                    alpha = falloff((dx * dx + dy * dy).squareRoot())
                    color = (1.0, 0.10, 0.08)
                case .tailHalo:
                    let dx = u / 0.72
                    let dy = (v * 2 - 1) / 0.72
                    let r = (dx * dx + dy * dy).squareRoot()
                    alpha = falloff(r)
                    let core = falloff(r / 0.35)
                    color = (1.0, 0.16 + 0.5 * core, 0.14 + 0.5 * core)
                }
                context.setFillColor(CGColor(srgbRed: CGFloat(color.0), green: CGFloat(color.1), blue: CGFloat(color.2), alpha: CGFloat(alpha)))
                context.fill(CGRect(x: px, y: py, width: 1, height: 1))
            }
        }
        guard let image = context.makeImage(),
              let texture = try? TextureResource(image: image, withName: "car_glow_\(key)", options: .init(semantic: .color)) else { return nil }
        glowCache[key] = texture
        return texture
    }

    private func syncRings(_ rings: [Ring], distance: Float, time: Float, nightAccent: Float) {
        var live = Set<Int>()
        for ring in rings {
            live.insert(ring.id)
            let entity = ringEntities[ring.id] ?? {
                let made = makeRing()
                if sunsetActive { sunset.attachReceiver(to: made) }
                root.addChild(made)
                ringEntities[ring.id] = made
                return made
            }()
            updateRingGlow(entity, nightAccent: nightAccent, time: time)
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
        let wrapper = Entity()
        wrapper.name = "ring"
        if let model = library.clone(.ring) {
            wrapper.addChild(model)
        } else {
            wrapper.addChild(palette.makeRing())
        }
        // Neon look: a bright electric-cyan core ring hugging the rim plus a soft outer halo,
        // both unlit so they stay luminous when the scene lighting drops at dusk and night.
        let core = ModelEntity(mesh: ScenePalette.torus(major: 1.40, minor: 0.075), materials: [UnlitMaterial(color: .cyan)])
        core.name = Self.ringCoreName
        wrapper.addChild(core)
        var haloMaterial = UnlitMaterial(color: .cyan)
        haloMaterial.blending = .transparent(opacity: 0.3)
        let halo = ModelEntity(mesh: ScenePalette.torus(major: 1.52, minor: 0.30), materials: [haloMaterial])
        halo.name = Self.ringHaloName
        wrapper.addChild(halo)
        var innerMaterial = UnlitMaterial(color: .cyan)
        innerMaterial.blending = .transparent(opacity: 0.2)
        let inner = ModelEntity(mesh: ScenePalette.torus(major: 1.22, minor: 0.16), materials: [innerMaterial])
        inner.name = Self.ringInnerName
        wrapper.addChild(inner)
        return wrapper
    }

    private static let ringCoreName = "ring_neon_core"
    private static let ringHaloName = "ring_neon_halo"
    private static let ringInnerName = "ring_neon_inner"

    /// Brightens the neon ring with the night factor and adds a gentle pulse so it reads from far away.
    private func updateRingGlow(_ ring: Entity, nightAccent: Float, time: Float) {
        let night = min(1, max(0, nightAccent))
        let pulse = 0.5 + 0.5 * sin(time * 4.2 + ring.position.z * 0.05)
        if let core = ring.findEntity(named: Self.ringCoreName) as? ModelEntity {
            let color = UIColor(
                red: CGFloat(0.10 + 0.55 * night),
                green: CGFloat(1.0),
                blue: CGFloat(0.86 + 0.14 * night),
                alpha: 1
            )
            core.model?.materials = [UnlitMaterial(color: color)]
            let grow = 1 + 0.10 * night + 0.03 * pulse
            core.scale = [grow, grow, 1]
        }
        if let halo = ring.findEntity(named: Self.ringHaloName) as? ModelEntity {
            var material = UnlitMaterial(color: UIColor(red: 0.15, green: 0.95, blue: 1.0, alpha: 1))
            let opacity = 0.26 + 0.40 * night + 0.06 * pulse
            material.blending = .transparent(opacity: .init(floatLiteral: min(0.8, opacity)))
            halo.model?.materials = [material]
            let grow = 1 + 0.18 * night + 0.04 * pulse
            halo.scale = [grow, grow, 1]
        }
        if let inner = ring.findEntity(named: Self.ringInnerName) as? ModelEntity {
            var material = UnlitMaterial(color: UIColor(red: 0.35, green: 1.0, blue: 0.80, alpha: 1))
            let opacity = 0.16 + 0.30 * night
            material.blending = .transparent(opacity: .init(floatLiteral: opacity))
            inner.model?.materials = [material]
        }
    }

    /// 0 at start speed, 1 at top boosted speed.
    private func speedFraction(_ state: RunState) -> Float {
        let top = config.maxSpeed * config.boostMultiplier
        return Float(max(0, min(1, (state.currentSpeed - config.startSpeed) / max(1, top - config.startSpeed))))
    }

    private func syncCamera(_ state: RunState) {
        let carX = Float(state.car.lateralOffset(config: config))
        let fraction = speedFraction(state)
        // Wider field of view and a lower, closer camera sell speed.
        camera.camera.fieldOfViewInDegrees = 60 + 24 * fraction
        // Far plane past the sky dome (900 m radius) and the sun disc, so the extended horizon never clips.
        camera.camera.near = 0.1
        camera.camera.far = 3000
        var eye = SIMD3<Float>(carX * 0.6, 3.3 - 0.5 * fraction, 7.6 - 0.8 * fraction)
        // A slight shake above 40% of top speed, only while racing.
        if state.phase == .running {
            let shake = 0.07 * max(0, fraction - 0.4) / 0.6
            let t = Float(state.elapsed)
            eye.x += shake * sin(t * 41)
            eye.y += shake * 0.7 * sin(t * 57 + 1.3)
        }
        let target = SIMD3<Float>(carX * 0.8, 1.0, -22)
        camera.look(at: target, from: eye, relativeTo: nil)
        // Subtle roll into lane dashes, up to about 3 degrees, for an endless-runner feel.
        if state.phase != .over {
            let roll = Float(-state.car.dashLean(config: config)) * 3 * .pi / 180
            camera.orientation = camera.orientation * simd_quatf(angle: roll, axis: [0, 0, 1])
        }
    }

    private func recordFrame(_ dt: Double, state: RunState) {
        guard logsFPS, dt > 0, state.phase == .running else { return }
        fpsFrames += 1
        fpsTime += dt
        fpsWorst = max(fpsWorst, dt)
        simMeters += state.currentSpeed * dt
        if probeID == nil, let first = obstacleEntities.min(by: { $0.value.position.z < $1.value.position.z }) {
            probeID = first.key
            probeStartZ = first.value.position.z
            probeTime = 0
            simMeters = 0
        } else {
            probeTime += dt
        }
        if fpsTime >= 2 {
            let fps = Double(fpsFrames) / fpsTime
            var line = String(format: "[ThrustRun] fps %.1f, worst frame %.1f ms, speed %.0f m/s", fps, fpsWorst * 1000, state.currentSpeed)
            if let id = probeID, let entity = obstacleEntities[id], probeTime > 0.2 {
                let scroll = Double(entity.position.z - probeStartZ) / probeTime
                line += String(format: ", world scroll %.1f m/s vs sim %.1f m/s", scroll, simMeters / probeTime)
            }
            print(line)
            fflush(stdout)
            fpsFrames = 0
            fpsTime = 0
            fpsWorst = 0
            probeID = nil
        }
    }

    // MARK: - Setup

    private func buildEnvironment() {
        sunset.buildBackdrop(in: root)
        let light = DirectionalLight()
        light.light.intensity = 4000
        light.look(at: .zero, from: [3, 8, 5], relativeTo: nil)
        root.addChild(light)
        let fill = DirectionalLight()
        fill.light.intensity = 1500
        fill.look(at: .zero, from: [-4, 3, 6], relativeTo: nil)
        root.addChild(fill)
        backdrop.addChild(palette.makeBackdrop())
        // The old lights stay for the fallback look; the sunset backdrop brings its own.
        backdrop.addChild(light)
        backdrop.addChild(fill)
        backdrop.isEnabled = false
        root.addChild(backdrop)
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
    /// The four rear cold-gas jets and their vapor particles. Fire only while boosting.
    var rearJets = RearJets()
    var placeholderThrusters: [ModelEntity] = []
    /// The rear thruster's Glow_ThrusterCore material slots, brightened during boost.
    var glowSlots: [ThrusterGlow.Slot] = []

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
        visual.leftFlame = flame(on: model.findEntity(named: "thruster_left"), length: 1.0)
        visual.rightFlame = flame(on: model.findEntity(named: "thruster_right"), length: 1.0)
        visual.rearJets = RearJets(car: model)
        if let rear = model.findEntity(named: "thruster_rear") {
            visual.glowSlots = ThrusterGlow.slots(in: rear)
        }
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

    func setBoostGlow(_ on: Bool) {
        for slot in glowSlots { slot.set(boosted: on) }
    }

    func spinWheels(angle: Float) {
        let spin = simd_quatf(angle: angle, axis: [1, 0, 0])
        for wheel in wheels { wheel.orientation = spin }
    }

    mutating func updateRearJets(blend: Float, time: Float) {
        rearJets.update(blend: blend, time: time)
    }

    /// Side thruster strengths are 0...1. The placeholder car shows them on its side blocks.
    func setSideThrusters(left: Float, right: Float) {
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
        for _ in 0..<70 {
            for divider in 1..<config.laneCount {
                let marker = palette.makeLaneMarker()
                marker.position.x = Float(config.laneOffset(Double(divider) - 0.5))
                visual.laneMarkers.append(marker)
            }
        }
        let edge = Float(config.laneWidth) * Float(config.laneCount) / 2 + 1.2
        for _ in 0..<44 {
            for side: Float in [-1, 1] {
                let pylon = palette.makePylon()
                pylon.position.x = side * edge
                visual.pylons.append(pylon)
            }
        }
        return visual
    }

    /// 44 tiles of 20 m cover from 20 m behind the car to 860 m ahead, past the 800 m spawn distance.
    static func real(tile: Entity, zOffset: Float = 0) -> TrackVisual {
        var visual = TrackVisual()
        visual.tiles = (0..<44).map { _ in
            let holder = Entity()
            let model = tile.clone(recursive: true)
            model.position.z = zOffset
            holder.addChild(model)
            return holder
        }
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

/// Rear boost jets on the real roadster. Each rear nozzle anchor thruster_rear_1...4 carries a
/// cold-gas jet mesh thruster_plume_1...4, hidden in the file, and gets a vapor particle emitter.
/// Both exhaust along the anchor's local +Y, which points backward (world +Z).
@MainActor
struct RearJets {
    private var plumes: [Entity] = []
    private var emitters: [Entity] = []
    private var wasActive = false
    private var lastLevel = -1

    init() {}

    init(car: Entity) {
        for index in 1...4 {
            guard let nozzle = car.findEntity(named: "thruster_rear_\(index)") else { continue }
            if let plume = nozzle.findEntity(named: "thruster_plume_\(index)") {
                plume.isEnabled = false
                plumes.append(plume)
            }
            let vapor = Entity()
            vapor.name = "vapor_\(index)"
            vapor.components.set(Self.vaporEmitter())
            nozzle.addChild(vapor)
            emitters.append(vapor)
        }
        print("[ThrustRun] rear jets: \(plumes.count) plumes, \(emitters.count) vapor emitters")
        fflush(stdout)
    }

    /// Pressurized cold-gas vapor: small white and pale-blue puffs that shoot backward and spread a little.
    private static func vaporEmitter() -> ParticleEmitterComponent {
        var particles = ParticleEmitterComponent()
        particles.emitterShape = .sphere
        particles.emitterShapeSize = [0.08, 0.08, 0.08]
        particles.birthLocation = .volume
        particles.birthDirection = .local
        particles.emissionDirection = [0, 1, 0]
        particles.speed = 7
        particles.speedVariation = 2
        particles.isEmitting = false
        // Keep puffs in world space so they trail behind the moving car.
        particles.particlesInheritTransform = false
        particles.mainEmitter.birthRate = 160
        particles.mainEmitter.lifeSpan = 0.32
        particles.mainEmitter.lifeSpanVariation = 0.08
        particles.mainEmitter.size = 0.16
        particles.mainEmitter.sizeVariation = 0.06
        particles.mainEmitter.sizeMultiplierAtEndOfLifespan = 2.6
        particles.mainEmitter.spreadingAngle = 0.22
        particles.mainEmitter.dampingFactor = 1.5
        particles.mainEmitter.blendMode = .alpha
        particles.mainEmitter.opacityCurve = .easeFadeOut
        particles.mainEmitter.isLightingEnabled = false
        particles.mainEmitter.color = .evolving(
            start: .single(.init(red: 0.95, green: 0.98, blue: 1.0, alpha: 0.85)),
            end: .single(.init(red: 0.7, green: 0.86, blue: 1.0, alpha: 0.0))
        )
        return particles
    }

    /// blend is boost power 0...1. Plumes grow in and fade out with it instead of popping.
    mutating func update(blend: Float, time: Float) {
        let level = Int((min(1, max(0, blend)) * 40).rounded())
        let active = level > 0
        if active != wasActive || level != lastLevel {
            for plume in plumes { plume.isEnabled = active }
            for emitter in emitters {
                guard var component = emitter.components[ParticleEmitterComponent.self] else { continue }
                component.isEmitting = active
                component.mainEmitter.birthRate = 160 * blend
                emitter.components.set(component)
            }
            wasActive = active
            lastLevel = level
        }
        guard active else { return }
        let power = Float(level) / 40
        for (index, plume) in plumes.enumerated() {
            let phase = time * 55 + Float(index) * 1.7
            let length = (0.25 + 0.75 * power) * (1 + 0.14 * sin(phase))
            let width = (0.55 + 0.45 * power) * (1 + 0.06 * sin(phase * 1.3 + 0.8))
            plume.scale = [width, length, width]
        }
    }
}
