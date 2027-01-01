# ActionUI Node.js Addon — API Reference

## Architecture

```
Node.js (index.js)
    ↓  JSON / type dispatch
N-API Addon (actionui_node.c → actionui.node)   ← self-contained; no runtime framework deps
    ↓  C function calls (statically linked)
ActionUI + ActionUICAdapter + ActionUIAppKitApplication   ← baked into .node at link time
    ↓  Swift API calls
macOS system frameworks                   ← dynamic OS-level deps (Foundation, SwiftUI, AppKit)
```

The compiled code for ActionUI, ActionUICAdapter, and ActionUIAppKitApplication is
embedded directly into `actionui.node` at link time.  No ActionUI files are required
at runtime beyond the addon itself.

For build instructions see **BUILD_GUIDE.md**.

---

## Threading model

`app.run()` calls `[NSApp run]` and **blocks the Node.js main thread** for the lifetime
of the application.  AppKit dispatches all callbacks (lifecycle, window, action) on the
`@MainActor` — the same thread V8 was running on — so `napi_call_function` is safe
inside every callback without a `napi_threadsafe_function`.

Background work (closing windows, triggering termination) must be done from a worker
thread that loads the native addon separately via `require('node-gyp-build')(__dirname)`.
The native library is loaded once per process, but `Init()` runs once per environment:
each worker that requires it gets its own exports and its own state.  Functions that
only call through to C (`appCloseWindow`, `appTerminate`, etc.) are safe to call from
any thread; they dispatch to the main queue internally.

The calls that store a JS callback (`setLogger`, `registerActionHandler`,
`unregisterActionHandler`, `setDefaultActionHandler`, the `appSet...` lifecycle and window
setters, the HostSurface `hostSurfaceRegister`, `hostSurfaceSetDelegate` and `hostSurfaceSetCursor`) and
`appRun` belong to the main thread: ActionUI calls every callback there, with
the main thread's environment. From a worker they throw "... must be called on the main
thread, not in a worker".

---

## Installation

```js
const actionui = require('actionui');            // JS wrapper (recommended)
const native   = require('actionui')._native;   // raw N-API surface (advanced)
```

---

## JS API (`index.js`)

### `Application`

```js
// Singleton — throws Error on a second call in the same process.
const app = new actionui.Application();
const app = new actionui.Application({ name: 'My App' });
const app = new actionui.Application({ name: 'My App', icon: 'icon.icns' });

// If icon is omitted, the default ActionUI icon (shipped with the addon) is used on
// macOS; on Linux, the icon the resource folder's Info.plist names (CFBundleIconFile), if any.

// resourceFolder: where LoadableView names, Image resourceName and WebView script
// resources are looked up before the main bundle (node's). If omitted, the folder
// of the main script, so an app's JSON files can be named without a path.
const app = new actionui.Application({ resourceFolder: path.join(__dirname, 'ui') });

// applicationID: the reverse-DNS ID Linux matches the app's windows to its
// org.example.MyApp.desktop entry by. If omitted, the one in the resource folder's
// Info.plist (CFBundleIdentifier), else one made from the name (com.abracode.actionui.<name>, or
// com.abracode.actionui.app with no name). Nothing on macOS, where the bundle
// identifier serves.
// On Windows it is the AppUserModelID the taskbar groups the app's windows by, under
// their icon (if omitted, one made from the name; none with no name).
const app = new actionui.Application({ name: 'My App', applicationID: 'org.example.MyApp' });

// Retrieve the existing instance from anywhere:
const app = actionui.Application.instance();
```

#### Lifecycle callbacks

All lifecycle setters return `app` for chaining.

```js
app.onWillFinishLaunching(fn)   // fn()
app.onDidFinishLaunching(fn)    // fn()
app.onWillBecomeActive(fn)      // fn()
app.onDidBecomeActive(fn)       // fn()
app.onWillResignActive(fn)      // fn()
app.onDidResignActive(fn)       // fn()
app.onWillTerminate(fn)         // fn()
app.onShouldTerminate(fn)       // fn() → boolean; return false to cancel quit
app.onWindowWillClose(fn)       // fn(window: Window); read its values here, its model goes after
app.onWindowWillPresent(fn)     // fn(window: Window)
// windowWillPresent fires synchronously before makeKeyAndOrderFront.
// Values/states set here appear before the first frame renders.
// Pass null to any setter to deregister.
```

