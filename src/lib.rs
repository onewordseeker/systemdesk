#[cfg(any(test, not(target_os = "linux")))]
mod audio_resampler;
mod keyboard;
/// cbindgen:ignore
pub mod platform;
#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub use platform::{
    clip_cursor, get_cursor, get_cursor_data, get_cursor_pos, get_focused_display,
    set_cursor_pos, start_os_service,
};
#[cfg(not(any(target_os = "ios")))]
/// cbindgen:ignore
mod server;
#[cfg(not(any(target_os = "ios")))]
pub use self::server::*;
mod client;
mod lan;
#[cfg(not(any(target_os = "ios")))]
mod rendezvous_mediator;
#[cfg(not(any(target_os = "ios")))]
pub use self::rendezvous_mediator::*;
/// cbindgen:ignore
pub mod common;
#[cfg(not(any(target_os = "ios")))]
pub mod ipc;
#[cfg(not(any(
    target_os = "android",
    target_os = "ios",
    feature = "flutter"
)))]
pub mod ui;
mod version;
pub use version::*;
#[cfg(any(target_os = "android", target_os = "ios", feature = "flutter"))]
mod bridge_generated;
#[cfg(any(target_os = "android", target_os = "ios", feature = "flutter"))]
pub mod flutter;
#[cfg(any(target_os = "android", target_os = "ios", feature = "flutter"))]
pub mod flutter_ffi;
use common::*;
mod auth_2fa;
#[cfg(not(target_os = "ios"))]
mod clipboard;
#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub mod core_main;
mod custom_server;
mod lang;
#[cfg(not(any(target_os = "android", target_os = "ios")))]
mod port_forward;
mod port_forward_mux;

#[cfg(not(any(target_os = "android", target_os = "ios")))]
mod tray;

#[cfg(not(any(target_os = "android", target_os = "ios")))]
mod whiteboard;

mod sd_update;
mod sd_lock;
mod sd_tls;
mod sd_switch;
mod sd_defaults;
mod sd_legacy;
mod sd_mask;
mod sd_servers;
mod sd_wol;
mod sd_reg;
mod sd_agent;
mod sd_voice;
mod sd_voice_dsp;
#[cfg(not(any(target_os = "android", target_os = "ios")))]
mod sd_cursors;
#[cfg(not(any(target_os = "android", target_os = "ios")))]
mod sd_local_input;
#[cfg(not(any(target_os = "android", target_os = "ios")))]
mod sd_pointer_overlay;

#[cfg(not(any(target_os = "android", target_os = "ios")))]
mod updater;

mod sd_ticket;
mod sd_audio;
mod sd_host_record;
mod sd_sysinfo;
mod sd_profiles;
mod sd_link;
// the pictures of the computers on the cards: desktop only (the `image` crate is a desktop dependency)
#[cfg(any(target_os = "macos", target_os = "linux", target_os = "windows"))]
mod sd_thumbs;
// the wallpaper a computer gives for its card: desktop only, like the pictures
#[cfg(any(target_os = "macos", target_os = "linux", target_os = "windows"))]
mod sd_wallpaper;
mod sd_uninstall;
// Connect on the Enterprise portal opens the viewer window shipped next to the app
#[cfg(any(target_os = "windows", target_os = "macos"))]
mod sd_enterprise;
mod ui_cm_interface;
mod ui_interface;
mod ui_session_interface;

mod hbbs_http;

#[cfg(any(target_os = "windows", target_os = "linux", target_os = "macos"))]
pub mod clipboard_file;

pub mod privacy_mode;

#[cfg(windows)]
pub mod virtual_display_manager;

mod kcp_stream;
