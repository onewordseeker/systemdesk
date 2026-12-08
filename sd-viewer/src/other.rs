//! macOS (and what else this might be built on): the window keeps its own buttons, and the system keeps its keys.

use std::{path::PathBuf, process::Command};

use tao::window::Window;

use crate::keys::Key;

pub fn data_dir() -> Option<PathBuf> {
    let home = PathBuf::from(std::env::var_os("HOME")?);
    let base = if cfg!(target_os = "macos") { "Library/Application Support" } else { ".local/share" };
    Some(home.join(base).join("SystemDesk").join("Viewer"))
}

pub fn let_the_other_come_forward() {}

pub fn open_url(url: &str) {
    let program = if cfg!(target_os = "macos") { "open" } else { "xdg-open" };
    if let Err(error) = Command::new(program).arg(url).spawn() {
        eprintln!("could not open {url}: {error}");
    }
}

pub fn alert(text: &str) {
    eprintln!("{text}");
    if cfg!(target_os = "macos") {
        let script = format!("display alert \"SystemDesk Viewer\" message \"{}\"", text.replace(['"', '\\'], "'"));
        if let Err(error) = Command::new("osascript").args(["-e", &script]).status() {
            eprintln!("could not show the message: {error}");
        }
    }
}

pub fn frame(_window: &Window, _out: impl Fn(Key) + 'static) {}

pub fn grab_keys(_on: bool) {}
