import Foundation
import simd
import ThrustRunCore

/// Visual palette for one time-of-day phase (sky stops, sea, celestial disc, lights, IBL, and night accents).
struct TimeOfDayPalette: Sendable {
    let horizon: SIMD3<Float>
    let haze: SIMD3<Float>
    let midSky: SIMD3<Float>
    let zenith: SIMD3<Float>
    let sea: SIMD3<Float>

    let celestialDirection: SIMD3<Float>
    let celestialColor: SIMD3<Float>
    let haloColor: SIMD3<Float>
    let haloOpacity: Float

    let sunLightColor: SIMD3<Float>
    let sunLightIntensity: Float
    let fillLightColor: SIMD3<Float>
    let fillLightIntensity: Float
    let skyFillColor: SIMD3<Float>
    let skyFillIntensity: Float
    let iblIntensityExponent: Float

    /// 0 in daylight/sunset/sunrise, ~0.5 at dusk/dawn, 1.0 at night (drives headlights, track strips, arch beacons, stars).
    let nightAccent: Float

    static func palette(for phase: TimeOfDayPhase) -> TimeOfDayPalette {
        switch phase {
        case .sunset:
            return TimeOfDayPalette(
                horizon: SIMD3<Float>(0.98, 0.62, 0.36),
                haze: SIMD3<Float>(0.93, 0.58, 0.45),
                midSky: SIMD3<Float>(0.80, 0.55, 0.58),
                zenith: SIMD3<Float>(0.62, 0.48, 0.62),
                sea: SIMD3<Float>(0.40, 0.26, 0.30),
                celestialDirection: simd_normalize(SIMD3<Float>(-0.1905, 0.0558, -0.9801)),
                celestialColor: SIMD3<Float>(1.00, 0.93, 0.78),
                haloColor: SIMD3<Float>(1.00, 0.74, 0.48),
                haloOpacity: 0.30,
                sunLightColor: SIMD3<Float>(1.00, 0.82, 0.64),
                sunLightIntensity: 4200,
                fillLightColor: SIMD3<Float>(0.95, 0.86, 0.86),
                fillLightIntensity: 2600,
                skyFillColor: SIMD3<Float>(0.86, 0.80, 0.92),
                skyFillIntensity: 900,
                iblIntensityExponent: 0.0,
                nightAccent: 0.0
            )
        case .dusk:
            return TimeOfDayPalette(
                horizon: SIMD3<Float>(0.78, 0.31, 0.38),
                haze: SIMD3<Float>(0.48, 0.22, 0.44),
                midSky: SIMD3<Float>(0.22, 0.14, 0.36),
                zenith: SIMD3<Float>(0.09, 0.09, 0.22),
                sea: SIMD3<Float>(0.14, 0.10, 0.20),
                celestialDirection: simd_normalize(SIMD3<Float>(-0.27, 0.025, -0.96)),
                celestialColor: SIMD3<Float>(1.00, 0.60, 0.42),
                haloColor: SIMD3<Float>(0.90, 0.36, 0.44),
                haloOpacity: 0.24,
                sunLightColor: SIMD3<Float>(0.95, 0.56, 0.54),
                sunLightIntensity: 1950,
                fillLightColor: SIMD3<Float>(0.76, 0.72, 0.94),
                fillLightIntensity: 2200,
                skyFillColor: SIMD3<Float>(0.54, 0.48, 0.82),
                skyFillIntensity: 850,
                iblIntensityExponent: -1.1,
                nightAccent: 0.58
            )
        case .night:
            return TimeOfDayPalette(
                horizon: SIMD3<Float>(0.09, 0.15, 0.28),
                haze: SIMD3<Float>(0.06, 0.10, 0.21),
                midSky: SIMD3<Float>(0.03, 0.06, 0.14),
                zenith: SIMD3<Float>(0.02, 0.03, 0.08),
                sea: SIMD3<Float>(0.03, 0.06, 0.12),
                celestialDirection: simd_normalize(SIMD3<Float>(0.24, 0.28, -0.93)),
                celestialColor: SIMD3<Float>(0.90, 0.95, 1.00),
                haloColor: SIMD3<Float>(0.48, 0.68, 0.96),
                haloOpacity: 0.22,
                sunLightColor: SIMD3<Float>(0.68, 0.82, 1.00),
                sunLightIntensity: 1550,
                fillLightColor: SIMD3<Float>(0.72, 0.84, 0.98),
                fillLightIntensity: 2150,
                skyFillColor: SIMD3<Float>(0.42, 0.62, 0.92),
                skyFillIntensity: 950,
                iblIntensityExponent: -1.85,
                nightAccent: 1.0
            )
        case .dawn:
            return TimeOfDayPalette(
                horizon: SIMD3<Float>(0.88, 0.46, 0.46),
                haze: SIMD3<Float>(0.64, 0.36, 0.52),
                midSky: SIMD3<Float>(0.34, 0.28, 0.50),
                zenith: SIMD3<Float>(0.16, 0.20, 0.38),
                sea: SIMD3<Float>(0.20, 0.16, 0.26),
                celestialDirection: simd_normalize(SIMD3<Float>(0.25, 0.035, -0.97)),
                celestialColor: SIMD3<Float>(1.00, 0.76, 0.62),
                haloColor: SIMD3<Float>(0.96, 0.54, 0.54),
                haloOpacity: 0.26,
                sunLightColor: SIMD3<Float>(1.00, 0.72, 0.62),
                sunLightIntensity: 2300,
                fillLightColor: SIMD3<Float>(0.84, 0.78, 0.94),
                fillLightIntensity: 2250,
                skyFillColor: SIMD3<Float>(0.68, 0.64, 0.88),
                skyFillIntensity: 900,
                iblIntensityExponent: -0.9,
                nightAccent: 0.42
            )
        case .sunrise:
            return TimeOfDayPalette(
                horizon: SIMD3<Float>(1.00, 0.76, 0.46),
                haze: SIMD3<Float>(0.98, 0.67, 0.50),
                midSky: SIMD3<Float>(0.66, 0.72, 0.84),
                zenith: SIMD3<Float>(0.34, 0.56, 0.84),
                sea: SIMD3<Float>(0.26, 0.36, 0.46),
                celestialDirection: simd_normalize(SIMD3<Float>(0.22, 0.085, -0.97)),
                celestialColor: SIMD3<Float>(1.00, 0.95, 0.82),
                haloColor: SIMD3<Float>(1.00, 0.80, 0.54),
                haloOpacity: 0.32,
                sunLightColor: SIMD3<Float>(1.00, 0.88, 0.70),
                sunLightIntensity: 4400,
                fillLightColor: SIMD3<Float>(0.92, 0.90, 0.94),
                fillLightIntensity: 2650,
                skyFillColor: SIMD3<Float>(0.76, 0.84, 0.98),
                skyFillIntensity: 1050,
                iblIntensityExponent: -0.05,
                nightAccent: 0.0
            )
        case .day:
            return TimeOfDayPalette(
                horizon: SIMD3<Float>(0.78, 0.90, 0.98),
                haze: SIMD3<Float>(0.50, 0.78, 0.96),
                midSky: SIMD3<Float>(0.26, 0.58, 0.92),
                zenith: SIMD3<Float>(0.13, 0.40, 0.80),
                sea: SIMD3<Float>(0.12, 0.34, 0.54),
                celestialDirection: simd_normalize(SIMD3<Float>(0.12, 0.48, -0.87)),
                celestialColor: SIMD3<Float>(1.00, 0.98, 0.92),
                haloColor: SIMD3<Float>(0.96, 0.96, 0.86),
                haloOpacity: 0.24,
                sunLightColor: SIMD3<Float>(1.00, 0.97, 0.92),
                sunLightIntensity: 5400,
                fillLightColor: SIMD3<Float>(0.90, 0.94, 1.00),
                fillLightIntensity: 2900,
                skyFillColor: SIMD3<Float>(0.70, 0.84, 1.00),
                skyFillIntensity: 1300,
                iblIntensityExponent: 0.35,
                nightAccent: 0.0
            )
        }
    }

