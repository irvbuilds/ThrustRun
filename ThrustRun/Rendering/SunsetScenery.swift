import CoreGraphics
import Foundation
import RealityKit
import UIKit

/// Hazy Sunset Skyway & Coastal Cliffs: sunset sky, the sea below the viaduct,
/// image-based sunset lighting, and pooled cliff and sea-stack scenery beside the track.
@MainActor
final class SunsetScenery {
    /// Unit vector pointing toward the sun (Mesh: 3.2 degrees up, 11 degrees left of -Z).
    static let sunDirection = SIMD3<Float>(-0.1905, 0.0558, -0.9801)

    /// Display colors sampled from Mesh's hero preview.
    static let horizonColor = SIMD3<Float>(0.98, 0.62, 0.36)      // glowing amber horizon
    static let hazeColor = SIMD3<Float>(0.93, 0.58, 0.45)         // coral haze above the horizon
    static let midSkyColor = SIMD3<Float>(0.80, 0.55, 0.58)       // dusty rose mid sky
    static let zenithColor = SIMD3<Float>(0.62, 0.48, 0.62)       // dusk mauve zenith
    static let seaColor = SIMD3<Float>(0.40, 0.26, 0.30)

    private let root = Entity()
    private var rocks: [Rock] = []
    /// Scenery reaches about 1,010 m ahead, past the 800 m spawn distance and short of the 900 m sky dome.
    private let rockSpan: Float = 1080
    /// Rocks wrap this far behind the car, so a long cliff never vanishes while still beside it.
    private let behind: Float = 70
    /// Scenery never comes closer to the centerline than this, so it can't touch the viaduct or arches.
    static let clearance: Float = 18

    private struct Rock {
        let entity: Entity
        let along: Float
    }

    /// One scenery piece: which model, which side (-1 left, +1 right), gap past the clearance line, yaw, scale.
    struct Placement: Sendable {
        let asset: ModelAsset
        let side: Float
        let gap: Float
        let yaw: Float
        let scale: Float
        let along: Float
    }

    /// 18 deterministic pieces, alternating sides, spread over the 1,080 m span (about one every 60 m, as before).
    static let layout: [Placement] = {
        let kinds: [ModelAsset] = [.cliffSunsetA, .seastackSunsetA, .cliffSunsetB, .cliffSunsetA, .cliffSunsetB, .seastackSunsetA]
        var result: [Placement] = []
        for index in 0..<18 {
            let side: Float = index.isMultiple(of: 2) ? -1 : 1
            let kind = kinds[(index / 2 + (side > 0 ? 2 : 0)) % kinds.count]
            let yaw = Float((index * 47) % 360) * .pi / 180
            let scale: Float = 0.85 + Float((index * 7) % 5) * 0.06
            let gap = Float((index * 13) % 4) * 8
            result.append(Placement(asset: kind, side: side, gap: gap, yaw: yaw, scale: scale, along: Float(index) * 60 + Float((index * 29) % 25)))
        }
        return result
    }()

    /// Pivot x that puts the side of the rotated box facing the road at clearance + gap.
    static func pivotX(of placement: Placement, bounds: BoundingBox) -> Float {
        let (minX, maxX) = rotatedXRange(bounds, yaw: placement.yaw, scale: placement.scale)
        return placement.side < 0 ? -(clearance + placement.gap) - maxX : (clearance + placement.gap) - minX
    }

    /// Distance from the centerline to a placed piece's innermost point (always >= clearance).
    static func innerEdge(of placement: Placement, bounds: BoundingBox) -> Float {
        let (minX, maxX) = rotatedXRange(bounds, yaw: placement.yaw, scale: placement.scale)
        let pivot = pivotX(of: placement, bounds: bounds)
        return placement.side < 0 ? -(pivot + maxX) : pivot + minX
    }

    /// X range of a bounding box after scaling and turning around Y.
    private static func rotatedXRange(_ bounds: BoundingBox, yaw: Float, scale: Float) -> (Float, Float) {
        let c = cos(yaw), s = sin(yaw)
        var lo = Float.greatestFiniteMagnitude, hi = -Float.greatestFiniteMagnitude
        for x in [bounds.min.x, bounds.max.x] {
            for z in [bounds.min.z, bounds.max.z] {
                // Rotation around +Y by yaw: x' = cos * x + sin * z.
                let rx = (c * x + s * z) * scale
                lo = min(lo, rx)
                hi = max(hi, rx)
            }
        }
        return (lo, hi)
    }

