# ActionUI for Rust

Native user interfaces described in ActionUI JSON, with the program's logic in Rust: SwiftUI windows on macOS and iOS, GTK and libadwaita windows on Linux, WinUI 3 windows on Windows.

Two crates:

- `actionui-sys` - the raw C declarations and the link setup. No logic.
- `actionui` - the safe API: `App`, `Window`, action and lifecycle handlers, element values, rows, properties, dialogs, file panels, the menu bar.

The Rust program links ActionUI's application layer (`ActionUIAppKitApplication` on macOS, its GTK counterpart on Linux, its WinUI counterpart on Windows), the same one the Python and Node.js modules use. That layer creates the windows and the menu bar and runs the event loop; the Rust code describes the interface in JSON and reacts to named actions.

On iOS, and in a macOS app built with Xcode, the Rust code is a **guest** instead: a static library inside a SwiftUI app whose Swift side is a few lines. ActionUI's SwiftUI App shell (`ActionUISwiftUIApplication`) runs the app and calls the Rust code's start function, which registers handlers and opens windows as a program does on macOS. On Android the same Rust code is a guest of ActionUI's guest shell (`ActionUIGuestActivity`), as a shared library the app's manifest names, with no Kotlin of its own. See "Rust as a guest: iOS, and Xcode apps on macOS" in [BUILD_GUIDE.md](BUILD_GUIDE.md), and the example [`Examples/ShoppingList`](../Examples/ShoppingList/). The Android setup is in "Rust as a guest on Android".

Documentation:

- [RUST_API_REFERENCE.md](RUST_API_REFERENCE.md) - every type and method.
- [BUILD_GUIDE.md](BUILD_GUIDE.md) - building, using the crates in your own project, packaging as an `.app`, common problems.

Status: `actionui` covers everything the C adapter and the application layer offer, the same ground as the Python module. The one function left unwrapped is `actionUILoadHostingControllerFromURL`, for programs that create their own windows; it is declared in `actionui-sys`.

## Requirements

- macOS 14.6 or later, Xcode (to build the ActionUI frameworks), Rust 1.85 or later.
- iOS 17.6 or later, as a guest: Xcode, and the Rust targets `aarch64-apple-ios` and `aarch64-apple-ios-sim`.
- Android 12 or later, as a guest: the Android SDK with NDK 29, and the Rust target `aarch64-linux-android` (`x86_64-linux-android` for an x86_64 emulator).
- Linux: the ActionUI library package (`libActionUI.so`, made on a Linux machine with Swift), Rust 1.85 or later, and GTK 4, libadwaita and libsoup 3 (their run-time libraries, needed to link as well as to run). See "Building on Linux" in [BUILD_GUIDE.md](BUILD_GUIDE.md).

## Build

```sh
cd ActionUIRust
./build_frameworks.sh          # builds the static frameworks into ./frameworks/Release
cargo build
cargo run --example temperature_converter
cargo run --example folder_contents
```

The examples, in `actionui/examples`:

- `temperature_converter` - the Rust host for `Examples/TemperatureConverter`, on the same JSON as the Swift, Android and web hosts. Values and one action.
- `folder_contents` - a table filled from a worker thread, a menu bar, a file panel and an alert.
- `host_surface` - a sketch pad whose canvas Rust draws with wgpu, inside an ActionUI window with its controls (the `HostSurface` element). Needs the add-on: `cargo run --example host_surface --features host-surface,wgpu`.

`actionui-sys` looks for the frameworks in `ActionUIRust/frameworks/Release`. To use frameworks built elsewhere, set `ACTIONUI_FRAMEWORKS_DIR` to the directory that contains the `.framework` bundles.

The frameworks are static libraries, so the result is one self-contained executable. It depends only on system frameworks and the Swift runtime that ships with macOS.

On Linux, set `ACTIONUI_LIBRARY_DIR` to the unpacked library package instead. The program links `libActionUI.so`, and run outside cargo it needs a copy of that file beside it.

## Using the crates from your own project

```toml
[target.'cfg(any(target_os = "macos", target_os = "linux"))'.dependencies]
actionui = { path = "/path/to/ActionUI/ActionUIRust/actionui" }
```

