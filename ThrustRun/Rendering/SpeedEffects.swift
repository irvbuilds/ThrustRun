import Foundation
import RealityKit

/// Things that make speed visible: streaks that stretch with speed, dense roadside posts, and light arches.
/// All of them are pooled and slide toward the camera at the world's scroll rate, wrapping around.
@MainActor
final class SpeedEffects {
    private let root = Entity()
    private var streaks: [(entity: ModelEntity, along: Float)] = []
    private var posts: [(entity: ModelEntity, along: Float)] = []
    private var arches: [(entity: Entity, along: Float)] = []
    private var archBeacons: [ModelEntity] = []
    private var usesModelArches = false
    private var lastBeaconLevel: Int = -1

    private let streakSpan: Float = 160
    private let postSpacing: Float = 8
    private let postSpan: Float = 864
    private let archSpacing: Float = 50
    private let archSpan: Float = 900
    /// How far behind the car pieces wrap, so nothing pops in next to it.
    private let behind: Float = 12

    init() {
        var rng = SystemRandomNumberGenerator()
        var streakMaterial = UnlitMaterial(color: .init(red: 1.0, green: 0.9, blue: 0.72, alpha: 1))
        streakMaterial.blending = .transparent(opacity: 0.55)
        let streakMesh = MeshResource.generateBox(width: 0.035, height: 0.035, depth: 1)
        for index in 0..<80 {
            let streak = ModelEntity(mesh: streakMesh, materials: [streakMaterial])
            let side: Float = index.isMultiple(of: 2) ? -1 : 1
            let overhead = index % 5 == 0
            let x = overhead ? Float.random(in: -6...6, using: &rng) : side * Float.random(in: 5.8...15, using: &rng)
            let y = overhead ? Float.random(in: 5...9, using: &rng) : Float.random(in: 0.4...7, using: &rng)
            streak.position = [x, y, 0]
            streak.isEnabled = false
            root.addChild(streak)
            streaks.append((streak, Float.random(in: 0..<streakSpan, using: &rng)))
        }

        let postMaterial = UnlitMaterial(color: .init(red: 1.0, green: 0.62, blue: 0.3, alpha: 1))
        let postMesh = MeshResource.generateBox(width: 0.12, height: 1.3, depth: 0.12)
        for row in 0..<Int(postSpan / postSpacing) {
            for side: Float in [-1, 1] {
                let post = ModelEntity(mesh: postMesh, materials: [postMaterial])
                post.position = [side * 5.9, 0.65, 0]
                root.addChild(post)
                posts.append((post, Float(row) * postSpacing))
            }
        }

        let archMaterial = UnlitMaterial(color: .init(red: 0.95, green: 0.25, blue: 0.85, alpha: 1))
        let pillar = MeshResource.generateBox(width: 0.3, height: 7, depth: 0.3)
        let beam = MeshResource.generateBox(width: 12.6, height: 0.3, depth: 0.3)
        for index in 0..<Int(archSpan / archSpacing) {
            let arch = Entity()
            for side: Float in [-1, 1] {
                let column = ModelEntity(mesh: pillar, materials: [archMaterial])
                column.position = [side * 6.3, 3.5, 0]
                arch.addChild(column)
            }
            let top = ModelEntity(mesh: beam, materials: [archMaterial])
            top.position = [0, 7, 0]
            arch.addChild(top)
            root.addChild(arch)
            arches.append((arch, Float(index) * archSpacing))
        }
    }

    /// Swaps the magenta placeholder arches for the sunset suspension arch model, spaced every 90 m,
    /// and attaches glowing beacons that illuminate during Dusk, Night, and Dawn.
    func useArchModel(_ template: Entity) {
        guard !usesModelArches else { return }
        for (entity, _) in arches { entity.removeFromParent() }
        arches.removeAll()
        archBeacons.removeAll()
        let spacing: Float = 90
        let count = Int(archSpan / spacing)
        let beaconMesh = MeshResource.generateBox(width: 0.24, height: 1.6, depth: 0.24, cornerRadius: 0.06)
        let crownMesh = MeshResource.generateBox(width: 2.2, height: 0.16, depth: 0.22, cornerRadius: 0.04)
        for index in 0..<count {
            let arch = template.clone(recursive: true)
            for side: Float in [-1, 1] {
                let beacon = ModelEntity(mesh: beaconMesh, materials: [UnlitMaterial(color: .init(red: 1.0, green: 0.68, blue: 0.22, alpha: 1))])
                beacon.position = [side * 5.8, 3.8, 0]
                beacon.isEnabled = false
                arch.addChild(beacon)
                archBeacons.append(beacon)
            }
            let crown = ModelEntity(mesh: crownMesh, materials: [UnlitMaterial(color: .init(red: 0.20, green: 0.92, blue: 1.0, alpha: 1))])
            crown.position = [0, 7.2, 0]
            crown.isEnabled = false
            arch.addChild(crown)
            archBeacons.append(crown)

            root.addChild(arch)
            arches.append((arch, Float(index) * spacing))
        }
        usesModelArches = true
        lastBeaconLevel = -1
    }

