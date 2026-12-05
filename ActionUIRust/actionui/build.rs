// Sets the cfg `actionui_c` where ActionUI's C interface is linked: macOS, iOS, Linux and Windows, and Android
// with the guest feature (libactionui.so, app logic in ActionUIGuestActivity). Without it (Android as a
// HostSurface client only) the crate has just the host_surface module, the errors and main_thread.

use std::env;

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    println!("cargo::rustc-check-cfg=cfg(actionui_c)");
    let target_os = env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();
    let guest = env::var_os("CARGO_FEATURE_GUEST").is_some();
    if matches!(target_os.as_str(), "macos" | "ios" | "linux" | "windows") || (target_os == "android" && guest) {
        println!("cargo::rustc-cfg=actionui_c");
    }
}