Add this to your project's `.cargo/config.toml`, or the linker warns about every ActionUI object file being built for a newer macOS than the program; the second part gives Linux programs the `$ORIGIN` rpath through which they find `libActionUI.so` beside them:

```toml
[env]
MACOSX_DEPLOYMENT_TARGET = "14.6"

[target.'cfg(target_os = "linux")']
rustflags = ["-C", "link-arg=-Wl,-rpath,$ORIGIN"]
```

## A first program

```rust
use actionui::App;

const NAME_FIELD: i64 = 1;
const GREETING: i64 = 2;

fn main() -> actionui::Result<()> {
    let app = App::new()?;
    if !actionui::running_from_bundle() {
        app.set_name("Greeter")?;      // an .app bundle names itself in its Info.plist
    }
    let window = app.present_window_from_json(include_str!("Greeter.json"), Some("Greeter"))?;

    app.on_action("greet", move |_action| {
        let name = window.get_string(NAME_FIELD).ok().flatten().unwrap_or_default();
        let _ = window.set_string(GREETING, &format!("Hello, {name}!"));
    });

    app.run()
}
```

## Packaging as an application

```sh
cargo build --release --example folder_contents
./make_app_bundle.sh target/release/examples/folder_contents "Folder Contents"
```

`make_app_bundle.sh` wraps an executable in an `.app` bundle with an `Info.plist` and an optional icon, signed for this Mac. See [BUILD_GUIDE.md](BUILD_GUIDE.md) for what changes in a bundled program.

## Rules to know

- **Threads.** `App` exists only on the main thread, which `App::run` hands to the event loop, and handlers run there. A `Window` can be moved to any thread and used from it: a setter returns at once and is applied later, a getter waits for the main thread. So never make the main thread wait for a worker that calls into a window; the two would wait for each other forever. `actionui::main_thread::dispatch(closure)` runs a closure on the main thread, for work that needs the `App`.
- **`App::run` does not return.** Quitting ends the process from inside the event loop. Do final work in `App::on_will_terminate`. Calling it again while the application runs (from a handler) panics. A guest has no `run`: its start function returns, and the SwiftUI app runs the event loop.
- **Handlers are `Fn`.** A handler can be entered again while it runs (one that shows a modal alert keeps the event loop going), so changing state goes in a `Cell` or `RefCell`.
- **Panics.** A panic in a handler is caught, written to standard error and to ActionUI's log, and the application keeps running.
- **Setters are queued.** A setter returns before the value is applied; an unknown element ID is reported in ActionUI's log, not as an error. Getters return `Ok(None)` when an element has no value.

## What is where

| To do this | Use |
|---|---|
| Open a window | `App::present_window_from_json`, `_from_file`, `_from_url` |
| React to a button, menu item or changed value | `App::on_action`, `App::on_any_action` |
| Read and write a control's value | `Window::get_string`, `set_string`, `get_int`, `get_double`, `get_bool`, `get_value`, `set_value` |
| Fill a Table or List, select a row | `Window::set_rows`, `append_rows`, `get_rows`, `select_row`, `select_row_with_content` |
| Change a title, disable or hide a control | `Window::set_property` |
| Add or remove controls while the window is open | `Window::insert_element`, `insert_row`, `remove_element` |
| Show a sheet, an alert, a list of choices or a toast in a window | `Window::present_modal`, `present_alert`, `present_confirmation_dialog`, `present_toast` |
| Ask with a standalone alert, or for files | `actionui::panels::Alert`, `OpenPanel`, `SavePanel` (not in a guest) |
| Open a window from a JSON file among the app's resources, as a guest | `App::present_window_from_resource` |
| Keep settings between runs; find the app's folders (Apple systems) | `actionui::preferences`, `actionui::places` |
| Add menus and menu items | `App::load_menu_bar` |
| Let child processes drive the windows | `App::start_remote_server` |

## Tests

```sh
cargo test                                                         # no window needed
ACTIONUI_GUI_TESTS=1 cargo test -p actionui --test window_lifecycle   # opens a window
```

`actionui-sys/tests/declarations.rs` compares the hand-written declarations with the headers of the frameworks being linked (functions with the generated headers, enums and callback types with the C headers), and fails when one was added, removed or changed on either side. Run it after rebuilding the frameworks. On Linux it compares them with the library package's C headers.