> **Important — register all callbacks before `app.run()`**
>
> All lifecycle handlers must be registered before calling `app.run()`.
> Registration order among the handlers does not matter — each setter is
> independent and simply stores the callback for the next run-loop cycle.
>
> ```js
> app.onWillFinishLaunching(() => { /* ... */ });
> app.onDidFinishLaunching(() => { /* open window, load menus, etc. */ });
> app.run();  // blocks; handlers fire from within [NSApp run]
> ```
>
> **Worker thread gotcha — `g_state` overwrite.**
> The native module uses a process-wide `g_state` pointer for the main thread's
> environment.  When a worker thread loads the same native addon, Node.js calls
> `Init()` again for that worker's V8 environment.  If `g_state` were
> reassigned unconditionally, the worker's blank state would overwrite the main
> thread's registered callbacks, silently preventing all lifecycle events from
> firing.  `Init()` sets `g_state` only once and only on the main thread
> (`if (g_state == NULL && is_main_thread())`, the C adapter's `actionUIIsMainThread`),
> even when a worker loads the addon first, and a worker's exit leaves it alone. Do not
> regress either guard.

#### App control

```js
app.run()          // start NSApplication run loop; blocks and never returns; throws if already running
app.terminate()    // request graceful termination (async, safe from any thread)
```

#### Window management

```js
// Load JSON and present a window.  Returns a Window object.
const window = app.loadAndPresentWindow(url, uuid, title);
// url   — file://, http://, https://, a file path (absolute or in the current folder; converted
//         to file://), or a name among the app's resources ("Root.json"; looked up in the
//         resource folder, then the app bundle or the program's folder)
// uuid  — caller-supplied UUID string; auto-generated if null/undefined
// title — window title string; derived from the URL filename if null/undefined
console.log(window.uuid);

app.closeWindow(window.uuid);   // close by UUID
```

#### Menu bar

```js
app.loadMenuBar();              // install default menu bar only
app.loadMenuBar('menus.json');  // load from a JSON file
app.loadMenuBar('[...]');       // load from an inline JSON string
```

See the [Menu bar JSON schema](#menu-bar-json-schema) section below.

#### File panels

```js
// Open panel — returns array of paths or null if cancelled
const paths = app.openPanel({
    title:                          'Select Files',
    prompt:                         'Open',
    message:                        'Choose files to import',
    identifier:                     'com.myapp.openImages',
    allowedTypes:                   ['json', 'txt', 'public.image'],
    allowsMultiple:                 true,
    canChooseFiles:                 true,   // default true
    canChooseDirectories:           false,  // default false
    directory:                      '/Users/foo/Documents',
    showsHiddenFiles:               false,
    treatsFilePackagesAsDirectories: false,
    canCreateDirectories:           true,
    allowsOtherFileTypes:           false,
});

// Save panel — returns file path string or null if cancelled
const filePath = app.savePanel({
    title:                          'Save Document',
    prompt:                         'Save',
    message:                        'Choose a location',
    identifier:                     'com.myapp.saveDoc',
    allowedTypes:                   ['json'],
    filename:                       'untitled.json',
    directory:                      '/Users/foo/Documents',
    showsHiddenFiles:               false,
    treatsFilePackagesAsDirectories: false,
    canCreateDirectories:           true,
    allowsOtherFileTypes:           false,
});

// Alert — returns the button title clicked
const clicked = app.alert({
    title:   'Confirm',
    message: 'Are you sure?',
    style:   'informational', // 'informational' | 'warning' | 'critical'
    buttons: ['OK', 'Cancel'],
});
```

All parameters are optional.  `allowedTypes` accepts file extensions (`'json'`) and
UTI strings (`'public.image'`).  All three methods block inside `runModal()` and return
synchronously — call them from action handlers or lifecycle callbacks.

#### Remote bridge

Lets child processes read and drive this app's windows over a Unix socket, which is what
an app whose logic runs in short-lived workers needs.  Every request runs on the main
thread against the same model the UI uses, so a worker sees exactly what is on screen.
Requests are answered only while the run loop is running.

```js
const endpoint = app.startRemoteServer();          // or app.startRemoteServer('/tmp/my.sock')
// The path is exported as ACTIONUI_REMOTE_ENDPOINT for processes spawned after this
// call.  Which window a child drives is yours to communicate.
spawn('python3', ['worker.py'],
      { env: { ...process.env, ACTIONUI_WINDOW_UUID: window.uuid } });

app.remoteServerEndpoint;    // the socket path, or null
app.remoteServerToken;       // the token it requires, or null
app.enableRemotePerformAction();  // for a test harness: allow actionui.performAction
app.stopRemoteServer();      // also runs on process exit

// One token per child, on a descriptor, and none in the environment:
app.unexportRemoteToken();               // children spawned from now on inherit no token
const token = app.mintRemoteToken('job-1');  // a token of its own for one child
app.revokeRemoteTokens('job-1');         // when that child's work ends
```

Starting twice throws.  The client a worker uses is `ActionUIRemote/Python/actionui_remote.py`,
importable or runnable with `python3 -m actionui_remote`; the wire contract is
`ActionUIRemote/PROTOCOL.md`.

**Authentication.**  A server started this way always requires a token - the addon exposes no way
to turn that off - so that a process this app did not spawn cannot drive its windows merely by
finding the socket.  `startRemoteServer` exports it as
`ACTIONUI_REMOTE_TOKEN` and mirrors it into `process.env`, and the reference clients send it
without being asked - so the `{ ...process.env }` spawn above needs nothing added, and a worker
writes nothing about tokens at all.  `app.remoteServerToken` is for a host that wants to deliver
it some other way.

**One token per child.**  A token in the environment reaches every child and, for a `node` or
`python3` child, any process of the user through `ps`.  A host that wants neither calls
`unexportRemoteToken()` after starting, then gives each child a token of its own from
`mintRemoteToken(label)` on an inherited descriptor named by `ACTIONUI_REMOTE_TOKEN_FD` (spawn with
a `'pipe'` in `stdio[3]`, write the token and a newline to it, and set the variable to `3`), and
withdraws it with `revokeRemoteTokens(label)` when the child's work ends; a connection that
presented it is refused from then on.  See `ActionUIRemote/PROTOCOL.md` section 10.

**On Windows.**  The server listens on a named pipe (`app.startRemoteServer()` makes a new one for
each start; a chosen name is `\\.\pipe\...`) and exports nothing, so nothing is mirrored into
`process.env` either: give each child the endpoint and a token of its own
(`ActionUIRemote/PROTOCOL.md` section 12):

```js
const endpoint = app.startRemoteServer();
const token = app.mintRemoteToken('job-1');
spawn(process.execPath, ['worker.js'], { env: { ...process.env, ACTIONUI_REMOTE_ENDPOINT: endpoint,
                                               ACTIONUI_REMOTE_TOKEN: token, ACTIONUI_WINDOW_UUID: window.uuid } });
// app.revokeRemoteTokens('job-1') when that child's work ends.
```

`ACTIONUI_REMOTE_TOKEN_FD` is not used on Windows.

Mirroring is not optional bookkeeping.  The framework publishes both variables with `setenv`, and
`process.env` is a snapshot taken at startup that a later `setenv` never reaches, so a child built
from `process.env` would otherwise get neither and be refused with `1006`.

What the token is worth is measured in `PROTOCOL.md` section 10, and it is worth reading before
relying on it: a child's environment is readable by any process of the same user, because `node`
and `python3` do not carry the `CS_RESTRICT` code-signing flag and cannot be made to.  The token
raises the cost of casual access; it is not a security boundary.  A host that needs the token off
`ps` entirely must hand each child its own on an inherited descriptor named by
`ACTIONUI_REMOTE_TOKEN_FD` - the form the shell and Python clients already read.

#### Action handlers

```js
// Register (chainable):
app.action('button.click', (ctx) => {
    console.log(ctx.actionId, ctx.windowUuid, ctx.viewId, ctx.context);
});

// Equivalent explicit form:
app.registerHandler('button.click', fn);
app.unregisterHandler('button.click');
app.setDefaultHandler(fn);   // called when no specific handler is registered
app.setDefaultHandler(null); // clear the default handler
```

### `Window`

```js
// Obtain a Window from app.loadAndPresentWindow(), or construct directly:
const win = new actionui.Window();           // auto-generated UUID
const win = new actionui.Window(uuidString); // explicit UUID

// Construct from a file path (uses loadHostingController, not the app window manager):
const win = actionui.Window.fromFile('/path/to/view.json', uuid, isContentView);
const win = actionui.Window.fromURL('file:///path/to/view.json', uuid, isContentView);

win.uuid      // string — the window's UUID
win.viewPtr   // pointer returned by loadHostingController, or null

// Content size limits of the loaded root element (min == max means fixed size;
// make the hosting window non-user-resizable in that case). null if nothing loaded,
// or on Linux if the window is not on screen (GTK measures a window it shows).
win.contentSizeLimits()  // -> { minWidth, minHeight, maxWidth, maxHeight } or null
```

#### Type-specific setters / getters

```js
win.setInt(viewId, 42)
win.setDouble(viewId, 3.14)
win.setBool(viewId, true)
win.setString(viewId, 'Hello')

const n = win.getInt(viewId)      // number or null
const d = win.getDouble(viewId)   // number or null
const b = win.getBool(viewId)     // boolean or null
const s = win.getString(viewId)   // string or null

// Optional partId (default 0) goes before the value:
win.setInt(viewId, partId, 42)
win.getInt(viewId, partId)
```

#### Generic value access

```js
// Auto-dispatches by JS type (boolean → bool, integer → int, float → double,
// string → string, object/array → JSON)
win.setValue(viewId, 0, { key: 'val' })
const val = win.getValue(viewId)   // parsed from JSON; null if not set
```

#### Element rows

```js
win.setRows(viewId, [['Alice', '30'], ['Bob', '25']])
const rows = win.getRows(viewId)               // [['Alice','30'],['Bob','25']] or null
win.appendRows(viewId, [['Carol', '28']])
win.appendText(viewId, 'more text')            // TextEditor / TextField / SecureField; fires no action
const count = win.getColumnCount(viewId)       // number or null
win.clearRows(viewId)
```

#### Element properties

```js
win.setProperty(viewId, 'disabled', true)
const val = win.getProperty(viewId, 'columns')   // parsed from JSON; null if absent
```

#### Element state

```js
win.setState(viewId, 'isLoading', true)
const loading = win.getState(viewId, 'isLoading')         // parsed from JSON; null if absent
const url     = win.getStateString(viewId, 'url')         // raw string or null
win.setStateFromString(viewId, 'progress', '0.75')
```

#### Element info

```js
const info = win.getElementInfo()
// { 2: 'TextField', 3: 'Button', ... }  — positive view IDs only
```

#### Element origin

```js
const origin = win.getElementOrigin(viewId)
// { source: 'remote', url: 'https://example.com/v.json', trust: 'lessTrusted', parentID: 3 }, or null
// source: 'host' (JSON the host passed in), 'resource' or 'file' (with path), 'remote' (with url).
// parentID, the LoadableView the content was loaded into, is left out for a window's root.
```

An action handler can ask this before acting on what less-trusted content sent.

#### Window model

```js
win.removeWindow()
// Forget the window's model (loaded description, element values and states)
// once the host is done with the window. Afterwards the window is unknown, as
// one never loaded: getElementInfo() is {} and values read null. Loading a
// description for the same UUID starts a new model. Windows that Application
// (ActionUI's own application: ActionUIAppKitApplication on macOS,
// AdwaitaApplication on Linux) presents have their model removed by it after
// they close (after onWindowWillClose); a program with an application of its
// own calls this for each window it is done with.
```

#### Modal dialogs

```js
win.presentModal(jsonString, format, style, onDismissActionId)
// format            — 'json' (default) | 'url'
// style             — actionui.ModalStyle.SHEET | actionui.ModalStyle.FULL_SCREEN_COVER
// onDismissActionId — actionID fired when the modal is dismissed (string or null)
win.dismissModal()

win.presentAlert(title, message, buttons)
// buttons — array of { title, role?, actionId? }
win.presentConfirmationDialog(title, message, buttons)
win.dismissDialog()

win.presentToast(message, duration, actionTitle, actionId)
// duration    — seconds before auto-dismiss (default 4.0)
// actionTitle — optional inline action button title (e.g. 'Undo'); pass with actionId
// actionId    — optional actionID fired when the inline action button is tapped
win.dismissToast()
```

### `ActionContext`

Passed to every action handler.

```js
ctx.actionId    // string  — the registered actionID
ctx.windowUuid  // string  — UUID of the window that triggered the action
ctx.viewId      // BigInt  — view element ID
ctx.viewPartId  // BigInt  — sub-element part ID (0 for most elements)
ctx.context     // parsed JSON object, raw string, or null
```

### Constants

```js
actionui.LogLevel.ERROR    // 0
actionui.LogLevel.WARNING  // 1
actionui.LogLevel.INFO     // 2
actionui.LogLevel.DEBUG    // 3
actionui.LogLevel.VERBOSE  // 4

actionui.ModalStyle.SHEET              // 'sheet'
actionui.ModalStyle.FULL_SCREEN_COVER  // 'fullScreenCover'

actionui.ButtonRole.DEFAULT      // 'default'
actionui.ButtonRole.CANCEL       // 'cancel'
actionui.ButtonRole.DESTRUCTIVE  // 'destructive'
```

### Trust policy

```js
actionui.setTrustPolicy({
    // The trust of content a LoadableView loads from source ({ source, path or url }) inside
    // content of origin parent (null only for a window's root; a LoadableView whose surroundings
    // cannot be told gets a less-trusted parent); byDefault is ActionUI's own decision.
    // A host trusts a file its user picked as a window's own JSON (no parent), say. For the
    // host's own server, list it in configure() instead.
    trust(source, parent, byDefault) {
        return parent === null && source.path === pickedPath ? actionui.Trust.TRUSTED : byDefault;
    },
    // Whether content of origin may do capability: { capability: kind } with, by kind:
    // 'load' { source }, 'openLink' { url }, 'webView' { url } (null for inline html),
    // 'webViewBaseURL' { url }, 'webViewUserScripts', 'webViewPersistentData',
    // 'webViewScriptFile' { path }, 'readLocalFile' { path }, 'playMedia' { url },
    // 'windowTitle', 'presentModal', 'menuCommands', 'action' { actionID },
    // 'hostSurface' { surfaceName }.
    allows(capability, origin, byDefault) { return byDefault; },
});
actionui.setTrustPolicy();   // ActionUI's own policy again
```

For all windows; set it on the main thread (not in a worker) before loading content. A callback left out keeps ActionUI's own decisions for it. The callbacks run on the main thread, often (as elements draw), and should return quickly; one that throws is reported and counts as less trusted, or as a refusal. A window's own ActionUI JSON from a file outside the app's resource folder is less trusted unless the trust callback trusts it, and its LoadableViews then load no local files outside the resource folder. Its elements may read the files directly in its own folder (images and media, say). Rows are judged as the content they are shown in: row text a template places into an address (`"url": "$1"` on a Link, an AsyncImage, a VideoPlayer, a WebView or a LoadableView, or a Table's link and image cells) opens or loads with that content's trust, so a host that sets rows from text it got elsewhere (search results, file names, a server's data) checks the addresses in it first. `test_trust_policy.js` runs both against a real window.

