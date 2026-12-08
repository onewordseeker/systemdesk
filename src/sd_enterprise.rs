// Connect on the Enterprise portal. Its link (`systemdesk://connect?session_token=…`) is not a remote session of this
// app's own: it opens the viewer window that is shipped next to the app (../sd-viewer), one tab for each computer.

use hbb_common::{log, sysinfo::System};

const VIEWER: &str = if cfg!(windows) {
    "SystemDeskViewer.exe"
} else {
    "SystemDeskViewer"
};

fn is_portal_link(link: &str, prefix: &str) -> bool {
    link.strip_prefix(prefix)
        .and_then(|rest| rest.strip_prefix("connect"))
        .is_some_and(|rest| rest.trim_start_matches('/').starts_with("?session_token="))
}

/// `true` when the link is the portal's, which is then dealt with here.
pub fn open_link(link: &str) -> bool {
    if !is_portal_link(link, &crate::get_uri_prefix()) {
        return false;
    }
    if let Err(err) = start_viewer(link) {
        log::error!("Could not start the viewer: {err}");
    }
    true
}

fn start_viewer(link: &str) -> std::io::Result<()> {
    let viewer = std::env::current_exe()?.with_file_name(VIEWER);
    // Windows: the process that the browser started may put windows in front, and passes that on
    #[cfg(windows)]
    unsafe {
        winapi::um::winuser::AllowSetForegroundWindow(winapi::um::winuser::ASFW_ANY);
    }
    std::process::Command::new(viewer).arg(link).spawn()?;
    Ok(())
}

/// An update closes the viewer, so it waits while somebody has the window open.
pub fn viewer_is_open() -> bool {
    System::new_all()
        .processes()
        .values()
        .any(|process| process.name().eq_ignore_ascii_case(VIEWER))
}

#[cfg(test)]
mod tests {
    use super::is_portal_link;

    #[test]
    fn only_the_portal_link_is_taken() {
        let ours = |link| is_portal_link(link, "systemdesk://");
        assert!(ours("systemdesk://connect?session_token=abc"));
        assert!(ours("systemdesk://connect/?session_token=abc"));
        // the app's own links stay what they were
        assert!(!ours("systemdesk://connect/123456789"));
        assert!(!ours("systemdesk://connect/123456789?password=x"));
        assert!(!ours("systemdesk://123456789"));
        assert!(!ours("systemdesk://connect"));
        assert!(!ours("--connect"));
    }
}
