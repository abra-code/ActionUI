# ActionUIWeb

Browser renderer for ActionUI JSON: the same JSON that drives SwiftUI (Apple)
and Jetpack Compose (Android), rendered as DOM + CSS with app logic in
JavaScript.

**Status: complete and merged to `main`.** The renderer covers the full
cross-platform element and modifier surface; only a few perf/exotic items remain
deferred (see [Deferred](#deferred)). No build step, no runtime dependencies -
plain ES modules. The source layout deliberately mirrors the Swift (`ActionUI/`)
and Android (`com/abracode/actionui/`) implementations file-for-file (`Common/`,
`Helpers/`, `Views/`, one file per element type) so the three renderers stay
diffable.

## Run the demo

ES modules and `fetch` require an HTTP server (not `file://`):

```sh
cd ActionUIWeb
bash scripts/make-symbol-fonts.sh       # once after cloning: the Fluent symbol font and map
python3 -m http.server 8080 --protocol HTTP/1.1
# open http://localhost:8080/demo/
```

The first command makes the files that draw the SF Symbols Material Symbols has no glyph for (see [Fluent fill-ins](#fluent-fill-ins)); they are generated, not committed. It needs Python 3.10+ and, the first time, access to GitHub and PyPI. Without them the demo still runs, but those symbols (every other glyph in the Fluent rows of the Symbols section) draw nothing.

The `--protocol HTTP/1.1` matters off-localhost. The demo loads ~100 small ES module
files individually (no bundle, by design), and `http.server` defaults to HTTP/1.0 with
no keep-alive - so every file pays a fresh TCP handshake. On loopback that is invisible,
but over a higher-latency path (an Android emulator at `http://10.0.2.2:8080`, a phone
over Wi-Fi, a LAN IP) it dominates: a measured cold load on an emulator was ~13 s with
HTTP/1.0 vs ~1 s with HTTP/1.1 keep-alive (99 fresh connections vs 6 reused). The flag
needs Python 3.11+; with an older Python use any keep-alive server (`npx http-server`,
`npx serve`, `caddy file-server`).

For an emulator, point the browser at `http://10.0.2.2:8080/demo/` (the emulator's alias
for the host loopback - `127.0.0.1` there is the emulated device itself), or run
`adb reverse tcp:8080 tcp:8080` to keep using `http://127.0.0.1:8080/demo/`.

The demo is a `NavigationSplitView` shell (`demo/ui.json`); each sidebar section is
a separate JSON file under `demo/sections/`, pulled in by a `LoadableView`. The two
Chat sections play the scripts that are built in, and need no server and no key.

## Run the tests

A development-only Node test suite (no browser; the DOM is stubbed) covers the
core, helpers, validators, and the JS API. It is the only thing in this package
that needs Node; the library and demo ship with zero runtime dependencies.

```sh
cd ActionUIWeb
npm test        # node --test test/*.test.mjs - about 900 tests
```

## Symbol map

`Image`'s `systemName` resolution uses the SF -> Material map at
`assets/symbols/sf_to_material.map`. It is **committed** (small, and the
GitHub-hosted demo needs it), so no setup is required after cloning. It is a
generated artifact copied from ActionUIAndroid; refresh it when the upstream
mapping changes:

```sh
cd ActionUIWeb
sh scripts/sync-symbol-map.sh           # re-copy from the sibling ActionUIAndroid
# or: sh scripts/sync-symbol-map.sh /path/to/sf_to_material.map
```

### Fluent fill-ins

For the SF Symbols Material has no glyph for, the renderer draws a Fluent System Icons glyph (MIT) instead: Tools/fluent_symbols/sf_to_fluent.map names one for each, from the font "ActionUI Fluent Symbols", which `theme.css` declares. That font and a copy of the map are made, not committed. Make them once after cloning:

```sh
cd ActionUIWeb
bash scripts/make-symbol-fonts.sh       # needs Python 3.10+ and, the first time, GitHub and PyPI
```

It writes `assets/fonts/FluentSymbols.woff2` (about 40 KB), `assets/symbols/sf_to_fluent.map`, and `assets/licenses/FluentSystemIcons-LICENSE.txt`, the license to ship with the font. It is the same font the Android build makes: the glyphs the map uses, the regular ones emboldened to match Material's strokes, with Material's line box so the two kinds of glyph line up. Without these files the renderer draws the Material glyphs only and logs one warning; serve them with the rest of `ActionUIWeb` (the examples' `package_web_app.sh` copies them).

## Host configuration and trust

```js
import { configure, getConfiguration, setTrustPolicy, Window } from "./src/ActionUI.js";

configure({
    trust: { trustedOrigins: ["https://ui.example.com"] },  // servers whose ActionUI JSON is trusted
    limits: { maximumJSONSize: 32 * 1024 * 1024 },         // the host may raise the limits
});                                                         // before the first window is made
getConfiguration();   // every key: limits, trust, resourceFolder, addOns
```

The configuration has the same keys as on the other platforms: `limits` (`maximumJSONSize` in bytes, 16 MB; `loadBudget` `{ loads, seconds }`, 256 in 60 s; `maximumNestingDepth`, 16; `maximumDownloadTime`, the seconds one fetch of ActionUI JSON may take, 120, null for no limit; images are the browser's own loads, without it), `trust` (`trustedOrigins`; `remoteImages`, when web images in Markdown load where the ActionUI JSON does not say: "automatic", "on-click" (the default) or "never"; `remoteImagesLimit`, the most an element may ask for, "automatic" by default; `remoteImageOrigins`, https origins whose images load at once where others wait for a click, none by default, and the page's own origin needs no entry), `resourceFolder`, and `addOns` (a section per add-on name). Only the keys given change. It is fixed once the first window is made. `configure` throws, changing nothing, once it is fixed, or for an unknown key, a wrong value or an origin that is not https. The page's own origin holds the app's resources, so `resourceFolder` is accepted only as null.

A relative file path in a JSON file starts from the folder of that file, as on the other platforms: with `Window.fromURL("ui/home.json")`, `"filePath": "photo.png"` is `ui/photo.png`. This holds for `filePath` (also in Canvas operations), the `oldFile` and `newFile` of a Diff, the `baseURL` of a RichText, and a LoadableView's `url` or `name` with a `/`. Names (`resourceName`, `assetName`, a LoadableView's `name` without a `/`) are looked up beside the page. JSON passed to `Window.fromJSON`, JSON from another server, and values the host sets later resolve against the page.

ActionUI JSON from the page's own origin is trusted, and so is JSON from a trusted origin (an https scheme, host and port, nothing more), but only where the content around it is trusted, and only by the address it finally came from (the fetch Response's `url`, after redirects): a redirect to another origin gives less-trusted content. The server must still allow the page to read it (CORS). `setTrustPolicy({ trust, allows })` lets the host decide otherwise; its `byDefault` trust already counts the trusted origins. Rows are judged as the content they are shown in: row text a template places into an address (`"url": "$1"` on a Link, an AsyncImage, a VideoPlayer, a WebView or a LoadableView, or a Table's link and image cells) opens or loads with that content's trust, so a host that sets rows from text it got elsewhere (search results, file names, a server's data) checks the addresses in it first.

## Add-ons

An add-on adds element types that are not part of the core, as the add-ons do on the other platforms. It is an ES module in `add-ons/<Name>/` that registers its types when it is imported, so a page turns it on with one import after `ActionUI.js`:

```js
import { Application, Window } from "./actionui/src/ActionUI.js";
import "./actionui/add-ons/ActionUIRichText/ActionUIRichText.js";
```

Without the import, an element of that type draws a placeholder and logs a warning. Load ActionUI and its add-ons from one folder: an add-on imports `src/ActionUIAddOn.js` by a relative path, and a second copy of ActionUI at another address would have its own registry, which no window reads.

`src/ActionUIAddOn.js` is all an add-on uses of ActionUI: `registerElement(type, construction)`; `addOnSettings(name)`, the `addOns` section the host gave in `configure` (read while a view is built, as the host configures after its imports run); the trust policy (`allows`, `HOST_ORIGIN`, `TRUSTED`, `LESS_TRUSTED`); when the web images of a view that draws Markdown load (`remoteImagesMode`, `remoteImagesModeFor`, `remoteImageRule`); links (`wireLink`, `linkDestination`, `isOpenedURL`, `pageBaseURL`); a text file on the page's server (`readPageFile`); disabled views (`syncDisabledControls`, `isViewDisabled`, `observeViewDisabled`); a press that has closed a menu (`pressIsSwallowed`); and the size class (`isCompactWidth`, `onCompactWidthChange`). A construction is the one the core views use (`valueType`, `validateProperties`, `buildView`, `initialValue`, `initialStates`), with one more optional field: `greedyAxes(properties, node)`, `[fillsWidth, fillsHeight]`, for a view that fills its proposal in SwiftUI. It is called when the view is built, with the properties (the node is null then); a container is asked again on its stack layout passes, with its node and no properties. A hook that throws counts as filling neither way. A view that applies a base View property itself names it in `handledBaseModifiers`, `{ cornerRadius: (node, value, logger) => ... }`: the base modifiers then skip that property, `buildView` reads it, and the function applies a value set later with `setElementProperty` (`undefined` or `null` clears it). A view whose own properties the host may change while it is shown names them in `liveProperties`, with the same kind of function, which checks the value itself.

The add-ons that ship here:

- `add-ons/ActionUICachedImage`: the `CachedImage` element (`Add-ons/ActionUICachedImage/Schemas/CachedImage.json`), an image by URL that reserves a box of its aspect ratio before it loads, so the views around it do not move. The ratio comes from `intrinsicSize`, else from the image once it has loaded (remembered for the page), else it is 4:3. It links its own stylesheet on first use. Its value is the URL. The browser fetches, decodes and caches the image, so `maxPixelWidth` has no effect. Some layouts differ from SwiftUI, always with the image in its proportions: where images compete for height with another view that fills it, or with each other, the height is shared differently; and a row or a ZStack that holds an image takes all the height it is offered, so with a top or bottom alignment its views go to that edge. A `frame` with a width and a height on the image avoids both.
- `add-ons/ActionUIChat`: the `Chat` element (`Add-ons/ActionUIChat/Schemas/Chat.json`), a conversation with an agent or with people. It is an adapter for the web version of [ChatView](https://github.com/abra-code/ChatView): `add-ons/ActionUIChat/ChatView` has copies of its files, with its own license (Apache 2.0), written by `Scripts/sync-web-component.sh chatview`. Two transports that play a script are built in: `local`, an agent, and `local-p2p`, people (`scenario` is "people" or "group"). A server with the chat completions API of OpenAI is the transport `openai-sse`, and an agent on another computer behind an agent bridge is `acp-remote`, each a module of its own (see below). It uses the DiffView copies of the Diff add-on and the RichText copies of ActionUI, and links its stylesheets on first use.
- `add-ons/ActionUIDiff`: the `Diff` element (`Add-ons/ActionUIDiff/Schemas/Diff.json`), a line diff of two texts with line numbers, markers and tinted rows. It is an adapter for the web version of [DiffView](https://github.com/abra-code/DiffView), which draws the same lines as on the other platforms: `add-ons/ActionUIDiff/DiffView` has copies of its files, with its own license (Apache 2.0), written by `Scripts/sync-web-component.sh diffview`. The host changes any of its six own properties with `setElementProperty`. `oldFile` and `newFile` are read from the page's server, their paths from the folder of the JSON file, else against the page (UTF-8, up to 4 MB). A file that cannot be read shows "Cannot read <path>" in place of the diff, as on the other platforms, and so does one the trust policy refuses (`readLocalFile`), as it does by default for JSON from another server. It links its stylesheets on first use.
- `add-ons/ActionUIRichText`: the `RichText` element (`Add-ons/ActionUIRichText/Schemas/RichText.json`), a whole Markdown document drawn as one selectable block with the RichText parser and DOM renderer (copies in `src/Helpers/Markdown/RichText`, written by `Scripts/sync-richtext-markdown.sh`). It links its own stylesheet on first use. Its value is the Markdown source; links follow the trust policy and a disabled view. Images load as `remoteImages` says, under the host's configuration (`trust.remoteImages`, `trust.remoteImagesLimit`, `trust.remoteImageOrigins`): by default a web image waits for a click, and an image of the page's own server or of an image origin loads at once, relative paths are found against `baseURL` (from the folder of the JSON file, else read against the page), and a disabled view takes no click on a held image. Fenced code is colored by its language (the theme system purple, red, blue and green), unless `syntaxHighlighting` is false. `states.search` paints the matches of a query and scrolls to the current one; with `showFindBar` a find bar sits above the document (pinned to the top of its scroller), and Command-F (Control-F off a Mac), Command-G, Shift-Command-G and Escape act while the focus is in the element.

### Chat with a model server

```js
import "./actionui/add-ons/ActionUIChat/ActionUIChat.js";
import "./actionui/add-ons/ActionUIChat/OpenAIChatTransport.js";

window.model.setElementState(chatID, "config", { protocol: "openai-sse", transport: { baseURL: "/v1" } });
```

`transport` takes the settings of the other platforms: `baseURL`, `model`, `apiKey`, `systemPrompt` and `params` (`Add-ons/ActionUIChat/Documentation/Schemas/Chat.md`). On the web `baseURL` can also be a path on the server of the page.

**An API key in a web page can be read by everyone who can open the page**, in its source, in what it loads, or in the network tools of the browser. So do not give `apiKey` in a public page. Put a server of your own in between: the page talks to it (`baseURL: "/v1"`), and it checks who is asking, limits how much, and adds the key on the way to the model server. The transport sends no cookies, so that server needs another way to know its users. `apiKey` is for a page that only you can open, or for a key the user types in.

What the browser asks for, when the model server is not the server of the page:

- The model server has to allow the page (CORS): `Access-Control-Allow-Origin` with the origin of the page, and `Access-Control-Allow-Headers` with `content-type` and, with a key, `authorization`.
- A content policy of the page has to name the server in `connect-src`.
- A page that came over https cannot use a server on http. Some browsers make an exception for this computer (`127.0.0.1`), and some ask the user before a page may use a server in the local network.

The browser does not tell the page which of these it was, or whether the server is not there at all, so the message in the chat names those that are possible. The console of the browser has the reason. A redirect is not followed, as the key and the conversation would go to an address the host has not named.

### Chat with an agent on another computer

```js
import "./actionui/add-ons/ActionUIChat/ActionUIChat.js";
import "./actionui/add-ons/ActionUIChat/AcpRemoteTransport.js";

window.model.setElementState(chatID, "config", { protocol: "acp-remote", transport: { url: "wss://agents.example/acp", token } });
```

The agent runs behind `chatview-acp-bridge`, on another computer or on this one. `transport` takes:

- `url`: `wss://...`, or `ws://...` for this computer or a private network, or a path on the server of the page.
- `token`: the token of the bridge, with at least 8 characters.
- `session`: `"new"` (the default), `"latest"`, or the id of a session.
- `cwd`: the folder of a new session.
- `resumeAfterSeq`: with the id of a session, the `afterSeq` of the last checkpoint the host has saved. Only what came later is sent.
- `handshakeTimeoutSeconds`: 15 by default, 0 for no limit.

**The token lets everyone who has it run programs on the computer of the bridge, as the agent does.** The bridge does not look at where a page comes from: every page that is open in a browser that can reach the bridge can try to connect, also to a bridge on `127.0.0.1`. Only the token stops it, so it must be a long random one, such as the one the bridge makes for itself, and never a word somebody chose. A token in a page can be read by everyone who can open the page. So let the user type it in, or give it only to a page that nobody else can open. It is sent in the first message, never in the address, and it is in no error or log.

What the browser asks for: a page that came over https can use `wss` only, except for a bridge on this computer, and that not in every browser. A content policy of the page has to name the bridge in `connect-src`. A private network can need the permission of the user. The browser does not tell the page why a connection failed; its console does.

A lost connection does not end the turn: the agent works on, and what it did meanwhile is shown after the reconnect. The chat tries again after half a second, then with a wait that doubles up to 30 seconds, as long as the page is shown or a turn runs, and at once when the page is shown again. A refused token ends this. A message that is written while there is no connection is not sent, and the chat says so.

A page that shows a saved conversation again has to give the transcript and the session that belong together, because a transcript does not say which session it is from, and the numbers of the items begin at 1 in every session:

- To go on with a session, save the transcript together with the last checkpoint (`resumeCheckpointActionID`), and give the transcript, its `sessionId` as `session` and its `afterSeq` as `resumeAfterSeq`.
- With `"latest"`, or a session without `resumeAfterSeq`, give no saved transcript: the bridge sends the whole session. What it sends could otherwise take the place of items of another session.
- `"new"` goes with any transcript.

## Size classes: a Mac or an iPhone

On a desktop width the renderer lays out as macOS does, and on a phone as iOS does. The phone layout (the compact size class) is used when the page is at most 480 px wide, or on a touch screen at most 480 px tall (a phone on its side, which iOS also lays out as compact). Each presented window's container carries the class, `aui-size-compact` or `aui-size-regular`, and the theme's phone and desktop rules key on it. A host can choose the class for every window instead, for example to show a phone-sized preview on a desktop page:

```js
import { setSizeClass } from "./src/ActionUI.js";

setSizeClass("compact");  // lay out as on an iPhone; "regular" as on a Mac; null follows the screen again
```

The windows already presented follow at once, as they do when the screen crosses the compact width.

An ideal size on the window's root view (`"frame": { "idealWidth": 360, "idealHeight": 320 }`) is the window's size on a desktop, as a macOS window opens at it; where the window sits on the page is the host page's choice (the Examples center it). On a phone the screen is the window: the root view fills the container and its content is centered, as on iOS.

The container this works with is the one the Examples use: a definite height and a grid, and the window centered in it by its margins. The viewport line lets a phone lay the page out at its own width.

```html
<meta name="viewport" content="width=device-width, initial-scale=1.0, viewport-fit=cover" />
<link rel="stylesheet" href="./theme.css" />
<style>
  html, body { margin: 0; }
  #root { height: 100dvh; display: grid; }
  #root > .aui-window { margin: auto; }
</style>
<div id="root"></div>
<script type="module">
  import { Application, Window } from "./src/ActionUI.js";
  const app = new Application({ name: "My App" });
  const win = await Window.fromURL("./app.json");
  app.presentWindow(win, document.getElementById("root"));
</script>
```

On a desktop the window opens at its ideal size in the middle of the container. On a phone the same page fills the screen and the theme centers the content. The theme does the alignment on a phone, so the container needs no alignment of its own beyond these lines. In a container of auto height the root view is only as tall as its minimum or its content.

Text takes the platform's sizes: on a desktop width macOS's (body 13 points), on a phone iOS's standard Dynamic Type sizes (body 17, headline 17 semibold, title 28, large title 34, footnote 13, caption 12). The theme keeps them in `--aui-font-size-*` variables, which a host's stylesheet can change: the desktop sizes on `:root`, the phone sizes on `.aui-size-compact` (the window's container sets those, so a phone does not see a change made on `:root`).

On a touch screen at the regular size (a tablet, or a laptop with a touch screen) the controls, rows and table cells grow to a 44-point touch target. A phone keeps the iOS sizes of its controls, as iOS does on its own touch screen.

## What is implemented

- **Core** (`src/Common/`): element parsing with negative-ID generation and
  `children`/`content` key routing (`ActionUIElement.js`), type registry with
  fail-graceful unknown-type placeholders (`ActionUIRegistry.js`), per-window
  model with viewID->DOM binding records instead of a virtual DOM - for both
  element values and named element states (`ActionUIModel.js`), baseline View
  modifier subset - padding, font text styles, colors, frame, cornerRadius,
  opacity, hidden, disabled, help, generic actionID, and the drag/drop reception
  modifiers `onHover` / `onDrop` / `onDropTargeted` (HTML5 DnD + pointer events;
  a dropped file's bytes ride along in a web-only `files` context field so the
  host can upload) (`ModifierResolver.js`), the element-level presentation
  modifiers - `sheet` / `fullScreenCover` (a native `<dialog>`) and `popover`
  (a top-layer panel), each opened off the carrier's own state
  (`Helpers/PresentationModifier.js`, `Helpers/PopoverPlacement.js`),
  shared stack vocabulary (`StackAxis.js`),
  console logger (`ConsoleLogger.js`: warnings and errors by default, more with
  `new ConsoleLogger({ maxLevel: "info" })` or `"debug"`, `"verbose"`), and `<key>:<platform>` override
  resolution (`PlatformFilter.js`, active token `web`, run over the JSON before
  the tree is built).
- **Elements** (`src/Views/`, one file per type): VStack, HStack, ZStack,
  Spacer, Divider, Text, Button, TextField, Toggle (switch + checkbox styles),
  Image, AsyncImage, Label, Slider, Stepper, SecureField, Picker, ProgressView,
  DatePicker, ColorPicker, ScrollView, ScrollViewReader, LazyVStack, LazyHStack,
  Grid, LazyVGrid, LazyHGrid, Form, Section, GroupBox, LabeledContent,
  DisclosureGroup, TextEditor, Gauge,
  the shape primitives Rectangle, RoundedRectangle, Capsule, Circle,
  Ellipse (shared fill/stroke resolution in `Helpers/ShapeStyleHelper.js`),
  TabView + Tab (macOS's segmented control over a box on desktop, a tab strip at compact width - or a left sidebar rail with
  `style: sidebarAdaptable` - with selection binding and badges),
  Menu (a pull-down of action items, with sections and dividers),
  List (a row collection; all three modes - heterogeneous children, homogeneous
  itemType, and the data-driven template repeater with `$1`/`$2` column
  references - with selection; the stacks, lazy stacks and grids, Group, GroupBox,
  Section and DisclosureGroup take a template too),
  Table (a multi-column data table driven by the rows API, with column resizing),
  NavigationStack + NavigationLink (a push/pop destination stack) and
  NavigationSplitView (a sidebar | (content) | detail layout - static panes, or a
  sidebar List whose `destinationViewId` rows switch the detail pane; both
  collapse responsively on narrow viewports),
  HSplitView and VSplitView (panes beside or above each other with a 1 pixel divider the user drags, as macOS draws
  them; on a phone the stack of panes alone, as on iOS), and
  LoadableView (a dynamic include - fetches JSON for a sub-view by `url` /
  `filePath` / `name` and renders it inline, so a UI can be split across files),
  WebView (the web's own native `<iframe>`; `url` or inline `html`; a `url` page from
  another server keeps its own cookies and storage, as an embedded site expects, while a
  page on the host page's own server and inline `html` run in an opaque origin, with no
  cookies or storage, so they cannot reach the host page),
  VideoPlayer (a native `<video>`),
  Canvas (a native `<canvas>` driving the shared JSON `operations` draw-command
  list - fill/stroke/text/image, paths, gradients, transforms, clips, shadow/blur,
  layers - the same drawing rendering on SwiftUI and Compose),
  GeometryReader (a greedy box that fills its frame and reports its measured size to
  the host as `states["size"]`, read via `getElementState`; its `sizeChangeActionID`
  fires with the first size, then once a change has settled),
  AdaptiveView (shows the first of its `layouts` whose conditions hold for the space it
  is given; its value is the name of the layout shown, and an element with one id in
  several layouts keeps its value, rows and states),
  Map (a pluggable provider, the Android "link one module" model: the
  dependency-free default `src/Views/MapEmbed.js` is an OpenStreetMap embed + a
  platform-aware "Open in Maps" handoff, and importing `providers/map-maplibre.js`
  (key-free MapLibre), `providers/map-google.js` (Google Maps, `apiKey:web`), or
  `providers/map-apple.js` (Apple MapKit JS, `token:web`/`tokenURL:web`) after
  `ActionUI.js` swaps in a full map - markers + the user-pan value bridge - from the
  same JSON), and the
  structural/utility passthroughs Group (transparent, via `display:contents`),
  EmptyView, Link (a native `<a>`), ShareLink (the Web Share API), and
  ContentUnavailableView (an empty-state hero glyph + title + description).
  Chart (`src/Views/Chart.js`, `src/Helpers/Chart/`) draws Swift Charts' marks as
  SVG, with selection, scrolling and annotations. Its layout is a port of the one
  the Linux and Windows renderers share, checked by the same fixtures
  (`ChartParity/`).
  Each view's `validateProperties` checks the properties the Swift renderer
  reads (`ActionUI/Core/Elements/*.swift` and `ActionUI/Views/*.swift`) and logs a console warning for one it ignores;
  deliberate omissions log console warnings too.
- **Symbols** (`src/Helpers/MaterialSymbolResolver.js` + `Helpers/SymbolIcon.js`
  + `assets/symbols/`): a shared glyph path - `Image`, `Button`, and `Label` all
  render SF Symbols (`systemName`/`systemImage`) via the Android SF->Material map
  and Material Symbols (`materialName`) via the OFL Material Symbols web font
  (loaded by the host page; see `demo/index.html`). SF Symbols Material lacks
  draw from the generated Fluent System Icons font (see Fluent fill-ins).
- **API** (`src/ActionUI.js`): `Application` / `Window` classes mirroring
  `ActionUINodeJS/index.js` - `Window.fromURL/fromJSON`, `presentWindow`,
  `get/setString|Bool|Int|Double|Value`, `appendElementText(viewID, text)` (append to a
  String value, fires no actionID, returns false for a non-text element), `get/setState` (named element states,
  e.g. DisclosureGroup's `isExpanded`), the rows API for data-driven collections
  (`get/set/append/clearElementRows`, `getElementColumnCount` - sugar over the
  `content` state, used by Table and List's data-driven modes), the programmatic
  row-selection API for Table / data-driven List (`selectElementRow(index)`,
  `selectElementRowWithContent(text, column)`, `clearElementSelection` - silent,
  fires no actionID, like Apple), the window-level
  presentation host API (`src/Scenes/`): `presentAlert` /
  `presentConfirmationDialog` / `dismissDialog` (a native `<dialog>` from pure
  data) and `presentModal` / `dismissModal` (JSON for a sub-view loaded into a
  sheet / `fullScreenCover` `<dialog>`, its controls bound into the window model),
  the file panel `openPanel(config)` (a hidden `<input type=file>`; async on web, so
  it returns a `Promise<File[]>` rather than the native synchronous path array -
  `File` objects carry their bytes for upload; `savePanel` is a deferred no-op),
  `setMenuBar` (an array-root `MainMenu.json` reinterpreted as a modern app bar -
  hamburger drawer + optional account menu - rendered by `Scenes/MenuBar.js`),
  multiple in-document `Window` surfaces from one `Application`
  (`getWindow`/`windowList`/`closeWindow`), `app.action(id, fn)`, and
  `setDefaultHandler`. Action handlers receive
  `(actionID, windowUUID, viewID, viewPartID, context)` as on all platforms.
- **Theme** (`theme.css`): tokenized CSS custom properties, macOS-flavored
  default skin, automatic dark mode via `prefers-color-scheme`.

## Layout mapping demonstrated

VStack/HStack -> flexbox (`spacing` -> `gap`, alignment -> `align-items`),
ZStack -> single-cell grid, Spacer -> `flex-grow: 1`,
`frame.maxWidth: "infinity"` -> `flex-grow` + `max-width: 100%`.

## Known layout differences from SwiftUI

SwiftUI on macOS is the reference. The layout parity fixtures (`../LayoutParity/`) record its
frames, and `ActionUITests/Views/WebLayoutParityTests.swift` checks this renderer against them.
The web renderer lays out with CSS alone, and these differences remain where CSS flexbox shares
space differently from SwiftUI's stacks:

- **A flexible view's minimum is added to its share.** SwiftUI offers each flexible child an
  even share of the stack, raises a child whose minimum is larger to that minimum, and shares
  the rest among the others. Flexbox starts each child at its minimum (`flex-basis: auto`) and
  splits what is left evenly on top of it. In an HStack, a child framed with its own minimum
  shares as in SwiftUI (not inside a horizontal ScrollView, where SwiftUI gives each its ideal
  width), as do a nested HStack that fills and a text field (whose padding and border, 18 points,
  still come on top of its share: 205 and 187 beside a Color in 400, SwiftUI 196 and 196), and so
  does an HStack in a VStack that fills its height only through its Dividers (unless another
  child of the VStack fills its height with content of its own); these still differ:
  - A List or a Table in a VStack of set height shares from 0 as SwiftUI's does; in a column
    whose height comes from its content (a NavigationStack or a tab's content, a Form Section) it
    keeps its rows' height, where SwiftUI fills the rest of the pane.
- **A stack shares as SwiftUI's only in a frame of fixed length.** SwiftUI offers a stack's
  children, least flexible first, an even share of what is left, each held between its smallest
  and largest size; flexbox starts from each child's own size. Where a child has a minimum and a
  largest size of its own, the two differ, so the web computes SwiftUI's shares when the stack is
  directly in a frame of fixed length along its axis and every child's range is set by a frame,
  a fixed size, a Spacer or a Color. Nested in another stack, the web keeps flexbox's sharing.
- **A view that ignores the safe area under a safe area inset follows a simpler rule.** A
  background, an overlay or a child that ignores the safe area moves under a `safeAreaInset` as in
  SwiftUI when it reaches the inset's edge, but the web decides that from the views' kinds, not
  their sizes. In a stack across the inset's edge, a fixed-size background of the tallest child
  stays where it is (SwiftUI moves it under the inset), and a filling background of a shorter
  child still extends under the inset (SwiftUI leaves it). Under two insets on the same edge, a
  view moves under the inner one only (SwiftUI moves it under both).
- **A stack holding a Text is held to its height limit only in a VStack.** A stack whose
  children all stop growing somewhere (a frame's `maxHeight`, a fixed size) stops growing there
  too, as in SwiftUI, and across its width so does one holding a Text beside them. Across its
  height, beside a Text, SwiftUI makes it as tall as the larger of the limit and the Text (an
  HStack of a large title and a Color capped at 20 is 31 tall, of a body Text and a Color capped
  at 40 is 40, and a titled LabeledContent with a child capped at 20 is 20). The web does the
  same in a VStack, where the limit is the stack's flex basis and its content the floor; a
  `max-height` would let a tall Text spill over the next view; inside a vertical ScrollView it is
  its content's height, as in SwiftUI. Elsewhere (in an HStack, a ZStack, a frame), and for the
  VStack's own share of its parent, such a stack still grows without limit. Along its width, an
  HStack of a Text beside views capped in width shares the width as SwiftUI does and, in a VStack,
  is as wide as its content (a large title beside a Color capped at 40 is 112 wide and centered),
  but nested in another HStack it still fills the width.
- **A capped stack in a padded box can spill out of it.** A stack held to its children's width
  limit is still as wide as a Button or a long word in it, as in SwiftUI, but a padding or frame
  box around it keeps the limit, so the stack overflows the box (a VStack padded by 5 holding a
  Button "OK" and a Color framed to `maxWidth` 20 is 42 wide in a 30-wide box). A padded Button
  in such a stack is the same: its padded box stays at the limit and the Button spills out of it,
  where SwiftUI widens the box to the Button (`button-padded-in-content-capped-stack`).
- **A Button or a Menu fills the width it is offered.** A bordered Button or a Menu whose title
  does not fit truncates it on one line, as on macOS, but fills all the width it is offered, where
  macOS insets its bezel by a few points (150 of 150, macOS 145; 200 of a Form's 200, macOS 195).
  Squeezed side by side, they share the row evenly, as in SwiftUI, but a truncated Button keeps
  its whole share where macOS narrows it to its cut title (two long Buttons in 200: 96 and 96,
  macOS 103 and 88), and in a stack held to its content's width the row is that width (two long
  Menus in an HStack in 300: 132 and 132, macOS 146 and 146, `menu-in-content-capped-stack`). A stack holding
  one is held to the room it is offered, so a rigid sibling wider than the room no longer pushes
  it out as in SwiftUI (`button-beside-rigid-frame-wider-than-room`).
- **A header-less Section's modifiers apply to it as a whole.** A Group's padding and frame
  apply to each child, which stays in the parent stack, as in SwiftUI; a Section with no header in
  a stack, which otherwise lays out as a Group, still puts them on one box around its children,
  and so does a Group nested in a framed Group (SwiftUI frames each of its children).
- **A Form lines up only its rows' own titles.** On a desktop width a Form lays out as on macOS: a
  row's title (a LabeledContent's, or a Picker's or TextField's, an empty one too) in a column at
  its trailing edge, on the content's baseline, the content in a column at its leading edge, the
  Form as wide as its rows and centered unless a row fills (a phone width lays it out as
  iOS's inset-grouped list). A row of a Text beside views capped in width, or a LabeledContent of one,
  fills only up to its content, so it leaves the Form centered too, and one capped in height is as
  tall as the larger of the cap and the Text. macOS also lines up the titled controls inside a
  stack row, averaging them over a VStack's rows (`form-nested-title-in-hstack`,
  `form-nested-titles-average`); a long title wraps to leave its row's content its minimum, but
  with a wider content minimum in another row macOS gives the titles more
  (`form-long-title-wider-content-row`); and a control's title does not wrap.
- **A LazyVGrid or LazyHGrid in a nested stack shares it differently.** The lazy grids' tracks,
  spacing, alignment and cells lay out as in SwiftUI (except a Color inside a stack in a cell,
  which takes no height where SwiftUI gives it 10, and an unframed Circle, which is 44 tall
  instead of square), and a lazy grid directly in a stack keeps an even share of it, as SwiftUI's
  does (the stack's length less its spacing, its Spacers' minimum lengths and the fixed-size views
  before the grid, over the views left), even when its siblings take less, the stack's views then
  centered. A grid in a stack that is itself nested takes
  what its siblings leave (`hstack-nested-leaves-room-to-sibling`,
  `hstack-nested-takes-less-than-share`), and beside a rigid view that does not fit, SwiftUI lays
  one column out for the room left and the other for the first share
  (`lazyvgrid-in-hstack-before-fixed`).
- **A Grid shares its width evenly among its Text columns.** Flexible columns and rows, wrapping
  Text, Spacers, Dividers and Groups in a Grid lay out as in SwiftUI, but every column holding a
  Text beside a flexible column is offered the same share, where SwiftUI hands a short Text's
  unused share on to the next (a short Text, a long Text and a filling Color are 59, 95 and 130
  wide on the web, 60, 110 and 114 on macOS), and a Divider with padding, a frame or a background
  still takes no room. A column of views with a `maxWidth` takes its cap, as in SwiftUI, and so
  does a row with a `maxHeight`, except beside a row of Text, where it takes an even share as a
  flexible row does (34 where SwiftUI gives 36 in a Grid 100 tall).
- **A non-uniform scale with a rotation** scales before it rotates (CSS's order for the
  independent `rotate` and `scale` properties), where SwiftUI rotates first. Each alone, and a
  uniform scale with a rotation, match.

The first three would need the layout computed in JavaScript: measure each stack's children and
set their sizes with SwiftUI's sharing rules, as the GTK renderer's `StackSolver` does, instead of
leaving the sharing to flexbox. That is not done. It would take over the browser's layout of every
stack, add a measuring pass on every resize and content change, and the differences are a few
points in uncommon arrangements.

### On a phone (the compact size class)

There, SwiftUI on iOS is the reference: the same test renders each fixture in the compact size class and checks it against the iOS recordings (`../LayoutParity/expected-ios/`). The phone layout is newer than the desktop one, and these differences remain:

- **A Form** is iOS's inset-grouped list (cards 16 points in, rows 20 inside them and at least 52 tall, groups 35 apart), but its rows have no separator lines, and a run of rows outside a Section that is neither the first nor the last has no card.
- **A wrapped Text** in a font size other than the body's keeps the browser's line spacing; at the body size its lines are 22 apart, as on iOS.
- **A padded view that fills** shares a row from its padding, so it gets the padding on top of an even share, where iOS shares the row evenly.
- **Lazy grids** in nested stacks differ as on the desktop.
- **A column too short for its Buttons' wrapped titles** overflows, where iOS shortens some titles to fit.
- **A Form row whose view has a background** is at least 22 points tall, and its background with it; iOS keeps a one-line Menu and its background 20 tall.
- **A Table** shows its first column as a list, as on an iPhone, but a Toggle column there keeps its checkbox style, where iOS draws a switch.

## Deferred

A short tail of perf/exotic work is intentionally left out. None of it affects
cross-platform parity for the shipped element surface.

- **`savePanel`** - no clean universal web mapping (a download needs the bytes up
  front, and the File System Access save picker is Chromium-only). `openPanel`
  ships; `savePanel` is a warn+null stub.
- **Tier 3 lazy virtualization (true windowing)** - opt-in `virtualized:web`.
  Tiers 1-2 (`content-visibility` for offscreen rows + a common-prefix row diff so
  append is O(tail)) ship for every row-bearing container; Tier 3 windowing is the
  only remaining piece, and the only path to Table laziness. Perf, not parity.
- **`onDrag` (drag initiation)** - excluded upstream by design; the drop-reception
  side (`onHover` / `onDrop` / `onDropTargeted`) ships.
