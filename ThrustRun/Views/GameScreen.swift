import SwiftUI
import ThrustRunCore

struct GameScreen: View {
    @State private var model = GameModel()

    var body: some View {
        ZStack {
            GameSceneView(model: model)
                .ignoresSafeArea()
                .accessibilityHidden(true)

            if model.phase == .running {
                SwipeControls(model: model)
                HUDView(readout: model.hud)
            }
            if model.phase == .ready {
                StartView(bestScore: model.bestScore, start: model.start)
            }
            if model.phase == .over {
                GameOverView(score: model.lastScore, bestScore: model.bestScore, isNewBest: model.isNewBest, playAgain: model.start)
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .sensoryFeedback(.impact(weight: .heavy), trigger: model.crashCount)
        .sensoryFeedback(.success, trigger: model.ringCount)
    }
}
