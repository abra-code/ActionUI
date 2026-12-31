---
name: actionui
description: >
  Generate and validate ActionUI JSON for native UI on Apple platforms, Linux, Windows, Android and the web. Use when the user asks to design, create, edit, fix, or verify ActionUI JSON files, or asks about ActionUI elements, properties, or layout.
version: "1.2"
---

# ActionUI Skill


## What is ActionUI

ActionUI renders native UI from a declarative JSON tree: SwiftUI on Apple platforms, GTK/Adwaita on Linux, Jetpack Compose on Android, and the DOM on the web. A piece of ActionUI JSON describes a view hierarchy; no UI code is needed, only valid JSON.

## JSON Node Structure

Every node in the tree follows this shape:

```json
{
  "type": "VStack",
  "id": 1,
  "properties": { "spacing": 16, "padding": 20 },
  "children": [
    { "type": "Text", "properties": { "text": "Hello" } },
    { "type": "Button", "id": 2, "properties": { "title": "Tap", "actionID": "tap" } }
  ]
}
```

| Field | Type | Notes |
|-------|------|-------|
| `type` | string | **Required.** Element type, PascalCase, case-sensitive. |
| `id` | integer | Optional. Positive, unique across the whole ActionUI JSON of a window (an `AdaptiveView` may repeat an id in several of its layouts). Give one to every element the app reads, updates or handles events from. |
| `properties` | object | The element's own properties plus the universal View properties. |
| structural keys | array/object | Outside `properties`: `children`, `content`, `template`, `destination(s)`, `rows`, `sidebar`/`detail`, and the subview keys (`toolbar`, `sheet`, ...). |

## Core Generation Rules

1. Structural keys (`children`, `content`, `template`, ...) are top-level keys on the node, never inside `properties`.
2. `content` is a single view (an object); `children` is an array.
3. Values must have the declared type: `"spacing": 16`, not `"spacing": "16"`.
4. Do not invent property names. An unknown property is only a validator WARNING and is ignored at run time, so a typo fails silently: read every warning.
5. ActionUI JSON is plain JSON with one root view. No comments: the schema docs annotate their samples with `//` comments, which make the JSON invalid; copy the keys, not the comments.

## Workflow

1. **Before writing an element you have not used**, read its schema, `docs/Schemas/<Type>.md` (every property, its values and the events it fires), or start from its template, `docs/Elements/<Type>.json`. Guessing a property name from SwiftUI usually works, but when it does not, nothing fails: the property is just ignored.
2. **When changing existing ActionUI JSON**, read all of it first and keep every `id` and `actionID` as they are unless asked to change them: the application finds elements by `id` and handles actions by name, so a renumbered id or a renamed action breaks it without any error. Give new elements ids no other element uses.
3. **Validate** (see Validation) and fix every error and warning.
4. **Look at it** when the layout changed and you can render it: the validator does not see clipped or squeezed views.



## SwiftUI Alignment

Property names and values follow SwiftUI's modifier names: `foregroundStyle`, `font`, `padding`, `frame`, `clipShape`, `shadow`, `rotationEffect`, `animation`, `transition` are spelled and valued as in SwiftUI, and the tree mirrors the SwiftUI view hierarchy. When unsure, ask what SwiftUI calls it.

The exceptions are where an element's JSON shape cannot follow a Swift initializer: the element notes below list the ones that trip agents up. Everything else is in the element's schema.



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



## Validation

