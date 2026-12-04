// SystemDesk: the uninstall window (Confirm, Configuration, Removing, Finish). The window asks whether the configuration of this computer is deleted too, and
// this module does what it was asked: it removes the configuration (the ID and its key, the options, the address book and the history, the unattended access
// settings) and always KEEPS the registration record of the computer: the device id the server knows it by, when it was last confirmed and by which version.
// So deleting the configuration never gives a computer a new identity towards our server.
use std::{
    fs, io,
    path::Path,
    sync::Mutex,
};

/// The registration record in the options of the local config file (`<app>_local.toml`, table `[options]`).
const KEEP_OPTIONS: [&str; 3] = ["sd_device_id", "sd_reg_at", "sd_reg_ver"];
/// The same record in the preferences file of the app window.
const KEEP_PREFS: [&str; 1] = ["flutter.sd_device_id"];

// "" (nothing started), "running", "done" or "error:<why>"
static STATUS: Mutex<String> = Mutex::new(String::new());

fn set_status(s: &str) {
    if let Ok(mut st) = STATUS.lock() {
        *st = s.to_owned();
    }
}

fn status() -> String {
    STATUS.lock().map(|s| s.clone()).unwrap_or_default()
}

/// `sd-uninstall-status` and `sd-uninstall-start:keep|delete`, asked by the uninstall window through `main_get_common`.
pub fn handle(key: &str) -> Option<String> {
    if key == "sd-uninstall-status" {
        return Some(status());
    }
    key.strip_prefix("sd-uninstall-start:").map(|how| start(how == "delete"))
}

#[cfg(windows)]
fn start(delete_config: bool) -> String {
    if status() == "running" {
        return "running".to_owned();
    }
    set_status("running");
    let started = std::thread::Builder::new().name("sd-uninstall".to_owned()).spawn(move || {
        match crate::platform::windows::uninstall_me_window(delete_config) {
            Ok(()) => set_status("done"),
            Err(e) => {
                hbb_common::log::error!("Failed to uninstall: {}", e);
                set_status(&format!("error:{e}"));
            }
        }
    });
    match started {
        Ok(_) => "running".to_owned(),
        Err(e) => {
            set_status(&format!("error:{e}"));
            status()
        }
    }
}

#[cfg(not(windows))]
fn start(_delete_config: bool) -> String {
    set_status("error:this computer is not removed from here");
    status()
}

/// What stays of the local config file: only the registration record, in the same format. Empty when there is none.
fn keep_local_toml(text: &str) -> String {
    let mut in_options = false;
    let mut kept = Vec::new();
    for line in text.lines() {
        let t = line.trim();
        if t.starts_with('[') {
            in_options = t == "[options]";
            continue;
        }
        if !in_options {
            continue;
        }
        if let Some((k, _)) = t.split_once('=') {
            if KEEP_OPTIONS.contains(&k.trim().trim_matches(|c| c == '"' || c == '\'')) {
                kept.push(line.trim_end().to_owned());
            }
        }
    }
    if kept.is_empty() {
        String::new()
    } else {
        format!("[options]\n{}\n", kept.join("\n"))
    }
}

/// What stays of the preferences file: only the registration record. Empty when there is none (or the file cannot be read).
fn keep_prefs_json(text: &str) -> String {
    let Ok(serde_json::Value::Object(all)) = serde_json::from_str::<serde_json::Value>(text) else {
        return String::new();
    };
    let kept: serde_json::Map<String, serde_json::Value> =
        all.into_iter().filter(|(k, _)| KEEP_PREFS.contains(&k.as_str())).collect();
    if kept.is_empty() {
        String::new()
    } else {
        serde_json::Value::Object(kept).to_string()
    }
}

fn remove_any(path: &Path) -> io::Result<()> {
    if path.is_dir() {
        fs::remove_dir_all(path)
    } else {
        fs::remove_file(path)
    }
}

