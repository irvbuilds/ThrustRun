import CoreGraphics
import Foundation
import RealityKit
import ThrustRunCore
import UIKit

/// Hazy Sunset Skyway & Coastal Cliffs with dynamic 6-phase Time-of-Day transitions
/// (Sunset -> Dusk -> Night -> Dawn -> Sunrise -> Day), procedural stars & track guide strips at night,
/// image-based lighting, and pooled cliff and sea-stack scenery beside the track.
@MainActor
final class SunsetScenery {
    /// Unit vector pointing toward the default sunset sun.
    static let sunDirection = SIMD3<Float>(-0.1905, 0.0558, -0.9801)

    private let root = Entity()
    private var rocks: [Rock] = []
    private var skyDomeEntity: ModelEntity?
    private var seaEntity: ModelEntity?
    private var haloEntity: ModelEntity?
    private var sunEntity: ModelEntity?
    private var sunLight: DirectionalLight?
    private var fillLight: DirectionalLight?
    private var skyFillLight: DirectionalLight?
    private var iblEntity: Entity?
    private var environmentResource: EnvironmentResource?
    private var guideStrips: [ModelEntity] = []
    private var lastSkyKey: SkyCacheKey?

    private struct SkyCacheKey: Equatable {
        let from: TimeOfDayPhase
        let to: TimeOfDayPhase
        let step: Int
    }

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

    /// 18 deterministic pieces, alternating sides, spread over the 1,080 m span.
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

    private static func rotatedXRange(_ bounds: BoundingBox, yaw: Float, scale: Float) -> (Float, Float) {
        let c = cos(yaw), s = sin(yaw)
        var lo = Float.greatestFiniteMagnitude, hi = -Float.greatestFiniteMagnitude
        for x in [bounds.min.x, bounds.max.x] {
            for z in [bounds.min.z, bounds.max.z] {
                let rx = (c * x + s * z) * scale
                lo = min(lo, rx)
                hi = max(hi, rx)
            }
        }
        return (lo, hi)
    }

    // MARK: - Build

    /// Adds the sky, sea, sun/moon, lights, and night-time track edge guide strips.
    func buildBackdrop(in parent: Entity) {
        root.name = "sunset_backdrop"
        parent.addChild(root)

        let initial = TimeOfDayPalette.palette(for: .sunset)

        if let sky = Self.skyDome(palette: initial) {
            skyDomeEntity = sky
            root.addChild(sky)
        }

        let sea = ModelEntity(mesh: .generatePlane(width: 3000, depth: 3000), materials: [UnlitMaterial(color: Self.uiColor(initial.sea))])
        sea.position = [0, -33, -600]
        seaEntity = sea
        root.addChild(sea)

        var haloMaterial = UnlitMaterial(color: Self.uiColor(initial.haloColor))
        haloMaterial.blending = .transparent(opacity: .init(floatLiteral: initial.haloOpacity))
        let halo = ModelEntity(mesh: .generateSphere(radius: 46), materials: [haloMaterial])
        halo.position = initial.celestialDirection * 820
        haloEntity = halo
        root.addChild(halo)

        let sun = ModelEntity(mesh: .generateSphere(radius: 15), materials: [UnlitMaterial(color: Self.uiColor(initial.celestialColor))])
        sun.position = initial.celestialDirection * 810
        sunEntity = sun
        root.addChild(sun)

        let key = DirectionalLight()
        key.light.intensity = initial.sunLightIntensity
        key.light.color = Self.uiColor(initial.sunLightColor)
        key.look(at: .zero, from: initial.celestialDirection * 100, relativeTo: nil)
        sunLight = key
        root.addChild(key)

        let fill = DirectionalLight()
        fill.light.intensity = initial.fillLightIntensity
        fill.light.color = Self.uiColor(initial.fillLightColor)
        fill.look(at: .zero, from: [2, 5, 9], relativeTo: nil)
        fillLight = fill
        root.addChild(fill)

        let skyFill = DirectionalLight()
        skyFill.light.intensity = initial.skyFillIntensity
        skyFill.light.color = Self.uiColor(initial.skyFillColor)
        skyFill.look(at: .zero, from: [-6, 9, 2], relativeTo: nil)
        skyFillLight = skyFill
        root.addChild(skyFill)

        // Glowing cyan/amber track edge guide strips that illuminate during Dusk, Night, and Dawn.
        let stripMesh = MeshResource.generateBox(width: 0.14, height: 0.05, depth: 920)
        for side: Float in [-1, 1] {
            let strip = ModelEntity(mesh: stripMesh, materials: [UnlitMaterial(color: .cyan)])
            strip.position = [side * 4.85, 0.05, -430]
            strip.isEnabled = false
            root.addChild(strip)
            guideStrips.append(strip)
        }
        // Subtle inner lane divider accents for night readability.
        let dividerMesh = MeshResource.generateBox(width: 0.07, height: 0.03, depth: 920)
        for x: Float in [-1.5, 1.5] {
            let divider = ModelEntity(mesh: dividerMesh, materials: [UnlitMaterial(color: .init(red: 1.0, green: 0.72, blue: 0.25, alpha: 1))])
            divider.position = [x, 0.03, -430]
            divider.isEnabled = false
            root.addChild(divider)
            guideStrips.append(divider)
        }

        lastSkyKey = SkyCacheKey(from: .sunset, to: .dusk, step: 0)
    }

    /// Smoothly updates sky, sea, celestial disc, lighting, IBL, and night accents for the current distance.
    @discardableResult
    func updateTimeOfDay(_ sample: TimeOfDaySample) -> TimeOfDayPalette {
        let palette = TimeOfDayPalette.blended(for: sample)
        let step = Int((sample.blend * 40).rounded())
        let key = SkyCacheKey(from: sample.from, to: sample.to, step: step)

        if key != lastSkyKey {
            lastSkyKey = key
            applyVisuals(palette)
        }
        return palette
    }

