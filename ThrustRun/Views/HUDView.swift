import SwiftUI

struct HUDView: View {
    let readout: HUDReadout

    var body: some View {
        VStack {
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
            .padding(.horizontal)
            Spacer()
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .allowsHitTesting(false)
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
