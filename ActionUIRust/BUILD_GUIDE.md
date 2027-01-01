# ActionUI for Rust - Build Guide

## How the parts fit

```
Your Rust program
    |  safe Rust API
actionui crate            App, Window, handlers, panels
    |  unsafe extern "C" calls
actionui-sys crate        declarations and link setup, no logic
    |  C functions, statically linked
ActionUICAdapter + ActionUIAppKitApplication + ActionUIMenuBar + ActionUIRemote + ActionUI
    |  Swift
macOS system frameworks   Foundation, AppKit, SwiftUI (dynamic, part of macOS)
```

The five ActionUI frameworks are static libraries. Their code is copied into your executable when it is linked, so the result is one file that needs nothing from ActionUI installed on the Mac that runs it. It depends only on system frameworks and on the Swift runtime in `/usr/lib/swift`, both part of macOS.

`ActionUIAppKitApplication` is the application layer shared with the Python and Node.js modules. It creates the windows and the menu bar and runs the event loop. Rust code never creates a window itself.

## Requirements

- macOS 14.6 or later.
- Xcode 26.4 or later (Swift 6.3), to build the ActionUI frameworks. The Command Line Tools alone are not enough.
- Rust 1.85 or later (the crates use the 2024 edition).

## Build

```sh
cd ActionUIRust
./build_frameworks.sh
cargo build
cargo run --example temperature_converter
cargo run --example folder_contents
```

### Step 1 - the frameworks

`build_frameworks.sh` runs `xcodebuild` on the `ActionUIAppKitApplication` scheme: Release, for both Apple silicon and Intel. That one scheme also builds the four frameworks it depends on. The output goes to `ActionUIRust/frameworks/Release`; pass a directory to the script to put it in that directory's `Release` folder instead. The full `xcodebuild` output is kept in `xcodebuild.log` in the output directory.

Run the script again after any change to ActionUI's Swift sources. Cargo notices that the libraries changed and links again.

### Step 2 - the crates

`actionui-sys/build.rs` tells the linker where the frameworks are and which system frameworks and Swift library directories they need. It looks in `ActionUIRust/frameworks/Release`. To link frameworks built somewhere else, set `ACTIONUI_FRAMEWORKS_DIR` to the directory that holds the `.framework` bundles:

```sh
ACTIONUI_FRAMEWORKS_DIR=/path/to/Release cargo build
```

### The HostSurface add-on (optional)

`build_frameworks.sh` also builds `ActionUIHostSurface.framework`, the add-on for the `HostSurface` element: a part of the window that your program draws with its own renderer (Metal, wgpu). The crates link it only with their `host-surface` feature, so programs that do not use the element do not carry it:

```toml
actionui = { path = "/path/to/ActionUI/ActionUIRust/actionui", features = ["host-surface"] }
```

On Linux the element is part of `libActionUI.so` and the feature links nothing more; with `wgpu` it also turns on wgpu's Vulkan and OpenGL ES backends, since the canvas there renders offscreen. Its raw declarations are in `actionui_sys::host_surface`.

## Using the crates in your own project

```toml
# Cargo.toml
[target.'cfg(target_os = "macos")'.dependencies]
actionui = { path = "/path/to/ActionUI/ActionUIRust/actionui" }
serde_json = "1"        # optional, for the json! macro
```

```toml
# .cargo/config.toml
[env]
MACOSX_DEPLOYMENT_TARGET = "14.6"
```

Without the deployment target the linker prints a warning for every ActionUI object file, because the frameworks are built for macOS 14.6 and Rust's default target is older.

If a release build fails on macOS 27 with "mis-aligned LINKEDIT string pool" while compiling `serde`, add this to your `Cargo.toml` (the workspace in `ActionUIRust` has it):

```toml
[profile.release.build-override]
strip = "none"
```

Cargo strips the build tools of a release build, such as serde's derive macro, and the loader of macOS 27 refuses a library stripped by the `strip` tool of Xcode 27. The setting leaves those tools unstripped. It does not change your program.

## Rust as a guest: iOS, and Xcode apps on macOS

