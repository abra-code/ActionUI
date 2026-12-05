//! The app's folders: where its resources are, and where it keeps its own files. Apple systems and
//! Android only for now. Any thread.

use std::path::PathBuf;

use actionui_sys as sys;

use crate::error::{Error, Result};
use crate::ffi;

/// The folder of the app's resources: the one [`crate::App::set_resource_folder`] set, else the app
/// bundle's. A guest on an iPhone reads its bundled files from here. An error on Android, where an app's
/// resources are its assets, not a folder: open a window's JSON by name with
/// `App::present_window_from_resource`, and build other files into the library (`include_str!`).
pub fn resource_folder() -> Result<PathBuf> {
    match unsafe { ffi::take_string(sys::actionUIAppGetResourceFolder()) } {
        Some(path) => Ok(PathBuf::from(path)),
        None => Err(Error::ActionUI("the app has no resource folder".to_string())),
    }
}

/// A folder for the app's own files, made if needed: Application Support (on macOS outside an app sandbox,
/// a folder in it named after the bundle identifier, else the program); on Android the app's
/// files folder.
pub fn data_folder() -> Result<PathBuf> {
    match unsafe { ffi::take_string(sys::actionUIAppGetDataFolder()) } {
        Some(path) => Ok(PathBuf::from(path)),
        None => Err(Error::ActionUI("the app's data folder could not be made (the log says why)".to_string())),
    }
}