### Configuration

```js
const app = new actionui.Application({ resourceFolder: 'ui' });   // sets the configuration's resourceFolder
actionui.configure({
    trust: { trustedOrigins: ['https://ui.example.com'] },      // the host's own server
    limits: { maximumJSONSize: 32 * 1024 * 1024 },               // the host may raise the limits
});                                                              // before the first window loads
actionui.getConfiguration();   // every key: limits, trust, resourceFolder, addOns
```

For all windows; any thread. Only the keys given change: `limits` (`maximumJSONSize` in bytes, 16 MB; `loadBudget` `{ loads, seconds }`, 256 in 60 s; `maximumNestingDepth`, 16; `maximumDownloadTime`, the seconds one http or https load may take, 120, null for no limit), `trust` (`trustedOrigins`; `remoteImages`, when web images in Markdown load where the ActionUI JSON does not say: "automatic", "on-click" (the default) or "never"; `remoteImagesLimit`, the most an element may ask for, "automatic" by default; `remoteImageOrigins`, https origins whose images load at once where others wait for a click, none by default), `resourceFolder` (a path or null), `addOns` (a section per add-on name). A trusted origin is an https scheme, host and port, nothing more; ActionUI JSON from it is trusted as the app's own, but only where the content around it is trusted, and only by the address it finally came from, so a redirect from the trusted server to another one gives less-trusted content. `configure` throws, changing nothing, for an unknown key, a wrong value, an origin that is not https, or once a window has loaded (the configuration is fixed then). `test_configuration.js` checks it against a real window.

