import SwiftUI

struct StartView: View {
    let bestScore: Int
    let start: () -> Void

    var body: some View {
        VStack {
            VStack(spacing: 18) {
                Text("ThrustRun")
                    .font(.largeTitle.weight(.heavy))
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 10) {
                    Label("Swipe left or right to dash", systemImage: "arrow.left.and.right")
                    Label("Swipe up to jump and flip", systemImage: "arrow.up")
                    Label("Hold the bottom of the screen to boost", systemImage: "flame")
                    Label("Rings: +3 s and thruster refill", systemImage: "circle.circle")
                    Label("Crashes cost 5 s", systemImage: "exclamationmark.triangle")
                }
                .font(.body)
                if bestScore > 0 {
                    Text("Best: \(bestScore) m")
                        .font(.headline.monospacedDigit())
                }
                Button(action: start) {
                    Text("Start")
                        .font(.title3.weight(.bold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(.vertical, 24)
            .padding(.horizontal, 28)
            .background(.black.opacity(0.55), in: .rect(cornerRadius: 24))
            .padding(.top, 60)
            .padding(.horizontal)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            LinearGradient(colors: [.black.opacity(0.7), .black.opacity(0.1)], startPoint: .top, endPoint: .center)
        )
    }
}
