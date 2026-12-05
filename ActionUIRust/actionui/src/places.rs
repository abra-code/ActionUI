//! The app's folders: where its resources are, and where it keeps its own files. Any thread.

use std::path::PathBuf;

use actionui_sys as sys;

use crate::error::{Error, Result};
use crate::ffi;

/// The folder of the app's resources: the one [`crate::App::set_resource_folder`] set, else the app
/// bundle's (on Linux the program's folder; on Windows its Resources folder when it has one, else its
/// folder). A guest on a phone reads its bundled files from here.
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
