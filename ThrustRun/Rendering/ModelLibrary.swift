import CoreGraphics
import Foundation
import ImageIO
import RealityKit

/// The .usdz models from the 3D artist, in ThrustRun/Resources/Models.
enum ModelAsset: String, CaseIterable, Sendable {
    case roadster
    case trackStraight = "track_straight"
    case lowBarrier = "low_barrier"
    case wall
    case ring
    // Hazy Sunset Skyway & Coastal Cliffs biome.
    case trackSunsetStraight = "track_sunset_straight"
    case archSunset = "arch_sunset"
    case cliffSunsetA = "cliff_sunset_a"
    case cliffSunsetB = "cliff_sunset_b"
    case seastackSunsetA = "seastack_sunset_a"

    /// Loads the model, or nil if it's missing or unreadable so the caller can fall back to shapes.
    @MainActor
    func load() async -> Entity? {
        guard let url = Bundle.main.url(forResource: rawValue, withExtension: "usdz") else {
            print("[ThrustRun] model \(rawValue).usdz not in bundle")
            return nil
        }
        do {
            return try await Entity(contentsOf: url)
        } catch {
            print("[ThrustRun] model \(rawValue) failed to load: \(error)")
            return nil
        }
    }
}

/// Loads every model once, then hands out clones.
@MainActor
final class ModelLibrary {
    private(set) var templates: [ModelAsset: Entity] = [:]
    private(set) var failures: [ModelAsset] = []
    /// Sunset environment map for image-based lighting, or nil if the EXR is missing or unreadable.
    private(set) var sunsetEnvironment: EnvironmentResource?

    func loadAll() async {
        for asset in ModelAsset.allCases {
            if let entity = await asset.load() {
                templates[asset] = entity
            } else {
                failures.append(asset)
            }
        }
        sunsetEnvironment = await Self.loadSunsetEnvironment()
    }

    func clone(_ asset: ModelAsset) -> Entity? {
        templates[asset]?.clone(recursive: true)
    }

    /// Reads sunset_ibl.exr (2048x1024 equirectangular, half float) and builds an environment from it.
    static func loadSunsetEnvironment() async -> EnvironmentResource? {
        guard let url = Bundle.main.url(forResource: "sunset_ibl", withExtension: "exr") else {
            print("[ThrustRun] ibl sunset_ibl.exr not in bundle")
            return nil
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            print("[ThrustRun] ibl sunset_ibl.exr could not be decoded")
            return nil
        }
        do {
            let environment = try await EnvironmentResource(equirectangular: image, withName: "sunset_ibl")
            print("[ThrustRun] ibl sunset_ibl: OK \(image.width)x\(image.height) bpc=\(image.bitsPerComponent) float=\(image.bitmapInfo.contains(.floatComponents))")
            return environment
        } catch {
            print("[ThrustRun] ibl sunset_ibl failed: \(error)")
            return nil
        }
    }

    /// Debug check (-checkAssets): prints each model's size, pivot, and key nodes.
    static func runCheck() async {
        let library = ModelLibrary()
        await library.loadAll()
        for asset in ModelAsset.allCases {
            guard let entity = library.templates[asset] else {
                print("[ThrustRun] assets \(asset.rawValue): FAILED")
                continue
            }
            let b = entity.visualBounds(relativeTo: nil)
            let size = b.extents
            var nodes: [String] = []
            for name in ["wheel_fl", "wheel_fr", "wheel_rl", "wheel_rr", "thruster_left", "thruster_right", "thruster_rear"] {
                if let node = entity.findEntity(named: name) {
                    let axis = node.convert(direction: [0, 1, 0], to: nil)
                    let spin = node.convert(direction: [1, 0, 0], to: nil)
                    nodes.append("\(name)(+Y=\(fmt(axis)) +X=\(fmt(spin)))")
                }
            }
            var missing: [String] = []
            if asset == .roadster {
                for index in 1...4 {
                    for name in ["thruster_rear_\(index)", "thruster_plume_\(index)"] {
                        if let node = entity.findEntity(named: name) {
                            let axis = node.convert(direction: [0, 1, 0], to: nil)
                            let origin = node.convert(position: .zero, to: nil)
                            nodes.append("\(name)(at=\(fmt(origin)) +Y=\(fmt(axis)) enabled=\(node.isEnabled))")
                        } else {
                            missing.append(name)
                        }
                    }
                }
            }
            let status = missing.isEmpty ? "OK" : "MISSING \(missing.joined(separator: ","))"
            print("[ThrustRun] assets \(asset.rawValue): \(status) size=\(fmt(size)) min=\(fmt(b.min)) max=\(fmt(b.max)) \(nodes.joined(separator: " "))")
        }
        print("[ThrustRun] assets loaded \(library.templates.count)/\(ModelAsset.allCases.count)")
        print("[ThrustRun] assets sunset ibl: \(library.sunsetEnvironment == nil ? "FAILED" : "OK")")
        fflush(stdout)
    }

    private static func fmt(_ v: SIMD3<Float>) -> String {
        String(format: "(%.2f, %.2f, %.2f)", v.x, v.y, v.z)
    }
}
