//! The Shopping List example's app logic, in Rust, as a guest of ActionUI's SwiftUI App shell.
//!
//! - [`list`]: the list itself, plain Rust with its own tests (`cargo test`).
//! - `guest`: the ActionUI side. The start function the Swift App calls, the action and lifecycle
//!   handlers, and the saved items (Apple systems: `actionui::preferences` is Apple-only for now).

pub mod list;

// iOS, or a macOS app with the guest feature (build_rust.sh): a plain `cargo test` on a Mac builds the list
// logic only.
#[cfg(any(target_os = "ios", all(target_os = "macos", feature = "guest")))]
mod guest;
