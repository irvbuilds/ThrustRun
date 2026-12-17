import SwiftUI

@main
struct ThrustRunApp: App {
    var body: some Scene {
        WindowGroup {
            GameScreen()
                .task {
                    if ProcessInfo.processInfo.arguments.contains("-checkAssets") {
                        await ModelLibrary.runCheck()
                    }
                }
        }
    }
}
