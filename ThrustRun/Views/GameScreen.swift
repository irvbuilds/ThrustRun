import SwiftUI
import ThrustRunCore

struct GameScreen: View {
    @State private var model = GameModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            GameSceneView(model: model)
                .ignoresSafeArea()
                .accessibilityHidden(true)

            DangerAuraView(state: model.hud.dangerAura)

            if model.phase == .running {
                SwipeControls(model: model)
            }
            if model.phase == .running || model.phase == .paused {
                HUDView(
                    readout: model.hud,
                    blockedCount: model.blockedCount,
                    calloutText: model.calloutText,
                    pause: model.pause
                )
            }
            if model.phase == .paused {
                PauseView(resume: model.resume, restart: model.start)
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
        .sensoryFeedback(.warning, trigger: model.blockedCount)
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active { model.pause() }
        }
    }
}
