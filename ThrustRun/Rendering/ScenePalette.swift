import Foundation
import RealityKit
import ThrustRunCore

/// Placeholder look and procedural models for obstacles that don't use a static .usdz.
struct ScenePalette {
    private let roadMaterial = SimpleMaterial(color: .init(red: 0.08, green: 0.08, blue: 0.12, alpha: 1), roughness: 0.6, isMetallic: false)
    private let carPaint = SimpleMaterial(color: .init(red: 0.85, green: 0.1, blue: 0.2, alpha: 1), roughness: 0.25, isMetallic: true)
    private let glass = SimpleMaterial(color: .init(red: 0.1, green: 0.15, blue: 0.25, alpha: 1), roughness: 0.05, isMetallic: true)
    private let tire = SimpleMaterial(color: .init(white: 0.05, alpha: 1), roughness: 0.9, isMetallic: false)
    private let darkSteel = SimpleMaterial(color: .init(red: 0.14, green: 0.16, blue: 0.21, alpha: 1), roughness: 0.35, isMetallic: true)
    private let droneChassis = SimpleMaterial(color: .init(red: 0.12, green: 0.13, blue: 0.18, alpha: 1), roughness: 0.28, isMetallic: true)
    private let thrusterGlow = UnlitMaterial(color: .init(red: 0.2, green: 0.9, blue: 1, alpha: 1))
    private let wallGlow = UnlitMaterial(color: .init(red: 1, green: 0.25, blue: 0.2, alpha: 1))
    private let barrierGlow = UnlitMaterial(color: .init(red: 1, green: 0.8, blue: 0.1, alpha: 1))
    private let hazardAmber = UnlitMaterial(color: .init(red: 1.0, green: 0.68, blue: 0.08, alpha: 1))
    private let sweeperCore = UnlitMaterial(color: .init(red: 1.0, green: 0.18, blue: 0.42, alpha: 1))
    private let ringGlow = UnlitMaterial(color: .init(red: 0.3, green: 1, blue: 0.6, alpha: 1))
    private let markerGlow = UnlitMaterial(color: .init(red: 0.6, green: 0.3, blue: 1, alpha: 1))
    private let pylonGlow = UnlitMaterial(color: .init(red: 0.2, green: 0.6, blue: 1, alpha: 1))
    private let sky = UnlitMaterial(color: .init(red: 0.05, green: 0.02, blue: 0.12, alpha: 1))
    private let ground = UnlitMaterial(color: .init(red: 0.03, green: 0.02, blue: 0.06, alpha: 1))

    private let ringMesh = ScenePalette.torus(major: 1.3, minor: 0.14)

    func makeRoad(width: Float) -> ModelEntity {
        let road = ModelEntity(mesh: .generateBox(width: width, height: 0.1, depth: 1000), materials: [roadMaterial])
        road.position = [0, -0.05, -480]
        return road
    }

    func makeBackdrop() -> Entity {
        let backdrop = Entity()
        let wall = ModelEntity(mesh: .generatePlane(width: 1400, height: 500), materials: [sky])
        wall.position = [0, 150, -450]
        let floor = ModelEntity(mesh: .generatePlane(width: 1400, depth: 900), materials: [ground])
        floor.position = [0, -0.2, -400]
        backdrop.addChild(wall)
        backdrop.addChild(floor)
        return backdrop
    }

    func makeLaneMarker() -> ModelEntity {
        ModelEntity(mesh: .generateBox(width: 0.12, height: 0.02, depth: 4), materials: [markerGlow])
    }

    func makePylon() -> ModelEntity {
        let pylon = ModelEntity(mesh: .generateBox(width: 0.25, height: 2.4, depth: 0.25), materials: [pylonGlow])
        pylon.position.y = 1.2
        return pylon
    }

    func makeObstacle(_ kind: ObstacleKind, laneWidth: Float) -> Entity {
        switch kind {
        case .wall:
            let wall = ModelEntity(mesh: .generateBox(width: laneWidth * 0.85, height: 2.6, depth: 0.8, cornerRadius: 0.1), materials: [wallGlow])
            wall.position.y = 1.3
            return wall
        case .lowBarrier:
            let bar = ModelEntity(mesh: .generateBox(width: laneWidth * 0.85, height: 0.7, depth: 0.5, cornerRadius: 0.08), materials: [barrierGlow])
            bar.position.y = 0.35
            return bar
        case .overheadBeam:
            return makeOverheadBeam(laneWidth: laneWidth)
        case .sweeper:
            return makeSweeper(laneWidth: laneWidth)
        }
    }

    /// Industrial low-clearance gantry beam: drive under it on the ground; jumping hits it.
    private func makeOverheadBeam(laneWidth: Float) -> Entity {
        let gantry = Entity()
        let span = laneWidth * 0.96
        let half = span / 2

        // Side stanchions framing the lane with clear drive-under headroom (y < 2.25 m).
        let pylonMesh = MeshResource.generateBox(width: 0.22, height: 3.5, depth: 0.36, cornerRadius: 0.03)
        for side: Float in [-1, 1] {
            let pylon = ModelEntity(mesh: pylonMesh, materials: [darkSteel])
            pylon.position = [side * half, 1.75, 0]
            gantry.addChild(pylon)

            let beacon = ModelEntity(mesh: .generateBox(width: 0.26, height: 0.16, depth: 0.42, cornerRadius: 0.04), materials: [hazardAmber])
            beacon.position = [side * half, 3.35, 0]
            gantry.addChild(beacon)
        }

        // Main overhead steel crossbar right in the jump arc (y = 2.35...3.15 m).
        let beam = ModelEntity(
            mesh: .generateBox(width: span + 0.3, height: 0.78, depth: 0.68, cornerRadius: 0.06),
            materials: [darkSteel]
        )
        beam.position = [0, 2.75, 0]
        gantry.addChild(beam)

        // Bright amber hazard strip across the front face so low clearance reads instantly.
        let strip = ModelEntity(
            mesh: .generateBox(width: span * 0.88, height: 0.24, depth: 0.08, cornerRadius: 0.02),
            materials: [hazardAmber]
        )
        strip.position = [0, 2.68, 0.34]
        gantry.addChild(strip)

        // Segmented dark chevron blocks along the hazard strip.
        let chevronMesh = MeshResource.generateBox(width: 0.26, height: 0.26, depth: 0.10)
        for index in -2...2 {
            let chev = ModelEntity(mesh: chevronMesh, materials: [darkSteel])
            chev.position = [Float(index) * 0.52, 2.68, 0.35]
            chev.orientation = simd_quatf(angle: 0.35, axis: [0, 0, 1])
            gantry.addChild(chev)
        }

        return gantry
    }