    // MARK: - Build

    /// Adds the sky, sea, sun, and lights.
    func buildBackdrop(in parent: Entity) {
        root.name = "sunset_backdrop"
        parent.addChild(root)

        if let sky = Self.skyDome() { root.addChild(sky) }

        let sea = ModelEntity(mesh: .generatePlane(width: 3000, depth: 3000), materials: [UnlitMaterial(color: Self.uiColor(Self.seaColor))])
        sea.position = [0, -33, -600]
        root.addChild(sea)

        // Soft sun disc low on the horizon, just left of the road's vanishing point.
        var haloMaterial = UnlitMaterial(color: Self.uiColor(SIMD3<Float>(1.0, 0.74, 0.48)))
        haloMaterial.blending = .transparent(opacity: 0.30)
        let halo = ModelEntity(mesh: .generateSphere(radius: 46), materials: [haloMaterial])
        halo.position = Self.sunDirection * 820
        root.addChild(halo)
        let sun = ModelEntity(mesh: .generateSphere(radius: 15), materials: [UnlitMaterial(color: Self.uiColor(SIMD3<Float>(1.0, 0.93, 0.78)))])
        sun.position = Self.sunDirection * 810
        root.addChild(sun)
        print("[ThrustRun] sunset sky: dome radius \(Self.domeRadius), sun at \(Self.sunDirection * 810), horizon \(Self.skyColor(elevation: 0)), zenith \(Self.skyColor(elevation: 60))")

        // Low sun ahead of the car, warm.
        let sunLight = DirectionalLight()
        sunLight.light.intensity = 4200
        sunLight.light.color = .init(red: 1.0, green: 0.82, blue: 0.64, alpha: 1)
        sunLight.look(at: .zero, from: Self.sunDirection * 100, relativeTo: nil)
        root.addChild(sunLight)

        // Fill from behind the camera so the roadster's rear stays readable against the bright horizon.
        let fill = DirectionalLight()
        fill.light.intensity = 2600
        fill.light.color = .init(red: 0.95, green: 0.86, blue: 0.86, alpha: 1)
        fill.look(at: .zero, from: [2, 5, 9], relativeTo: nil)
        root.addChild(fill)

        let skyFill = DirectionalLight()
        skyFill.light.intensity = 900
        skyFill.light.color = .init(red: 0.86, green: 0.80, blue: 0.92, alpha: 1)
        skyFill.look(at: .zero, from: [-6, 9, 2], relativeTo: nil)
        root.addChild(skyFill)
    }

    /// Places the cliff and sea-stack models beside the track. Missing models are skipped.
    func buildRocks(library: ModelLibrary) {
        var placed = 0
        var closest = Float.greatestFiniteMagnitude
        for placement in Self.layout {
            guard let model = library.clone(placement.asset) else { continue }
            let bounds = model.visualBounds(relativeTo: nil)
            let holder = Entity()
            holder.addChild(model)
            holder.scale = SIMD3<Float>(repeating: placement.scale)
            holder.orientation = simd_quatf(angle: placement.yaw, axis: [0, 1, 0])
            holder.position = [Self.pivotX(of: placement, bounds: bounds), 0, 0]
            root.addChild(holder)
            rocks.append(Rock(entity: holder, along: placement.along))
            closest = min(closest, Self.innerEdge(of: placement, bounds: bounds))
            placed += 1
        }
        print(String(format: "[ThrustRun] sunset scenery: %d rocks placed, closest inner edge %.1f m from centerline", placed, closest))
        fflush(stdout)
    }

    /// Applies the sunset environment map as image-based light to everything under the scene root.
    func applyImageBasedLight(_ environment: EnvironmentResource, to sceneRoot: Entity, intensityExponent: Float) {
        let light = Entity()
        light.name = "sunset_ibl"
        light.components.set(ImageBasedLightComponent(source: .single(environment), intensityExponent: intensityExponent))
        root.addChild(light)
        Self.addReceivers(under: sceneRoot, light: light)
    }

