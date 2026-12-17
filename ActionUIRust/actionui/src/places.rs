//! The app's folders: where its resources are, and where it keeps its own files. Any thread.

use std::path::PathBuf;

use actionui_sys as sys;

use crate::error::{Error, Result};
use crate::ffi;

/// The folder of the app's resources: the one [`crate::App::set_resource_folder`] set, else the app
/// bundle's (on Linux the program's folder, or Contents/Resources for a program in Contents/Linux; on
/// Windows its Resources folder when it has one, else its folder). A guest on a phone reads its bundled
/// files from here.
pub fn resource_folder() -> Result<PathBuf> {
    match unsafe { ffi::take_string(sys::actionUIAppGetResourceFolder()) } {
        Some(path) => Ok(PathBuf::from(path)),
        None => Err(Error::ActionUI("the app has no resource folder".to_string())),
    }
}

/// A folder for the app's own files, made if needed: Application Support on Apple systems (on macOS outside
/// an app sandbox, a folder in it named after the bundle identifier, else the program); on Linux
/// `$XDG_DATA_HOME/<name>` (`~/.local/share/<name>`); on Windows `%LOCALAPPDATA%\<name>`. `<name>` is the
/// application ID ([`crate::App::set_application_id`]), else the program's name.
pub fn data_folder() -> Result<PathBuf> {
    match unsafe { ffi::take_string(sys::actionUIAppGetDataFolder()) } {
        Some(path) => Ok(PathBuf::from(path)),
        None => Err(Error::ActionUI("the app's data folder could not be made (the log says why)".to_string())),
    }
}

/// The bytes of a file among the app's resources, by its name with its extension ("stations.txt"): on Apple
/// systems the resource folder, then the app bundle; on Linux the resource folder (the one the app set, else the
/// program's folder, or Contents/Resources for a program in Contents/Linux); on Windows the one the app set alone, else the program's Resources folder, then its folder;
/// on Android the resource folder when the app set one, then the app's assets/ folder, where Android keeps the
/// files an app bundles. A name with "/" is refused (on Windows also one with "\" or ":", or a device's name). Any thread.
pub fn read_resource(name: &str) -> Result<Vec<u8>> {
    let c_name = std::ffi::CString::new(name)
        .map_err(|_| Error::ActionUI(format!("the resource name {name:?} has a NUL in it")))?;
    let mut length: isize = 0;
    // A failure records no error of its own (but on Android): an older one must not be reported for it.
    unsafe { sys::actionUIClearError() };
    let bytes = unsafe { sys::actionUIAppReadResource(c_name.as_ptr(), &mut length) };
    if bytes.is_null() {
        return Err(ffi::failure(&format!("there is no resource {name:?} among the app's resources")));
    }
    let length = usize::try_from(length).unwrap_or(0);
    let copy = unsafe { std::slice::from_raw_parts(bytes.cast::<u8>(), length) }.to_vec();
    unsafe { sys::actionUIFreeString(bytes) };
    Ok(copy)
}
