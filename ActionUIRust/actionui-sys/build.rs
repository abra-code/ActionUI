// Finds what implements the ActionUI C functions and tells cargo how to link it.
//
// macOS: the static frameworks. They are Swift static libraries, so besides the
// frameworks themselves the final link needs the Swift library search paths: the object
// files name the Swift libraries they use, and the linker has to be able to find them.
//
// Linux: libActionUI.so from the ActionUI library package, which carries the Swift
// runtime itself. It is copied into OUT_DIR and linked from there: cargo puts search
// paths inside the target folder on the dynamic library path when it runs a program
// (cargo run, cargo test), so no absolute rpath goes into the binaries. A program run on
// its own finds the copy beside it through an $ORIGIN rpath (.cargo/config.toml).
//
// Windows: ActionUI.dll from the Windows library package, through its import library
// (lib/ActionUI.lib), with the DLLs it loads (bin/). All are copied into OUT_DIR and linked from
// there, so cargo puts that folder on PATH when it runs a program (cargo run, cargo test). A program
// run on its own needs the package's bin/ DLLs beside it.

use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

const FRAMEWORKS: [&str; 5] = [
    "ActionUI",
    "ActionUICAdapter",
    "ActionUIAppKitApplication",
    "ActionUIMenuBar",
    "ActionUIRemote",
];

// The HostSurface add-on, linked with the host-surface feature (macOS; it is in libActionUI.so on Linux and in
// ActionUI.dll on Windows).
const HOST_SURFACE_FRAMEWORK: &str = "ActionUIHostSurface";

// System frameworks ActionUI's Swift code uses. Most are named by the object files
// themselves; AVKit is not (see the note in ActionUI's Package.swift), and listing the
// main ones keeps the link independent of that mechanism.
const SYSTEM_FRAMEWORKS: [&str; 5] = ["Foundation", "AppKit", "SwiftUI", "AVKit", "Charts"];

// In the library package (actionui-<version>-linux-<arch>/, actionui-windows-<arch>/ on Windows).
const LIBRARY_FILE: &str = "lib/libActionUI.so";
const WINDOWS_LIBRARY_FILE: &str = "lib/ActionUI.lib";

fn main() {
    println!("cargo:rerun-if-changed=build.rs");

    let target_os = env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();
    // On Linux the add-on is part of libActionUI.so: the host-surface feature links nothing more there.
    // A guest on Apple systems (iOS always; macOS with the guest feature) is linked by the app that starts it,
    // with ActionUI and the SwiftUI App shell (ActionUISwiftUIApplication): nothing is linked here. A guest on
    // Android links libactionui.so (below): its library must name it, for the Android loader to find it.
    let guest = env::var_os("CARGO_FEATURE_GUEST").is_some();
    if target_os == "ios" || (guest && target_os != "android") {
        return;
    }
    match target_os.as_str() {
        "macos" => link_frameworks(),
        "linux" => link_library(),
        "windows" => link_windows_library(),
        "android" => {
            if guest {
                link_android_guest();
            }
            if host_surface_enabled() {
                link_android_host_surface();
            } else if !guest {
                panic!("On Android the actionui crates need the guest feature (app logic in a shell Activity) or the host-surface feature (a HostSurface client).");
            }
        }
        // The crate is empty on other systems; nothing to link.
        _ => {}
    }
}

/// Android, a guest: libactionui.so, ActionUI's C interface over the Kotlin library, which the :guest module of
/// ActionUIAndroid builds (ndk-build) and puts in the app. The build links it from ACTIONUI_ANDROID_LIB_DIR, the
/// folder of the .so for the target ABI.
fn link_android_guest() {
    println!("cargo:rerun-if-env-changed=ACTIONUI_ANDROID_LIB_DIR");
    let Some(dir) = env::var_os("ACTIONUI_ANDROID_LIB_DIR") else {
        panic!(
            "Set ACTIONUI_ANDROID_LIB_DIR to the folder that holds libactionui.so for the target ABI (ActionUIAndroid: \
             ./gradlew :guest:assembleRelease, then \
             guest/build/intermediates/stripped_native_libs/release/stripReleaseDebugSymbols/out/lib/<abi>)."
        );
    };
    let dir = PathBuf::from(dir);
    if !dir.join("libactionui.so").is_file() {
        panic!("There is no libactionui.so in ACTIONUI_ANDROID_LIB_DIR ({}).", dir.display());
    }
    println!("cargo:rustc-link-search=native={}", dir.display());
    println!("cargo:rustc-link-lib=dylib=actionui");
}