    /// Hovering drone barrier that glides laterally across lanes (unlocked at 20,000 m).
    private func makeSweeper(laneWidth: Float) -> Entity {
        let drone = Entity()
        let width = laneWidth * 0.76

        let body = ModelEntity(
            mesh: .generateBox(width: width, height: 0.82, depth: 0.74, cornerRadius: 0.14),
            materials: [droneChassis]
        )
        body.position = [0, 0.72, 0]
        drone.addChild(body)

        // Glowing crimson-magenta energy core across the front and rear.
        let core = ModelEntity(
            mesh: .generateBox(width: width * 0.82, height: 0.26, depth: 0.78, cornerRadius: 0.06),
            materials: [sweeperCore]
        )
        core.position = [0, 0.72, 0]
        drone.addChild(core)

        // Cyan lateral repulsor pods on both flanks to telegraph lateral motion.
        let podMesh = MeshResource.generateBox(width: 0.20, height: 0.44, depth: 0.56, cornerRadius: 0.08)
        for side: Float in [-1, 1] {
            let pod = ModelEntity(mesh: podMesh, materials: [thrusterGlow])
            pod.position = [side * (width / 2 + 0.08), 0.72, 0]
            drone.addChild(pod)
        }

        // Top warning beacon bar.
        let beacon = ModelEntity(
            mesh: .generateBox(width: width * 0.42, height: 0.16, depth: 0.24, cornerRadius: 0.05),
            materials: [hazardAmber]
        )
        beacon.position = [0, 1.22, 0]
        drone.addChild(beacon)

        return drone
    }

    func makeRing() -> ModelEntity {
        ModelEntity(mesh: ringMesh, materials: [ringGlow])
    }

    /// A generic low two-seat roadster built from boxes and cylinders. Faces -Z.
    func makeRoadster() -> (Entity, [ModelEntity]) {
        let car = Entity()

        let body = ModelEntity(mesh: .generateBox(width: 1.8, height: 0.42, depth: 4.2, cornerRadius: 0.18), materials: [carPaint])
        body.position = [0, 0.55, 0]
        let nose = ModelEntity(mesh: .generateBox(width: 1.6, height: 0.25, depth: 1.2, cornerRadius: 0.12), materials: [carPaint])
        nose.position = [0, 0.45, -2.2]
        let cabin = ModelEntity(mesh: .generateBox(width: 1.3, height: 0.38, depth: 1.4, cornerRadius: 0.16), materials: [glass])
        cabin.position = [0, 0.92, 0.35]
        for part in [body, nose, cabin] { car.addChild(part) }

        for x: Float in [-0.92, 0.92] {
            for z: Float in [-1.4, 1.4] {
                let wheel = ModelEntity(mesh: .generateCylinder(height: 0.3, radius: 0.36), materials: [tire])
                wheel.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
                wheel.position = [x, 0.36, z]
                car.addChild(wheel)
            }
        }

        for x: Float in [-0.5, 0.5] {
            let exhaust = ModelEntity(mesh: .generateBox(width: 0.35, height: 0.2, depth: 0.3, cornerRadius: 0.05), materials: [thrusterGlow])
            exhaust.position = [x, 0.55, 2.2]
            car.addChild(exhaust)
        }

        var sideThrusters: [ModelEntity] = []
        for x: Float in [-1.0, 1.0] {
            let thruster = ModelEntity(mesh: .generateBox(width: 0.3, height: 0.18, depth: 0.8, cornerRadius: 0.05), materials: [thrusterGlow])
            thruster.position = [x, 0.55, 0.6]
            thruster.isEnabled = false
            car.addChild(thruster)
            sideThrusters.append(thruster)
        }
        return (car, sideThrusters)
    }

    static func torus(major: Float, minor: Float, segments: Int = 48, sides: Int = 12) -> MeshResource {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for i in 0...segments {
            let u = Float(i) / Float(segments) * 2 * .pi
            for j in 0...sides {
                let v = Float(j) / Float(sides) * 2 * .pi
                let normal = SIMD3<Float>(cos(u) * cos(v), sin(u) * cos(v), sin(v))
                positions.append(SIMD3<Float>(cos(u) * major, sin(u) * major, 0) + normal * minor)
                normals.append(normal)
            }
        }
        let stride = UInt32(sides + 1)
        for i in 0..<UInt32(segments) {
            for j in 0..<UInt32(sides) {
                let a = i * stride + j
                let b = (i + 1) * stride + j
                indices += [a, b, a + 1, b, b + 1, a + 1]
            }
        }
        var descriptor = MeshDescriptor(name: "torus")
        descriptor.positions = MeshBuffer(positions)
        descriptor.normals = MeshBuffer(normals)
        descriptor.primitives = .triangles(indices)
        return (try? MeshResource.generate(from: [descriptor])) ?? .generateSphere(radius: major)
    }
}