### Module-level helpers

```js
actionui.getVersion()    // ActionUI's version, such as '0.9.0'
actionui.getLastError()  // string or null
actionui.clearError()
```

---

### HostSurface

The `HostSurface` element is a part of a window that the program draws itself (the ActionUIHostSurface add-on;
linked in on macOS, part of `libActionUI.so` on Linux, registered by `new Application()`). ActionUI JSON names it:

```json
{ "type": "HostSurface", "id": 5, "properties": { "surfaceName": "canvas", "idealWidth": 320, "idealHeight": 240 } }
```

The program binds a delegate, any object with some of these methods, to the name. Every method runs on the main
thread, through `napi_make_callback` (so `process.nextTick` and Promise callbacks run after it), and an
exception a method throws is printed:

```js
actionui.setSurfaceDelegate('canvas', {           // or app.setSurfaceDelegate(...)
    created(info) { actionui.setContinuous(info.surfaceId, true); },  // build at info.widthPixels x heightPixels
    changed(info) {},       // a new size or scale
    suspended(info) {},     // off screen (hidden, zero size, occluded window)
    resumed(info) {},
    destroyed(info) {},     // stop using the surface before returning
    frame(surfaceId, timestamp) {
        actionui.presentPixels(surfaceId, pixels, width, height);  // Linux frame sink
    },
    input(surfaceId, event) {},  // pointer, touch, scroll, gestures, keys, focus
    render(surfaceId) {},        // Linux "kind": "gl": draw with GL, GTK's context current
});
```

