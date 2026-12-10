# Shopping List (ActionUI Example - the Rust edition)

A shopping list: type an item and add it, tap an item to rename or delete it in a sheet. The list is kept between runs, and a status line reports what the app hears from the system (launched, active, inactive). One JSON screen, one JSON sheet.

What makes this one different: **all of the app logic is Rust.** The Swift side is the `App` struct, a few lines long. It starts the Rust code with **ActionUISwiftUIApplication**, ActionUI's SwiftUI App shell for app logic written in another language (a "guest"). The Rust code opens the window, handles every action and lifecycle event, and keeps the list with `actionui::preferences`. The same Swift and Rust run on iOS and on macOS, and the same Rust runs on Android in ActionUI's guest shell (ActionUIGuestActivity), with no Kotlin of its own.

## The one idea: a SwiftUI App shell around Rust

```
   apple/ShoppingListApp.swift                 rust/src/guest.rs
   @main struct ShoppingListApp: App           #[unsafe(no_mangle)]
     init() {                                  pub extern "C" fn shopping_list_start() {
       ActionUIGuestApp.start(  ------------->     let Ok(app) = App::new() else { return };
         shopping_list_start)                      app.on_action("item.add", ...);
     }                                             app.on_did_become_active(...);
     var body: some Scene {                        app.present_window_from_resource(
       ActionUIGuestScene()   <-------------         "ShoppingList.json", ...);
     }                                         }   // returns; the shell runs the app
```

- **Start:** the App's init calls `shopping_list_start` once, on the main thread. It registers the handlers, opens the window and returns. The shell runs the app and calls the Rust handlers on the main thread.
- **Windows:** `ActionUIGuestScene` shows the windows the Rust code opens. On iPhone that is the one window; on macOS a guest can open more.
- **Lifecycle:** the shell turns the scene's phases into the lifecycle handlers (`on_did_finish_launching`, `on_did_become_active`, `on_did_resign_active`, ...).
- **Linking:** the Rust code is a static library, `libshopping_list.a`, linked into the app. It links nothing itself: the app links ActionUI, the shell and the C interface that the `actionui` crate calls.

## Layout

```
ShoppingList/
  README.md
  shared/
    ShoppingList.json        the window
    ItemSheet.json           the sheet (built into the Rust library with include_str!); Cancel on macOS
  rust/
    Cargo.toml               a static library; a workspace of its own
    include/shopping_list.h  the start function, for Swift (the app's bridging header)
    src/lib.rs
    src/list.rs              the list itself: plain Rust, tested with cargo test
    src/guest.rs             the ActionUI side: start function, handlers, saved items
  apple/
    project.yml              XcodeGen spec (+ the committed ShoppingList.xcodeproj)
    generate_xcodeproj.sh
    ShoppingListApp.swift    the whole Swift side
    build_rust.sh            the Xcode phase that runs cargo for the platform being built
    ShoppingListUITests/     taps, typing and the sheet, in the iOS simulator
  android/
    settings.gradle.kts      takes ActionUI (the library and the guest shell) from ActionUIAndroid
    shoppinglist/            the app: a manifest that names the Rust library, and a build step that runs cargo
      src/androidTest/       adding, renaming and deleting, on a device or emulator
```

There is no web host: the guest shells are for native apps.

## Data contract (the JSON's ids)

| id | element | Rust does |
|---|---|---|
| 2  | TextField "New item" | **reads** the name on `item.add`; **empties** it when the item is added |
| 3  | List | **sets** the rows (one column, the name); **reads** the selected row on `item.selected`; **clears** the selection when the sheet closes |
| 4  | Text (status line) | **writes** the item count, the last lifecycle event, and why a change was refused |
| 21 | TextField "Name" (sheet) | **fills** it with the item's name when the sheet opens; **reads** it on `item.rename` |

Item names are unique, compared without regard to case: a List reports its selected row by the row's text, so the text must identify the item.