/// Android: only the HostSurface add-on's C interface, libactionui_hostsurface.so, which the
/// :addon-hostsurface module of ActionUIAndroid builds (ndk-build) and puts in the app. The
/// build links it from ACTIONUI_HOSTSURFACE_LIB_DIR, the folder of the .so for the target ABI.
fn link_android_host_surface() {
    println!("cargo:rerun-if-env-changed=ACTIONUI_HOSTSURFACE_LIB_DIR");
    let Some(dir) = env::var_os("ACTIONUI_HOSTSURFACE_LIB_DIR") else {
        panic!(
            "Set ACTIONUI_HOSTSURFACE_LIB_DIR to the folder that holds libactionui_hostsurface.so for the target \
             ABI (ActionUIAndroid: ./gradlew :addon-hostsurface:assembleRelease, then \
             addon-hostsurface/build/intermediates/stripped_native_libs/release/stripReleaseDebugSymbols/out/lib/<abi>)."
        );
    };
    let dir = PathBuf::from(dir);
    if !dir.join("libactionui_hostsurface.so").is_file() {
        panic!("There is no libactionui_hostsurface.so in ACTIONUI_HOSTSURFACE_LIB_DIR ({}).", dir.display());
    }
    println!("cargo:rustc-link-search=native={}", dir.display());
    println!("cargo:rustc-link-lib=dylib=actionui_hostsurface");
}

fn host_surface_enabled() -> bool {
    env::var_os("CARGO_FEATURE_HOST_SURFACE").is_some()
}

/// The frameworks this build links: ActionUI's, and the add-on with the host-surface feature.
fn linked_frameworks() -> Vec<&'static str> {
    let mut frameworks = FRAMEWORKS.to_vec();
    if host_surface_enabled() {
        frameworks.push(HOST_SURFACE_FRAMEWORK);
    }
    frameworks
}

fn link_library() {
    println!("cargo:rerun-if-env-changed=ACTIONUI_LIBRARY_DIR");

    let library_dir = find_library_dir(LIBRARY_FILE);
    let library = library_dir.join(LIBRARY_FILE);
    println!("cargo:rerun-if-changed={}", library.display());

    let out_dir = PathBuf::from(env::var("OUT_DIR").expect("OUT_DIR"));
    let copy = out_dir.join("libActionUI.so");
    if let Err(error) = fs::copy(&library, &copy) {
        panic!("could not copy {} to {}: {error}", library.display(), copy.display());
    }

    println!("cargo:rustc-link-search=native={}", out_dir.display());
    println!("cargo:rustc-link-lib=dylib=ActionUI");

    // Read by dependent build scripts as DEP_ACTIONUI_LIBRARY_DIR (the package, with its
    // C headers), and by this crate's tests through env!().
    println!("cargo:library_dir={}", library_dir.display());
    println!("cargo:rustc-env=ACTIONUI_SYS_LIBRARY_DIR={}", library_dir.display());
}

/// Windows: ActionUI.lib and every DLL of the package's bin/ into OUT_DIR, linked from there.
fn link_windows_library() {
    println!("cargo:rerun-if-env-changed=ACTIONUI_LIBRARY_DIR");

    let library_dir = find_library_dir(WINDOWS_LIBRARY_FILE);
    let out_dir = PathBuf::from(env::var("OUT_DIR").expect("OUT_DIR"));
    let import_library = library_dir.join(WINDOWS_LIBRARY_FILE);
    println!("cargo:rerun-if-changed={}", import_library.display());
    copy_into(&import_library, &out_dir);
    let bin = library_dir.join("bin");
    let entries = fs::read_dir(&bin).unwrap_or_else(|error| panic!("cannot read {}: {error}", bin.display()));
    for entry in entries.flatten() {
        let path = entry.path();
        if path.extension().is_some_and(|extension| extension.eq_ignore_ascii_case("dll")) {
            println!("cargo:rerun-if-changed={}", path.display());
            copy_into(&path, &out_dir);
        }
    }

    println!("cargo:rustc-link-search=native={}", out_dir.display());
    println!("cargo:rustc-link-lib=dylib=ActionUI");
    println!("cargo:library_dir={}", library_dir.display());
    println!("cargo:rustc-env=ACTIONUI_SYS_LIBRARY_DIR={}", library_dir.display());
}

fn copy_into(file: &Path, folder: &Path) {
    let copy = folder.join(file.file_name().expect("a file name"));
    if let Err(error) = fs::copy(file, &copy) {
        panic!("could not copy {} to {}: {error}", file.display(), copy.display());
    }
}

