import SwiftUI

struct GameOverView: View {
    let score: Int
    let bestScore: Int
    let isNewBest: Bool
    let playAgain: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Text("Time's up")
                .font(.largeTitle.weight(.heavy))
                .accessibilityAddTraits(.isHeader)
            Text("\(score) m")
                .font(.system(.largeTitle, design: .rounded).weight(.black).monospacedDigit())
                .accessibilityLabel(Text("Score: \(score) meters"))
            if isNewBest {
                Text("New best!")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.yellow)
            } else {
                Text("Best: \(bestScore) m")
                    .font(.headline.monospacedDigit())
            }
            Spacer()
            Button(action: playAgain) {
                Text("Play again")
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
        .background(.black.opacity(0.55))
    }
}
