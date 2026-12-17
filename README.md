# ThrustRun

A hyper-speed endless runner for iPhone. Your roadster drives itself and keeps getting faster. Swipe to fire side thrusters, jump with a backflip over low barriers, and fly through rings to stay ahead of the clock.

Built by Irv Builds with Grok.

## How to play

- **Swipe left or right** to dash one lane over.
- **Swipe up** to jump and backflip. It clears low barriers, not walls.
- **Rings** add 3 seconds. **Crashes** cost 5 seconds and speed.
- The run ends when the clock hits zero. Your score is the distance you drove.

## Status

Early development. Placeholder shapes for now; real models, sound, iPad, and Mac come later.

## Build and test

Requires Xcode 27 (iOS 26 SDK or later). No third-party dependencies.

```sh
open ThrustRun.xcodeproj            # run the ThrustRun scheme on an iPhone simulator
scripts/verify.sh                   # tests, simulator build, and screenshots into build-logs/
```

Core rules tests alone: `cd ThrustRunCore && swift test`.

## Layout

- `ThrustRunCore/`: the game rules as a plain Swift package with no UI imports. Deterministic (seeded track), tested with Swift Testing.
- `ThrustRun/Game`: the `@Observable` model that feeds swipes and frame ticks into the rules.
- `ThrustRun/Rendering`: RealityKit scene. Reads the rules' state, never changes it. Placeholder shapes live in `ScenePalette`.
- `ThrustRun/Views`: SwiftUI start screen, HUD, game over, and swipe controls.

Debug launch arguments: `-autostart`, `-autoplay`, `-seed N`, `-startTime N`, `-resetBest`, `-logEvents`.

## License

MIT. See [LICENSE](LICENSE).
