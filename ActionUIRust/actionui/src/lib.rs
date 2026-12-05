// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//! Native user interfaces described in JSON and driven from Rust, through ActionUI: SwiftUI
//! on macOS and iOS, GTK and libadwaita on Linux, WinUI on Windows. On iOS the program is a guest in
//! an app that starts it (the SwiftUI App shell runs the app; see `App::present_window_from_resource`).
//!
//! The interface (windows, controls, the menu bar) is ActionUI JSON. The program reacts
//! to named actions and reads and writes element values by their integer IDs.
//!
//! ```no_run
//! use actionui::App;
//!
//! const NAME_FIELD: i64 = 1;
//! const GREETING: i64 = 2;
//!
//! fn main() -> actionui::Result<()> {
//!     let app = App::new()?;
//!     if !actionui::running_from_bundle() {
//!         app.set_name("Greeter")?;
//!     }
//!     let window = app.present_window_from_file("Greeter.json", None)?;
//!
//!     app.on_action("greet", move |_action| {
//!         let name = window.get_string(NAME_FIELD).ok().flatten().unwrap_or_default();
//!         let _ = window.set_string(GREETING, &format!("Hello, {name}!"));
//!     });
//!
//!     app.run()
//! }
//! ```
//!
//! # Threads
//!
//! [`App`] exists only on the main thread, which [`App::run`] hands to the event loop, and
//! handlers run there. A [`Window`] can be moved to any thread and used from it: setters
//! return at once, getters wait for the main thread. Never make the main thread wait for
//! a worker that calls into a window. [`main_thread::dispatch`] runs a closure on the main
//! thread, for work that needs the [`App`].
//!
//! # Panics
//!
//! A panic in a handler is caught and written to standard error and to ActionUI's log,
//! and the application keeps running.

// A guest has no App::run (the app that starts it runs the loop), and docs written for the
// other hosts link to it: rendered as plain text there instead of a warning each.
#![cfg_attr(any(target_os = "ios", feature = "guest"), allow(rustdoc::broken_intra_doc_links))]

#[cfg(not(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows", all(target_os = "android", feature = "host-surface"))))]
compile_error!(
    "the actionui crate supports macOS, iOS (as a guest), Linux and Windows, and Android with the host-surface feature \
     only; put the dependency under \
     [target.'cfg(any(target_os = \"macos\", target_os = \"ios\", target_os = \"linux\", target_os = \"windows\"))'.dependencies] \
     (and, for a HostSurface client on Android, target_os = \"android\" with features = [\"host-surface\"])"
);

// On Android, ActionUI itself is the Kotlin library: a Rust program there is only a client of
// HostSurface elements (libactionui_hostsurface.so), so only the host_surface module, the errors
// and main_thread::dispatch exist.

#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows"))]
mod app;
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows"))]
pub mod config;
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows"))]
mod dialog;
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows", target_os = "android"))]
mod error;
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows", target_os = "android"))]
mod ffi;
#[cfg(all(feature = "host-surface", any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows", target_os = "android")))]
pub mod host_surface;
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows"))]
pub mod log;
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows", target_os = "android"))]
pub mod main_thread;
// Not in a guest (iOS, or the guest feature): the SwiftUI App shell has no application-modal alert or file
// panels (a guest shows an alert in its window: Window::present_alert).
#[cfg(all(any(target_os = "macos", target_os = "linux", target_os = "windows"), not(feature = "guest")))]
pub mod panels;
// Apple systems only for now: the Linux and Windows hosts do not keep preferences yet.
#[cfg(any(target_os = "macos", target_os = "ios"))]
pub mod places;
#[cfg(any(target_os = "macos", target_os = "ios"))]
pub mod preferences;
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows"))]
pub mod trust;
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows"))]
mod window;

#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows"))]
pub use app::{ActionContext, App};
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows"))]
pub use config::{configuration, configure};
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows"))]
pub use dialog::{ButtonRole, DialogButton, InsertPosition, ModalStyle};
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows", target_os = "android"))]
pub use error::{Error, Result};
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows"))]
pub use log::LogLevel;
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows"))]
pub use trust::{Capability, Origin, Source, Trust, TrustPolicy, clear_trust_policy, set_trust_policy};
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows"))]
pub use window::{ContentSizeLimits, Window};

/// The version of the ActionUI library linked into this program.
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows"))]
pub fn version() -> String {
    unsafe { ffi::take_string(actionui_sys::actionUIGetVersion()) }.unwrap_or_default()
}

/// Whether this program was started from inside an application bundle
/// (`Name.app/Contents/MacOS/program`).
///
/// A bundled program takes its name and icon from the bundle's `Info.plist`, and
/// [`App::set_name`] must not be called for it. A program that can be run both ways calls
/// `set_name` only when this returns false. Always false on Linux, which has no bundles.
#[cfg(target_os = "macos")]
pub fn running_from_bundle() -> bool {
    std::env::current_exe().is_ok_and(|path| is_inside_bundle(&path))
}

/// Whether this program was started from inside a macOS application bundle: never on Linux or Windows.
#[cfg(any(target_os = "linux", target_os = "windows"))]
pub fn running_from_bundle() -> bool {
    false
}

/// Whether this program was started from inside an application bundle: always on iOS.
#[cfg(target_os = "ios")]
pub fn running_from_bundle() -> bool {
    true
}

#[cfg(target_os = "macos")]
fn is_inside_bundle(executable: &std::path::Path) -> bool {
    let mut parents = executable.ancestors().skip(1);
    let in_macos = parents.next().is_some_and(|folder| folder.file_name().is_some_and(|name| name == "MacOS"));
    let in_contents = parents.next().is_some_and(|folder| folder.file_name().is_some_and(|name| name == "Contents"));
    let in_app = parents.next().is_some_and(|folder| folder.extension().is_some_and(|extension| extension == "app"));
    in_macos && in_contents && in_app
}

#[cfg(all(test, target_os = "macos"))]
mod tests {
    use std::path::Path;

    use super::is_inside_bundle;

    #[test]
    fn a_bundle_is_recognized_by_the_folders_around_the_executable() {
        assert!(is_inside_bundle(Path::new("/Applications/Folder Contents.app/Contents/MacOS/folder_contents")));
        assert!(!is_inside_bundle(Path::new("/Users/me/project/target/debug/examples/folder_contents")));
        assert!(!is_inside_bundle(Path::new("/Users/me/Thing.app/Contents/Resources/tool")));
        assert!(!is_inside_bundle(Path::new("/Users/me/MacOS/tool")));
        assert!(!is_inside_bundle(Path::new("tool")));
    }
}