| Function | Thread | Description |
|---|---|---|
| `setSurfaceDelegate(name, delegate)` | main | Binds `delegate` to every element with that `surfaceName`, now and later. Live surfaces are announced at once; a delegate it replaces gets `destroyed` first. Inside a delegate method, the change takes effect when the outermost callback returns. Throws in a worker. |
| `removeSurfaceDelegate(name)` | main | Unbinds; the delegate gets `destroyed` for its surfaces first. |
| `requestFrame(surfaceId)` | any, workers too | One `frame` at the next display refresh. |
| `setContinuous(surfaceId, on)` | any, workers too | `frame` at every refresh, until the element's `continuous` changes. |
| `setCursor(surfaceId, Cursor.X)` | main | The cursor over the surface; returns whether the surface is alive. |
| `presentPixels(surfaceId, pixels, width, height, { stride = width * 4, format = PixelFormat.RGBA8_PREMULTIPLIED } = {})` | any, workers too | A finished frame for a frame sink. `pixels` is a Buffer, a typed array (`Uint8Array`, `Uint8ClampedArray`, an `ImageData`'s `data`), a DataView or an ArrayBuffer; a typed array over a `SharedArrayBuffer` lets a worker render into memory the main thread shares. The pixels are copied before it returns; the newest frame wins. False when the surface is not a live frame sink. Throws a RangeError for a buffer too short for the frame. |

`info` holds `surfaceId` (new with every `created`; key your state by it; a Number), `windowUuid`, `viewId`,
`kind` (`SurfaceKind`), `handle` (the native handle as a BigInt, or null), the size in points, `scale`, and the
size in pixels. `event` holds `kind` (`InputKind`), `pointerType`, `button`, `pointerId`, `modifiers`
(`Modifiers` bits), `clickCount`, `x` and `y` in points, `deltaX` and `deltaY` (how far the content should move,
positive right and down) with `scrollUnit` and `scrollPhase`, `pressure`, `tiltX`, `tiltY`, and for keys
`keyCode`, `code` (the W3C name, "KeyA") and `text`.

What a surface is:

- `"kind": "sink"` in the ActionUI JSON: a frame sink (`SurfaceKind.FRAME_SINK`) on macOS, Linux and Windows alike. Render at
  the pixel size anywhere (a typed array, a canvas library, WebGPU offscreen) and hand the frames to
  `presentPixels`, from any thread. A script that uses it runs unchanged on all three platforms.
- No kind (or `"native"`): a frame sink on Linux too; on macOS a Metal layer (`SurfaceKind.METAL_LAYER`,
  `handle` is the `CAMetalLayer` pointer) for a native module that draws with Metal, where `presentPixels`
  returns false.
- `"kind": "gl"` (Linux): a GL area (`SurfaceKind.GL_AREA`): draw in `render` with a GL binding.

`example_host_surface.js` animates a frame sink from JavaScript.

---

## Raw N-API surface (`actionui._native`)

The `_native` object exposes every C function directly for advanced use.  Prefer the
JS wrapper classes above; use `_native` only when the wrapper doesn't expose what you
need.

```js
const native = actionui._native;

// Version / errors
native.getVersion()
native.getLastError()
native.clearError()

// Logging
// The callback runs on the main thread, also for a message ActionUI logged on another thread.
native.setLogger((msg, level) => console.log(`[${level}] ${msg}`))
native.setLogger(null)   // clear
native.log(message, native.LOG_INFO)

// Action handlers
native.registerActionHandler(actionId, callback)
native.unregisterActionHandler(actionId)
native.setDefaultActionHandler(callback)

// Remote bridge
native.appStartRemoteServer(path)      // path or null for a per-process default; returns the path
native.appStopRemoteServer()
native.appRemoteServerEndpoint()       // the socket path, or null
native.appRemoteServerToken()          // the token the server requires, or null
native.appRemoteEnablePerformAction() // turn on actionui.performAction; false if no server runs
native.appRemoteUnexportToken()        // remove ACTIONUI_REMOTE_TOKEN from the environment; false if absent
native.appRemoteMintToken(label)       // a new token under label, or null
native.appRemoteRevokeTokens(label)    // withdraw every token minted under label

// Type-specific setters (windowUuid, viewId, partId, value)
native.setIntValue(uuid, viewId, partId, value)
native.setDoubleValue(uuid, viewId, partId, value)
native.setBoolValue(uuid, viewId, partId, value)
native.setStringValue(uuid, viewId, partId, value)

// Type-specific getters → value or null
native.getIntValue(uuid, viewId, partId)
native.getDoubleValue(uuid, viewId, partId)
native.getBoolValue(uuid, viewId, partId)
native.getStringValue(uuid, viewId, partId)

// Generic JSON access
native.setValueFromJSON(uuid, viewId, partId, jsonString)
native.getValueAsJSON(uuid, viewId, partId)              // JSON string or null
native.setValueFromString(uuid, viewId, partId, string)
native.getValueAsString(uuid, viewId, partId)        // string or null

// Element column count
native.getElementColumnCount(uuid, viewId)

// Element rows (JSON strings)
native.getElementRowsJSON(uuid, viewId)
native.clearElementRows(uuid, viewId)
native.setElementRowsJSON(uuid, viewId, rowsJSON)
native.appendElementRowsJSON(uuid, viewId, rowsJSON)
native.appendElementText(uuid, viewId, text)

// Element selection (Table / List; programmatic, fires no action)
native.selectElementRowByIndex(uuid, viewId, index)            // bool: true if a row was selected; out-of-range clears
native.selectElementRowWithContent(uuid, viewId, text, column) // int: 0-based matched row index, or -1; column<0 = any column
native.clearElementSelection(uuid, viewId)

// Element properties (JSON strings)
native.getElementPropertyJSON(uuid, viewId, name)
native.setElementPropertyJSON(uuid, viewId, name, valueJSON)

// Element state (JSON strings)
native.getElementStateJSON(uuid, viewId, key)
native.getElementStateString(uuid, viewId, key)
native.setElementStateJSON(uuid, viewId, key, valueJSON)
native.setElementStateFromString(uuid, viewId, key, value)

// Element info
native.getElementInfoJSON(uuid)   // JSON string: '{"2":"TextField","3":"Button"}'

// Origins and trust policy (main thread only)
native.getElementOriginJSON(uuid, viewId)   // JSON string, or null for no such element
native.setTrustPolicy(trust, allows)        // each a function or null:
//   trust(sourceJSON, parentOriginJSON|null, byDefault) -> 1 trusted, anything else less trusted
//   allows(capabilityJSON, originJSON, byDefault) -> true to allow, anything else refuses

// Configuration (any thread)
native.setConfigurationJSON(json)   // throws with the reason, changing nothing, when refused
native.getConfigurationJSON()       // JSON string with every key

// Modal
native.presentModal(uuid, jsonString, format, style, onDismissActionId)
native.dismissModal(uuid)
native.presentAlert(uuid, title, message, buttonsJSON)
native.presentConfirmationDialog(uuid, title, message, buttonsJSON)
native.dismissDialog(uuid)
native.presentToast(uuid, message, duration, actionTitle, actionId)
native.dismissToast(uuid)

// UI loading (returns viewPtr or null)
native.loadHostingController(url, uuid, isContentView)
// Size limits of the loaded root element content; throws for an unknown window
// (on Linux, also for one not on screen)
native.getContentSizeLimits(uuid) // -> { minWidth, minHeight, maxWidth, maxHeight }

// Window model: forget the window's model once the host is done with it (unknown uuid ignored);
// ActionUI's own application (app*) removes it for the windows it presents, after they close
native.removeWindow(uuid)

// Lifecycle setters (pass null to deregister)
native.appSetWillFinishLaunching(fn)
native.appSetDidFinishLaunching(fn)
native.appSetWillBecomeActive(fn)
native.appSetDidBecomeActive(fn)
native.appSetWillResignActive(fn)
native.appSetDidResignActive(fn)
native.appSetWillTerminate(fn)
native.appSetShouldTerminate(fn)   // fn() → boolean
native.appSetWindowWillClose(fn)   // fn(windowUuid: string)
native.appSetWindowWillPresent(fn) // fn(windowUuid: string)

// App control
native.appSetName(name)
native.appSetApplicationID(id)  // reverse DNS; needed on Linux, the AppUserModelID on Windows, nothing on macOS
native.appSetIcon(absolutePath)
native.appSetResourceFolder(absolutePath)  // or null: the main bundle only; the configuration's resourceFolder, refused once a window has loaded
native.appRun()
native.appTerminate()
native.appLoadAndPresentWindow(url, uuid, title)
native.appCloseWindow(uuid)
native.appLoadMenuBar(jsonString)  // jsonString or null/undefined

// File panels (return JSON string or null)
native.appRunOpenPanel(configJSON)
native.appRunSavePanel(configJSON)
native.appRunAlert(configJSON)

// Log level constants
native.LOG_ERROR    // 0
native.LOG_WARNING  // 1
native.LOG_INFO     // 2
native.LOG_DEBUG    // 3
native.LOG_VERBOSE  // 4
```

---

## Menu bar JSON schema

`app.loadMenuBar(json)` (or `native.appLoadMenuBar(jsonString)`) accepts a JSON array
of `CommandMenu` and `CommandGroup` elements.  The schema is identical to the C API
`actionUIAppLoadMenuBar` described in `PYTHON_EXTENSION_API_REFERENCE.md`.

**CommandMenu** — adds a new top-level menu (inserted before Window and Help):

```json
{
  "type": "CommandMenu",
  "id": 100,
  "properties": { "name": "Tools" },
  "children": [
    {
      "type": "Button",
      "id": 101,
      "properties": {
        "title": "Run Script",
        "actionID": "tools.run",
        "keyboardShortcut": { "key": "r", "modifiers": ["command"] }
      }
    },
    { "type": "Divider", "id": 102 }
  ]
}
```

**CommandGroup** — inserts items into an existing default menu:

```json
{
  "type": "CommandGroup",
  "id": 200,
  "properties": {
    "placement": "after",
    "placementTarget": "help"
  },
  "children": [
    { "type": "Button", "id": 201, "properties": { "title": "About My App", "actionID": "app.about" } }
  ]
}
```

Supported `placementTarget` values:

| Menu | Targets |
|------|---------|
| App | `appInfo`, `appSettings`, `systemServices`, `appVisibility`, `appTermination` |
| File | `newItem`, `saveItem`, `importExport`, `printItem` |
| Edit | `undoRedo`, `pasteboard`, `textEditing`, `textFormatting` |
| View | `toolbar`, `sidebar` |
| Window | `windowSize`, `windowList`, `singleWindowList`, `windowArrangement` |
| Help | `help` |

`placement` values: `"before"`, `"after"`, `"replacing"`.

Button actions are dispatched through the same handler system as UI element actions:

```js
app.loadMenuBar(JSON.stringify([{
    type: 'CommandMenu', id: 1,
    properties: { name: 'Tools' },
    children: [{ type: 'Button', id: 2, properties: {
        title: 'Run', actionID: 'tools.run',
        keyboardShortcut: { key: 'r', modifiers: ['command'] }
    }}]
}]));

app.action('tools.run', (ctx) => console.log('Run clicked!'));
```

---

## Exit handling

`NSApplication.terminate()` calls C `exit()` directly — `app.run()` never returns.
That `exit()` emits no process `exit` event, so a `process.on('exit', fn)` handler never
runs. Do final work (cleanup, a test's report) in `onWillTerminate`, the last callback
before the process ends; exit with `process.exit(1)` there to fail, because AppKit's
`exit(0)` would override `process.exitCode`.

```js
app.onWillTerminate(() => {
    // report results; process.exit(1) on failure
});

app.run();
// never reached
```

---

## Background threads

The main thread is blocked inside `[NSApp run]`.  Use worker threads for any delayed
or background operations (window close sequences, safety timers, etc.).

```js
const { Worker, isMainThread, workerData } = require('worker_threads');

if (!isMainThread) {
    // Worker branch — runs when this file is loaded as a worker
    const native = require('node-gyp-build')(__dirname);

    function sleep(ms) {
        Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
    }

    sleep(workerData.delayMs);
    native.appCloseWindow(workerData.uuid);
    sleep(500);
    native.appTerminate();
    return;
}

// Main thread
const app = new actionui.Application({ name: 'My App' });
app.onDidFinishLaunching(() => {
    const win = app.loadAndPresentWindow('./view.json', null, 'My Window');

    new Worker(__filename, {
        workerData: { uuid: win.uuid, delayMs: 2000 }
    });
});

app.run();
```

`appCloseWindow` and `appTerminate` in the native layer dispatch to the main queue
internally, so calling them from a worker thread is safe.

---

## Naming conventions

### N-API (`_native`) layer

| Element | Convention | Example |
|---------|-----------|---------|
| Functions | camelCase, no prefix | `setIntValue`, `appRun` |
| App-control functions | `app` prefix + PascalCase | `appLoadAndPresentWindow` |
| Log level constants | `LOG_` prefix + UPPER_SNAKE | `LOG_INFO` |

### JS wrapper layer

| Element | Convention | Example |
|---------|-----------|---------|
| Classes | PascalCase | `Application`, `Window`, `ActionContext` |
| Methods | camelCase | `loadAndPresentWindow`, `getState` |
| Constants (objects) | PascalCase keys | `LogLevel.INFO`, `ModalStyle.SHEET` |

---

## See Also

- **BUILD_GUIDE.md** — build instructions, architecture, framework setup
- **PYTHON_EXTENSION_API_REFERENCE.md** (ActionUIPython) — C API reference and menu bar schema
- **test_native.js** — N-API surface reachability smoke test (no run loop)
- **test_app_api.js** — JS wrapper API surface and lifecycle registration smoke test
- **test_app_lifecycle.js** — full lifecycle integration test (real NSApplication run loop)
- **test_menu_bar.js** — menu bar integration test (custom menus, action dispatch)
- **test_worker_guard.js** - callback setters and appRun throw in a worker; the main thread keeps working (no run loop)
- **test_action_id_lookup.js** - action ids from ActionUI JSON such as `constructor` and `__proto__` reach the host's handlers, never a built-in function (real NSApplication run loop)
