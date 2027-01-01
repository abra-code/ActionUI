# ActionUI Python Extension — API Reference

## Adapters

Two static frameworks expose ActionUI to non-Swift callers via C-linkage
(`@c`) functions.

**ActionUICAdapter** — element value, state, action handler, and UI-loading
API.  `ActionUIC.h` defines the types (enums, callback typedefs) and a prototype for each
function; Swift also generates the declarations into `ActionUICAdapter-Swift.h`.

**ActionUIAppKitApplication** — NSApplication lifecycle, window management, and
menu bar construction.  `ActionUIApp.h` defines the three callback typedefs and a prototype
for each function; Swift also generates the declarations into `ActionUIAppKitApplication-Swift.h`.

Both kinds of header compile as plain C, C++ or Objective-C. A client may include the
hand-written headers alone, or with the generated ones: the build fails if the two declarations
of a function disagree.

**On Android** the guest module (`ActionUIAndroid/guest`) builds `libactionui.so`, which
exports the same functions over the Kotlin library, for app logic in C or Rust that
`ActionUIGuestActivity` loads and starts. It shows one window. The functions that change a
window's structure (`actionUIInsertElement`, `actionUIInsertRow`, `actionUIRemoveElement`),
report origins, element info or content limits, set the trust policy, load a menu bar, run
panels, start the remote server, load into a host window or terminate the app log that they
are not available on Android and set the last error.

For build instructions see **BUILD.md**.

---

## C API — ActionUICAdapter

### Version

```c
char* actionUIGetVersion(void);
// Returns ActionUI's version as a heap string, such as "0.9.0" (the release tag
// without its "v"). Free with actionUIFreeString().
```

### Logging

```c
void actionUISetLogger(ActionUILoggerCallback callback);
void actionUILog(const char* message, ActionUILogLevel level);
```

The logger callback runs on the main thread only. A message logged on another thread is passed to
the main thread first.

### String memory management

```c
void actionUIFreeString(char* str);
// Free a heap string returned by any actionUI getter. Backed by free(3).
```

### Error handling

```c
char* actionUIGetLastError(void);   // NULL if no error; free with actionUIFreeString
void  actionUIClearError(void);
// The last error is per thread: it is the error of the calling thread's most recent call.
```

### Action handlers

```c
bool actionUIRegisterActionHandler(const char* actionID,
                                   ActionUIActionHandler handler);
bool actionUIUnregisterActionHandler(const char* actionID);
void actionUISetDefaultActionHandler(ActionUIActionHandler handler);
void actionUIRemoveDefaultActionHandler(void);
```

### Element value — JSON

```c
bool  actionUISetElementValueJSON(const char* windowUUID, int64_t viewID,  int64_t viewPartID
                                  const char* valueJSON);
char* actionUIGetElementValueJSON(const char* windowUUID, int64_t viewID,
                                  int64_t viewPartID);
```

### Element value — string

```c
bool  actionUISetElementValueString(const char* windowUUID, int64_t viewID,
                                    const char* valueString, int64_t viewPartID);
char* actionUIGetElementValueString(const char* windowUUID, int64_t viewID,
                                    int64_t viewPartID);
```

### Element value — type-specific

```c
bool actionUISetIntValue   (const char* windowUUID, int64_t viewID, int64_t value, int64_t viewPartID);
bool actionUISetDoubleValue(const char* windowUUID, int64_t viewID, double  value, int64_t viewPartID);
bool actionUISetBoolValue  (const char* windowUUID, int64_t viewID, bool    value, int64_t viewPartID);
bool actionUISetStringValue(const char* windowUUID, int64_t viewID, const char* value, int64_t viewPartID);

bool  actionUIGetIntValue   (const char* windowUUID, int64_t viewID, int64_t viewPartID, int64_t* out);
bool  actionUIGetDoubleValue(const char* windowUUID, int64_t viewID, int64_t viewPartID, double*  out);
bool  actionUIGetBoolValue  (const char* windowUUID, int64_t viewID, int64_t viewPartID, bool*    out);
char* actionUIGetStringValue(const char* windowUUID, int64_t viewID, int64_t viewPartID);
```

### Element column count

```c
int64_t actionUIGetElementColumnCount(const char* windowUUID, int64_t viewID);
```

### Element rows

```c
char* actionUIGetElementRowsJSON   (const char* windowUUID, int64_t viewID);
void  actionUIClearElementRows     (const char* windowUUID, int64_t viewID);
bool  actionUISetElementRowsJSON   (const char* windowUUID, int64_t viewID, const char* rowsJSON);
bool  actionUIAppendElementRowsJSON(const char* windowUUID, int64_t viewID, const char* rowsJSON);
// JSON format: [["cell1","cell2"],["cell3","cell4"],...]
bool  actionUIAppendElementText    (const char* windowUUID, int64_t viewID, const char* text);
// Appends to a String value (TextEditor, TextField, SecureField); fires no action
```

### Element selection (Table / List; programmatic, fires no action)

```c
// Select by 0-based index; out-of-range clears the selection. Returns true if a row was selected.
bool    actionUISelectElementRowByIndex    (const char* windowUUID, int64_t viewID, int64_t index);
// Select the first row whose column equals text (exact). column < 0 matches any column.
// Returns the 0-based matched row index, or -1 if no row matched.
int64_t actionUISelectElementRowWithContent(const char* windowUUID, int64_t viewID,
                                            const char* text, int64_t column);
void    actionUIClearElementSelection      (const char* windowUUID, int64_t viewID);
```

