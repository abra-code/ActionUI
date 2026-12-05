//! The app's preferences and folders (actionui::preferences, actionui::places), through the app layer (ActionUIApp.h).

#[cfg(target_os = "macos")]
mod apple {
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