    func setNightAccent(_ intensity: Float) {
        let level = Int((min(1, max(0, intensity)) * 20).rounded())
        guard level != lastBeaconLevel else { return }
        lastBeaconLevel = level
        let active = intensity > 0.08
        for (index, beacon) in archBeacons.enumerated() {
            beacon.isEnabled = active
            guard active else { continue }
            let isCrown = index % 3 == 2
            var mat = UnlitMaterial(color: isCrown
                ? .init(red: 0.20, green: 0.92, blue: 1.0, alpha: 1)
                : .init(red: 1.0, green: 0.68, blue: 0.22, alpha: 1))
            mat.blending = .transparent(opacity: .init(floatLiteral: min(0.95, intensity * 0.95)))
            beacon.model?.materials = [mat]
        }
    }

    func attach(to parent: Entity) {
        parent.addChild(root)
    }

    /// `speed` is the current speed in m/s; `speedFraction` is 0 at start speed and 1 at top boosted speed.
    /// boostBlend is 0 at normal speed and 1 at full boost, ramping between them.
    func update(distance: Float, speed: Float, speedFraction: Float, boostBlend: Float) {
        for (entity, along) in posts {
            entity.position.z = wrapped(along, distance: distance, span: postSpan)
        }
        for (entity, along) in arches {
            entity.position.z = wrapped(along, distance: distance, span: archSpan, behind: usesModelArches ? 24 : behind)
        }

        let base = max(0, (speedFraction - 0.15) / 0.85)
        let visible = min(streaks.count, Int(Float(streaks.count) * 0.6 * base) + Int(Float(streaks.count / 2) * boostBlend))
        let length = max(1, speed.squareRoot() * (0.55 + 0.25 * boostBlend))
        for (index, item) in streaks.enumerated() {
            let shown = index < visible
            item.entity.isEnabled = shown
            guard shown else { continue }
            item.entity.position.z = wrapped(item.along, distance: distance, span: streakSpan)
            item.entity.scale = [1, 1, length]
        }
    }

    private func wrapped(_ along: Float, distance: Float, span: Float, behind: Float? = nil) -> Float {
        var ahead = (along - distance).truncatingRemainder(dividingBy: span)
        if ahead < 0 { ahead += span }
        return (behind ?? self.behind) - ahead
    }
}


/// Finds the Glow_ThrusterCore material on the rear thruster and swaps in a brighter one during boost.
@MainActor
enum ThrusterGlow {
    @MainActor
    final class Slot {
        let entity: Entity
        let index: Int
        let original: any Material
        let boosted: any Material
        private var isBoosted = false

        init(entity: Entity, index: Int, original: any Material) {
            self.entity = entity
            self.index = index
            self.original = original
            boosted = UnlitMaterial(color: .init(red: 0.75, green: 1, blue: 1, alpha: 1))
        }

        func set(boosted on: Bool) {
            guard on != isBoosted, var model = entity.components[ModelComponent.self], model.materials.indices.contains(index) else { return }
            model.materials[index] = on ? boosted : original
            entity.components.set(model)
            isBoosted = on
        }
    }

    static func slots(in thruster: Entity) -> [Slot] {
        var found: [Slot] = []
        var stack: [Entity] = [thruster]
        while let entity = stack.popLast() {
            // The cold-gas plumes carry Jet_ColdGas* materials, not the nozzle glow.
            guard !entity.name.hasPrefix("thruster_plume") else { continue }
            stack.append(contentsOf: entity.children)
            guard let model = entity.components[ModelComponent.self], !model.materials.isEmpty else { continue }
            var indices = Set<Int>()
            for meshModel in model.mesh.contents.models {
                for part in meshModel.parts where part.id.localizedCaseInsensitiveContains("Glow") {
                    indices.insert(part.materialIndex)
                }
            }
            let byName = !indices.isEmpty
            // The thruster meshes list Nozzle_Titanium, Nozzle_DarkInner, Glow_ThrusterCore; fall back to the last slot.
            if indices.isEmpty { indices = [model.materials.count - 1] }
            print("[ThrustRun] thruster glow on \(entity.name): material slots \(indices.sorted()) of \(model.materials.count), matched by \(byName ? "part name" : "position")")
            for index in indices where model.materials.indices.contains(index) {
                found.append(Slot(entity: entity, index: index, original: model.materials[index]))
            }
        }
        return found
    }
}