fn find_library_dir(library_file: &str) -> PathBuf {
    let manifest_dir = PathBuf::from(env::var("CARGO_MANIFEST_DIR").expect("CARGO_MANIFEST_DIR"));
    let default_dir = manifest_dir.join("../library");

    if let Ok(value) = env::var("ACTIONUI_LIBRARY_DIR") {
        let dir = PathBuf::from(&value);
        if dir.join(library_file).is_file() {
            return dir.canonicalize().unwrap_or(dir);
        }
        panic!(
            "ACTIONUI_LIBRARY_DIR is set to '{value}', but there is no {library_file} in it. \
             It must be the unpacked ActionUI library package (actionui-<version>-linux-<arch>, or actionui-windows-<arch> on Windows), \
             the folder that holds lib/ and include/."
        );
    }

    if default_dir.join(library_file).is_file() {
        return default_dir.canonicalize().unwrap_or(default_dir);
    }

    panic!(
        "The ActionUI library package was not found in '{}'. Unpack actionui-<version>-linux-<arch>.tar.gz \
         (made by Scripts/make-linux-library-package.sh; on Windows the actionui-windows-<arch> folder, with \
         bin/, lib/ and include/) and set ACTIONUI_LIBRARY_DIR to the unpacked folder, or put its folders there.",
        default_dir.display()
    );
}

fn link_frameworks() {
    println!("cargo:rerun-if-env-changed=ACTIONUI_FRAMEWORKS_DIR");

    let frameworks_dir = find_frameworks_dir();
    println!("cargo:rerun-if-changed={}", frameworks_dir.display());

    println!("cargo:rustc-link-search=framework={}", frameworks_dir.display());
    for framework in linked_frameworks() {
        println!("cargo:rustc-link-lib=framework={framework}");
    }
    for framework in SYSTEM_FRAMEWORKS {
        println!("cargo:rustc-link-lib=framework={framework}");
    }
    if host_surface_enabled() {
        // The add-on's view is a CAMetalLayer; its frame sink shows IOSurfaces.
        println!("cargo:rustc-link-lib=framework=QuartzCore");
        println!("cargo:rustc-link-lib=framework=Metal");
        println!("cargo:rustc-link-lib=framework=IOSurface");
    }

    // The Swift runtime lives in the system; the toolchain directory holds the
    // compatibility libraries the object files may also name.
    println!("cargo:rustc-link-search=native=/usr/lib/swift");
    if let Some(toolchain_swift_dir) = toolchain_swift_lib_dir() {
        println!("cargo:rustc-link-search=native={}", toolchain_swift_dir.display());
    }
    if let Some(sdk_swift_dir) = sdk_swift_lib_dir() {
        println!("cargo:rustc-link-search=native={}", sdk_swift_dir.display());
    }

    // Read by dependent build scripts as DEP_ACTIONUI_FRAMEWORKS_DIR, and by this
    // crate's tests through env!().
    println!("cargo:frameworks_dir={}", frameworks_dir.display());
    println!("cargo:rustc-env=ACTIONUI_SYS_FRAMEWORKS_DIR={}", frameworks_dir.display());
}

fn has_all_frameworks(dir: &Path) -> bool {
    linked_frameworks()
        .iter()
        .all(|framework| dir.join(format!("{framework}.framework")).is_dir())
}

fn find_frameworks_dir() -> PathBuf {
    let manifest_dir = PathBuf::from(env::var("CARGO_MANIFEST_DIR").expect("CARGO_MANIFEST_DIR"));
    let default_dir = manifest_dir.join("../frameworks/Release");

    if let Ok(value) = env::var("ACTIONUI_FRAMEWORKS_DIR") {
        let dir = PathBuf::from(&value);
        if has_all_frameworks(&dir) {
            return dir.canonicalize().unwrap_or(dir);
        }
        panic!(
            "ACTIONUI_FRAMEWORKS_DIR is set to '{value}', but that directory does not hold all of: {}. \
             It must be the directory that directly contains the .framework bundles \
             (the 'Release' directory written by ActionUIRust/build_frameworks.sh).",
            linked_frameworks().join(".framework, ") + ".framework"
        );
    }

    if has_all_frameworks(&default_dir) {
        return default_dir.canonicalize().unwrap_or(default_dir);
    }

    panic!(
        "The ActionUI frameworks were not found in '{}'. Run ActionUIRust/build_frameworks.sh, \
         or set ACTIONUI_FRAMEWORKS_DIR to the directory that contains the .framework bundles.",
        default_dir.display()
    );
}

fn xcrun(args: &[&str]) -> Option<PathBuf> {
    let output = Command::new("/usr/bin/xcrun").args(args).output().ok()?;
    if !output.status.success() {
        return None;
    }
    let text = String::from_utf8(output.stdout).ok()?;
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return None;
    }
    Some(PathBuf::from(trimmed))
}

// <toolchain>/usr/bin/swiftc -> <toolchain>/usr/lib/swift/macosx
fn toolchain_swift_lib_dir() -> Option<PathBuf> {
    let swiftc = xcrun(&["--find", "swiftc"])?;
    let dir = swiftc.parent()?.parent()?.join("lib/swift/macosx");
    dir.is_dir().then_some(dir)
}

fn sdk_swift_lib_dir() -> Option<PathBuf> {
    let sdk = xcrun(&["--sdk", "macosx", "--show-sdk-path"])?;
    let dir = sdk.join("usr/lib/swift");
    dir.is_dir().then_some(dir)
}