/// Rewrites a file to what is kept of it, or removes it when nothing is.
fn rewrite_or_remove(path: &Path, keep: fn(&str) -> String) -> io::Result<()> {
    let kept = keep(&fs::read_to_string(path).unwrap_or_default());
    if kept.is_empty() {
        fs::remove_file(path)
    } else {
        fs::write(path, kept)
    }
}

/// Deletes the configuration under `app_dir` (the `SystemDesk` folder of a user or of the service): everything in `config` (the ID and key pair, the options,
/// the saved computers and their pictures, the history) and the preferences of the window, except the registration record. The logs stay. Returns how many
/// things were removed or cut down; the first failure does not stop the others, the last error is returned.
pub fn wipe_config(app_dir: &Path) -> io::Result<usize> {
    let mut count = 0;
    let mut last_err = None;
    let mut note = |r: io::Result<()>, count: &mut usize| match r {
        Ok(()) => *count += 1,
        Err(e) if e.kind() == io::ErrorKind::NotFound => {}
        Err(e) => last_err = Some(e),
    };
    if let Ok(entries) = fs::read_dir(app_dir.join("config")) {
        for e in entries.flatten() {
            let path = e.path();
            let name = e.file_name().to_string_lossy().to_lowercase();
            if path.is_file() && name.ends_with("_local.toml") {
                note(rewrite_or_remove(&path, keep_local_toml), &mut count);
            } else {
                note(remove_any(&path), &mut count);
            }
        }
    }
    if let Ok(entries) = fs::read_dir(app_dir) {
        for e in entries.flatten() {
            if !e.path().is_dir() || e.file_name().to_string_lossy().eq_ignore_ascii_case("config") {
                continue;
            }
            if let Ok(files) = fs::read_dir(e.path()) {
                for f in files.flatten() {
                    let name = f.file_name().to_string_lossy().to_lowercase();
                    if name == "shared_preferences.json" {
                        note(rewrite_or_remove(&f.path(), keep_prefs_json), &mut count);
                    } else if name.starts_with("shared_preferences.json") {
                        note(remove_any(&f.path()), &mut count);
                    }
                }
            }
        }
    }
    match last_err {
        Some(e) => Err(e),
        None => Ok(count),
    }
}