### Element properties

```c
char* actionUIGetElementPropertyJSON(const char* windowUUID, int64_t viewID,
                                     const char* propertyName);
bool  actionUISetElementPropertyJSON(const char* windowUUID, int64_t viewID,
                                     const char* propertyName, const char* valueJSON);
```

### Element state

```c
char* actionUIGetElementStateJSON     (const char* windowUUID, int64_t viewID, const char* key);
char* actionUIGetElementStateString   (const char* windowUUID, int64_t viewID, const char* key);
bool  actionUISetElementStateJSON     (const char* windowUUID, int64_t viewID, const char* key, const char* valueJSON);
bool  actionUISetElementStateFromString(const char* windowUUID, int64_t viewID, const char* key, const char* value);
```

### Element info

```c
char* actionUIGetElementInfoJSON(const char* windowUUID);
// JSON format: {"2":"TextField","3":"Button",...}  (positive view IDs only)
```

### Origins and trust policy

```c
char* actionUIGetElementOrigin(const char* windowUUID, int64_t viewID);
// Where the element's content came from, as JSON:
//   {"source":"remote","url":"https://example.com/v.json","trust":"lessTrusted","parentID":3}
// "source": "host" (JSON the host passed in), "resource" or "file" (with "path"), "remote" (with "url").
// "trust": "trusted" or "lessTrusted". "parentID": the LoadableView it was loaded into; left out for a
// window's root. NULL (error set) when the window has no such element.

typedef ActionUITrust (*ActionUITrustCallback)(const char* sourceJSON, const char* parentOriginJSON, ActionUITrust byDefault);
typedef bool (*ActionUICapabilityCallback)(const char* capabilityJSON, const char* originJSON, bool byDefault);
void actionUISetTrustPolicy(ActionUITrustCallback trust, ActionUICapabilityCallback allows);
// The host's trust policy, for all windows. Each callback gets ActionUI's own decision and returns the
// one to use; NULL keeps ActionUI's own decisions for that part, both NULL restore ActionUI's policy.
// trust: the trust of content loaded from sourceJSON inside content of parentOriginJSON (NULL only for a
//   window's root; a LoadableView whose surroundings cannot be told gets a less-trusted parent); only ActionUITrustTrusted means trusted.
// allows: whether content of originJSON may do capabilityJSON, {"capability": kind} with, by kind:
//   "load" {"source"}, "openLink" {"url"}, "webView" {"url"} (null for inline html),
//   "webViewBaseURL" {"url"}, "webViewUserScripts", "webViewPersistentData",
//   "webViewScriptFile" {"path"}, "readLocalFile" {"path"}, "playMedia" {"url"}, "windowTitle", "presentModal",
//   "menuCommands", "action" {"actionID"}, "hostSurface" {"surfaceName"}.
// Set it before loading content. Called on the main thread, often (as elements draw).
```

