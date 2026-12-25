# iOS layout and input harness (Duo harness)

This XCTest app compiles the production iOS gamepad, layout and hosting-controller code with inert host-runtime stubs. Its fixture `game_profile.h` supplies no game data, so the harness does not generate or require a game profile or extracted files.

The Simulator unit tests cover portrait and landscape layout, safe areas, valid and invalid division regions, 16:9 fitting, touch hit ownership (the menu button against − / +, and alone while the other controls are hidden), menu button modes (`DM_MENU_BUTTON`: dim, fade, off), the layout editor (groups moved by drag and kept on screen, Done, Cancel, Reset, saved and malformed positions, places kept after turning the screen and back), the touch controls' options (A/B and X/Y swap, Left stick / D-pad / Right stick shown per layout, size, opacity, visibility, Reset and malformed saved values), multitouch and video coordinates, pose-change input release, the 2D, 3D and Tap layouts (Tap only in handheld mode), physical keyboards, the settings the running game takes at once (custom viewport, console mode, rumble, mute, frame-rate counter) on the production root view controller, Quit Game's exit request and timeout, the drawable's pixel cap, the Rotation setting's orientation masks and live in-game switch (the harness's app delegate answers as the production one, `main.m`), controller-to-player slots, lone Joy-Cons, stale controller callbacks, the prewarm upload's logic, and preservation of a seeded controller-motion sample across layout changes. The optional virtual-controller case runs when Simulator exposes one. They use synthetic touches, controller snapshots, hinge statuses and division callbacks; they do not exercise UIKit's own hit-testing of real touches, the in-game menu's presentation or system touch cancellation.

CI compiles the app and its tests without running them (the `ios-build` job of `.github/workflows/tests.yml`): run them here after a change to the touch controls, the layout or `front_ios.m`.

The harness uses synthetic host state and does not validate an installed game, physical hinge sensors or device motion.

From the repository root:

```sh
cd dm/ios/tests/duo
xcodegen generate --spec project.yml
xcodebuild test -project DuoHarness.xcodeproj -scheme DuoHarness \
  -destination 'platform=iOS Simulator,id=<simulator-udid>' \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO
```

To build and install the harness app for a simulator:

```sh
DERIVED_DATA="$(mktemp -d "${TMPDIR:-/tmp}/duo-harness.XXXXXX")"
xcodebuild build-for-testing -project DuoHarness.xcodeproj -scheme DuoHarness \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$DERIVED_DATA" \
  CODE_SIGNING_ALLOWED=NO
DEVICE=<simulator-udid>
APP="$DERIVED_DATA/Build/Products/Debug-iphonesimulator/DuoHarness.app"
xcrun simctl install "$DEVICE" "$APP"
xcrun simctl launch "$DEVICE" io.github.icosisenpai.horizonnative.DuoHarness
```