    static func blended(for sample: TimeOfDaySample) -> TimeOfDayPalette {
        let a = palette(for: sample.from)
        let t = Float(min(1, max(0, sample.blend)))
        if t <= 0.0001 { return a }
        let b = palette(for: sample.to)
        if t >= 0.9999 { return b }

        func mix(_ x: SIMD3<Float>, _ y: SIMD3<Float>) -> SIMD3<Float> { x + (y - x) * t }
        func mixf(_ x: Float, _ y: Float) -> Float { x + (y - x) * t }

        return TimeOfDayPalette(
            horizon: mix(a.horizon, b.horizon),
            haze: mix(a.haze, b.haze),
            midSky: mix(a.midSky, b.midSky),
            zenith: mix(a.zenith, b.zenith),
            sea: mix(a.sea, b.sea),
            celestialDirection: simd_normalize(mix(a.celestialDirection, b.celestialDirection)),
            celestialColor: mix(a.celestialColor, b.celestialColor),
            haloColor: mix(a.haloColor, b.haloColor),
            haloOpacity: mixf(a.haloOpacity, b.haloOpacity),
            sunLightColor: mix(a.sunLightColor, b.sunLightColor),
            sunLightIntensity: mixf(a.sunLightIntensity, b.sunLightIntensity),
            fillLightColor: mix(a.fillLightColor, b.fillLightColor),
            fillLightIntensity: mixf(a.fillLightIntensity, b.fillLightIntensity),
            skyFillColor: mix(a.skyFillColor, b.skyFillColor),
            skyFillIntensity: mixf(a.skyFillIntensity, b.skyFillIntensity),
            iblIntensityExponent: mixf(a.iblIntensityExponent, b.iblIntensityExponent),
            nightAccent: mixf(a.nightAccent, b.nightAccent)
        )
    }

    func skyColor(elevation: Float) -> SIMD3<Float> {
        let stops: [(Float, SIMD3<Float>)] = [
            (-25, sea),
            (-3, horizon),
            (3, horizon),
            (10, haze),
            (24, midSky),
            (50, zenith),
        ]
        if elevation <= stops[0].0 { return stops[0].1 }
        for index in 1..<stops.count where elevation <= stops[index].0 {
            let (e0, c0) = stops[index - 1]
            let (e1, c1) = stops[index]
            let u = (elevation - e0) / (e1 - e0)
            let s = u * u * (3 - 2 * u)
            return c0 + (c1 - c0) * s
        }
        return stops[stops.count - 1].1
    }
}