A window's own ActionUI JSON is classified like any other: one from a file outside the app's resource folder is less trusted unless the trust callback trusts it, and its LoadableViews then load no local files outside the resource folder. Its elements may read the files directly in its own folder (images and media, say). Rows are judged as the content they are shown in: row text a template places into an address (`"url": "$1"` on a Link, an AsyncImage, a VideoPlayer, a WebView or a LoadableView, or a Table's link and image cells) opens or loads with that content's trust, so a host that sets rows from text it got elsewhere (search results, file names, a server's data) checks the addresses in it first.

### Configuration

```c
bool actionUISetConfigurationJSON(const char* configurationJSON);
// ActionUI's configuration, for all windows, as JSON; every key is optional and the rest keep their values:
//   {"limits": {"maximumJSONSize": 16777216,                  // bytes of ActionUI JSON one load takes
//               "loadBudget": {"loads": 256, "seconds": 60},  // LoadableView loads per window in any span
//               "maximumNestingDepth": 16,                    // LoadableViews inside LoadableViews
//               "maximumDownloadTime": 120},                  // seconds one http or https load may take (null: no limit)
//    "trust": {"trustedOrigins": ["https://ui.example.com"],  // servers whose ActionUI JSON is trusted
//              "remoteImages": "on-click",                    // when web images in Markdown load, where the JSON does not say
//              "remoteImagesLimit": "automatic",              // the most an element may ask for: "automatic", "on-click", "never"
//              "remoteImageOrigins": []},                     // https origins whose images load at once where others wait for a click
//    "resourceFolder": "/path/to/resources",                  // or null; actionUIAppSetResourceFolder sets it too
//    "addOns": {"SomeAddOn": {}}}                             // a section per add-on
// Set it before the first window loads its ActionUI JSON; it is fixed after that. False (error set,
// nothing changed) for JSON that is not valid, an unknown key, a wrong value, an origin that is not
// https, or a configuration already fixed. The host may raise the limits above the defaults.
// Python: _actionui.set_configuration_json(json) raises RuntimeError when refused.

char* actionUIGetConfigurationJSON(void);
// The configuration in effect, as JSON with every key. Python: _actionui.get_configuration_json().
```

A trusted origin is an https scheme, host and port, nothing more (no path). ActionUI JSON from it is trusted as the app's own, but only where the content around it is trusted (a window's root, or a LoadableView in trusted content), and only by the address it finally came from: a redirect from the trusted server to another one gives less-trusted content.

### Window model

```c
void actionUIRemoveWindow(const char* windowUUID);
// Forgets the window's model (loaded description, element values and states)
// once the host is done with the window. Afterwards the window is unknown, as
// one never loaded; loading a description for the UUID again starts a new
// model. An unknown windowUUID is ignored. Synchronous. Windows presented by
// ActionUI's own application (actionUIApp*: ActionUIAppKitApplication on macOS,
// AdwaitaApplication on Linux) have their model removed by it after they close;
// a program with an application of its own calls this for each window it is
// done with.
```

### UI loading

```c
void* actionUILoadHostingControllerFromURL(const char* urlString,
                                           const char* windowUUID,
                                           bool        isContentView);
// Accepts file:// (local) and http(s):// (remote) URLs.
// Returns retained NSHostingController on macOS.  Caller owns the object.

bool actionUIGetContentSizeLimits(const char* windowUUID,
                                  double* outMinWidth,  double* outMinHeight,
                                  double* outMaxWidth,  double* outMaxHeight);
// Size limits of the loaded root element content (macOS, and on Linux a window
// on screen): minimum for a zero size proposal (GTK's minimum on Linux),
// maximum for an infinite one. Flexible axes report a very large maximum; a
// fixed root frame reports min == max (make the hosting window
// non-user-resizable). Out params may be NULL. Returns false with an error
// set when the window is unknown, or on Linux not on screen. On macOS, call
// after actionUILoadHostingControllerFromURL.
```

---

## C API — ActionUIAppKitApplication

### Callback types (`ActionUIApp.h`)

```c
// No-argument void callback for simple lifecycle events.
typedef void (*ActionUIAppLifecycleHandler)(void);

// Return true to allow termination, false to cancel.
typedef bool (*ActionUIAppShouldTerminateHandler)(void);

// Fired when a tracked window is about to close.
// windowUUID — the UUID passed to actionUIAppLoadAndPresentWindow.
typedef void (*ActionUIAppWindowHandler)(const char* windowUUID);
```

### Lifecycle handler registration

```c
void actionUIAppSetWillFinishLaunchingHandler(ActionUIAppLifecycleHandler handler);
void actionUIAppSetDidFinishLaunchingHandler (ActionUIAppLifecycleHandler handler);
void actionUIAppSetWillBecomeActiveHandler   (ActionUIAppLifecycleHandler handler);
void actionUIAppSetDidBecomeActiveHandler    (ActionUIAppLifecycleHandler handler);
void actionUIAppSetWillResignActiveHandler   (ActionUIAppLifecycleHandler handler);
void actionUIAppSetDidResignActiveHandler    (ActionUIAppLifecycleHandler handler);
void actionUIAppSetWillTerminateHandler      (ActionUIAppLifecycleHandler handler);
void actionUIAppSetShouldTerminateHandler    (ActionUIAppShouldTerminateHandler handler);
void actionUIAppSetWindowWillCloseHandler    (ActionUIAppWindowHandler handler);
void actionUIAppSetWindowWillPresentHandler  (ActionUIAppWindowHandler handler);
// windowUUID — same UUID passed to actionUIAppLoadAndPresentWindow.
// Fires synchronously before makeKeyAndOrderFront; values set here appear
// before the first frame renders.  Pass NULL to deregister.
// Pass NULL to any setter to deregister.
```

### App name

```c
void actionUIAppSetName(const char* name);
// Set the application name shown in the menu bar (About, Hide, Quit).
// Also patches Bundle.main CFBundleName so macOS displays the correct
// bold title in the app menu (works around Python.app bundle identity).
// Must be called before actionUIAppRun().
```

### App application ID

```c
void actionUIAppSetApplicationID(const char* applicationID);
// The reverse-DNS application ID ("org.example.App"), which Linux needs: the
// desktop matches the app's windows to its <applicationID>.desktop entry by it.
// Unset, one is made from the name. Does nothing on macOS, where the bundle
// identifier serves. On Windows it is the AppUserModelID the taskbar groups the
// app's windows by, under their icon (unset, one made from the name; set before the run).
// Python: _actionui.app_set_application_id(id); Application(application_id=...).
// Must be called before actionUIAppRun().
```

### App icon

```c
void actionUIAppSetIcon(const char* path);
// Set the application icon (Dock + About panel).
// path — filesystem path to an image file (PNG, ICNS, TIFF, etc.).
// Loads the image via NSImage(contentsOfFile:) and sets
// NSApplication.shared.applicationIconImage.
// Must be called before actionUIAppRun() for the icon to appear on launch.
```

### App resource folder

```c
void actionUIAppSetResourceFolder(const char* path);
// The folder of the app's resources: LoadableView names, Image resourceName
// and WebView userScript resourceName are looked up there first, then in the
// main bundle (Python's own, for a script). NULL: the main bundle only.
// The configuration's "resourceFolder": refused (logged) once a window has loaded.
// Python: _actionui.app_set_resource_folder(path_or_None); Application sets
// it to the main script's folder unless given resource_folder.
```

### App preferences, folders and resource files

```c
char *actionUIAppGetPreference(const char *key);
bool actionUIAppSetPreference(const char *key, const char *value);
char *actionUIAppGetResourceFolder(void);
char *actionUIAppGetDataFolder(void);
char *actionUIAppReadResource(const char *name, ptrdiff_t *outLength);
// For app logic in another language (Rust: actionui::preferences and
// actionui::places). Any thread. A returned string is freed with actionUIFreeString.
// - Preferences: strings by key in UserDefaults.standard, shared with the app's
//   Swift code. A NULL value removes the key. A number stored by other code reads
//   as its text, other values as NULL. NULL when there is none, false for a NULL
//   or empty key.
// - The resource folder: the one actionUIAppSetResourceFolder set, else the app
//   bundle's resources.
// - The data folder: Application Support, made if needed (on macOS outside an
//   app sandbox, a folder in it named after the bundle identifier). NULL when it
//   cannot be made (the reason is logged).
// - A resource file: the bytes of a file by its name with its extension (a name
//   with "/" is refused), from the resource folder, then the app bundle. A NUL
//   follows them, so actionUIFreeString frees them; *outLength (may be NULL) is
//   their count without it. NULL and *outLength 0 when there is no such file.
// - Android (the guest shell): preferences in the app's default
//   SharedPreferences, shared with its Kotlin code; the data folder is the app's
//   files folder; the resource folder is NULL unless set, since an app's
//   resources are its assets, not a folder. A resource file comes from the
//   resource folder when one is set, else from the app's assets/ folder.
// - Linux and Windows: preferences and folders as ActionUIApp.h describes. A
//   resource file comes from the resource folder: on Linux the host's, else the
//   program's folder; on Windows the host's alone, else the program's Resources
//   folder, then the program's folder.
// Python: not wrapped; a script keeps its own files.
```

### App control

```c
void actionUIAppRun(void);
// Start the NSApplication run loop.  Blocks until the app terminates.
// Must be called from the main thread.
// Installs the default menu bar (App, File, Edit, Window, Help) automatically
// in applicationWillFinishLaunching if no menu bar has been loaded.
// Activates the app and brings windows to front in applicationDidFinishLaunching.

void actionUIAppTerminate(void);
// Request graceful termination (equivalent to Cmd-Q).
// Dispatches asynchronously to the main thread; safe to call from any thread.
```

### Remote bridge

```c
bool actionUIAppStartRemoteServer(const char* socketPath);
// Start the out-of-process bridge, so child processes can read and drive this
// app's windows.  Pass NULL for a per-process default path in the user's
// temporary directory.  On success the path is exported as
// ACTIONUI_REMOTE_ENDPOINT, so processes spawned afterwards inherit it.
// Returns false if a server is already running or the socket could not be
// created; the reason is logged.  Safe to call from any thread.

void actionUIAppStopRemoteServer(void);
// Stop the server, remove its socket, and unset ACTIONUI_REMOTE_ENDPOINT.
// Does nothing when no server is running.  Safe to call from any thread.

const char* actionUIAppRemoteServerEndpoint(void);
// The running server's socket path, or NULL.  Owned by the framework and valid
// until the next start or stop; copy it if you keep it.

bool actionUIAppRemoteEnablePerformAction(void);
// Turn on actionui.performAction, which fires an element's action as a click
// would, for a test harness.  Off until called; ends with the server.  False
// when no server is running.
```

The wire contract is `ActionUIRemote/PROTOCOL.md`; the client a child process
uses is `ActionUIRemote/Python/actionui_remote.py`, importable or runnable with
`python3 -m actionui_remote`.

### Window operations

```c
void actionUIAppLoadAndPresentWindow(const char* urlString,
                                     const char* windowUUID,
                                     const char* title);
// Load an ActionUI JSON view and present it in a new window.
// urlString  — file:// or http(s):// URL of the ActionUI JSON definition, an
//              absolute path, or the name of a file among the app's resources
//              ("Root.json"): on Apple systems the resource folder, then the
//              app bundle's; on Linux the resource folder, then the program's
//              folder; on Windows the resource folder, then the program's
//              Resources folder and its folder; on Android the app's assets.
//              A name found in none of them opens no window and logs an error.
// windowUUID — caller-supplied UUID for all subsequent value/state operations.
// title      — window title; pass NULL to derive from the URL filename.

void actionUIAppLoadAndPresentWindowFromJSON(const char* jsonString,
                                             const char* windowUUID,
                                             const char* title);
// Same as actionUIAppLoadAndPresentWindow, for an ActionUI JSON definition the
// caller already holds in memory (for example one compiled into the program).
// title — window title; pass NULL to use the application's name.
// File paths inside the definition are not resolved against any base location.

void actionUIAppCloseWindow(const char* windowUUID);
// Close the window identified by windowUUID.
// windowWillClose handler fires before the window is removed from the registry.
// The window's model is removed after the handler returns: read its values there.
```

### Menu bar

```c
void actionUIAppLoadMenuBar(const char* jsonString);
// Install the default menu bar and optionally apply custom commands from JSON.
// Pass NULL to install only the default menu bar (App, File, Edit, Window, Help).
//
// jsonString is a JSON array of CommandMenu and/or CommandGroup elements:
//
//   CommandMenu — adds a new top-level menu (inserted before Window and Help):
//   {
//     "type": "CommandMenu",
//     "id": 100,
//     "properties": { "name": "Tools" },
//     "children": [
//       { "type": "Button", "id": 101, "properties": {
//           "title": "Run Script", "actionID": "tools.run",
//           "keyboardShortcut": { "key": "r", "modifiers": ["command"] }
//       }},
//       { "type": "Divider", "id": 102 }
//     ]
//   }
//
//   CommandGroup — inserts/replaces items in an existing default menu:
//   {
//     "type": "CommandGroup",
//     "id": 200,
//     "properties": {
//       "placement": "after",          // "before", "after", or "replacing"
//       "placementTarget": "newItem"   // see placement targets below
//     },
//     "children": [...]
//   }
//
// Supported placementTarget values:
//   App menu:    appInfo, appSettings, systemServices, appVisibility, appTermination
//   File menu:   newItem, saveItem, importExport, printItem
//   Edit menu:   undoRedo, pasteboard, textEditing, textFormatting
//   View menu:   toolbar, sidebar
//   Window menu: windowSize, windowList, singleWindowList, windowArrangement
//   Help menu:   help
//
// Button children support:
//   "title"            — menu item title (required)
//   "actionID"         — dispatched through ActionUIModel action handlers
//   "keyboardShortcut" — { "key": "t", "modifiers": ["command", "shift"] }
//
// Uses the same schema as ActionUI's SwiftUI CommandMenu/CommandGroup.
```

### File panels

```c
char* actionUIAppRunOpenPanel(const char* configJSON);
// Run an NSOpenPanel with optional JSON configuration.
// Returns a JSON array of selected file paths: ["/path/a.json","/path/b.json"]
// Returns NULL if the user cancelled.  Free result with actionUIFreeString().
//
// configJSON is a JSON object (all fields optional):
// {
//   "title": "Select Files",
//   "prompt": "Open",
//   "message": "Choose files to import",
//   "identifier": "com.myapp.openImages",
//   "allowedContentTypes": ["json", "txt", "public.image"],
//   "allowsMultipleSelection": true,
//   "canChooseDirectories": false,
//   "canChooseFiles": true,
//   "directoryURL": "/Users/foo/Documents",
//   "showsHiddenFiles": false,
//   "treatsFilePackagesAsDirectories": false,
//   "canCreateDirectories": true,
//   "allowsOtherFileTypes": false
// }
// Pass NULL for default configuration.

char* actionUIAppRunSavePanel(const char* configJSON);
// Run an NSSavePanel with optional JSON configuration.
// Returns the chosen file path as a string, or NULL if cancelled.
// Free result with actionUIFreeString().
//
// Accepts the same config keys as actionUIAppRunOpenPanel, plus:
//   "nameFieldStringValue": "untitled.json"  — default filename
// (allowsMultipleSelection, canChooseDirectories, canChooseFiles are ignored)
```

---

## Python API (`actionui.py`)

### Application

```python
import actionui

app = actionui.Application()                  # singleton — raises RuntimeError on second call
app = actionui.Application(name="My App")     # set the app name in the menu bar
app = actionui.Application(icon="icon.png")   # custom icon (Dock + About panel)
app = actionui.Application(name="My App", icon="icon.png")  # both
# If icon is omitted, the default ActionUI icon (shipped with the module) is used on
# macOS; on Linux, the icon the resource folder's Info.plist names (CFBundleIconFile), if any.
app = actionui.Application(resource_folder="ui")  # where the app's resources are
# resource_folder: where LoadableView names, Image resourceName and WebView script
# resources are looked up before the main bundle (Python's). If omitted, the folder
# of the main script, so an app's JSON files can be named without a path. A
# relative resource_folder is taken from the current directory, not the script's.
app = actionui.Application(name="My App", application_id="org.example.MyApp")
# application_id: the reverse-DNS ID Linux matches the app's windows to its
# org.example.MyApp.desktop entry by. If omitted, the one in the resource folder's
# Info.plist (CFBundleIdentifier), else one made from the name (com.abracode.actionui.<name>, or
# com.abracode.actionui.app with no name). Nothing on macOS, where the bundle
# identifier serves.
# On Windows it is the AppUserModelID the taskbar groups the app's windows by, under
# their icon (if omitted, one made from the name; none with no name).
```

Create the Application, and register or change every handler (actions, the default
handler, the logger callback, lifecycle decorators), on the main thread, as in the Node
and Rust bindings. Off it, the constructor, `register_handler`, `unregister_handler` and
the lifecycle decorators other than `window_will_close` and `window_will_present` raise
RuntimeError and change nothing, as do the `_actionui` calls that store a callback.
Calls that only read or set values work from any thread.

#### Lifecycle decorators

```python
@app.will_finish_launching
def _(): ...

@app.did_finish_launching
def _(): ...

@app.will_become_active
def _(): ...

@app.did_become_active
def _(): ...

@app.will_resign_active
def _(): ...

@app.did_resign_active
def _(): ...

@app.will_terminate
def _(): ...

@app.should_terminate
def _() -> bool:
    return True   # return False to cancel

@app.window_will_close
def _(window: Window): ...   # read the window's values here; its model goes after

@app.window_will_present
def _(window: Window): ...
# Fires synchronously before makeKeyAndOrderFront.
# Values/states set here are applied before the first frame renders.
```

#### App control

```python
app.run()          # start NSApplication run loop; blocks and never returns; raises RuntimeError if already running or off the main thread
app.terminate()    # request graceful termination (async, any thread)
```

#### Menu bar

```python
# Install default menu bar only (also happens automatically on app.run()):
app.load_menu_bar()

# Load custom commands from a JSON file:
app.load_menu_bar("menus.json")

# Load custom commands from an inline JSON string:
app.load_menu_bar('[{"type": "CommandMenu", "id": 100, ...}]')
```

The JSON uses the same `CommandMenu` / `CommandGroup` schema as SwiftUI
commands.  `CommandMenu` adds a new top-level menu; `CommandGroup` inserts
items into existing default menus using `placement` + `placementTarget`.

Button children with `actionID` are dispatched through the same action handler
system as UI button clicks:

```python
app.load_menu_bar('[{"type":"CommandMenu","id":1,"properties":{"name":"Tools"},'
                   '"children":[{"type":"Button","id":2,"properties":'
                   '{"title":"Run","actionID":"tools.run",'
                   '"keyboardShortcut":{"key":"r","modifiers":["command"]}}}]}]')

@app.action("tools.run")
def on_run(ctx):
    print("Run clicked!")
```

#### File panels

```python
# Open panel — returns list of paths or None if cancelled
paths = app.open_panel(
    title="Select Files",
    prompt="Open",
    message="Choose files to import",
    identifier="com.myapp.openImages",
    allowed_types=["json", "txt", "public.image"],
    allows_multiple=True,
    can_choose_files=True,         # default True
    can_choose_directories=False,  # default False
    directory="/Users/foo/Documents",
    shows_hidden_files=False,
    treats_file_packages_as_directories=False,
    can_create_directories=True,
    allows_other_file_types=False,
)

# Save panel — returns file path or None if cancelled
path = app.save_panel(
    title="Save Document",
    prompt="Save",
    message="Choose a location",
    identifier="com.myapp.saveDoc",
    allowed_types=["json"],
    filename="untitled.json",
    directory="/Users/foo/Documents",
    shows_hidden_files=False,
    treats_file_packages_as_directories=False,
    can_create_directories=True,
    allows_other_file_types=False,
)
```

All parameters are keyword-only and optional.  `allowed_types` accepts file
extensions (`"json"`) and UTI strings (`"public.image"`).  Both methods block
inside `runModal()` and return results synchronously — call them from action
handlers or lifecycle callbacks while the run loop is active.

#### Window management

```python
# Load JSON and present a window.  Returns a Window object.
window = app.load_and_present_window(
    url,              # file://, http://, https://, a file path (absolute or in the
                      # current folder), or a name among the app's resources ("Root.json")
    window_uuid=None, # auto-generated UUID if omitted
    title=None,       # window title; derived from filename if omitted
)
print(window.uuid)

app.close_window(window.uuid)  # close by UUID
```

#### Remote bridge

Lets child processes read and drive this app's windows over a Unix socket,
which is what an app whose logic runs in short-lived workers needs.  Every
request runs on the main thread against the same model the UI uses, so a worker
sees exactly what is on screen.  Requests are answered only while the run loop
is running.

```python
endpoint = app.start_remote_server()      # or app.start_remote_server("/tmp/my.sock")
# The path is exported as ACTIONUI_REMOTE_ENDPOINT for processes spawned after
# this call.  Which window a child drives is yours to communicate.
subprocess.run(["python3", "worker.py"],
               env={**os.environ, "ACTIONUI_WINDOW_UUID": window.uuid})

app.remote_server_endpoint    # the socket path, or None
app.remote_server_token       # the token it requires, or None
app.enable_remote_perform_action()  # for a test harness: allow actionui.performAction
app.stop_remote_server()      # also runs at interpreter exit

# One token per child, on a descriptor, and none in the environment:
app.unexport_remote_token()             # children spawned from now on inherit no token
token = app.mint_remote_token("job-1")  # a token of its own for one child
app.revoke_remote_tokens("job-1")       # when that child's work ends
```

**Authentication.**  A server started this way always requires a token - the
extension exposes no way to turn that off - so that a process this app did not
spawn cannot drive its windows merely by finding the socket.
`start_remote_server` exports it as `ACTIONUI_REMOTE_TOKEN` and mirrors it into
`os.environ`, and `actionui_remote` sends it without being asked - so the
`env={**os.environ, ...}` spawn above needs nothing added, and a worker writes
nothing about tokens at all.  `app.remote_server_token` is for a host that wants
to deliver it some other way.

**One token per child.**  A token in the environment reaches every child and,
for a `python3` or `node` child, any process of the user through `ps`.  A host
that wants neither calls `unexport_remote_token()` after starting, then gives
each child a token of its own from `mint_remote_token(label)` on an inherited
descriptor named by `ACTIONUI_REMOTE_TOKEN_FD` (the docstring of
`unexport_remote_token` shows the `pass_fds` spawn), and withdraws it with
`revoke_remote_tokens(label)` when the child's work ends; a connection that
presented it is refused from then on.  See `ActionUIRemote/PROTOCOL.md` section 10.

**On Windows.**  The server listens on a named pipe (`app.start_remote_server()`
makes a new one for each start; a chosen name is `\\.\pipe\...`) and exports
nothing, so nothing is mirrored into `os.environ` either: give each child the
endpoint and a token of its own (`ActionUIRemote/PROTOCOL.md` section 12):

```python
endpoint = app.start_remote_server()
token = app.mint_remote_token("job-1")
subprocess.run([sys.executable, "worker.py"],
               env={**os.environ, "ACTIONUI_REMOTE_ENDPOINT": endpoint,
                    "ACTIONUI_REMOTE_TOKEN": token, "ACTIONUI_WINDOW_UUID": window.uuid})
app.revoke_remote_tokens("job-1")
```

The worker's `actionui_remote` needs `actionui_remote_windows.py` beside it.
`ACTIONUI_REMOTE_TOKEN_FD` is not used on Windows.

Mirroring is not optional bookkeeping.  The framework publishes both variables
with `setenv`, and `os.environ` is a snapshot taken at interpreter start that a
later `setenv` never reaches, so a child built from `os.environ` would otherwise
get neither and be refused with `1006`.

What the token is worth is measured in `PROTOCOL.md` section 10, and it is worth
reading before relying on it: a child's environment is readable by any process of
the same user, because `python3` and `node` do not carry the `CS_RESTRICT`
code-signing flag and cannot be made to.  The token raises the cost of casual
access; it is not a security boundary.  A host that needs the token off `ps`
entirely must hand each child its own on an inherited descriptor named by
`ACTIONUI_REMOTE_TOKEN_FD` - the form `actionui_remote` and the shell clients
already read.

Starting twice raises `RuntimeError`.  In the worker:

```python
import actionui_remote as aui           # ActionUIRemote/Python
win = aui.Window.from_environment()
rows = win.get_rows(5)
win.set_string(4, "Working...")
```

See `ActionUIRemote/README.md` and `ActionUIRemote/PROTOCOL.md`.

### Logger

Without a callback, the logger prints warnings and errors to standard output. A callback receives every level:

```python
app.logger.set_callback(lambda msg, lvl: print(f"[{lvl.name}] {msg}"))
```

### Action handlers

```python
@app.action("button.click")
def on_click(ctx: actionui.ActionContext):
    print(f"view {ctx.view_id}  window {ctx.window_uuid}  value {ctx.value}")
```

### Window — element API

```python
# Obtain a Window from app.load_and_present_window(), or directly:
window = actionui.Window(uuid_string)

# Type-specific values
window.set_int(view_id, 42)
value = window.get_int(view_id)          # -> int

window.set_double(view_id, 3.14)
value = window.get_double(view_id)       # -> float

window.set_bool(view_id, True)
value = window.get_bool(view_id)         # -> bool

window.set_string(view_id, "Hello")
value = window.get_string(view_id)       # -> str

# Generic (auto-dispatch by Python type)
window.set_value(view_id, 0, {"key": "val"})
value = window.get_value(view_id)        # -> dict / list / str / int / float / bool

# Table rows
window.set_rows(view_id, [["Alice", "30"], ["Bob", "25"]])
rows = window.get_rows(view_id)          # -> [["Alice", "30"], ["Bob", "25"]]
window.append_rows(view_id, [["Carol", "28"]])
window.append_text(view_id, "more text") # TextEditor / TextField / SecureField; fires no action
count = window.get_column_count(view_id) # -> int
window.clear_rows(view_id)

# Structural properties
window.set_property(view_id, "disabled", True)
val = window.get_property(view_id, "columns")

# Runtime state
window.set_state(view_id, "isLoading", True)
loading = window.get_state(view_id, "isLoading")       # -> bool
url_str = window.get_state_string(view_id, "url")      # -> str or None
window.set_state_from_string(view_id, "progress", "0.75")

# Element info
info = window.get_element_info()   # -> {2: "TextField", 3: "Button", ...}

# Where an element's content came from (see "Origins and trust policy" above)
origin = window.get_element_origin(view_id)
# -> {"source": "remote", "url": "https://...", "trust": "lessTrusted", "parentID": 3} or None

# Forget the window's model once the host is done with it (unknown afterwards)
window.remove_window()

# Content size limits of the loaded root element (min == max means fixed size)
limits = window.content_size_limits()  # -> (min_w, min_h, max_w, max_h) or None
```

### Trust policy

```python
def trust(source, parent, by_default):         # -> actionui.Trust
    # A host trusts a file its user picked as a window's own JSON (no parent), say; by_default is
    # ActionUI's own decision. For the host's own server, list it in configure() instead.
    if parent is None and source.get("path") == picked_path:
        return actionui.Trust.TRUSTED
    return by_default

def allows(capability, origin, by_default):    # -> bool
    return by_default

actionui.set_trust_policy(trust=trust, allows=allows)   # main thread, before loading content
actionui.set_trust_policy()                             # ActionUI's own policy again
```

Either callback may be left out to keep ActionUI's own decisions for it. A callback that raises is reported and counts as less trusted, or as a refusal. `test_trust_policy.py` runs both against a real window.

### Configuration

```python
app = actionui.Application(resource_folder="ui")   # sets the configuration's resourceFolder
actionui.configure({
    "trust": {"trustedOrigins": ["https://ui.example.com"]},   # the host's own server
    "limits": {"maximumJSONSize": 32 * 1024 * 1024},
})                                                  # before the first window loads
actionui.get_configuration()                        # every key: limits, trust, resourceFolder, addOns
```

Only the keys given change. `configure` raises `ActionUIError`, changing nothing, for an unknown key, a wrong value, an origin that is not https, or once a window has loaded (the configuration is fixed then). See the C section above for the keys and what a trusted origin covers. `test_configuration.py` checks it against a real window.

### Module-level helpers

```python
print(actionui.get_version())
err = actionui.get_last_error()
actionui.clear_error()
```

### HostSurface

The `HostSurface` element is a part of a window that the program draws itself (the ActionUIHostSurface add-on;
linked in on macOS, part of `libActionUI.so` on Linux, registered by `Application()`). ActionUI JSON names it:

```json
{ "type": "HostSurface", "id": 5, "properties": { "surfaceName": "canvas", "idealWidth": 320, "idealHeight": 240 } }
```

The program binds a delegate to the name; every method runs on the main thread, and an exception a method
raises is printed:

```python
class Canvas(actionui.SurfaceDelegate):
    def created(self, info):       # a window, a nonzero size, this delegate: build at info.width_pixels x height_pixels
        actionui.set_continuous(info.surface_id, True)
    def changed(self, info): ...   # a new size or scale
    def suspended(self, info): ... # off screen (hidden, zero size, occluded window)
    def resumed(self, info): ...
    def destroyed(self, info): ... # stop using the surface before returning
    def frame(self, surface_id, timestamp):
        actionui.present_pixels(surface_id, pixels, width, height)   # Linux frame sink
    def input(self, surface_id, event): ...   # pointer, touch, scroll, gestures, keys, focus
    def render(self, surface_id): ...         # Linux "kind": "gl": draw with GL, GTK's context current

actionui.set_surface_delegate("canvas", Canvas())   # or app.set_surface_delegate(...)
```

| Function | Thread | Description |
|---|---|---|
| `set_surface_delegate(name, delegate)` | main | Binds `delegate` to every element with that `surfaceName`, now and later. Live surfaces are announced at once; a delegate it replaces gets `destroyed` first. Inside a delegate method, the change takes effect when the outermost callback returns. |
| `remove_surface_delegate(name)` | main | Unbinds; the delegate gets `destroyed` for its surfaces first. |
| `request_frame(surface_id)` | any | One `frame` at the next display refresh. |
| `set_continuous(surface_id, on)` | any | `frame` at every refresh, until the element's `continuous` changes. |
| `set_cursor(surface_id, Cursor)` | main | The cursor over the surface. |
| `present_pixels(surface_id, pixels, width=None, height=None, stride=None, format=PixelFormat.RGBA8_PREMULTIPLIED) -> bool` | any | A finished frame for a frame sink. `pixels` is anything with the buffer protocol: `bytes`, `bytearray`, `memoryview`, or a C-contiguous NumPy array of shape `(height, width, 4)` and `uint8`, whose shape gives the size. The pixels are copied with the GIL released; the newest frame wins. False when the surface is not a live frame sink. |

`SurfaceInfo` holds `surface_id` (new with every `created`; key your state by it), `window_uuid`, `view_id`,
`kind` (`SurfaceKind`), `handle` (the native handle as an integer, or None), the size in points, `scale`, and
the size in pixels. `InputEvent` holds the `kind` (`InputKind`), pointer type, button, pointer ID, modifiers
(`Modifiers` bits), click count, `x` and `y` in points, scroll deltas (how far the content should move,
positive right and down) with their unit and phase, pressure, tilt, and for keys `key_code`, the W3C `code`
("KeyA") and `text`.

What a surface is:

- `"kind": "sink"` in the ActionUI JSON: a frame sink (`SurfaceKind.FRAME_SINK`) on macOS, Linux and Windows alike. Render at
  the pixel size anywhere (NumPy, Pillow, Cairo, wgpu-py offscreen) and hand the frames to `present_pixels`,
  from any thread. A script that uses it runs unchanged on all three platforms.
- No kind (or `"native"`): a frame sink on Linux too; on macOS a Metal layer (`SurfaceKind.METAL_LAYER`,
  `handle` is the `CAMetalLayer` pointer) for a Metal binding (PyObjC's Metal framework, for example), where
  `present_pixels` returns False.
- `"kind": "gl"` (Linux): a GL area (`SurfaceKind.GL_AREA`): draw in `render` with PyOpenGL or another binding.

`example_host_surface.py` animates a frame sink from Python.

---

## Naming Conventions

### C layer

| Element | Convention | Example |
|---------|-----------|---------|
| Functions (element API) | `actionUI` prefix + camelCase | `actionUISetIntValue` |
| Functions (app API) | `actionUIApp` prefix + camelCase | `actionUIAppLoadAndPresentWindow` |
| Types | `ActionUI` prefix + PascalCase | `ActionUILogLevel` |
| Callback typedefs | `ActionUI` prefix + PascalCase + `Handler`/`Callback` | `ActionUIAppLifecycleHandler` |
| Enum values | `ActionUI` prefix + PascalCase | `ActionUILogLevelDebug` |

### Python layer

| Element | Convention | Example |
|---------|-----------|---------|
| Public classes | PascalCase | `Window`, `Application` |
| Public methods / functions | snake_case | `get_state`, `load_and_present_window` |
| Native module functions (`_actionui`) | snake_case | `get_element_state_json` |
| Internal C bridge functions | `py_` prefix + snake_case | `py_get_element_state_json` |

---

## See Also

- **BUILD.md** — build instructions, framework setup, architecture, type conversions, distribution
- **test_native.py** — element API smoke test
- **test_app_api.py** — app lifecycle and menu bar API smoke test
- **test_app_lifecycle.py** — full lifecycle integration test (real NSApplication run loop)
- **test_menu_bar.py** — menu bar integration test (custom menus, action dispatch, app naming)
- **test_file_panels.py** — file panel API surface and edge case smoke test
- **ActionUIC.h** — C type definitions (element API)
- **ActionUIApp.h** — C callback typedef definitions (app lifecycle API)
