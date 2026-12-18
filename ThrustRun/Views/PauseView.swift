import SwiftUI

struct PauseView: View {
    @Bindable var model: GameModel

    var body: some View {
        @Bindable var settings = model.audioSettings
        VStack(spacing: 16) {
            Text("Paused")
                .font(.largeTitle.weight(.heavy))
                .accessibilityAddTraits(.isHeader)
            Button(action: model.resume) {
                Label("Resume", systemImage: "play.fill")
                    .font(.title3.weight(.bold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Button(action: model.start) {
                Label("Restart", systemImage: "arrow.counterclockwise")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)

            Divider()
                .padding(.vertical, 2)

            VStack(spacing: 6) {
                Toggle(isOn: $settings.soundEffectsEnabled) {
                    Label("Sound Effects", systemImage: settings.soundEffectsEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.headline)
                }
                .accessibilityLabel(Text("Sound Effects"))
                Toggle(isOn: $settings.musicEnabled) {
                    Label("Music", systemImage: settings.musicEnabled ? "music.note" : "music.note.slash")
                        .font(.headline)
                }
                .accessibilityLabel(Text("Music"))
            }
            .tint(.cyan)
            .onChange(of: settings.soundEffectsEnabled) { _, _ in model.audioSettingsChanged() }
            .onChange(of: settings.musicEnabled) { _, _ in model.audioSettingsChanged() }
        }
        .padding(28)
        .frame(maxWidth: 340)
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 24))
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.45))
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}