The field's `actionID:ios` and the button's `keyboardShortcut:macos` are platform-suffixed keys: each applies on that platform only. On macOS a TextField's action also fires when the field loses focus, which would add a half-typed name when the user clicks a row. So on macOS only the Add button adds, and Return triggers it.

## Action table

| actionID | from | Rust does |
|---|---|---|
| `item.add` | the Add button; Return (on iOS the field's, on macOS the button's shortcut) | adds the trimmed name, saves, sets the rows; a refusal goes in the status line |
| `item.selected` | List | opens ItemSheet.json as a sheet for the selected item |
| `item.rename` | Save (sheet) | renames the item, saves, closes the sheet |
| `item.delete` | Delete (sheet) | removes the item, saves, closes the sheet |
| `item.cancel` | Cancel (sheet, macOS only: a macOS sheet has no swipe down; Esc triggers it) | closes the sheet; the name typed there is dropped |
| `item.sheet.closed` | the sheet's dismissal (Save, Delete, Cancel, or a swipe down on iOS) | forgets the item, clears the List's selection |

Lifecycle handlers: `on_did_finish_launching`, `on_did_become_active` (counts the times), `on_did_resign_active`. They only update the status line: the list is saved on every change.

## Run it

You need Rust ([rustup.rs](https://rustup.rs)) and the targets you build for:

```
rustup target add aarch64-apple-ios-sim aarch64-apple-ios aarch64-apple-darwin
```

(Add `x86_64-apple-ios` or `x86_64-apple-darwin` for an Intel simulator or Mac.)

```
open Examples/ShoppingList/apple/ShoppingList.xcodeproj
# pick ShoppingList_iOS or ShoppingList_macOS, and run
```

The "Build the Rust guest" phase (`build_rust.sh`) runs `cargo build` for the platform and architectures Xcode is building. It uses the release profile outside Debug, and `--features guest` on macOS. It puts the library in the target's temporary folder, where the link step finds it. The phase runs cargo from `~/.cargo/bin` (or `$CARGO_HOME/bin`), where rustup installs it: Xcode's search path does not include that folder.

Tests:

```
cd Examples/ShoppingList/rust && cargo test        # the list logic
# the UI test: Product > Test on the ShoppingList_iOS scheme, or
xcodebuild -project Examples/ShoppingList/apple/ShoppingList.xcodeproj \
  -scheme ShoppingList_iOS -destination 'platform=iOS Simulator,name=iPhone 17' test
```

The UI test adds an item, checks that it is still there after a relaunch, renames it in the sheet and deletes it. It uses a new name each run and leaves the saved list as it was.

### Android

The app is ActionUI's guest shell, `ActionUIGuestActivity`, named in `shoppinglist/src/main/AndroidManifest.xml` with two meta-data entries: the Rust library (`shopping_list`) and its start function (`shopping_list_start`). The manifest gives the app the `Theme.ActionUI` window theme, so it is light or dark with the system's mode. The shell loads `libactionui.so`, ActionUI's C interface on Android, and the Rust library, calls the start function, and shows the window it opens. There is no Kotlin in the app.

You need Rust and its Android target (`rustup target add aarch64-linux-android`), and the Android SDK with NDK 29.0.14206865.

```
cd Examples/ShoppingList/android
./gradlew :shoppinglist:assembleDebug                 # the app
./gradlew :shoppinglist:connectedDebugAndroidTest     # the test, on a device or emulator
```

The build runs `cargo rustc --lib --crate-type cdylib --release --features guest --target aarch64-linux-android` for each ABI in `rustAbis` (`shoppinglist/build.gradle.kts`), linked against the guest shell's `libactionui.so`, and puts `libshopping_list.so` among the app's native libraries. It is a shared library on Android only: there the Rust library must name `libactionui.so` for the Android loader to find ActionUI, while an Apple app links ActionUI itself. Add `x86_64` and `x86_64-linux-android` for an x86_64 emulator.

The test adds an item, renames it in the sheet and deletes it, with a new name each run. On Android a TextField reports no submit here (its `actionID` is `actionID:ios`), so the Add button adds.