An iOS app cannot be a bare executable with its own event loop, so there the Rust code is a **guest**. It is a static library inside a SwiftUI app, and ActionUI's SwiftUI App shell (`ActionUISwiftUIApplication`) runs the app. The same setup works for a macOS app built with Xcode. [`Examples/ShoppingList`](../Examples/ShoppingList/) is a complete one, for iOS and macOS, with a UI test.

```
Your SwiftUI App (Swift: a few lines)
    |  ActionUIGuestApp.start(my_app_start), ActionUIGuestScene()
ActionUISwiftUIApplication    the scene, the windows, the lifecycle, the actionUIApp* functions
    |  calls the start function once, from the App's init
Your Rust static library      actionui crate: App, handlers, windows (no run)
    |  C functions (ActionUIC.h, ActionUIApp.h)
ActionUICAdapter + ActionUI   linked by the app, as Swift packages
```

The crates link nothing in a guest on Apple systems: the app links ActionUI. `build_frameworks.sh` is not needed. (On Android they link `libactionui.so`; see "Rust as a guest on Android".)

### The crate

```toml
# Cargo.toml
[lib]
crate-type = ["staticlib"]

[features]
guest = ["actionui/guest"]     # passed for macOS builds; implied on iOS

[dependencies]
actionui = { path = "/path/to/ActionUI/ActionUIRust/actionui" }
```

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-darwin
cargo build --target aarch64-apple-ios-sim              # the iOS simulator on Apple silicon
cargo build --target aarch64-apple-darwin --features guest   # a macOS app built with Xcode
```

Export one start function with `#[unsafe(no_mangle)] pub extern "C"`, declare it in a C header, and pass it to `ActionUIGuestApp.start` from the App's init. What a start function does, and what a guest lacks (`App::run`, `actionui::panels`), is in [RUST_API_REFERENCE.md](RUST_API_REFERENCE.md), "A guest of the SwiftUI App shell".

**One Rust library per app.** Each Rust static library carries its own copy of the Rust standard library, and two of them in one app can clash at link time (duplicate symbols). If the app has other Rust code (UniFFI bindings, for one), build it and the `actionui` code as one static library.

**Tests.** A guest build cannot link a test program: it links nothing, and the app is what supplies ActionUI. `cargo test --features guest` fails for that reason. Keep the logic in plain Rust and test it with a normal `cargo test` on the Mac, as the example does (`src/list.rs`), and test the app as a whole with an Xcode UI test.

### The Xcode project

- **Swift packages:** add the ActionUI package and link three of its products: `ActionUI`, `ActionUISwiftUIApplication` and `ActionUICAdapter` (the C functions the crate calls).
- **The start function:** a C header that declares it, used as the target's bridging header (`SWIFT_OBJC_BRIDGING_HEADER`).
- **A build phase before the sources compile:**
  - It runs `cargo build` for `$PLATFORM_NAME` and each of `$ARCHS`: `aarch64-apple-ios` for a device, `aarch64-apple-ios-sim` for the simulator, `aarch64-apple-darwin` with `--features guest` for macOS.
  - It joins the results with `lipo` into one library in `$TARGET_TEMP_DIR`.
  - The example's `apple/build_rust.sh` does this. Xcode's search path does not include `~/.cargo/bin`, so the script names cargo by its full path.
- **Linking:** `LIBRARY_SEARCH_PATHS` names that folder, and `OTHER_LDFLAGS` adds `-l<your crate>`.
- **`ENABLE_USER_SCRIPT_SANDBOXING = NO`:** the phase reads the crate and writes its `target` folder, outside what a sandboxed phase may touch.
- **The window's JSON:** add it to the app's resources. `present_window_from_resource("Root.json", ...)` finds it there.

### Shipping

- **Privacy manifests:** ActionUI's packages ship their own `PrivacyInfo.xcprivacy`, and Xcode puts them in the app. The SwiftUI shell declares `UserDefaults`, used by `actionui::preferences`. The app's own manifest needs nothing for ActionUI.
- **License notices:** the Rust standard library is linked into the app, so the app's notices include its licenses. The toolchain's `COPYRIGHT-library.html` lists them, but not the crates the standard library uses for backtraces: `addr2line`, `object`, `memchr`, `miniz_oxide` and `adler2`. Those are linked into iOS apps too, so include their MIT license texts as well.

