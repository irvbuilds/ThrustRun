import SwiftUI
import ThrustRunCore

/// Full-screen play area. Swipe anywhere to dash or jump; hold still in the bottom half to boost.
/// VoiceOver users get the same moves as named actions.
struct SwipeControls: View {
    let model: GameModel

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            model.touchMoved(
                                startY: value.startLocation.y,
                                height: proxy.size.height,
                                dx: value.translation.width,
                                dy: value.translation.height
                            )
                        }
                        .onEnded { value in
                            model.touchEnded(dx: value.translation.width, dy: value.translation.height)
                        }
                )
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Track"))
        .accessibilityHint(Text("Swipe left or right to dash. Swipe up to jump. Hold the bottom half to boost."))
        .accessibilityAddTraits(.allowsDirectInteraction)
        .accessibilityAction(named: Text("Dash left")) { model.send(.dashLeft) }
        .accessibilityAction(named: Text("Dash right")) { model.send(.dashRight) }
        .accessibilityAction(named: Text("Jump")) { model.send(.jump) }
        .accessibilityAction(named: Text("Boost")) { model.toggleAccessibilityBoost() }
    }
}
