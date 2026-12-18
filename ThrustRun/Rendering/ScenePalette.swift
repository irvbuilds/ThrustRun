import Foundation
import RealityKit
import ThrustRunCore

/// Placeholder look: plain shapes and flat neon colors. Replace these factories with loaded
/// models (Entity(named:) from a .usdz) when real art arrives.
struct ScenePalette {
    private let roadMaterial = SimpleMaterial(color: .init(red: 0.08, green: 0.08, blue: 0.12, alpha: 1), roughness: 0.6, isMetallic: false)
    private let carPaint = SimpleMaterial(color: .init(red: 0.85, green: 0.1, blue: 0.2, alpha: 1), roughness: 0.25, isMetallic: true)
    private let glass = SimpleMaterial(color: .init(red: 0.1, green: 0.15, blue: 0.25, alpha: 1), roughness: 0.05, isMetallic: true)
    private let tire = SimpleMaterial(color: .init(white: 0.05, alpha: 1), roughness: 0.9, isMetallic: false)
    private let thrusterGlow = UnlitMaterial(color: .init(red: 0.2, green: 0.9, blue: 1, alpha: 1))
    private let wallGlow = UnlitMaterial(color: .init(red: 1, green: 0.25, blue: 0.2, alpha: 1))
    private let barrierGlow = UnlitMaterial(color: .init(red: 1, green: 0.8, blue: 0.1, alpha: 1))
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

    func makeObstacle(_ kind: ObstacleKind, laneWidth: Float) -> ModelEntity {
        switch kind {
        case .wall:
            let wall = ModelEntity(mesh: .generateBox(width: laneWidth * 0.85, height: 2.6, depth: 0.8, cornerRadius: 0.1), materials: [wallGlow])
            wall.position.y = 1.3
            return wall
        case .lowBarrier:
            let bar = ModelEntity(mesh: .generateBox(width: laneWidth * 0.85, height: 0.7, depth: 0.5, cornerRadius: 0.08), materials: [barrierGlow])
            bar.position.y = 0.35
            return bar
        }
    }

    func makeRing() -> ModelEntity {
        ModelEntity(mesh: ringMesh, materials: [ringGlow])
    }

    /// A generic low two-seat roadster built from boxes and cylinders. Faces -Z.
    /// Returns the car and its two side thrusters, which the renderer fires during a dash.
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

    /// RealityKit has no built-in torus, so build one. The ring stands upright, facing the car.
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
