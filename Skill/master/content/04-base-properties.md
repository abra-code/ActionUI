---
id: base-properties
level: 2
flavors: [claude, capable]
---

## Universal View Properties

Every element takes the SwiftUI-named modifiers in `properties` (`padding`, `frame`, `font`, `foregroundStyle`, `background`, `opacity`, `cornerRadius`, `clipShape`, `shadow`, `border`, `offset`, `zIndex`, `rotationEffect`, `scaleEffect`, `animation`, `transition`, `disabled`, `hidden`, `tint`, `buttonStyle`, `controlSize`, `labelsHidden`, `navigationTitle`, ...). The full list and values are in `docs/Schemas/View.md`. What differs from SwiftUI or fails silently:

- **`padding`**: a number, `"default"`, or `{top, leading, bottom, trailing}`.
- **`frame`**: either `{width, height, alignment}` or `{minWidth, idealWidth, maxWidth, minHeight, idealHeight, maxHeight, alignment}`, not a mix. `"infinity"` for `.infinity`.
- **`font`**: a text style name (`title`, `headline`, `body`, `caption`, ...), a font name (`"Menlo"`), or `{name, size, weight, design}` (`size` required; `"design": "monospaced"`).
- **Colors**: a SwiftUI name (`red`, `primary`, `secondary`, `accentColor`, `background`, `background.secondary`, `fill`, `separator`, `windowBackground`, ...), hex `#RRGGBB[AA]`, or `"<color>.opacity(0.5)"`. UIKit names (`systemBackground`, `label`) do not work.
- **`hidden`**: the view is invisible but still takes its space (SwiftUI `.hidden()`), on every platform. (Android and the web remove a hidden toolbar item instead.)
- **`collapsed`**: the view is out of the layout: no space, no spacing, no row or cell. Its id still works, so set its value or properties at any time, and set `"collapsed": false` at run time to show it in its place. For a control that does not apply right now, prefer `"disabled": true` with a `help` saying why: the screen keeps its shape. Collapse what has no meaning then, such as an error with no text. In a `template` it may be `"$N"`.
- **`help`**: a tooltip, and what a screen reader says after the view's name (after its `accessibilityHint`, when the view itself is `disabled`). iOS has no tooltips, and Android shows one only on a long press on a disabled view, so nothing needed on screen should be in `help` alone.
- **`keyboardShortcut`**: `{key, modifiers}`. **Omitting `modifiers` means `["command"]`**: write `"modifiers": []` for a bare Return or Escape.

### Events: which key a control fires

Handlers get `(actionID, viewID, viewPartID, context)`. Use the key the control actually fires, or nothing happens (the validator does not check this):

- `actionID`: Button, Toggle, Picker, Stepper, ColorPicker, TabView, List and Table (selection), Menu items, and `VStack`/`HStack`/`ZStack` (a tap on the whole box).
- `valueChangeActionID`: Slider, DatePicker, TextEditor, DisclosureGroup (expanded or collapsed), and a Chart's selection.
- `sizeChangeActionID`: GeometryReader, on the first size and then once a change has settled, with `{"width", "height"}` as context. To arrange things differently by size, use AdaptiveView, which needs no action.
- TextField and SecureField: `actionID` on submit (Return), `valueChangeActionID` on every edit.
- Tab, Link and NavigationLink fire no action of their own.
- Also: `onAppearActionID`, `onDisappearActionID`, `onHoverActionID`, `doubleClickActionID` (List, Table), and drops: `onDropTypes` (UTType ids, required) with `onDropActionID`.

### Subview keys (top-level on the node, not in `properties`)

`overlay`, `background` (a view), `sheet`, `popover`, `fullScreenCover`, `toolbar`, `contextMenu` (with optional `contextMenuPreview`), `swipeActions`, `safeAreaInset`. On `NavigationStack` / `NavigationSplitView`, use `persistentToolbar` for items that stay on every screen; put a screen's own `toolbar` on that screen's view.

### Platform overrides

`"key:<platform>"` overrides one property on one platform: `"font:macos"`, `"padding:android"`. Platforms: `ios`, `macos`, `tvos`, `watchos`, `visionos`, `apple`, `android`, `web`, `linux`. In ActionUI JSON meant for several platforms, a property only one platform supports should carry its suffix, or the validator warns. On `type` (`"type:apple": "Toggle"` and no plain `type`) the suffix leaves the element out on the other platforms. Details: the JSON guide, "Per-Platform Property Overrides".
