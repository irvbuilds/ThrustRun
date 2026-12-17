import SwiftUI
import ThrustRunCore

/// Full-screen swipe area. VoiceOver users get the same moves as named actions.
struct SwipeControls: View {
    let model: GameModel

    var body: some View {
        Color.clear
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 20)
                    .onEnded { value in
                        model.send(RunInput(swipeDX: value.translation.width, dy: value.translation.height))
                    }
            )
            .accessibilityElement()
            .accessibilityLabel(Text("Track"))
            .accessibilityHint(Text("Swipe left or right to dash. Swipe up to jump."))
            .accessibilityAddTraits(.allowsDirectInteraction)
            .accessibilityAction(named: Text("Dash left")) { model.send(.dashLeft) }
            .accessibilityAction(named: Text("Dash right")) { model.send(.dashRight) }
            .accessibilityAction(named: Text("Jump")) { model.send(.jump) }
    }
}
