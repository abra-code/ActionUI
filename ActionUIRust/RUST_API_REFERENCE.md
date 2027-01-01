# ActionUI for Rust - API Reference

The `actionui` crate: native windows described in ActionUI JSON, driven from Rust, on macOS, Linux and Windows. Where Linux differs, the entry says so.

For building and packaging see [BUILD_GUIDE.md](BUILD_GUIDE.md). The same text, method by method, is in the crate's doc comments (`cargo doc --open`).

## Contents

- [The model](#the-model)
- [Threads](#threads)
- [Errors](#errors)
- [`App`](#app)
- [`ActionContext`](#actioncontext)
- [`Window`](#window)
- [Dialogs inside a window](#dialogs-inside-a-window)
- [`actionui::panels`](#actionuipanels)
- [`actionui::main_thread`](#actionuimain_thread)
- [`actionui::log`](#actionuilog)
- [`actionui::trust`](#actionuitrust)
- [`actionui::config`](#actionuiconfig)
- [`actionui::host_surface`](#actionuihost_surface)
- [`actionui::preferences` and `actionui::places`](#actionuipreferences-and-actionuiplaces)
- [A guest of the SwiftUI App shell](#a-guest-of-the-swiftui-app-shell)
- [Other functions](#other-functions)
- [The raw layer: `actionui-sys`](#the-raw-layer-actionui-sys)

## The model

The interface is JSON: a tree of elements such as `VStack`, `TextField`, `Table` and `Button`. An element the program needs to talk to has a numeric `"id"`. An element that should tell the program something has an `"actionID"`, a name of your choice.

The Rust program does three things:

1. Creates the `App` and opens windows from JSON.
2. Registers a handler for each action name.
3. In the handlers, reads and writes elements through the `Window`, by their IDs.

```rust
use actionui::App;

const NAME_FIELD: i64 = 1;
const GREETING: i64 = 2;

fn main() -> actionui::Result<()> {
    let app = App::new()?;
    if !actionui::running_from_bundle() {
        app.set_name("Greeter")?;
    }
    let window = app.present_window_from_json(include_str!("Greeter.json"), Some("Greeter"))?;

    app.on_action("greet", move |_action| {
        let name = window.get_string(NAME_FIELD).ok().flatten().unwrap_or_default();
        let _ = window.set_string(GREETING, &format!("Hello, {name}!"));
    });

    app.run()
}
```

```json
{
  "type": "VStack",
  "properties": { "padding": 20, "spacing": 12 },
  "children": [
    { "type": "TextField", "id": 1, "properties": { "prompt": "Your name" } },
    { "type": "Button", "properties": { "title": "Greet", "actionID": "greet" } },
    { "type": "Text", "id": 2, "properties": { "text": "" } }
  ]
}
```

The JSON itself is described in [ActionUI-JSON-Guide.md](../Documentation/ActionUI-JSON-Guide.md), with one file for each element type in `Documentation/Schemas`.

## Threads

- `App` exists only on the main thread. It is a small `Copy` value that cannot be sent to another thread, so the compiler keeps handler registration, window creation, panels, the menu bar and the remote server on the main thread.
- `App::run` gives the main thread to the event loop. Every handler runs there.
- `Window` can be cloned and sent to any thread. On a worker thread a setter returns at once and is applied on the main thread a moment later; a getter waits for the main thread and returns the answer.
- Because a getter on a worker waits for the main thread, the main thread must never wait for that worker (no `join`, no blocking channel receive in a handler). The two would wait for each other forever.
- `main_thread::dispatch` runs a closure on the main thread, for work that needs the `App`.

## Errors

Most calls return `actionui::Result<T>`, which is `Result<T, actionui::Error>`.

| `Error` | Meaning |
|---|---|
| `NotMainThread` | `App::new` was called on a thread other than the main one. |
| `AppAlreadyCreated` | `App::new` was called twice. |
| `InteriorNul(what)` | A string argument contains a zero byte and cannot be passed to C. `what` names the argument. |
| `ActionUI(message)` | ActionUI refused the call. The message is ActionUI's own. |
| `Json(error)` | A value could not be written as JSON or read from it. |
| `Io(error)` | A file could not be read. |

Two behaviors to know:

- **Setters are queued.** A setter returns `Ok` before the value is applied. An unknown element ID shows up in ActionUI's log, not as an `Err`.
- **Getters return `Ok(None)` for "no value"**: an unknown element, or an element that has no value yet. They return `Err(Error::ActionUI)` when the value exists but has another type, for example `get_bool` on a text field.

## `App`

### Creating and running

| Method | Description |
|---|---|
| `App::new() -> Result<App>` | Creates the application. Call once, on the main thread, first. |
| `App::get() -> Option<App>` | The application, when it exists and this is the main thread. |
| `set_name(&self, name: &str) -> Result<()>` | Names the application in the menu bar and the Dock; on Linux window titles and the application ID default to it. For a bare executable only; see below. Call before `run`. |
| `set_application_id(&self, application_id: &str) -> Result<()>` | Sets the reverse-DNS application ID ("org.example.App"), which Linux needs; on macOS the bundle identifier serves and this does nothing; on Windows it is the AppUserModelID the taskbar groups the windows by, under their icon. Call before `run`. |
| `set_icon(&self, path) -> Result<()>` | Sets the Dock and About-panel icon from an image file (icns, png and others); on Linux the windows' icon, from a PNG or SVG file or an icon theme name. Call before `run`. |
| `set_resource_folder(&self, path: Option<&Path>) -> Result<()>` | Sets the folder of the app's resources: LoadableView names, Image resourceName and WebView script resources are looked up there first (macOS: then in the main bundle; Linux: in place of the program's folder). `None` goes back to the platform's own place. Call before `run`: it is the configuration's `resourceFolder` (see [`actionui::config`](#actionuiconfig)), refused (logged) once a window has loaded. |
| `run(self) -> !` | Runs the event loop. Does not return. |
| `terminate(&self)` | Asks the application to quit, as the Quit menu item does, and returns. The should-terminate handler can still refuse. |

`set_name` is for a program run as a bare executable, such as with `cargo run`. Do not call it in a program packaged as an `.app` bundle: the bundle's `Info.plist` names the application, and `set_name` discards everything else that file declares. `actionui::running_from_bundle()` tells the two apart.

`run` never returns, because quitting ends the process from inside the event loop. Code after `run`, and the destructors of values still alive in `main`, do not run. Do final work in the `on_will_terminate` handler.

### Windows

| Method | Description |
|---|---|
| `present_window_from_json(&self, json: &str, title: Option<&str>) -> Result<Window>` | Opens a window from JSON in a string, typically `include_str!`. Without a title the window is named after the application. |
| `present_window_from_file(&self, path, title: Option<&str>) -> Result<Window>` | Opens a window from a JSON file. Without a title the window is named after the file. |
| `present_window_from_url(&self, url: &str, title: Option<&str>) -> Result<Window>` | Opens a window from a `file://`, `http://` or `https://` URL. Content from the network is loaded after the window appears. |
| `present_window_from_resource(&self, name: &str, title: Option<&str>) -> Result<Window>` | A guest only (see [below](#a-guest-of-the-swiftui-app-shell)): opens a window from a JSON file among the app's resources, by name (`"Root.json"`), looked up in the resource folder, then in the app bundle. An error for a path or an address, so the window is always the app's own file. |

Each call opens a new window and returns its `Window`. JSON that cannot be parsed is reported in ActionUI's log and shown as an error text in the window.

Windows can be opened before `run` or from any handler.

### Actions

| Method | Description |
|---|---|
| `on_action(&self, action_id, handler: impl Fn(&ActionContext) + 'static)` | Runs `handler` for every action with this name: a button, a menu item, a changed value. Replaces an earlier handler for the same name. |
| `remove_action(&self, action_id: &str)` | Removes the handler for one name. |
| `on_any_action(&self, handler: impl Fn(&ActionContext) + 'static)` | Runs `handler` for every action that has no handler of its own. |

Handlers are `Fn`, not `FnMut`: a handler can be entered again while it runs, because one that shows a blocking panel keeps the event loop going. State that changes goes in a `Cell` or `RefCell`, shared between handlers with `Rc`:

```rust
use std::cell::Cell;
use std::rc::Rc;

let count = Rc::new(Cell::new(0));
app.on_action("counter.add", {
    let count = count.clone();
    move |action| {
        count.set(count.get() + 1);
        let _ = action.window.set_int(COUNTER_LABEL, count.get());
    }
});
```

A panic in a handler is caught, written to standard error and to ActionUI's log, and the application keeps running.

### Application and window events

Each takes a closure and replaces the one set before.

| Method | When the handler runs |
|---|---|
| `on_will_finish_launching(impl Fn())` | The application is starting; the standard menu bar is in place. |
| `on_did_finish_launching(impl Fn())` | The application has started. |
| `on_will_become_active(impl Fn())`, `on_did_become_active(impl Fn())` | The application comes to the front. |
| `on_will_resign_active(impl Fn())`, `on_did_resign_active(impl Fn())` | Another application comes to the front. |
| `on_should_terminate(impl Fn() -> bool)` | The user asked to quit. Return false to keep running. |
| `on_will_terminate(impl Fn())` | The last chance to save anything: the process ends when the handler returns. |
| `on_window_will_present(impl Fn(&Window))` | A window's content is loaded and the window is about to be shown. Values set here are in place for the first frame. |
| `on_window_will_close(impl Fn(&Window))` | A window is closing. Read its values here: its model is removed after the handler returns. |

The application keeps running after its last window closes, as document applications do. To quit instead:

```rust
app.on_window_will_close(move |_window| app.terminate());
```

### Menu bar

| Method | Description |
|---|---|
| `load_default_menu_bar(&self)` | Installs the standard menu bar: application, File, Edit, Format, Window, Help. This also happens by itself when the application starts without one. |
| `load_menu_bar(&self, json: &str) -> Result<()>` | Installs the standard menu bar with the changes described in `json`. |
| `load_menu_bar_from_file(&self, path) -> Result<()>` | The same, with the JSON read from a file. |

The JSON is a list of `CommandMenu` elements (a new menu) and `CommandGroup` elements (items added to, replacing, or removed from a standard menu). A menu item's `actionID` arrives through `on_action` like any other action; its `ActionContext` names the frontmost window, and its `view_id` is a number ActionUI gave the menu item (10000 or more), not the ID of an element.

```rust
app.load_menu_bar(r#"[
  { "type": "CommandMenu", "properties": { "name": "Tools" },
    "children": [
      { "type": "Button", "properties": { "title": "Run Report", "actionID": "tools.report",
          "keyboardShortcut": { "key": "r", "modifiers": ["command", "shift"] } } }
    ] }
]"#)?;
```

`load_menu_bar` can be called before `run` or later, and more than once; each call adds to the menu bar. The full syntax is in [ActionUI-MenuBar-JSON-Guide.md](../Documentation/ActionUI-MenuBar-JSON-Guide.md).

### Remote server

Lets other processes of the same user read and drive this application's windows, for example a helper script or a test. The protocol is described in `ActionUIRemote/PROTOCOL.md`.

| Method | Description |
|---|---|
| `start_remote_server(&self, socket_path: Option<&Path>) -> Result<String>` | Starts the server and returns the path of its socket. Without a path it picks one in the temporary directory (on Linux `$XDG_RUNTIME_DIR`, else `$TMPDIR`, else `/tmp`). |
| `stop_remote_server(&self)` | Stops the server and removes the socket. |
| `remote_server_endpoint(&self) -> Option<String>` | The socket path while the server runs. |
| `remote_server_token(&self) -> Option<String>` | The token a client must present, if any. |
| `enable_remote_perform_action(&self) -> Result<()>` | Turns on `actionui.performAction`, which fires an element's action as a click would, for a test harness. Off until called; fails when the server is not running. |
| `unexport_remote_token(&self) -> bool` | Removes `ACTIONUI_REMOTE_TOKEN` from the environment, so processes started from now on inherit no token; the token stays valid. False when there was nothing to remove. |
| `mint_remote_token(&self, label: &str) -> Result<String>` | A new token under `label`, for one child, to hand over on a descriptor named by `ACTIONUI_REMOTE_TOKEN_FD`. Fails when the server is not running or the label is empty. |
| `revoke_remote_tokens(&self, label: &str) -> Result<()>` | Withdraws every token minted under `label`; a connection that presented one is refused from then on. |

Starting the server exports `ACTIONUI_REMOTE_ENDPOINT` and `ACTIONUI_REMOTE_TOKEN` in this process's environment, so a child process started afterwards finds the server by itself. The server stops when the application terminates.

## `ActionContext`

What a handler is told about the action.

| Field | Type | Description |
|---|---|---|
| `action_id` | `String` | The `actionID` from the JSON. |
| `window` | `Window` | The window the action came from. For a menu item, the frontmost window; its UUID is empty when there is none. |
| `view_id` | `i64` | The `id` of the element. For a menu item, a number ActionUI gave the item (10000 or more), which is not an element ID. |
| `view_part_id` | `i64` | The part of the element, for elements with parts; otherwise 0. |
| `context` | `Option<serde_json::Value>` | Extra data some elements send, such as the row index of a button in a table row. |

| Method | Description |
|---|---|
| `app(&self) -> App` | The application. Panics when called off the main thread. |
| `context_as<T: DeserializeOwned>(&self) -> Result<Option<T>>` | The extra data read into a type of your own. |

`ActionContext` is `Clone`, so a handler can keep it or send it to a worker.

## `Window`

A handle to one open window. Cloning is cheap; clones name the same window. A `Window` stays valid as a value after its window closes, and calls on it then find nothing.

| Method | Description |
|---|---|
| `uuid(&self) -> &str` | The identifier ActionUI knows the window by. |
| `close(&self) -> Result<()>` | Closes the window. The will-close handler runs first. |
| `remove_window(&self) -> Result<()>` | Forgets the window's model (loaded description, element values and states). Call it once you are done with the window, after it has closed, so a long-running host does not keep every window it ever showed. Afterwards the window is unknown, as one never loaded; loading a description for the same identifier starts a new model. Windows that `App` (ActionUI's own application: ActionUIAppKitApplication on macOS, AdwaitaApplication on Linux) presents have their model removed by it after they close; a program with an application of its own calls this for each window it is done with. |
| `content_size_limits(&self) -> Result<Option<ContentSizeLimits>>` | The smallest and largest size the content allows (`min_width`, `min_height`, `max_width`, `max_height`). `None` until the content has loaded, and on Linux and Windows until the window is on screen, where GTK or WinUI measures it. |

In every method below, `view_id` is the element's `"id"` from the JSON.

### Values

Each element type has one kind of value. A text field's is a string, a toggle's a bool, a slider's a number, a picker's the tag of the selected option, a table's the selected row.

| Method | Description |
|---|---|
| `set_string(view_id, value: &str) -> Result<()>` | |
| `set_int(view_id, value: i64) -> Result<()>` | |
| `set_double(view_id, value: f64) -> Result<()>` | |
| `set_bool(view_id, value: bool) -> Result<()>` | |
| `get_string(view_id) -> Result<Option<String>>` | |
| `get_int(view_id) -> Result<Option<i64>>` | A number with a fraction is cut toward zero. |
| `get_double(view_id) -> Result<Option<f64>>` | |
| `get_bool(view_id) -> Result<Option<bool>>` | |
| `set_value<T: Serialize>(view_id, value: &T) -> Result<()>` | Any value that serializes to JSON: a list, a `serde_json::Value`, a type of your own. |
| `get_value<T: DeserializeOwned>(view_id) -> Result<Option<T>>` | Reads the value into any type. Ask for `serde_json::Value` when the shape is not known. |
| `set_value_from_string(view_id, value: &str, content_type: Option<&str>) -> Result<()>` | Sets the value from text, converted by the element to its own type. `content_type` names the format for elements that accept more than one. |
| `get_value_as_string(view_id, content_type: Option<&str>) -> Result<Option<String>>` | The value as text, whatever its own type is. |

Setting a value from code fires no action.

Some elements have parts, addressed by a second number. Each method above has a `_part` form that takes `view_part_id` after `view_id`: `set_string_part`, `get_int_part`, `set_value_part`, `get_value_as_string_part`, and so on.

```rust
let amount = window.get_double(AMOUNT)?.unwrap_or(0.0);
window.set_string(TOTAL, &format!("{:.2}", amount * 1.2))?;

// A table's value is its selected row.
let selected: Option<Vec<String>> = window.get_value(TABLE)?;
```

### Rows of a Table or List

| Method | Description |
|---|---|
| `column_count(view_id) -> Result<i64>` | The number of columns; 0 for any other element. |
| `set_rows<T: Serialize>(view_id, rows: &T) -> Result<()>` | Replaces all rows. `rows` is a list of rows, each a list of cells: `&[["a", "b"], ["c", "d"]]`, a `Vec<Vec<String>>`. |
| `append_rows<T: Serialize>(view_id, rows: &T) -> Result<()>` | Adds rows after the existing ones. |
| `append_text(view_id, text: &str) -> Result<()>` | Appends text to the String value of a TextEditor, TextField or SecureField. Fires no action. |
| `get_rows<T: DeserializeOwned>(view_id) -> Result<Option<T>>` | The rows, usually read as `Vec<Vec<String>>`. |
| `clear_rows(view_id) -> Result<()>` | Removes all rows. |
| `select_row(view_id, index: i64) -> Result<bool>` | Selects the row at a 0-based index and returns true. An index outside the rows clears the selection and returns false. |
| `select_row_with_content(view_id, text: &str, column: Option<i64>) -> Result<Option<i64>>` | Selects the first row with a cell equal to `text`, in one 0-based column or in all. Returns the row's index. |
| `clear_selection(view_id) -> Result<()>` | |

Selecting from code fires no action.

A row may hold more cells than the table has columns. The extra cells are not shown, which makes them a place for an identifier that comes back with the selected row.

### Properties

The settings written under `"properties"` in the JSON: `"title"`, `"disabled"`, `"hidden"`, `"text"` and the rest.

| Method | Description |
|---|---|
| `get_property<T: DeserializeOwned>(view_id, name: &str) -> Result<Option<T>>` | |
| `set_property<T: Serialize>(view_id, name: &str, value: &T) -> Result<()>` | The new value is validated the same way as a value in the JSON. |

```rust
window.set_property(SAVE_BUTTON, "disabled", &true)?;
window.set_property(SAVE_BUTTON, "title", "Saving...")?;
```

### State

Run-time state some elements keep beside their value, read and written by key. The keys are listed with each element type.

| Method | Description |
|---|---|
| `get_state<T: DeserializeOwned>(view_id, key: &str) -> Result<Option<T>>` | |
| `get_state_string(view_id, key: &str) -> Result<Option<String>>` | |
| `set_state<T: Serialize>(view_id, key: &str, value: &T) -> Result<()>` | |
| `set_state_from_string(view_id, key: &str, value: &str) -> Result<()>` | |

### Changing the structure

| Method | Description |
|---|---|
| `element_info(&self) -> Result<BTreeMap<i64, String>>` | The elements that have an ID of their own, as a map from the ID to the element type. |
| `element_origin(view_id) -> Result<Option<Origin>>` | Where the element's content came from, and how far it is trusted (see [`actionui::trust`](#actionuitrust)); `None` for no such element. |
| `insert_element<T: Serialize>(parent_id, element: &T, container: Option<&str>, position: InsertPosition) -> Result<i64>` | Adds an element to a container and returns its ID. |
| `insert_row<T: Serialize>(parent_id, cells: &T, container: Option<&str>, position: InsertPosition) -> Result<Vec<i64>>` | Adds a row of cells to a Grid and returns the cells' IDs. |
| `remove_element(view_id) -> Result<()>` | Removes an element and everything inside it. The window's root element cannot be removed. |

`element` is one element object, written the same way as in the interface JSON. `container` names the container property (`"children"`) when the parent has more than one; `None` picks the only one.

An inserted element without an `"id"` gets a negative one from ActionUI, which `insert_element` returns and `remove_element` accepts.

`InsertPosition`:

| Variant | Where |
|---|---|
| `Append` | After the last existing child. |
| `Prepend` | Before the first. |
| `At(index)` | At a 0-based index. |
| `Before(view_id)` | Before the sibling with this ID. Not for rows. |
| `After(view_id)` | After the sibling with this ID. Not for rows. |

```rust
use actionui::InsertPosition;
use serde_json::json;

let label = json!({ "type": "Text", "id": 50, "properties": { "text": "Added later" } });
window.insert_element(CONTAINER, &label, None, InsertPosition::Append)?;
```

## Dialogs inside a window

These are attached to one window and do not block: each call returns at once, and the user's answer arrives later as an action.

| `Window` method | Description |
|---|---|
| `present_modal(json: &str, style: ModalStyle, on_dismiss_action_id: Option<&str>) -> Result<()>` | Presents ActionUI JSON as a sheet over the window. The dismiss action fires when the sheet goes away, however that happens. |
| `dismiss_modal() -> Result<()>` | |
| `present_alert(title: &str, message: Option<&str>, buttons: &[DialogButton]) -> Result<()>` | An alert attached to the window. Without buttons it has "OK". |
| `present_confirmation_dialog(title: &str, message: Option<&str>, buttons: &[DialogButton]) -> Result<()>` | A list of choices attached to the window. |
| `dismiss_dialog() -> Result<()>` | Dismisses the alert or confirmation dialog with no button chosen. |
| `present_toast(message: &str, duration: Duration, action: Option<(&str, &str)>) -> Result<()>` | A short message over the content that goes away by itself. `action` is an optional button: its title and its action name. |
| `dismiss_toast() -> Result<()>` | |

`ModalStyle` is `Sheet` or `FullScreenCover`; on macOS both are shown as a sheet.

A `DialogButton` has a title, an optional role and an optional action:

```rust
use actionui::{ButtonRole, DialogButton};

window.present_alert(
    "Delete the selected item?",
    Some("This cannot be undone."),
    &[
        DialogButton::new("Delete").role(ButtonRole::Destructive).action("item.delete"),
        DialogButton::new("Cancel").role(ButtonRole::Cancel),
    ],
)?;

app.on_action("item.delete", |action| { /* the user confirmed */ });
```

`ButtonRole` is `Default`, `Cancel` or `Destructive` (shown in red). A button without an action only dismisses the dialog.

Elements inside a sheet are read and written through the same `Window`, by their IDs, so the IDs in a sheet's JSON must differ from those in the window's.

## `actionui::panels`

Panels that belong to the application, not to a window. Each `run` blocks until the user answers and returns the answer. They take the `App`, so they can only be used on the main thread.

Not in a guest: the SwiftUI App shell has no application-modal panels, and the module is left out of guest builds. A guest shows an alert in its window (`Window::present_alert`).

The event loop keeps running underneath a blocking panel, so other handlers can run before `run` returns.

### `Alert`

```rust
use actionui::panels::{Alert, AlertStyle};

let answer = Alert::new("Discard the draft?")
    .message("This cannot be undone.")
    .style(AlertStyle::Warning)
    .buttons(["Discard", "Cancel"])
    .run(app)?;
if answer.as_deref() == Some("Discard") {
    // ...
}
```

| Method | Description |
|---|---|
| `Alert::new(title)` | |
| `message(text)` | The smaller text under the title. |
| `style(AlertStyle)` | `Informational`, `Warning` or `Critical`. |
| `buttons(titles)` | Button titles. The first is the default button. Without any, the alert has "OK". |
| `run(self, app: App) -> Result<Option<String>>` | Shows the alert and returns the title of the chosen button. |

### `OpenPanel` and `SavePanel`

```rust
use actionui::panels::{OpenPanel, SavePanel};

if let Some(paths) = OpenPanel::new().allowed_types(["json"]).allows_multiple_selection(true).run(app)? {
    for path in paths { /* ... */ }
}

if let Some(path) = SavePanel::new().file_name("Report.txt").run(app)? {
    std::fs::write(path, report)?;
}
```

Both have these options:

| Method | Description |
|---|---|
| `title(text)` | The panel's window title. |
| `prompt(text)` | The label of the confirming button. |
| `message(text)` | A line of text at the top of the panel. |
| `identifier(text)` | A name under which the system remembers this panel's last folder and size. |
| `allowed_types(types)` | File extensions (`"json"`) or uniform type identifiers (`"public.image"`). |
| `directory(path)` | The folder the panel opens in. |
| `shows_hidden_files(bool)` | |
| `treats_file_packages_as_directories(bool)` | Lets the user look inside packages such as `.app` bundles. |
| `can_create_directories(bool)` | |
| `allows_other_file_types(bool)` | |

`OpenPanel` adds `allows_multiple_selection(bool)`, `can_choose_directories(bool)` and `can_choose_files(bool)`. `OpenPanel::new()` lets the user choose one file. `run(self, app: App)` returns `Result<Option<Vec<PathBuf>>>`.

`SavePanel` adds `file_name(text)`, the name the panel proposes. `run(self, app: App)` returns `Result<Option<PathBuf>>`.

`None` means the user canceled.

On Linux the panels are GTK's file dialog and the alert libadwaita's, modal to the active window. `message`, `shows_hidden_files`, `treats_file_packages_as_directories` and `can_create_directories` and the alert's style have no effect there, and a panel that allows both files and folders chooses files. Called before `App::run` they return `None` (the alert too).

## `actionui::main_thread`

| Function | Description |
|---|---|
| `dispatch(work: impl FnOnce() + Send + 'static)` | Runs `work` on the main thread, later, and returns at once. Callable from any thread. Closures run in the order they were dispatched, once the event loop is running. |
| `is_main_thread() -> bool` | |

A worker thread that only updates a window does not need `dispatch`; it uses its `Window` directly. `dispatch` is for work that needs the `App`:

```rust
use std::thread;
use actionui::{App, main_thread};
use actionui::panels::Alert;

let window = window.clone();
thread::spawn(move || {
    let result = long_computation();
    let _ = window.set_string(STATUS, "Done");          // any thread
    main_thread::dispatch(move || {                     // needs the App
        if let Some(app) = App::get() {
            let _ = Alert::new("Finished").message(result).run(app);
        }
    });
});
```

## `actionui::log`

ActionUI reports what it does, and what it refuses, in a log. By default the messages go to standard output.

| Function | Description |
|---|---|
| `set_logger(logger: impl Fn(&str, LogLevel) + Send + Sync + 'static)` | Sends every ActionUI log message to `logger` instead. ActionUI calls the logger on the main thread; a message logged on another thread is passed to the main thread first. |
| `log(level: LogLevel, message: &str) -> Result<()>` | Writes a message to ActionUI's log, from any thread. |

`LogLevel` is `Error`, `Warning`, `Info`, `Debug` or `Verbose`, in that order.

```rust
use actionui::LogLevel;

actionui::log::set_logger(|message, level| {
    if level <= LogLevel::Warning {
        eprintln!("ActionUI: {message}");
    }
});
```

## `actionui::trust`

ActionUI JSON the host passes in, or a file in the app's resources, is trusted; one a LoadableView loads from a server or from a file elsewhere is less trusted, as is anything inside it. A window's own ActionUI JSON from a file outside the app's resource folder is less trusted too, unless the policy trusts it. ActionUI's own policy refuses less-trusted content a few things: opening other apps' links, reading the user's files outside the app's resources (a local JSON file may read the files directly in its own folder), loading ActionUI JSON from them, titling the window, covering it with its own sheets, showing the host's surfaces, playing media from other addresses than web ones.

| Item | Description |
|---|---|
| `Origin { source: Source, trust: Trust, parent_id: Option<i64> }` | Where an element's content came from; `parent_id` is the LoadableView it was loaded into, `None` for a window's root. |
| `Source` | `Host`, `Resource { path }`, `File { path }`, `Remote { url }`, or `Unknown` for a kind this crate does not know. |
| `Trust` | `Trusted` or `LessTrusted`. |
| `Capability` | What content asks to do: `Load { source }`, `OpenLink { url }`, `WebView { url: Option<String> }` (None for inline html), `WebViewBaseUrl { url }`, `WebViewUserScripts`, `WebViewPersistentData`, `WebViewScriptFile { path }`, `ReadLocalFile { path }`, `WindowTitle`, `PresentModal`, `MenuCommands`, `Action { action_id }`, `HostSurface { surface_name }`, `PlayMedia { url }`, or `Unknown`. |
| `trait TrustPolicy: Send + Sync` | `trust(&self, source, parent: Option<&Origin>, by_default: Trust) -> Trust` and `allows(&self, capability, origin, by_default: bool) -> bool`; each receives ActionUI's own decision, and a method left out keeps it. |
| `set_trust_policy(policy: impl TrustPolicy)` | The host's policy, for all windows, from any thread; set it before loading content. |
| `clear_trust_policy()` | ActionUI's own policy again. |

The policy's methods run on the main thread, often (as elements draw), and should return quickly. A method that panics counts as less trusted, or as a refusal. Rows are judged as the content they are shown in: row text a template places into an address (`"url": "$1"` on a Link, an AsyncImage, a VideoPlayer, a WebView or a LoadableView, or a Table's link and image cells) opens or loads with that content's trust, so a host that sets rows from text it got elsewhere (search results, file names, a server's data) checks the addresses in it first.

```rust
use actionui::{Source, Trust, TrustPolicy};

/// Trusts the file the user picked as a window's own JSON (no parent). For the host's own
/// server, list it in actionui::configure instead.
struct PickedFile(String);

impl TrustPolicy for PickedFile {
    fn trust(&self, source: &Source, parent: Option<&actionui::Origin>, by_default: Trust) -> Trust {
        match source {
            Source::File { path } if parent.is_none() && *path == self.0 => Trust::Trusted,
            _ => by_default,
        }
    }
}

actionui::set_trust_policy(PickedFile("/Users/me/Picked.json".into()));
```

`tests/trust_policy.rs` runs a policy against a real window (`ACTIONUI_GUI_TESTS=1`).

## `actionui::config`

ActionUI's configuration, for all windows, as JSON. Set it before the first window loads its ActionUI JSON; it is fixed after that.

| Function | Description |
|---|---|
| `configure(settings: &serde_json::Value) -> Result<()>` | Changes the keys `settings` names, from any thread; the rest keep their values. An error, with nothing changed, for an unknown key, a wrong value, an origin that is not https, or a configuration already fixed. |
| `configuration() -> Result<serde_json::Value>` | The configuration in effect, with every key. |

The keys: `limits` (`maximumJSONSize` in bytes, 16 MB; `loadBudget` `{"loads", "seconds"}`, 256 in 60 s; `maximumNestingDepth`, 16; `maximumDownloadTime`, the seconds one http or https load may take, 120, null for no limit), `trust` (`trustedOrigins`; `remoteImages`, when web images in Markdown load where the ActionUI JSON does not say: "automatic", "on-click" (the default) or "never"; `remoteImagesLimit`, the most an element may ask for, "automatic" by default; `remoteImageOrigins`, https origins whose images load at once where others wait for a click, none by default), `resourceFolder` (a path or null; `App::set_resource_folder` sets it too), `addOns` (a section per add-on name). The host may raise the limits above the defaults. A trusted origin is an https scheme, host and port, nothing more; ActionUI JSON from it is trusted as the app's own, but only where the content around it is trusted, and only by the address it finally came from, so a redirect from the trusted server to another one gives less-trusted content.

```rust
let app = actionui::App::new()?;
actionui::configure(&serde_json::json!({
    "trust": {"trustedOrigins": ["https://ui.example.com"]},   // the host's own server
}))?;                                                           // before the first window loads
```

`tests/configuration.rs` checks the keys and the refusals.

## `actionui::host_surface`

With the `host-surface` feature (macOS, Linux, Windows, and Android, where a Rust library is a client of the Kotlin library's element; see BUILD_GUIDE.md): the `HostSurface` element, a part of a window that the program draws with its own renderer while ActionUI draws the rest. `App::new` registers the element on macOS; on Linux `libActionUI.so` registers it itself. ActionUI JSON places it and names it:

```json
{ "type": "HostSurface", "id": 20, "properties": { "surfaceName": "canvas", "idealWidth": 640, "idealHeight": 480 } }
```

| `App` method | Description |
|---|---|
| `set_surface_delegate(surface_name: &str, delegate: impl SurfaceDelegate) -> Result<()>` (also the free function `host_surface::set_delegate`, the only way on Android, and `remove_delegate`) | Binds `delegate` to every HostSurface element with that `surfaceName`, in every window, now and later. Live surfaces are announced at once; a delegate it replaces gets `destroyed` first. Called inside a delegate method, the change takes effect when the outermost callback returns. |
| `remove_surface_delegate(surface_name: &str) -> Result<()>` | Unbinds it; it gets `destroyed` for its surfaces first. |

`SurfaceDelegate` methods, all on the main thread:

| Method | When | What the delegate does |
|---|---|---|
| `created(&SurfaceInfo)` | The surface has a window, a size and this delegate. | Build the renderer on `info.handle`, sized in pixels: `SurfaceHandle::MetalLayer` on macOS; `SurfaceHandle::FrameSink` on Linux and Windows, and on every platform for `"kind": "sink"`, where the program renders anywhere and presents the pixels; `SurfaceHandle::NativeWindow` (an `ANativeWindow`) on Android; `SurfaceHandle::GlArea` on Linux for `"kind": "gl"`. |
| `changed(&SurfaceInfo)` | The size or the scale changed. | Resize before the next frame. |
| `suspended(&SurfaceInfo)`, `resumed(&SurfaceInfo)` | The surface left the screen (hidden, an occluded window, zero size) or came back. | Ask for no drawable while suspended. |
| `destroyed(&SurfaceInfo)` | The element went away, its window closed, or the delegate was replaced. | Stop all use of the handle before returning: drop the swapchain, join a render thread. |
| `frame(SurfaceId, timestamp: f64)` | A display refresh: every one while the element's `continuous` is true, else one per `request_frame`. | Draw. |
| `input(SurfaceId, &InputEvent)` | Pointer, touch, scroll, magnify, rotate, keys, focus. Positions in points from the top-left corner. | |
| `render(SurfaceId)` | A GL area only (`SurfaceHandle::GlArea`, the element's `"kind": "gl"` on Linux): GTK renders it, after each frame callback and when it redraws. | Draw with GL; GTK's context is current and its framebuffer bound. The surface events come with the context current too. |

`SurfaceInfo` holds the `id`, the element's `window_uuid` and `view_id`, the `handle`, and the size in points, the scale and the size in pixels. `SurfaceId` is new with every `created`; key the renderer's state by it. Its `request_frame()`, `set_continuous(bool)` and `present_pixels(width, height, stride, PixelFormat, &[u8]) -> bool` may be called from any thread and never wait; `set_cursor(Cursor)` is main-thread only. `present_pixels` shows a finished frame on a frame sink (the newest wins); it returns false for a Metal layer and after `destroyed`.

On Linux a frame sink also takes dmabuf frames (GPU buffers shared by file descriptor), which GTK imports without a copy: `unsafe fn present_dmabuf(&Dmabuf, release: impl FnOnce() + Send + 'static) -> bool` and `dmabuf_formats() -> Vec<DmabufFormat>`, both callable from any thread. A `Dmabuf` gives the size, the `fourcc` (a `DRM_FORMAT_` value), the `modifier` (0 for the linear layout), `premultiplied`, and 1 to 4 `DmabufPlane`s (`fd`, `offset`, `stride`). The file descriptors stay the program's and must stay open, with the buffer unchanged, until `release` runs: once, on the main thread, when GTK no longer reads the buffer. A refused frame (false) drops `release` without calling it. `dmabuf_formats` lists the fourcc and modifier pairs the display imports.

`InputEvent` holds the `kind` (`InputKind`), the pointer type and ID, the button, the modifiers, the click count, the position, scroll deltas (how far the content should move, positive right and down) with their unit and phase, pressure and tilt, and for keys the platform `key_code`, the W3C `code` ("KeyA", "ArrowLeft") and the `text`.

With the `wgpu` feature, `host_surface::wgpu_surface` has:

| Function | Description |
|---|---|
| `unsafe create(&wgpu::Instance, &SurfaceInfo) -> Result<wgpu::Surface<'static>>` | A wgpu surface on the element's layer (macOS) or native window (Android). Drop it before `destroyed` returns. |
| `device_descriptor(&wgpu::Adapter) -> wgpu::DeviceDescriptor` | Requests the adapter's own limits; the defaults ask for more than some devices have. |
| `next_frame(&wgpu::Surface) -> NextFrame` | `Draw(texture)`, `Skip` (occluded, a timeout), `Reconfigure` (outdated) or `Recreate` (lost). |
| `FrameSink::new(&SurfaceInfo) -> Result<FrameSink>` | For a frame sink: an offscreen texture in `FrameSink::FORMAT`. `configure(&Device, width, height)` at `created` and `changed`, draw into `view()`, then `present(&mut self, &Device, &Queue, encoder) -> bool` submits the frame with a copy into one of `FrameSink::READBACK_BUFFERS` readback buffers and returns. A worker thread waits for that frame's GPU work, reads it back and presents it, so the render thread does not wait for the GPU unless every buffer is still on its way (on Vulkan and Metal; on wgpu's OpenGL ES backend the wait holds the GL context, so there is no overlap). Dropping the sink waits for the frames on their way. |

A render thread must not call the `Window` getters, which wait for the main thread, while `destroyed` may be joining it; pace it by the frame callback instead. `examples/host_surface.rs` is a sketch pad drawn with wgpu on the main thread, on a Metal layer on macOS and through the frame sink on Linux (wgpu's Vulkan or OpenGL ES backend there).

## `actionui::preferences` and `actionui::places`

The app's settings, folders and resource files: on macOS, iOS, Linux, Windows, and Android in its guest shell (below). Any thread.

| Function | Description |
|---|---|
| `preferences::get(key: &str) -> Result<Option<String>>` | The preference `key`, or `None` when there is none. |
| `preferences::set(key: &str, value: &str) -> Result<()>` | Sets the preference `key`. An error for an empty key. |
| `preferences::remove(key: &str) -> Result<()>` | Removes the preference `key`; nothing happens when there is none. |
| `places::resource_folder() -> Result<PathBuf>` | The folder of the app's resources: the one `App::set_resource_folder` set, else the app bundle's. |
| `places::data_folder() -> Result<PathBuf>` | A folder for the app's own files, made if needed: Application Support (on macOS outside an app sandbox, a folder in it named after the bundle identifier, else the program). |
| `places::read_resource(name: &str) -> Result<Vec<u8>>` | The bytes of a file among the app's resources, by its name with its extension (`"stations.txt"`): on Apple systems the resource folder, then the app bundle; on Linux the resource folder (the one set, else the program's folder, or `Contents/Resources` for a program in `Contents/Linux`); on Windows the one set alone, else the program's `Resources` folder, then its folder; on Android the resource folder when one is set, then the app's assets. An error when there is no such file, and for a name with `/` (on Windows also `\`, `:` or a device's name). |

Preferences are strings, kept between runs in `UserDefaults.standard`, which the app's own Swift code shares. Store other values as text: a list as JSON, a number as its digits. A number other code stored reads as its text; other kinds of value (data, arrays) read as `None`.

```rust
let saved = actionui::preferences::get("stations")?.unwrap_or_default();
actionui::preferences::set("stations", &serde_json::to_string(&stations)?)?;
let cache = actionui::places::data_folder()?.join("cache.json");
```

They are the application layer's `actionUIAppGetPreference`, `actionUIAppSetPreference`, `actionUIAppGetResourceFolder`, `actionUIAppGetDataFolder` and `actionUIAppReadResource` (`ActionUIApp.h`).

## A guest of the SwiftUI App shell

On iOS, and in a macOS app built with Xcode, the Rust code is a static library inside a SwiftUI app: a guest of ActionUI's SwiftUI App shell (`ActionUISwiftUIApplication`). The app's Swift starts it:

```swift
import SwiftUI
import ActionUISwiftUIApplication

@main
struct MyApp: App {
    init() { ActionUIGuestApp.start(my_app_start) }   // declared in a C header the app imports
    var body: some Scene { ActionUIGuestScene() }
}
```

The start function is ordinary `actionui` code without `run`. It is called once, from the App's init, on the main thread, and it returns. The handlers live on after it returns.

```rust
#[unsafe(no_mangle)]
pub extern "C" fn my_app_start() {
    let Ok(app) = actionui::App::new() else { return };
    app.on_action("tap", |context| {
        let _ = context.window.set_string(2, "Tapped");
    });
    app.on_did_become_active(|| { /* refresh */ });
    let _ = app.present_window_from_resource("Root.json", None);
}
```

What differs in a guest:

- **No `App::run` and no `actionui::panels`.** Both are left out of guest builds, so code that uses them does not compile. The shell runs the app and has no application-modal panels.
- **Windows:** `present_window_from_resource` opens the app's own JSON by name. The first window is the app's scene. On a Mac more windows open as separate windows; on an iPhone a second window is refused with a warning. Values can be set right after a window is presented.
- **Lifecycle:** the handlers run as the app becomes active and inactive. `on_did_finish_launching` runs before the first `on_did_become_active`.
- **App identity:** `set_name` and `set_icon` do nothing, because the app's Info.plist and assets name it and give its icon. `terminate` does nothing on iOS, where the system ends apps.
- **`actionui::running_from_bundle()`** is true.

The build setup (the `guest` feature, the static library, the Xcode build phase) is in [BUILD_GUIDE.md](BUILD_GUIDE.md), "Rust as a guest: iOS, and Xcode apps on macOS".

### On Android

The same start function runs on Android in ActionUI's guest shell, `ActionUIGuestActivity`, which the app's manifest names together with the Rust library and the start function. What differs there:

- **Starting:** the start function is called once per process, on the main thread, when the activity is first created. An activity that finishes and is opened again in the same process does not call it again; the handlers and the window are still there.
- **Windows:** one, as on an iPhone: a second is refused with a warning, so present a sheet instead. `present_window_from_resource` finds the JSON among the app's assets.
- **Lifecycle:** `on_will_finish_launching` and `on_did_finish_launching` run right after the start function. The active handlers run as the activity resumes and pauses. **`on_will_terminate` never runs:** Android ends a process without telling it, so save in `on_will_resign_active` or `on_did_resign_active`, as on iOS.
- **Preferences and places:** `actionui::preferences` uses the app's default `SharedPreferences`, which its Kotlin code shares. `places::data_folder` is the app's files folder. `places::resource_folder` is an error: an app's resources are its assets, not a folder. Read a bundled file with `places::read_resource`, which finds it in the app's `assets/` folder (Android's place for the files an app bundles; images that JSON names by `assetName` are drawables, not these).
- **Not available** (each logs a message and does nothing, or returns an error or `None`): `terminate`, `load_menu_bar`, `start_remote_server`, `Window::insert_element`, `remove_element`, `insert_row`, `element_origin`, `element_info`, `content_size_limits` and the trust policy. `set_name` and `set_icon` do nothing, because the manifest names the app and gives its icon. `running_from_bundle()` is true.

The build setup (the `guest` feature, the shared library, the manifest) is in [BUILD_GUIDE.md](BUILD_GUIDE.md), "Rust as a guest on Android".

## Other functions

| Function | Description |
|---|---|
| `actionui::version() -> String` | The version of the ActionUI library linked into the program (the frameworks on macOS, `libActionUI.so` on Linux). |
| `actionui::running_from_bundle() -> bool` | Whether the program was started from inside an `.app` bundle. Always false on Linux; always true on iOS. |

## The raw layer: `actionui-sys`

`actionui-sys` declares every C function of ActionUI's C adapter and application layer, with the same names as in C (`actionUISetStringValue`, `actionUIAppRun`), and nothing else. `actionui` is built on it and covers all of it but one function: `actionUILoadHostingControllerFromURL`, for a program that creates its own AppKit windows and places an ActionUI view in one.

The C functions are documented in [PYTHON_EXTENSION_API_REFERENCE.md](../ActionUIPython/PYTHON_EXTENSION_API_REFERENCE.md), which lists the C surface the Python, Node.js and Rust bindings share.

Using the raw layer means following the C rules by hand: strings returned by ActionUI are released with `actionUIFreeString`, callbacks must not let a panic escape, and `actionUIGetLastError` reports the error of the calling thread's last call.

## See also

- [README.md](README.md) - overview and a first program
- [BUILD_GUIDE.md](BUILD_GUIDE.md) - building, packaging, problems
- [ActionUI-JSON-Guide.md](../Documentation/ActionUI-JSON-Guide.md) - the interface JSON
- [ActionUI-MenuBar-JSON-Guide.md](../Documentation/ActionUI-MenuBar-JSON-Guide.md) - the menu bar JSON
- `ActionUIRemote/PROTOCOL.md` - the remote server's protocol
