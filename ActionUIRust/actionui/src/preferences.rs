//! The app's preferences: strings by key, kept between runs. Any thread.
//!
//! - Apple systems: `UserDefaults`, shared with the app's own Swift code. A number other code stored reads
//!   as its text; other kinds of value (data, arrays) read as `None`.
//! - Linux and Windows: preferences.json (one JSON object of strings) in `$XDG_CONFIG_HOME/<name>`
//!   (`~/.config/<name>`) or `%LOCALAPPDATA%\<name>`, named after the application ID, else the program; each
//!   change saves the whole file. A file that is no such object reads as no preferences and is set aside as
//!   preferences.json.damaged at the next change.
//!
//! Store other values as text: a list as JSON, a number as its digits.

use actionui_sys as sys;

use crate::error::{Error, Result};
use crate::ffi;

fn key_cstring(key: &str) -> Result<std::ffi::CString> {
    if key.is_empty() {
        return Err(Error::ActionUI("a preference needs a key".to_string()));
    }
    ffi::cstring("preference key", key)
}

/// The preference `key`, or `None` when there is none.
pub fn get(key: &str) -> Result<Option<String>> {
    let key = key_cstring(key)?;
    Ok(unsafe { ffi::take_string(sys::actionUIAppGetPreference(key.as_ptr())) })
}

/// Sets the preference `key` to `value`.
pub fn set(key: &str, value: &str) -> Result<()> {
    let key = key_cstring(key)?;
    let value = ffi::cstring("preference value", value)?;
    if unsafe { sys::actionUIAppSetPreference(key.as_ptr(), value.as_ptr()) } {
        Ok(())
    } else {
        Err(Error::ActionUI("the preference was not set".to_string()))
    }
}

/// Removes the preference `key`; nothing happens when there is none.
pub fn remove(key: &str) -> Result<()> {
    let key = key_cstring(key)?;
    if unsafe { sys::actionUIAppSetPreference(key.as_ptr(), std::ptr::null()) } {
        Ok(())
    } else {
        Err(Error::ActionUI("the preference was not removed".to_string()))
    }
}
