import SwiftUI

struct PauseView: View {
    let resume: () -> Void
    let restart: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text("Paused")
                .font(.largeTitle.weight(.heavy))
                .accessibilityAddTraits(.isHeader)
            Button(action: resume) {
                Label("Resume", systemImage: "play.fill")
                    .font(.title3.weight(.bold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Button(action: restart) {
                Label("Restart", systemImage: "arrow.counterclockwise")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
        .padding(28)
        .frame(maxWidth: 340)
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 24))
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.45))
    }
}
