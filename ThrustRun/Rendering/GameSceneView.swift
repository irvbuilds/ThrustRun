import RealityKit
import SwiftUI

/// The 3D view. RealityKit's per-frame update drives the simulation, then the renderer mirrors it.
struct GameSceneView: View {
    let model: GameModel
    @State private var renderer = SceneRenderer()

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            content.add(renderer.root)
            await renderer.loadModels()
            renderer.sync(model.state, dt: 0)
            renderer.updates = content.subscribe(to: SceneEvents.Update.self) { event in
                let dt = event.deltaTime
                MainActor.assumeIsolated {
                    model.tick(dt: dt)
                    renderer.sync(model.state, dt: dt)
                }
            }
        }
    }
}
