# Layout parity fixtures

ActionUI promises that one document lays out the same on every platform. These fixtures check it with numbers: SwiftUI's own layout is recorded once, and every renderer is tested against the recording.

- `fixtures/` - ActionUI documents. Each root has a fixed `frame` (`width` and `height`), which is the size the test lays the document out at. The leaves are `Color` elements, each with its own `"#RRGGBB"` color, so their frames can be read from a picture. They are sized with frames, padding, stacks and `Spacer`s. Text is avoided, because fonts differ between platforms.
- `expected/` - for each fixture, the root's size and each Color's frame (`[x, y, width, height]` in points from the root's top leading corner, keyed by element id), as SwiftUI lays it out on macOS. The desktop renderers (GTK, web) check against it.
- `expected-ios/` - the same, as SwiftUI lays it out on iOS. The mobile renderers (Android) check against it: desktop matches desktop, mobile matches mobile.

## Who checks them

- Apple: `ActionUITests/Views/LayoutParityTests.swift` renders each fixture with the SwiftUI renderer, draws it into a bitmap and reads each Color's frame from its pixels. It checks the frames against `expected/`.
- Linux (GTK): `ActionUIAdwaita/Tests/Layout/LayoutParityTests.swift` lays out each fixture with the GTK renderer and checks the same frames. A fixture GTK does not match yet is listed there with the reason.
- Web: `ActionUITests/Views/WebLayoutParityTests.swift` (on a Mac) renders each fixture with ActionUIWeb in a WKWebView, which loads the web renderer's own files with no server, and reads each Color's frame from the pixels of a snapshot. A fixture the web renderer does not match yet is listed there with its causes.
- Android: `ActionUIAndroid/library/src/androidTest/java/com/abracode/actionui/LayoutParityTest.kt` renders each fixture with the Compose renderer on an emulator, reads each Color's frame from a capture, and checks it against `expected-ios/`. Run it with the emulator at 160 dpi (the test's header says how).

Frames may differ by up to 1 point: SwiftUI places views at fractions of a point, and GTK places them at whole pixels.

## Recording

After adding a fixture, or when a new macOS changes SwiftUI's layout, record the expected frames on a Mac. Then look at the changes before committing them: a recording is only as good as the SwiftUI it was made with.

```
ACTIONUI_LAYOUT_RECORD=1 swift test --filter ActionUITests.LayoutParityTests
```

The iOS recording comes from the same test on the iOS simulator, which xcodebuild runs with the variable as `TEST_RUNNER_ACTIONUI_LAYOUT_RECORD=1`. It writes every fixture: keep only the new recordings and check that the others did not change.

The TabView fixtures have no iOS recording: on iOS a TabView keeps the simulator's screen insets (the camera housing at the top, the tab bar and the home indicator at the bottom), so their frames depend on the device model. A fixture with no iOS recording is skipped on iOS, by the web's phone run and by Android.