    /// Models load after the backdrop, so call again once they are swapped in.
    func refreshReceivers(sceneRoot: Entity) {
        guard let light = root.findEntity(named: "sunset_ibl") else { return }
        Self.addReceivers(under: sceneRoot, light: light)
    }

    private static func addReceivers(under entity: Entity, light: Entity) {
        if entity.components.has(ModelComponent.self) {
            entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: light))
        }
        for child in entity.children { addReceivers(under: child, light: light) }
    }

    func scroll(distance: Float) {
        for rock in rocks {
            var ahead = (rock.along - distance).truncatingRemainder(dividingBy: rockSpan)
            if ahead < 0 { ahead += rockSpan }
            rock.entity.position.z = behind - ahead
        }
    }

    // MARK: - Sky

    /// Inward-facing cylinder around the scene with a vertical sunset gradient.
    private static func skyDome() -> ModelEntity? {
        guard let image = gradientImage(),
              let texture = try? TextureResource(image: image, withName: "sunset_sky", options: .init(semantic: .color)) else {
            print("[ThrustRun] sunset sky texture failed")
            return nil
        }
        var material = UnlitMaterial(texture: texture)
        material.faceCulling = .front
        return ModelEntity(mesh: cylinder(radius: domeRadius, height: domeHeight, segments: 64), materials: [material])
    }

    /// Dome spans y = -350...1050. v = 0 at the bottom, v = 1 at the top.
    private static let domeBottom: Float = -350
    private static let domeHeight: Float = 1400
    private static let domeRadius: Float = 900

    private static func cylinder(radius: Float, height: Float, segments: Int) -> MeshResource {
        var positions: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        for i in 0...segments {
            let u = Float(i) / Float(segments)
            let angle = u * 2 * .pi
            let x = sin(angle) * radius, z = cos(angle) * radius
            positions.append([x, domeBottom, z])
            uvs.append([u, 1])
            positions.append([x, domeBottom + height, z])
            uvs.append([u, 0])
        }
        for i in 0..<UInt32(segments) {
            let a = i * 2, b = a + 1, c = a + 2, d = a + 3
            indices += [a, c, b, b, c, d]
        }
        var descriptor = MeshDescriptor(name: "sunset_sky")
        descriptor.positions = MeshBuffer(positions)
        descriptor.textureCoordinates = MeshBuffer(uvs)
        descriptor.primitives = .triangles(indices)
        return (try? MeshResource.generate(from: [descriptor])) ?? .generateSphere(radius: radius)
    }

    private static func gradientImage() -> CGImage? {
        let width = 4, height = 512
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        for row in 0..<height {
            // Image rows run top to bottom, and RealityKit's v = 0 is the top of the image,
            // which is the top of the dome.
            let v = 1 - Float(row) / Float(height - 1)
            let y = domeBottom + v * domeHeight
            let elevation = atan2(y, domeRadius) * 180 / .pi
            let color = skyColor(elevation: elevation)
            context.setFillColor(CGColor(srgbRed: CGFloat(color.x), green: CGFloat(color.y), blue: CGFloat(color.z), alpha: 1))
            context.fill(CGRect(x: 0, y: row, width: width, height: 1))
        }
        return context.makeImage()
    }

    static func skyColor(elevation: Float) -> SIMD3<Float> {
        let stops: [(Float, SIMD3<Float>)] = [
            (-25, seaColor),
            (-3, horizonColor),
            (3, horizonColor),
            (10, hazeColor),
            (24, midSkyColor),
            (50, zenithColor),
        ]
        if elevation <= stops[0].0 { return stops[0].1 }
        for index in 1..<stops.count where elevation <= stops[index].0 {
            let (e0, c0) = stops[index - 1]
            let (e1, c1) = stops[index]
            let t = (elevation - e0) / (e1 - e0)
            let s = t * t * (3 - 2 * t)
            return c0 + (c1 - c0) * s
        }
        return stops[stops.count - 1].1
    }

    static func uiColor(_ c: SIMD3<Float>) -> UIColor {
        UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
    }
}