## Building on Linux

The same crates build on Linux, against the ActionUI library package instead of the frameworks. No Swift installation is needed: `libActionUI.so` carries the Swift runtime, and ActionUI draws with GTK 4 and libadwaita.

Requirements: Rust 1.85 or later, a C linker (`cc`, as for any Rust program), and GTK 4, libadwaita and libsoup 3. Their run-time libraries are enough, but the link needs them too: the linker looks for every library `libActionUI.so` depends on.

1. Make the library package on a Linux machine with Swift (see `ActionUIAdwaita/README.md`):

   ```sh
   Scripts/prepare-linux-symbols.sh
   swift build -c release --static-swift-stdlib --package-path ActionUIAdwaita/Library --product ActionUI
   Scripts/make-linux-library-package.sh ActionUIAdwaita/Library/.build/release <output folder>
   ```

   and unpack `actionui-<version>-linux-<arch>.tar.gz`.

2. Build, pointing `ACTIONUI_LIBRARY_DIR` at the unpacked folder (or put its `lib/` and `include/` folders in `ActionUIRust/library`):

   ```sh
   cd ActionUIRust
   ACTIONUI_LIBRARY_DIR=/path/to/actionui-0.9.0-linux-aarch64 cargo build
   ACTIONUI_LIBRARY_DIR=/path/to/actionui-0.9.0-linux-aarch64 cargo run --example temperature_converter
   ```

