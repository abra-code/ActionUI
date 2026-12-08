//! The app's preferences and folders (actionui::preferences, actionui::places), through the app layer (ActionUIApp.h).

/// Held by the tests that set or read the resource folder, which is one setting for the whole process.
#[cfg(any(target_os = "macos", target_os = "linux", target_os = "windows"))]
static RESOURCE_FOLDER: std::sync::Mutex<()> = std::sync::Mutex::new(());

#[cfg(any(target_os = "macos", target_os = "linux", target_os = "windows"))]
#[test]
fn a_resource_is_read_by_name_from_the_resource_folder() {
    use actionui::places;

    let _guard = RESOURCE_FOLDER.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let saved = actionui::configuration().unwrap()["resourceFolder"].clone();
    let folder = std::env::temp_dir().join(format!("actionui-rust-resources-{}", std::process::id()));
    std::fs::create_dir_all(&folder).unwrap();
    std::fs::write(folder.join("stations.txt"), b"one\ntwo\n").unwrap();
    std::fs::write(folder.join("empty.txt"), b"").unwrap();
    std::fs::create_dir_all(folder.join("folder.txt")).unwrap();
    actionui::configure(&serde_json::json!({ "resourceFolder": folder.to_string_lossy() })).unwrap();
    let read = places::read_resource("stations.txt");
    let empty = places::read_resource("empty.txt");
    let missing = places::read_resource("missing.txt");
    let a_folder = places::read_resource("folder.txt");
    // A path that names the file read above: refused all the same.
    let path = places::read_resource(&format!("../{}/stations.txt", folder.file_name().unwrap().to_string_lossy()));
    // The folder the other tests see again, before this one goes.
    actionui::configure(&serde_json::json!({ "resourceFolder": saved })).unwrap();
    let _ = std::fs::remove_dir_all(&folder);
    assert_eq!(read.unwrap(), b"one\ntwo\n");
    assert_eq!(empty.unwrap(), b"");
    assert!(missing.is_err(), "no such file");
    assert!(a_folder.is_err(), "a folder is not a file");
    assert!(path.is_err(), "a name with a folder is refused");
}

#[cfg(target_os = "macos")]
mod apple {
    use super::RESOURCE_FOLDER;
    use actionui::{places, preferences};

    #[test]
    fn a_preference_is_set_read_and_removed() {
        let key = format!("actionui.rust.test.{}", std::process::id());
        assert_eq!(preferences::get(&key).unwrap(), None);
        preferences::set(&key, r#"["9414290","8443970"]"#).unwrap();
        assert_eq!(preferences::get(&key).unwrap().as_deref(), Some(r#"["9414290","8443970"]"#));
        preferences::remove(&key).unwrap();
        assert_eq!(preferences::get(&key).unwrap(), None);
    }

    #[test]
    fn a_preference_needs_a_key() {
        assert!(preferences::set("", "value").is_err());
    }

    #[test]
    fn the_folders_are_there() {
        let _guard = RESOURCE_FOLDER.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        assert!(places::resource_folder().unwrap().is_dir());
        // The data folder exists after the call (Application Support/<the test program's name>), and goes
        // after the test when the test made it.
        let name = std::env::current_exe().unwrap().file_name().unwrap().to_os_string();
        let home = std::env::var_os("HOME").unwrap();
        let expected = std::path::Path::new(&home).join("Library/Application Support").join(name);
        let existed = expected.exists();
        let data = places::data_folder().unwrap();
        let made = data.is_dir();
        // Only the folder checked above: never another one the call might have returned.
        if !existed && data == expected {
            let _ = std::fs::remove_dir(&data);
        }
        assert!(made, "{}", data.display());
        assert_eq!(data, expected);
    }
}

#[cfg(any(target_os = "linux", target_os = "windows"))]
mod linux_and_windows {
    use std::path::PathBuf;

    use super::RESOURCE_FOLDER;
    use actionui::{places, preferences};

    /// The folder the app's files are named after: the test program's name (no application ID is set).
    fn program_name() -> std::ffi::OsString {
        std::env::current_exe().unwrap().file_stem().unwrap().to_os_string()
    }

    /// Where the preferences and the data folder are expected, as ActionUIAppServices names them.
    fn expected_folders() -> (PathBuf, PathBuf) {
        #[cfg(target_os = "windows")]
        {
            let both = PathBuf::from(std::env::var_os("LOCALAPPDATA").unwrap()).join(program_name());
            (both.clone(), both)
        }
        #[cfg(target_os = "linux")]
        {
            let home = PathBuf::from(std::env::var_os("HOME").unwrap());
            let base = |variable: &str, default: &str| match std::env::var_os(variable).map(PathBuf::from) {
                Some(path) if path.is_absolute() => path,
                _ => home.join(default),
            };
            (base("XDG_CONFIG_HOME", ".config").join(program_name()), base("XDG_DATA_HOME", ".local/share").join(program_name()))
        }
    }

    // One test for the files, so two tests never make or remove the same folders at once (on Windows the
    // preferences and the data are in one folder).
    #[test]
    fn preferences_are_kept_in_a_file_and_the_folders_are_there() {
        let _guard = RESOURCE_FOLDER.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        let (config, data) = expected_folders();
        let (config_existed, data_existed) = (config.exists(), data.exists());

        let key = format!("actionui.rust.test.{}", std::process::id());
        assert_eq!(preferences::get(&key).unwrap(), None);
        preferences::set(&key, r#"["9414290","8443970"]"#).unwrap();
        assert_eq!(preferences::get(&key).unwrap().as_deref(), Some(r#"["9414290","8443970"]"#));
        let file = std::fs::read_to_string(config.join("preferences.json")).unwrap();
        assert!(file.contains(&key), "{file}");
        preferences::remove(&key).unwrap();
        assert_eq!(preferences::get(&key).unwrap(), None);

        assert!(places::resource_folder().unwrap().is_dir());
        let made = places::data_folder().unwrap();
        let made_is_dir = made.is_dir();

        // Only what this test made, only in the folders checked above: never another one a call might have
        // returned. remove_dir takes only an empty folder.
        if !config_existed {
            let _ = std::fs::remove_file(config.join("preferences.json"));
            let _ = std::fs::remove_dir(&config);
        }
        if !data_existed && made == data {
            let _ = std::fs::remove_dir(&data);
        }
        assert!(made_is_dir, "{}", made.display());
        assert_eq!(made, data);
    }

    #[test]
    fn a_preference_needs_a_key() {
        assert!(preferences::set("", "value").is_err());
        assert_eq!(preferences::get("").ok().flatten(), None);
    }
}