    private func applyVisuals(_ palette: TimeOfDayPalette) {
        if let sky = skyDomeEntity,
           let image = Self.gradientImage(palette: palette),
           let texture = try? TextureResource(image: image, withName: "tod_sky", options: .init(semantic: .color)) {
            var material = UnlitMaterial(texture: texture)
            material.faceCulling = .front
            sky.model?.materials = [material]
        }

        if let sea = seaEntity {
            sea.model?.materials = [UnlitMaterial(color: Self.uiColor(palette.sea))]
        }

        if let halo = haloEntity {
            halo.position = palette.celestialDirection * 820
            var haloMat = UnlitMaterial(color: Self.uiColor(palette.haloColor))
            haloMat.blending = .transparent(opacity: .init(floatLiteral: palette.haloOpacity))
            halo.model?.materials = [haloMat]
        }

        if let sun = sunEntity {
            sun.position = palette.celestialDirection * 810
            sun.model?.materials = [UnlitMaterial(color: Self.uiColor(palette.celestialColor))]
        }

        if let key = sunLight {
            key.light.intensity = palette.sunLightIntensity
            key.light.color = Self.uiColor(palette.sunLightColor)
            key.look(at: .zero, from: palette.celestialDirection * 100, relativeTo: nil)
        }

        if let fill = fillLight {
            fill.light.intensity = palette.fillLightIntensity
            fill.light.color = Self.uiColor(palette.fillLightColor)
        }

        if let skyFill = skyFillLight {
            skyFill.light.intensity = palette.skyFillIntensity
            skyFill.light.color = Self.uiColor(palette.skyFillColor)
        }

        if let ibl = iblEntity, let env = environmentResource {
            ibl.components.set(ImageBasedLightComponent(source: .single(env), intensityExponent: palette.iblIntensityExponent))
        }

        let accent = palette.nightAccent
        let showStrips = accent > 0.08
        for (index, strip) in guideStrips.enumerated() {
            strip.isEnabled = showStrips
            guard showStrips else { continue }
            let isOuter = index < 2
            var mat = UnlitMaterial(color: isOuter
                ? UIColor(red: 0.15, green: 0.90, blue: 1.0, alpha: 1)
                : UIColor(red: 1.0, green: 0.70, blue: 0.22, alpha: 1))
            let opacity = isOuter ? min(0.9, accent * 0.85) : min(0.45, accent * 0.40)
            mat.blending = .transparent(opacity: .init(floatLiteral: opacity))
            strip.model?.materials = [mat]
        }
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
        environmentResource = environment
        let light = Entity()
        light.name = "sunset_ibl"
        light.components.set(ImageBasedLightComponent(source: .single(environment), intensityExponent: intensityExponent))
        iblEntity = light
        root.addChild(light)
        Self.addReceivers(under: sceneRoot, light: light)
    }

    /// Models load after the backdrop, so call again once they are swapped in.
    func refreshReceivers(sceneRoot: Entity) {
        guard let light = iblEntity ?? root.findEntity(named: "sunset_ibl") else { return }
        Self.addReceivers(under: sceneRoot, light: light)
    }

    func attachReceiver(to entity: Entity) {
        guard let light = iblEntity ?? root.findEntity(named: "sunset_ibl") else { return }
        Self.addReceivers(under: entity, light: light)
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

    private static func skyDome(palette: TimeOfDayPalette) -> ModelEntity? {
        guard let image = gradientImage(palette: palette),
              let texture = try? TextureResource(image: image, withName: "sunset_sky", options: .init(semantic: .color)) else {
            print("[ThrustRun] sunset sky texture failed")
            return nil
        }
        var material = UnlitMaterial(texture: texture)
        material.faceCulling = .front
        return ModelEntity(mesh: cylinder(radius: domeRadius, height: domeHeight, segments: 64), materials: [material])
    }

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

    private static func gradientImage(palette: TimeOfDayPalette) -> CGImage? {
        let hasStars = palette.nightAccent > 0.25
        let width = hasStars ? 256 : 4
        let height = 512
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        for row in 0..<height {
            let v = 1 - Float(row) / Float(height - 1)
            let y = domeBottom + v * domeHeight
            let elevation = atan2(y, domeRadius) * 180 / .pi
            let color = palette.skyColor(elevation: elevation)
            context.setFillColor(CGColor(srgbRed: CGFloat(color.x), green: CGFloat(color.y), blue: CGFloat(color.z), alpha: 1))
            context.fill(CGRect(x: 0, y: row, width: width, height: 1))
        }
        if hasStars {
            let starStrength = CGFloat(min(1, (palette.nightAccent - 0.25) / 0.75))
            // Deterministic crisp starfield in the upper dome.
            var seed: UInt64 = 0x57A8_2026_1337
            for _ in 0..<180 {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let sx = Int((seed >> 16) % UInt64(width))
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let sy = Int((seed >> 16) % 210) // upper sky region
                let brightness = 0.55 + 0.45 * CGFloat((seed >> 40) & 0xFF) / 255.0
                let size: CGFloat = ((seed >> 32) & 0x7) == 0 ? 2 : 1
                context.setFillColor(CGColor(srgbRed: 0.92 * brightness, green: 0.96 * brightness, blue: 1.0 * brightness, alpha: starStrength * brightness))
                context.fill(CGRect(x: CGFloat(sx), y: CGFloat(sy), width: size, height: size))
            }
        }
        return context.makeImage()
    }

    static func uiColor(_ c: SIMD3<Float>) -> UIColor {
        UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
    }
}