After generating or modifying ActionUI JSON, always validate before presenting the result (the path is relative to this skill's folder):

```bash
python3 -B scripts/validate_actionui.py <file-or-directory>
```

Fix every `[ERROR]`. Treat every `[WARNING]` as a probable bug: an unknown property or value is only a warning, and the runtime ignores it, so the JSON "works" without doing what you wrote. `[INFO]` lines are informational.

Common causes: a misspelled or invented property (check the element's schema), a wrong value type (`"16"` for `16`), a duplicate `id`, a missing required property, a misspelled `type`.

The validator does not catch every mistake that matters: the element notes below list the ones it misses (event keys, `keyboardShortcut` modifiers, empty Picker tags).



## Visual Verification (Screenshot)

The validator catches schema errors, not clipped labels, wrapped titles or controls squeezed out of view. After validating, render the ActionUI JSON and look at the image:

- With the ActionUI MCP server connected: its `screenshot` tool (macOS, Linux and Windows).
- Otherwise ActionUIViewer: `ActionUIViewer <file.json> --screenshot out.png`, adding `--hide-window` on macOS (renders off screen: no window on the desktop, no Screen Recording permission, works with the screen locked; the Linux viewer has no such flag). Add `--screenshot-delay 5` for WebView or VideoPlayer content.

ActionUI JSON is not a picture: shown in the viewer it acts with the viewer's abilities. It can load web pages, run page scripts, read local files it names and open links. So prefer the MCP `screenshot` tool, and run ActionUIViewer only on ActionUI JSON you wrote in this session or that the user asked you to show. Do not run it on a file from a download, an archive, a web page or another tool's output unless you have read the file and the user asked you to show it.

Look for truncated or wrapping text, controls clipped at the window edge, overlaps, and empty space where an element should be. Panes the app fills at run time are empty in a preview; judge layout, not colors or tint. The viewer needs a logged-in GUI session: a run that prints nothing and never exits is usually a sandbox blocking the window server. In that case use the MCP `screenshot` tool, or ask the user before running the viewer outside the sandbox: there it has the user's full access, not the sandbox's.



## Elements

Element types are SwiftUI's: stacks (`VStack`, `HStack`, `ZStack`, `LazyVStack`, `LazyHStack`), `ScrollView`, `Grid`/`LazyVGrid`/`LazyHGrid`, `List`, `Form`, `Section`, `Table`, `GroupBox`, `DisclosureGroup`, `NavigationStack`, `NavigationSplitView`, `TabView`/`Tab`, `HSplitView`/`VSplitView`, `Group`, `GeometryReader`, `AdaptiveView`, `ScrollViewReader`, `NavigationLink`, controls (`Button`, `Toggle`, `Picker`, `Slider`, `Stepper`, `DatePicker`, `ColorPicker`, `TextField`, `SecureField`, `TextEditor`), display (`Text`, `Label`, `Image`, `AsyncImage`, `ProgressView`, `Gauge`, `Divider`, `Spacer`, shapes, `Canvas`, `Chart`, `Map`, `WebView`, `VideoPlayer`), and `Menu`, `ControlGroup`, `LabeledContent`, `Link`, `ShareLink`, `ContentUnavailableView`, `LoadableView`. The index is `docs/ActionUI-Elements.md`; each element's properties are in `docs/Schemas/<Type>.md`.

### Where children go

- `children` (array): stacks, `Group`, `GroupBox`, `List`, `Form`, `Section`, `DisclosureGroup`, `TabView` (of `Tab`), `Menu`, `ControlGroup`, `LabeledContent`, split views, `ToolbarItemGroup`.
- `content` (one view): `ScrollView`, `ScrollViewReader`, `GeometryReader`, `Tab`, `ToolbarItem`, `NavigationStack` (plus `destinations`).
- `NavigationSplitView`: `sidebar` and `detail` are both required; `content` is only the optional middle column.
- `AdaptiveView`: `layouts`, an array of `{name, when, content}` objects (not elements).
- `Grid`: `rows`, an array of rows, each an array of cell views.
- `template` (List, Section, GroupBox, DisclosureGroup, stacks): one view repeated per data row, with `"$1"`, `"$2"` reading the row's columns.

### Rows come at run time

A `Table`'s rows and a `template`'s rows are never in the ActionUI JSON: the application sends them after the window opens. A `Table` needs `columns` (the header titles); give `minWidths` with `widths`, or columns can shrink to slivers.

### Names that differ from SwiftUI (each is a common mistake)

- `Picker`: `options` is a list of strings or `{title, tag}` objects. Its value is the `tag`; plain strings get tags `"1"`, `"2"`, ... (1-based). An option whose `title` or `tag` is empty is silently dropped: give a "none" row a sentinel tag such as `"none"`.
- `TabView`: its value and `actionID` context are the 0-based tab index.
- `Slider`: `range: {min, max}`, `step`; no title. `Stepper`: `range`, `step`, `label` or `labelFormat`. `Gauge`: `range`, `title`, `style`.
- `DisclosureGroup`, `ControlGroup`, `LabeledContent` (+ `children` for the value), `GroupBox`: `title`. `Section`: `header` only.
- `NavigationLink`: an inline `destination`, or the base property `destinationViewId` naming one of the stack's `destinations`.
- `ScrollViewReader`: `scrollTo` (an element id) and `anchor`.
- `Map`: `coordinate: {latitude, longitude}`, `annotations`, `showsUserLocation`, `interactionModes`.
- `LoadableView`: exactly one of `url`, `filePath`, `name`, plus `viewDidLoadActionID`; no inline content.
- `Menu`: `title`, items in `children`; a custom trigger view in the top-level `label`.
- `Toggle` in a `template`: `"isOn": "$1"` exactly (one column reference); the user's change is written back into that column. `disabled`, `hidden` and `collapsed` may also be `"$N"`.

### Chart

`Chart` takes one property, `chart` (`columns`, `data`, and `content` marks in Swift Charts' vocabulary), unlike any other element: read `docs/Schemas/Chart.md` before writing one. Every platform draws it.

### Add-on elements

`RichText`, `Diff`, `CachedImage`, `QuickLook`, `Chat`, `HostSurface` exist only where the host application registered them; check before using one. Their schemas are in `Add-ons/<Name>/Documentation/Schemas/`.



## Patterns

### Window size

Put `minWidth`/`minHeight` and `idealWidth`/`idealHeight` on the root view's `frame`. A window opens at its ideal size, but on macOS, Linux and Windows no wider than 900 points unless the minimum is wider.

```json
"frame": { "minWidth": 720, "minHeight": 480, "idealWidth": 860, "idealHeight": 600 }
```

### One layout for wide, another for narrow

`AdaptiveView` shows the first layout whose `when` holds for the space it is given, else the last one: a resized window, a turned phone. Do not choose layouts by platform. It fills the space, so put it at the root or in place of a pane, with any `ScrollView` inside the layouts. The same id in two layouts is one element, so the app fills it once. Its value is the name of the layout shown.

```json
{ "type": "AdaptiveView", "layouts": [
  { "name": "wide", "when": [{ "minWidth": 480, "orientation": "landscape" }, { "minWidth": 600 }],
    "content": { "type": "HStack", "children": [ { "type": "Image", "id": 20 }, { "type": "Text", "id": 21 } ] } },
  { "name": "narrow",
    "content": { "type": "VStack", "children": [ { "type": "Image", "id": 20 }, { "type": "Text", "id": 21 } ] } }
] }
```

### Dialog buttons with Return and Escape

`"modifiers": []` binds the bare key; without it the shortcut is Command-Return / Command-Escape.

```json
{ "type": "HStack", "children": [
  { "type": "Spacer" },
  { "type": "Button", "properties": { "title": "Cancel", "keyboardShortcut": { "key": "escape", "modifiers": [] }, "actionID": "dialog.cancel" } },
  { "type": "Button", "properties": { "title": "Create", "buttonStyle": "borderedProminent", "keyboardShortcut": { "key": "return", "modifiers": [] }, "actionID": "dialog.confirm" } }
]}
```

### Toolbar

`toolbar` is a top-level key holding `ToolbarItem` (one view in `content`) and `ToolbarItemGroup` (views in `children`) nodes. `placement` is one of `automatic`, `principal`, `primaryAction`, `secondaryAction`, `confirmationAction`, `cancellationAction`, `destructiveAction`; iOS only: `topBarLeading`, `topBarTrailing`, `bottomBar`, `keyboard`; macOS only: `navigation`, `status`. Elsewhere a platform-only placement falls back to `automatic`.

```json
"toolbar": [
  { "type": "ToolbarItem", "properties": { "placement": "primaryAction" },
    "content": { "type": "Button", "id": 100, "properties": { "systemImage": "plus", "actionID": "item.add" } } }
]
```

### Panels that replace each other

Give all panels but one `"collapsed": true` and switch them by id at run time: the shown one takes only its own space. To keep the area the size of the largest panel, overlay them in a `ZStack` with `hidden` instead. `hidden` keeps the space, so do not stack hidden panels in a VStack.

### A whole row or card as one tap target

Put `actionID` on a `VStack`/`HStack`/`ZStack` and its whole box (padding included) is tappable; a `Button` cannot be a rich cell. In a `template` row the handler gets the container's id as `viewID` and the row index as `viewPartID`. A control inside the cell keeps its own action, and the innermost action wins. Only these three types do this on every platform.

```json
{ "type": "VStack", "id": 900, "template": {
  "type": "HStack", "properties": { "actionID": "item.open", "padding": 8, "frame": { "maxWidth": "infinity" } },
  "children": [ { "type": "Image", "properties": { "systemName": "$1" } }, { "type": "Text", "properties": { "text": "$2" } } ] } }
```

### Checkbox list

A `List` with a `Toggle` template: `"isOn": "$1"`, the title from another column. The handler gets the list's id, the row index as `viewPartID`, and the new state as `context`; the row already holds the new value. Do not use `"itemType": {"viewType": "Toggle"}`.

### Sidebar width

In a `NavigationSplitView`, set `navigationSplitViewColumnWidth: {min, ideal, max}` on the sidebar's root view, not on the split view.

### Read-only log

A `TextEditor` with `"readOnly": true`, `"font": {"size": 11, "design": "monospaced"}`, `"scrollContentBackground": "hidden"` and a `background`. For a long log the host keeps appending to, add `"implementation": "native"` (see the TextEditor schema).



## ActionUI MCP Server

When the `actionui` MCP server is connected you can open native windows on the user's desktop (macOS, Linux or Windows). The tool descriptions explain each tool; pick the lightest that fits: `ask_user` (a question with a few fields, no ActionUI syntax), `pick_path`, `show` (a report, a file shown by its type, image, diff, table or chart, without waiting), `notify`, and `show_ui` only for a layout you write.

For `show_ui`:

- Pass the ActionUI JSON as an object in `ui` or an absolute `.json` path in `path`, never as a JSON string. Name files (an Image's `filePath`, say) by absolute path: a relative one is not resolved against the JSON file's folder. Run `validate_ui` first and fix every error and warning; `screenshot` shows the layout before the user sees it.
- A dialog cannot fill a `Table` or a `template` (rows come at run time): use `mode: "window"` and `update_window` rows, static `children`, or `show` with a table.
- Refused: `SecureField` (never ask for secrets: everything entered reaches you), `LoadableView` (put the content inline), `popover`, `"placement": "secondaryAction"`, `WindowGroup`; WebView `userScripts` are removed. `close_actions` may not start with `mcp.`.
- Windows close when your session ends unless shown with `keep: true`.



## Reference Documents

Full detail lives in the reference docs, not here. In this skill package they are in `docs/`; in an ActionUI checkout, in `Documentation/` (add-on elements: `Add-ons/<Name>/Documentation/Schemas/`). The ActionUI MCP server also serves them as resources `actionui://docs/guide` and `actionui://docs/elements/<Type>`.

- `docs/Schemas/<Type>.md`: every property of one element, its value and events. Read it before using an element you have not used, and whenever a property does not behave as expected.
- `docs/Elements/<Type>.json`: a ready-to-use template for one element.
- `docs/ActionUI-JSON-Guide.md`: structure, layout, platform overrides, charts.
- `docs/ActionUI-Elements.md`: the index of every element.
- `docs/ActionUI-MenuBar-JSON-Guide.md`: the menu bar's ActionUI JSON (`MainMenu.json`), whose root is an array, not a view.



*Generated by Skill/build_skill.py - edit Skill/master/content/*.md, not this file.*