The program links `libActionUI.so` dynamically. `cargo run` and `cargo test` find the build's copy of it by themselves. To run the program anywhere else, put a copy of `libActionUI.so` in the same folder as the executable (and, when you give the program to others, the package's `LICENSE.txt`, `LICENSE-MaterialSymbols.txt`, `LICENSE-FluentSystemIcons.txt`, `LICENSE-RichText.txt`, `LICENSE-AsyncImageCache.txt`, `LICENSE-DiffView.txt`, `LICENSE-ChatView.txt` and `LICENSE-Swift.txt`, the licenses of the library and of the icons, packages and Swift runtime compiled into it): `.cargo/config.toml` gives Linux programs an `$ORIGIN` rpath, so they look for it there. A program of your own needs the same setting in its `.cargo/config.toml` (cargo reads that file from the folder it is started in and the folders above it, not from the dependency's):

```toml
[target.'cfg(target_os = "linux")']
rustflags = ["-C", "link-arg=-Wl,-rpath,$ORIGIN"]
```

A `RUSTFLAGS` environment variable replaces these flags, and a `build.rustflags` setting does not add to them; put the rpath argument there too if you use either.

The dependency names both systems:

```toml
[target.'cfg(any(target_os = "macos", target_os = "linux"))'.dependencies]
actionui = { path = "/path/to/ActionUI/ActionUIRust/actionui" }
```

Differences from macOS:

- `Window::content_size_limits` measures a window on screen, where GTK sizes the widgets, and is `None` for one that is not; its minimum is GTK's, not SwiftUI's for a zero proposal.
- `App::start_remote_server` puts the socket in `$XDG_RUNTIME_DIR` by default (else `$TMPDIR`, else `/tmp`).
- `actionui::running_from_bundle` returns false, and `make_app_bundle.sh` is for macOS.
- The menu bar's commands appear in a menu at the end of each window's header bar, as GNOME applications do.
- `actionui-sys` leaves out `actionUILoadHostingControllerFromURL`, which Linux does not have.

## Building on Windows

The same crates build on Windows 11 (x64 or Arm64), against the Windows library package. ActionUI draws with WinUI 3 there.

Requirements: Rust 1.85 or later with the MSVC toolchain (`x86_64-pc-windows-msvc` or `aarch64-pc-windows-msvc`), the Visual Studio C++ build tools (its linker), and, on the machine that runs the program, the Windows App SDK runtime 2.7 (see `ActionUIWinUI/README.md`).

1. Make the library package on a Windows machine with Swift (see `ActionUIWinUI/README.md`): `python Scripts\ci-windows.py winui` builds `ActionUI.dll` and puts the package in `.build\ci-windows-package\actionui-windows-<arch>` (`bin\` with `ActionUI.dll` and the DLLs it loads, `lib\ActionUI.lib`, `include\`).

2. Build, pointing `ACTIONUI_LIBRARY_DIR` at the package:

   ```bat
   cd ActionUIRust
   set ACTIONUI_LIBRARY_DIR=C:\path\to\actionui-windows-arm64
   cargo build
   cargo run --example temperature_converter
   ```

The program links `ActionUI.dll` through its import library. `cargo run` and `cargo test` find the build's copies of the package's DLLs by themselves (the build copies `bin\` next to the import library). To run the program anywhere else, put the package's `bin\` folder's DLLs in the same folder as the executable, where Windows looks for a program's DLLs (and, when you give the program to others, the package's license files).

The dependency names the system with the others:

```toml
[target.'cfg(any(target_os = "macos", target_os = "linux", target_os = "windows"))'.dependencies]
actionui = { path = "/path/to/ActionUI/ActionUIRust/actionui" }
```

HostSurface on Windows: the `host-surface` feature needs nothing more (the element is in `ActionUI.dll`); the surface is a frame sink, so a client presents its frames with `SurfaceId::present_pixels`. With `wgpu`, `wgpu_surface::FrameSink` renders with Direct3D 12, on WARP, Windows' software renderer, where there is no GPU.

Differences from macOS:

- The menu bar is a row across the top of every window (File, Edit, Format, View, the program's own menus, Tools, Window and Help, each only when it has items), placed by the same rules as on Linux.
- `App::start_remote_server` listens on a named pipe (`\\.\pipe\...`), not a socket, and exports nothing to child processes: give a child the endpoint and a token of its own (`App::mint_remote_token`) in `ACTIONUI_REMOTE_ENDPOINT` and `ACTIONUI_REMOTE_TOKEN` (`ActionUIRemote/PROTOCOL.md`, section 12).
- `actionui::running_from_bundle` returns false, and `make_app_bundle.sh` is for macOS.

## Rust as a guest on Android

On Android, ActionUI is the Kotlin library (`ActionUIAndroid`), and its guest shell runs Rust app logic the way the SwiftUI App shell does on iOS. The same crate and JSON can serve both: [`Examples/ShoppingList`](../Examples/ShoppingList/) runs one Rust crate on iOS, macOS and Android.

```
Your Android app (no Kotlin: a manifest)
    |  names the activity, the Rust library and its start function
ActionUIGuestActivity         the activity, the one window, the lifecycle (ActionUIAndroid :guest)
    |  loads libactionui.so and your library, calls the start function once
Your Rust shared library      actionui crate: App, handlers, windows (no run)
    |  C functions (ActionUIC.h, ActionUIApp.h)
libactionui.so                the same C functions over the Kotlin library, through JNI
```

### The crate

The crate is the one an iOS app uses, with the `guest` feature. On Android it must be a shared library that names `libactionui.so`, so the Android loader can find ActionUI's functions. A shared library cannot link on Apple systems, where the app supplies ActionUI, so choose the crate type per build instead of in `Cargo.toml`:

```sh
rustup target add aarch64-linux-android                 # and x86_64-linux-android for an x86_64 emulator
NDK=$HOME/Library/Android/sdk/ndk/29.0.14206865/toolchains/llvm/prebuilt/darwin-x86_64/bin
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER=$NDK/aarch64-linux-android31-clang
export CC_aarch64_linux_android=$NDK/aarch64-linux-android31-clang AR_aarch64_linux_android=$NDK/llvm-ar
# The folder of libactionui.so for the ABI, after: cd ActionUIAndroid && ./gradlew :guest:assembleRelease
export ACTIONUI_ANDROID_LIB_DIR=/path/to/ActionUIAndroid/guest/build/intermediates/cxx/Release/<id>/obj/local/arm64-v8a
cargo rustc --lib --crate-type cdylib --release --features guest --target aarch64-linux-android
```

The result, `target/aarch64-linux-android/release/lib<your crate>.so`, goes among the app's native libraries for that ABI (`jniLibs/arm64-v8a`). The example's `android/shoppinglist/build.gradle.kts` does all of this in a Gradle task per ABI, which finds `libactionui.so` and the NDK's clang by itself.

The start function is the one an iOS app calls: `#[unsafe(no_mangle)] pub extern "C" fn my_app_start()`. What differs on Android is in [RUST_API_REFERENCE.md](RUST_API_REFERENCE.md), "A guest of the SwiftUI App shell", under "On Android".

### The Android project

- **Gradle:** the app depends on `com.abracode.actionui:guest`, which brings the Kotlin library and `libactionui.so`. The example takes both from this repository with `includeBuild("../../../ActionUIAndroid")` in its `settings.gradle.kts`.
- **The manifest:** the launcher activity is `com.abracode.actionui.guest.ActionUIGuestActivity`, with two meta-data entries:

  ```xml
  <meta-data android:name="com.abracode.actionui.guest.library" android:value="my_app" />       <!-- libmy_app.so -->
  <meta-data android:name="com.abracode.actionui.guest.start" android:value="my_app_start" />   <!-- default: guest_start -->
  ```

  Give the application or the activity `android:theme="@style/Theme.ActionUI"`, from ActionUI's library: its window is light or dark with the system's mode, as the content is.

- **The window's JSON:** among the app's assets. `present_window_from_resource("Root.json", ...)` finds it there. JSON the Rust code presents as a sheet can be built into the library with `include_str!`.
- **Tests:** an instrumented Compose test of `ActionUIGuestActivity` reaches the Rust handlers through every tap; the example's `ShoppingListTest` is one.

### Shipping

- **License notices:** as on iOS, the app links the Rust standard library and the crates it uses for backtraces; include their licenses.
- **ABIs:** build the library for each ABI the app ships, `arm64-v8a` at least, `x86_64` too for emulators on Intel Macs.

## HostSurface on Android

Without the `guest` feature, a Rust library on Android is a client of HostSurface elements only: a shared library the app loads, which binds a delegate with `actionui::host_surface::set_delegate` from a JNI function called on the main thread, and draws on the element's native window (`SurfaceHandle::NativeWindow`; with `wgpu`, `wgpu_surface::create` makes a Vulkan or OpenGL ES surface on it). The crates build for Android only with the `host-surface` feature, and link `libactionui_hostsurface.so`, the add-on's C interface, which `:addon-hostsurface` builds and puts in the app.

`examples/host_surface_android.rs` is such a library, for the "demo.rust" element of the add-on test app (`ActionUIAndroid/addon-testapp`):

```sh
rustup target add aarch64-linux-android
NDK=$HOME/Library/Android/sdk/ndk/29.0.14206865/toolchains/llvm/prebuilt/darwin-x86_64/bin
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER=$NDK/aarch64-linux-android31-clang
export CC_aarch64_linux_android=$NDK/aarch64-linux-android31-clang AR_aarch64_linux_android=$NDK/llvm-ar
# The add-on's library for the ABI (cd ActionUIAndroid && ./gradlew :addon-hostsurface:assembleDebug):
export ACTIONUI_HOSTSURFACE_LIB_DIR=/path/to/ActionUIAndroid/addon-hostsurface/build/intermediates/stripped_native_libs/debug/stripDebugDebugSymbols/out/lib/arm64-v8a
cargo build --release -p actionui --example host_surface_android --features host-surface,wgpu --target aarch64-linux-android
mkdir -p target/android-demo-libs/arm64-v8a
cp target/aarch64-linux-android/release/examples/libhost_surface_android.so target/android-demo-libs/arm64-v8a/
# Then the app, with the library in it. It needs AsyncImageCache and RichText checked out beside ActionUI:
cd ../ActionUIAndroid && ./gradlew :addon-testapp:assembleDebug -Pactionui.siblingBuilds=AsyncImageCache,RichText -PrustDemoLibs=/path/to/ActionUIRust/target/android-demo-libs
```

Main-thread work the crate defers (freeing a delegate unbound inside a callback, `main_thread::dispatch`) runs on the app's main Looper, which the first `set_delegate` attaches to.

## Where the interface JSON lives

Three ways, each with its own `App` call:

| Where | Call | Notes |
|---|---|---|
| Compiled into the program | `present_window_from_json(include_str!("ui.json"), ...)` | One file to ship. A change needs a rebuild. |
| A file on disk | `present_window_from_file(path, ...)` | Can be edited without a rebuild. The program has to find the file. |
| A web server | `present_window_from_url("https://...", ...)` | Loaded after the window appears. |

`include_str!` resolves its path against the source file that contains it.

## Packaging as an application

`cargo build` produces a bare executable. It runs, but its name and icon come from `App::set_name` and `App::set_icon`, and the Finder shows it as a command-line tool. `make_app_bundle.sh` wraps it in an application bundle:

```sh
cargo build --release --example folder_contents
./make_app_bundle.sh target/release/examples/folder_contents "Folder Contents"
open "target/release/examples/Folder Contents.app"
```

```
./make_app_bundle.sh <executable> "<App Name>" [bundle-identifier] [icon.icns]
```

The script creates `<App Name>.app` beside the executable, writes an `Info.plist`, copies the icon if one is given, and signs the bundle for this Mac only (an ad-hoc signature). To give the application to other people, sign it with a Developer ID certificate and have Apple notarize it.

Two things change for a program that runs from a bundle:

- Do not call `App::set_name`. The bundle's `Info.plist` names the application, and `set_name` discards everything else that file declares. A program that runs both ways checks first:

  ```rust
  if !actionui::running_from_bundle() {
      app.set_name("Folder Contents")?;
  }
  ```

- Files the program reads at run time belong in `Contents/Resources`. Find them from `std::env::current_exe()`: the executable is in `Contents/MacOS`, so the resources are at `../Resources` from it. JSON compiled in with `include_str!` needs none of this.

The default build is for the Mac's own processor. For an application that runs on both Apple silicon and Intel, build each target and join them with `lipo` before bundling:

```sh
rustup target add aarch64-apple-darwin x86_64-apple-darwin
cargo build --release --target aarch64-apple-darwin
cargo build --release --target x86_64-apple-darwin
lipo -create -output my_app target/aarch64-apple-darwin/release/my_app target/x86_64-apple-darwin/release/my_app
```

## Size

A release build of the `folder_contents` example is about 4 MB for one processor type, most of it ActionUI. The linker leaves out the ActionUI and Rust code the program cannot reach.

## Project layout

```
ActionUIRust/
  build_frameworks.sh       builds the static frameworks
  make_app_bundle.sh        wraps an executable in an .app bundle
  Cargo.toml                the workspace
  .cargo/config.toml        the deployment target; the $ORIGIN rpath on Linux
  actionui-sys/
    build.rs                link setup
    src/lib.rs              the C declarations
    tests/declarations.rs   compares the declarations with the framework headers
    tests/link.rs           links and calls one function
  actionui/
    build.rs                sets the cfg actionui_c where ActionUI's C functions are linked
    src/                    the safe API
    examples/               temperature_converter, folder_contents
    tests/window_lifecycle.rs   a real window, run on request
  frameworks/               build output, not in the repository
```

## How values cross the boundary

| Rust | C | Swift |
|---|---|---|
| `&str` | `const char*`, copied into a `CString` for the call | `String` |
| `i64`, `f64`, `bool` | `int64_t`, `double`, `bool` | `Int`, `Double`, `Bool` |
| anything `Serialize` | JSON text as `const char*` | decoded with `JSONDecoder` (`ActionUIJSON`) |
| `String` returned | `char*` owned by the caller, released with `actionUIFreeString` | `strdup` of a `String` |
| `Option<T>` returned | a `bool` result plus an out-parameter, or `NULL` | `nil` |

A string with a zero byte inside cannot become a C string. Such a call returns `Error::InteriorNul` and does nothing.

Handlers are Rust closures kept in a table on the main thread. The C API takes plain function pointers with no extra argument, so the crate registers one fixed function for each kind of event, and that function looks the closure up. A panic inside a closure is caught there and logged; it never crosses into Swift.

## Tests

```sh
cargo test
ACTIONUI_GUI_TESTS=1 cargo test -p actionui --test window_lifecycle
```

The first command needs no window. It includes `actionui-sys/tests/declarations.rs`, which compares the hand-written declarations with the headers of the frameworks being linked and fails when a function, enum or callback type was added, removed or changed on either side. Run it after rebuilding the frameworks. On Linux it compares them with the library package's C headers instead.

The second opens a window for a few seconds and quits by itself. It needs a logged-in session with the display awake. Do not type while it runs: its text field has keyboard focus.

With `--features host-surface`, `cargo test` also runs `actionui-sys/tests/host_surface_declarations.rs`, which compares the add-on's declarations (functions, enums and struct fields, in order) with its framework's headers.

`ACTIONUI_GUI_TESTS=1 cargo test -p actionui --features host-surface --test host_surface_window` runs an application with a `HostSurface` element and checks the delegate rules: created with a Metal layer, no destroy on `hidden` or `padding`, a delegate bound inside a callback taking over after it, a rebind inside `destroyed`, unbinding, window close, and a window closed inside `created` (its `destroyed` arrives after `created` returns).

## Common problems

**`The ActionUI frameworks were not found in ...`** from the `actionui-sys` build script. Run `./build_frameworks.sh`, or point `ACTIONUI_FRAMEWORKS_DIR` at the directory with the `.framework` bundles.

**`The ActionUI library package was not found in ...`** from the build script, on Linux. Set `ACTIONUI_LIBRARY_DIR` to the unpacked library package, as in "Building on Linux".

**`error while loading shared libraries: libActionUI.so`**, on Linux, when the program is run outside cargo. Copy `libActionUI.so` beside the executable; if it is there, the program was built without the `$ORIGIN` rpath (check with `readelf -d`), so cargo was not started in a folder that has the `.cargo/config.toml` shown in "Building on Linux".

**`ld: warning: object file ... was built for newer macOS version`**, many times. Set `MACOSX_DEPLOYMENT_TARGET = "14.6"` as shown above.

**`Set ACTIONUI_ANDROID_LIB_DIR to the folder that holds libactionui.so ...`** from the build script, for an Android guest. Build the guest shell (`./gradlew :guest:assembleRelease` in `ActionUIAndroid`) and point the variable at the folder of `libactionui.so` for the target ABI, as in "Rust as a guest on Android".

**The Android app stops at launch with `UnsatisfiedLinkError`.** The library the manifest names is not among the app's native libraries for the device's ABI. The `com.abracode.actionui.guest.library` value is the library's name without `lib` and `.so`.

**The Android app shows an empty screen, and the log says `no function ... in ...`.** The start function is missing or not exported: export it with `#[unsafe(no_mangle)] pub extern "C"`, and check its name against the `com.abracode.actionui.guest.start` value (`guest_start` when there is none). `llvm-nm -D --defined-only lib<name>.so` lists what the library exports.

**`missing in src/lib.rs: actionUI...`** from the declarations test. A C function was added to ActionUI after the declarations were written. Add it to `actionui-sys/src/lib.rs`.

**`Undefined symbols ... _actionUI...`** at link time. The frameworks are older than the crates. Rebuild them.

**`mis-aligned LINKEDIT string pool`** in a release build. See "Using the crates in your own project".

**The program starts but no window appears.** `App::run` was not reached, or `App::new` failed because it was not called on the main thread. Check the result of each call before `run`.

**The window shows an error text in place of the interface.** The JSON could not be parsed. The reason is in ActionUI's log, which goes to standard output unless `actionui::log::set_logger` redirects it.

## See also

- [RUST_API_REFERENCE.md](RUST_API_REFERENCE.md) - every type and method
- [../Documentation/ActionUI-JSON-Guide.md](../Documentation/ActionUI-JSON-Guide.md) - the interface JSON
- [../Documentation/ActionUI-MenuBar-JSON-Guide.md](../Documentation/ActionUI-MenuBar-JSON-Guide.md) - the menu bar JSON