/// `--sd-wipe-config <the SystemDesk folder of the user>`, run by the (elevated) uninstall script: the configuration of that user and of the service.
#[cfg(windows)]
pub fn wipe_config_cli(user_dir: &str) {
    use hbb_common::log;
    let service = std::env::var_os("SystemRoot").map(|root| {
        Path::new(&root)
            .join("ServiceProfiles")
            .join("LocalService")
            .join("AppData")
            .join("Roaming")
            .join(crate::get_app_name())
    });
    for dir in std::iter::once(Path::new(user_dir).to_path_buf()).chain(service) {
        match wipe_config(&dir) {
            Ok(n) => log::info!("Configuration deleted in {:?} ({} items), the registration record stays", dir, n),
            Err(e) => log::warn!("Configuration in {:?} was not deleted completely: {}", dir, e),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp(name: &str) -> std::path::PathBuf {
        let d = std::env::temp_dir().join(format!("sd_uninstall_{name}_{}", std::process::id()));
        let _ = fs::remove_dir_all(&d);
        fs::create_dir_all(&d).unwrap();
        d
    }

    const LOCAL: &str = "remote_id = 'SaqibKhanBaloch'\nkb_layout_type = ''\nfav = ['1', '2']\n\n[options]\nsd-thumbs-wallpaper = 'Y'\nsd_device_id = 'dev-123'\n\"sd_ticket:abc\" = 'x'\nsd_reg_at = '1796000000'\nsd_reg_ver = '1.5.220'\nsd_inbox = '[]'\n\n[ui_flutter]\npeer-sorting = 'Remote ID'\nsd_device_id = 'not-this-one'\n";

    #[test]
    fn only_the_registration_record_stays_of_the_local_config() {
        let kept = keep_local_toml(LOCAL);
        assert_eq!(kept, "[options]\nsd_device_id = 'dev-123'\nsd_reg_at = '1796000000'\nsd_reg_ver = '1.5.220'\n");
        assert!(!kept.contains("remote_id") && !kept.contains("sd_inbox") && !kept.contains("not-this-one"));
    }

    #[test]
    fn a_local_config_without_the_record_leaves_nothing() {
        assert_eq!(keep_local_toml("remote_id = 'x'\n[options]\nsd_inbox = '[]'\n"), "");
        assert_eq!(keep_local_toml(""), "");
    }

    #[test]
    fn only_the_registration_record_stays_of_the_preferences() {
        let kept = keep_prefs_json(r#"{"flutter.sd_device_id":"dev-123","flutter.sd_auth_token":"secret","flutter.theme":"dark"}"#);
        let v: serde_json::Value = serde_json::from_str(&kept).unwrap();
        assert_eq!(v, serde_json::json!({"flutter.sd_device_id": "dev-123"}));
        assert_eq!(keep_prefs_json(r#"{"flutter.theme":"dark"}"#), "");
        assert_eq!(keep_prefs_json("not json"), "");
    }

    #[test]
    fn wiping_deletes_the_configuration_and_keeps_the_record_and_the_logs() {
        let d = temp("wipe");
        let cfg = d.join("config");
        fs::create_dir_all(cfg.join("peers")).unwrap();
        fs::create_dir_all(cfg.join("thumbnails")).unwrap();
        fs::create_dir_all(d.join("log")).unwrap();
        fs::create_dir_all(d.join("SystemDesk")).unwrap();
        fs::write(cfg.join("SystemDesk.toml"), "enc_id = 'x'\nkey_pair = [1, 2]\npassword = 'p'\n").unwrap();
        fs::write(cfg.join("SystemDesk2.toml"), "[options]\nkey = 'k'\n").unwrap();
        fs::write(cfg.join("SystemDesk_local.toml"), LOCAL).unwrap();
        fs::write(cfg.join("peers").join("408241669.toml"), "x").unwrap();
        fs::write(cfg.join("thumbnails").join("a.jpg"), "x").unwrap();
        fs::write(d.join("log").join("a.log"), "log").unwrap();
        fs::write(d.join("SystemDesk").join("shared_preferences.json"), r#"{"flutter.sd_device_id":"dev-123","flutter.sd_auth_token":"secret"}"#).unwrap();
        fs::write(d.join("SystemDesk").join("shared_preferences.json.bak"), "x").unwrap();

        let n = wipe_config(&d).unwrap();
        assert!(n >= 6, "{n} things touched");
        assert!(!cfg.join("SystemDesk.toml").exists() && !cfg.join("SystemDesk2.toml").exists());
        assert!(!cfg.join("peers").exists() && !cfg.join("thumbnails").exists());
        assert_eq!(fs::read_to_string(cfg.join("SystemDesk_local.toml")).unwrap(), "[options]\nsd_device_id = 'dev-123'\nsd_reg_at = '1796000000'\nsd_reg_ver = '1.5.220'\n");
        let prefs: serde_json::Value = serde_json::from_str(&fs::read_to_string(d.join("SystemDesk").join("shared_preferences.json")).unwrap()).unwrap();
        assert_eq!(prefs, serde_json::json!({"flutter.sd_device_id": "dev-123"}));
        assert!(!d.join("SystemDesk").join("shared_preferences.json.bak").exists());
        assert!(d.join("log").join("a.log").exists(), "the logs are not configuration");
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn wiping_a_folder_that_is_not_there_is_fine() {
        let d = temp("none");
        let missing = d.join("nothing");
        assert_eq!(wipe_config(&missing).unwrap(), 0);
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn the_status_and_the_start_keys_are_answered_here_and_nothing_else_is() {
        assert!(handle("sd-wol:aa").is_none());
        assert!(handle("sd-check-update-now").is_none());
        assert!(handle("sd-uninstall-status").is_some());
    }
}
