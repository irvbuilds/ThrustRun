import SwiftUI

struct StartView: View {
    let bestScore: Int
    let start: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 20) {
                Text("ThrustRun")
                    .font(.largeTitle.weight(.heavy))
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 10) {
                    Label("Swipe left or right to dash", systemImage: "arrow.left.and.right")
                    Label("Swipe up to jump and flip", systemImage: "arrow.up")
                    Label("Fly through rings for +3 s", systemImage: "circle.circle")
                    Label("Crashes cost 5 s", systemImage: "exclamationmark.triangle")
                }
                .font(.body)
                if bestScore > 0 {
                    Text("Best: \(bestScore) m")
                        .font(.headline.monospacedDigit())
                }
            }
            .padding(.vertical, 24)
            .padding(.horizontal, 28)
            .background(.black.opacity(0.55), in: .rect(cornerRadius: 24))
            .padding(.top, 72)

            Spacer()

            Button(action: start) {
                Text("Start")
                    .font(.title3.weight(.bold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 40)
            .padding(.bottom, 40)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            LinearGradient(colors: [.black.opacity(0.7), .black.opacity(0.15), .black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
        )
    }
}
