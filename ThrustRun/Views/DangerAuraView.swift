import SwiftUI
import ThrustRunCore

/// Pulsing red screen-edge aura when remaining clock time drops to <= 10 s (warning)
/// and becomes significantly more prominent at <= 3 s (critical).
struct DangerAuraView: View {
    let state: DangerAuraState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if state.isActive {
            TimelineView(.animation(paused: reduceMotion)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                auraLayers(pulse: pulseFactor(at: t))
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func pulseFactor(at time: Double) -> Double {
        if reduceMotion { return 0.65 }
        switch state {
        case .none:
            return 0
        case .warning:
            // Calm, unmistakable pulse (~1.5 Hz).
            return 0.5 + 0.5 * sin(time * 2.0 * .pi * 1.5)
        case .critical:
            // Urgent fast heartbeat pulse (~3.4 Hz).
            return 0.5 + 0.5 * sin(time * 2.0 * .pi * 3.4)
        }
    }

    @ViewBuilder
    private func auraLayers(pulse: Double) -> some View {
        let style = styleParams(pulse: pulse)
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let edgeH = min(w, h) * style.edgeThickness
            let edgeV = max(w, h) * style.verticalThickness

            ZStack {
                // Soft radial vignette that leaves the center roadster & lane sightline crystal clear.
                RadialGradient(
                    stops: [
                        .init(color: .clear, location: style.clearRadius),
                        .init(color: style.color.opacity(style.opacity * 0.35), location: style.midRadius),
                        .init(color: style.color.opacity(style.opacity * 0.95), location: 1.0),
                    ],
                    center: .center,
                    startRadius: 0,
                    endRadius: hypot(w, h) * 0.54
                )

                // Four-edge directional glow so all four borders frame the viewport evenly.
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [style.color.opacity(style.edgeOpacity), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: edgeV)
                    Spacer(minLength: 0)
                    LinearGradient(
                        colors: [.clear, style.color.opacity(style.edgeOpacity)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: edgeV)
                }

                HStack(spacing: 0) {
                    LinearGradient(
                        colors: [style.color.opacity(style.edgeOpacity), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: edgeH)
                    Spacer(minLength: 0)
                    LinearGradient(
                        colors: [.clear, style.color.opacity(style.edgeOpacity)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: edgeH)
                }

                // Crisp crimson inner frame glow for critical <= 3 s danger.
                if state.isCritical {
                    Rectangle()
                        .strokeBorder(
                            Color(red: 1.0, green: 0.12, blue: 0.14).opacity(style.borderOpacity),
                            lineWidth: 6
                        )
                        .blur(radius: 5)
                }
            }
        }
    }

    private struct StyleParams {
        let color: Color
        let opacity: Double
        let edgeOpacity: Double
        let borderOpacity: Double
        let edgeThickness: Double
        let verticalThickness: Double
        let clearRadius: Double
        let midRadius: Double
    }

    private func styleParams(pulse: Double) -> StyleParams {
        switch state {
        case .none:
            return StyleParams(
                color: .red, opacity: 0, edgeOpacity: 0, borderOpacity: 0,
                edgeThickness: 0, verticalThickness: 0, clearRadius: 1, midRadius: 1
            )
        case .warning(let urgency):
            // Subtle at 10 s, steadily building toward 3 s without obscuring gameplay.
            let base = 0.22 + urgency * 0.16
            let pulsed = base + pulse * (0.10 + urgency * 0.08)
            return StyleParams(
                color: Color(red: 0.96, green: 0.10, blue: 0.12),
                opacity: pulsed,
                edgeOpacity: pulsed * 0.78,
                borderOpacity: 0,
                edgeThickness: 0.16 + urgency * 0.04,
                verticalThickness: 0.12 + urgency * 0.03,
                clearRadius: 0.56 - urgency * 0.06,
                midRadius: 0.80 - urgency * 0.04
            )
        case .critical(let urgency):
            // Significantly more prominent urgent red aura at <= 3 s.
            let base = 0.56 + urgency * 0.18
            let pulsed = min(0.92, base + pulse * 0.20)
            return StyleParams(
                color: Color(red: 1.0, green: 0.05, blue: 0.08),
                opacity: pulsed,
                edgeOpacity: min(0.90, pulsed * 0.95),
                borderOpacity: 0.55 + pulse * 0.35,
                edgeThickness: 0.28 + urgency * 0.05,
                verticalThickness: 0.21 + urgency * 0.04,
                clearRadius: 0.36 - urgency * 0.04,
                midRadius: 0.64 - urgency * 0.04
            )
        }
    }
}
