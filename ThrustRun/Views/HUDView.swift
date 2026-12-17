import SwiftUI

struct HUDView: View {
    let readout: HUDReadout
    let blockedCount: Int
    let pause: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top) {
                Stat(title: "Time", value: Text(readout.secondsLeft, format: .number.precision(.fractionLength(1))))
                    .foregroundStyle(readout.secondsLeft <= 5 ? Color.red : Color.primary)
                    .accessibilityLabel(Text("Time left"))
                    .accessibilityValue(Text("\(Int(readout.secondsLeft.rounded(.up))) seconds"))
                Spacer()
                Stat(title: "Speed", value: Text("\(readout.kilometersPerHour) km/h"))
                    .accessibilityLabel(Text("Speed"))
                    .accessibilityValue(Text("\(readout.kilometersPerHour) kilometers per hour"))
                Spacer()
                Stat(title: "Distance", value: Text("\(readout.meters) m"))
                    .accessibilityLabel(Text("Distance"))
                    .accessibilityValue(Text("\(readout.meters) meters"))
            }
            .allowsHitTesting(false)
            HStack(spacing: 12) {
                ThrustMeter(percent: readout.thrustPercent, isBoosting: readout.isBoosting, blockedCount: blockedCount)
                    .allowsHitTesting(false)
                Button(action: pause) {
                    Image(systemName: "pause.fill")
                        .font(.title3.weight(.bold))
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Pause"))
            }
            Spacer()
        }
        .padding(.horizontal)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

/// Thruster meter. Flashes red when the meter can't pay for an action.
private struct ThrustMeter: View {
    let percent: Int
    let isBoosting: Bool
    let blockedCount: Int

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isBoosting ? "flame.fill" : "flame")
                .foregroundStyle(isBoosting ? Color.orange : Color.cyan)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.15))
                    Capsule()
                        .fill(isBoosting ? Color.orange : Color.cyan)
                        .frame(width: proxy.size.width * CGFloat(percent) / 100)
                }
            }
            .frame(height: 10)
            Text("\(percent)")
                .font(.caption.weight(.bold).monospacedDigit())
                .frame(minWidth: 28, alignment: .trailing)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(.ultraThinMaterial, in: .capsule)
        .keyframeAnimator(initialValue: 0.0, trigger: blockedCount) { content, flash in
            content.overlay(Capsule().stroke(Color.red, lineWidth: 3).opacity(flash))
        } keyframes: { _ in
            LinearKeyframe(1.0, duration: 0.06)
            LinearKeyframe(0.0, duration: 0.4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Thruster meter"))
        .accessibilityValue(isBoosting ? Text("\(percent) percent, boosting") : Text("\(percent) percent"))
    }
}

private struct Stat: View {
    let title: LocalizedStringKey
    let value: Text

    var body: some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
            value
                .font(.title2.weight(.bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
    }
}
