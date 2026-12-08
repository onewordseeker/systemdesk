//! SystemDesk Viewer: the window that "Connect" on the Enterprise portal opens, one tab for each computer.
//!
//! Each tab is the portal's own viewer page (`/app-viewer`), so the picture, the encryption and what is allowed are the
//! portal's and the agent's. This program is only the window: tabs, window buttons, system keys.

#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod instance;
mod keys;
mod link;
#[cfg_attr(windows, path = "windows.rs")]
#[cfg_attr(not(windows), path = "other.rs")]
mod platform;

use std::{error::Error, path::PathBuf};

use serde_json::{json, Value};
use tao::{
    dpi::{LogicalPosition, LogicalSize},
    event::{Event, WindowEvent},
    event_loop::{ControlFlow, DeviceEventFilter, EventLoop, EventLoopBuilder, EventLoopProxy},
    window::{Fullscreen, ResizeDirection, Window, WindowBuilder},
};
use wry::{NewWindowResponse, Rect, WebContext, WebView, WebViewBuilder};

const BAR_HEIGHT: f64 = 40.0;
const BAR_PAGE: &str = include_str!("bar.html");
const WEBVIEW2: &str = "https://developer.microsoft.com/microsoft-edge/webview2/";

enum Message {
    /// handed over by a later start of this program
    Link(String),
    Bar(String),
    Page { tab: u32, from: String, body: String },
    Key(keys::Key),
}

struct Tab {
    id: u32,
    name: String,
    device: String,
    state: &'static str,
    /// the page asks for the system keys
    grab: bool,
    view: WebView,
}

// the order matters: the webviews are dropped before the window they are in
struct Viewer {
    tabs: Vec<Tab>,
    bar: WebView,
    context: WebContext,
    window: Window,
    portal: String,
    proxy: EventLoopProxy<Message>,
    active: u32,
    last: u32,
    /// a link can arrive twice (a Mac may hand it over by two roads), and its ticket works once
    used: Vec<String>,
}

fn main() {
    let link = std::env::args().nth(1).unwrap_or_default();
    let Some(data) = platform::data_dir() else { return platform::alert("There is no folder to keep settings in.") };
    if let Err(error) = std::fs::create_dir_all(&data) {
        return platform::alert(&format!("Could not make the settings folder: {error}"));
    }
    let listener = match instance::claim(&data, &link) {
        Ok(Some(listener)) => listener,
        Ok(None) => return,
        Err(error) => return platform::alert(&format!("Could not start: {error}")),
    };
    // there is nothing to show without a Connect link
    let Some(ticket) = link::ticket(&link) else { return };

    let events: EventLoop<Message> = EventLoopBuilder::with_user_event().build();
    // the library asks for raw keyboard input unless told not to, and Windows then skips our own keyboard hook while
    // this window has the keyboard: the system keys would act here instead of on the computer being helped
    events.set_device_event_filter(DeviceEventFilter::Always);
    let proxy = events.create_proxy();
    let from_others = proxy.clone();
    // sending fails only while the window is closing
    instance::serve(listener, move |link| drop(from_others.send_event(Message::Link(link))));

    let mut viewer = match Viewer::new(&events, data, proxy).and_then(|mut viewer| viewer.open(ticket).map(|()| viewer)) {
        Ok(viewer) => viewer,
        Err(error) => {
            platform::alert(&format!("The window could not be opened. It needs the Microsoft Edge WebView2 Runtime.\n\n{error}"));
            return platform::open_url(WEBVIEW2);
        }
    };

    events.run(move |event, _, flow| {
        *flow = ControlFlow::Wait;
        let stay = match event {
            Event::WindowEvent { event: WindowEvent::CloseRequested, .. } => false,
            Event::WindowEvent { event: WindowEvent::Resized(_) | WindowEvent::ScaleFactorChanged { .. }, .. } => {
                viewer.layout();
                true
            }
            Event::WindowEvent { event: WindowEvent::Focused(true), .. } => {
                viewer.focus();
                true
            }
            Event::UserEvent(message) => viewer.handle(message),
            _ => true,
        };
        if !stay {
            viewer.window.set_visible(false);
            *flow = ControlFlow::Exit;
        }
    });
}

fn portal() -> String {
    if cfg!(debug_assertions) {
        if let Ok(url) = std::env::var("SD_VIEWER_PORTAL") {
            return url;
        }
    }
    env!("SD_PORTAL_URL").to_owned()
}

/// What goes wrong here (a tab that is just closing) is not worth stopping for.
fn note(result: wry::Result<()>) {
    if let Err(error) = result {
        eprintln!("{error}");
    }
}

/// No browser shortcuts (reload, print, find…) and no browser menu: every key is for the computer being helped.
fn bare(builder: WebViewBuilder<'_>) -> WebViewBuilder<'_> {
    #[cfg(windows)]
    {
        use wry::WebViewBuilderExtWindows;
        builder.with_browser_accelerator_keys(false).with_default_context_menus(false)
    }
    #[cfg(not(windows))]
    builder
}

/// Where the tab bar goes, and where the pages under it go.
fn bounds(window: &Window) -> (Rect, Rect) {
    let size: LogicalSize<f64> = window.inner_size().to_logical(window.scale_factor());
    let at = |y: f64, height: f64| Rect { position: LogicalPosition::new(0.0, y).into(), size: LogicalSize::new(size.width, height).into() };
    (at(0.0, BAR_HEIGHT), at(BAR_HEIGHT, (size.height - BAR_HEIGHT).max(1.0)))
}

impl Viewer {
    fn new(events: &EventLoop<Message>, data: PathBuf, proxy: EventLoopProxy<Message>) -> Result<Self, Box<dyn Error>> {
        let builder = WindowBuilder::new()
            .with_title("SystemDesk Viewer")
            .with_inner_size(LogicalSize::new(1280.0, 800.0))
            .with_min_inner_size(LogicalSize::new(720.0, 480.0));
        #[cfg(windows)]
        let builder = {
            use tao::{platform::windows::IconExtWindows, window::Icon};
            builder.with_window_icon(Icon::from_resource(1, None).ok())
        };
        #[cfg(target_os = "macos")]
        let builder = {
            use tao::platform::macos::WindowBuilderExtMacOS;
            builder
                .with_titlebar_transparent(true)
                .with_title_hidden(true)
                .with_fullsize_content_view(true)
                .with_traffic_light_inset(LogicalPosition::new(14.0, 14.0))
        };
        let window = builder.build(events)?;
        let keys = proxy.clone();
        platform::frame(&window, move |key| drop(keys.send_event(Message::Key(key))));

        // kept between runs: the pinned keys of the computers and the accounts already agreed to
        let mut context = WebContext::new(Some(data.join("web")));
        let from_bar = proxy.clone();
        let bar = bare(WebViewBuilder::new_with_web_context(&mut context))
            .with_html(BAR_PAGE)
            .with_bounds(bounds(&window).0)
            .with_background_color((26, 28, 34, 255))
            .with_devtools(cfg!(debug_assertions))
            .with_navigation_handler(|url| url.starts_with("data:") || url == "about:blank")
            .with_ipc_handler(move |request| drop(from_bar.send_event(Message::Bar(request.into_body()))))
            .build_as_child(&window)?;

        Ok(Self { tabs: Vec::new(), bar, context, window, portal: portal(), proxy, active: 0, last: 0, used: Vec::new() })
    }

    fn open(&mut self, ticket: &str) -> Result<(), Box<dyn Error>> {
        if self.used.iter().any(|used| used == ticket) {
            return Ok(());
        }
        let id = self.last + 1;
        let home = format!("{}/", self.portal);
        let url = format!("{home}app-viewer#{ticket}");
        let saved = format!("blob:{home}");
        let from_page = self.proxy.clone();
        let view = bare(WebViewBuilder::new_with_web_context(&mut self.context))
            .with_url(url)
            .with_bounds(bounds(&self.window).1)
            .with_background_color((16, 17, 22, 255))
            .with_clipboard(true)
            .with_devtools(cfg!(debug_assertions))
            .with_navigation_handler(move |url| url.starts_with(&home) || url.starts_with(&saved))
            .with_new_window_req_handler(|url, _| {
                if url.starts_with("https://") {
                    platform::open_url(&url);
                }
                NewWindowResponse::Deny
            })
            // files fetched from a computer are saved by the page
            .with_download_started_handler(|_, _| true)
            .with_ipc_handler(move |request| {
                let from = request.uri().to_string();
                drop(from_page.send_event(Message::Page { tab: id, from, body: request.into_body() }));
            })
            .build_as_child(&self.window)?;
        self.last = id;
        self.used.push(ticket.to_owned());
        self.tabs.push(Tab { id, name: "Connecting…".to_owned(), device: String::new(), state: "waiting", grab: false, view });
        self.select(id);
        Ok(())
    }

    fn tab(&mut self, id: u32) -> Option<&mut Tab> {
        self.tabs.iter_mut().find(|tab| tab.id == id)
    }

    fn current(&self) -> Option<&Tab> {
        self.tabs.iter().find(|tab| tab.id == self.active)
    }

    /// The others are only hidden: their pages and connections stay as they are.
    fn select(&mut self, id: u32) {
        if !self.tabs.iter().any(|tab| tab.id == id) {
            return;
        }
        self.active = id;
        for tab in &self.tabs {
            let on = tab.id == id;
            note(tab.view.set_visible(on));
            note(tab.view.evaluate_script(&format!("window.sdmShell?.active?.({on})")));
        }
        self.focus();
        self.grab();
        self.render();
    }

    /// `false` when that was the last tab.
    fn close(&mut self, id: u32) -> bool {
        let Some(at) = self.tabs.iter().position(|tab| tab.id == id) else { return true };
        self.tabs.remove(at);
        let Some(next) = self.tabs.get(at).or_else(|| self.tabs.last()).map(|tab| tab.id) else {
            platform::grab_keys(false);
            return false;
        };
        if self.active == id {
            self.select(next);
        } else {
            self.render();
        }
        true
    }

    fn focus(&self) {
        if let Some(tab) = self.current() {
            note(tab.view.focus());
        }
    }

    fn grab(&self) {
        platform::grab_keys(self.current().is_some_and(|tab| tab.grab));
    }

    fn layout(&self) {
        // a minimized window has no size to lay out in
        if self.window.inner_size().width == 0 {
            return;
        }
        let (bar, page) = bounds(&self.window);
        note(self.bar.set_bounds(bar));
        for tab in &self.tabs {
            note(tab.view.set_bounds(page));
        }
        self.render();
    }

    fn render(&self) {
        let tabs: Vec<Value> = self.tabs.iter().map(|tab| json!({ "id": tab.id, "name": tab.name, "state": tab.state })).collect();
        let shown = json!({
            "tabs": tabs,
            "active": self.active,
            "maximized": self.window.is_maximized() || self.window.fullscreen().is_some(),
            "mac": cfg!(target_os = "macos"),
        });
        note(self.bar.evaluate_script(&format!("window.render?.({shown})")));
        match self.current() {
            Some(tab) => self.window.set_title(&format!("{} - SystemDesk Viewer", tab.name)),
            None => self.window.set_title("SystemDesk Viewer"),
        }
    }

    fn come_forward(&self) {
        self.window.set_minimized(false);
        self.window.set_focus();
        self.focus();
    }

    /// `false` closes the window.
    fn handle(&mut self, message: Message) -> bool {
        match message {
            Message::Link(link) => {
                if let Some(ticket) = link::ticket(&link) {
                    if let Err(error) = self.open(ticket) {
                        platform::alert(&format!("The tab could not be opened: {error}"));
                    }
                }
                self.come_forward();
                true
            }
            Message::Bar(body) => self.bar_says(&serde_json::from_str(&body).unwrap_or_default()),
            Message::Page { tab, from, body } => {
                // only the portal's own page talks to the window
                if !from.starts_with(&format!("{}/", self.portal)) {
                    return true;
                }
                self.page_says(tab, &serde_json::from_str(&body).unwrap_or_default())
            }
            Message::Key(key) => {
                if let Some(tab) = self.current() {
                    let pressed = json!({ "code": key.code, "down": key.down, "ctrl": key.ctrl, "alt": key.alt, "meta": key.meta, "shift": key.shift });
                    note(tab.view.evaluate_script(&format!("window.sdmShell?.key?.({pressed})")));
                }
                true
            }
        }
    }

    fn bar_says(&mut self, message: &Value) -> bool {
        let id = message["id"].as_u64().and_then(|id| u32::try_from(id).ok()).unwrap_or(0);
        let full = self.window.fullscreen().is_some();
        match message["cmd"].as_str().unwrap_or("") {
            "ready" => self.render(),
            "select" => self.select(id),
            "close" => return self.close(id),
            "quit" => return false,
            "plus" => platform::open_url(&format!("{}/computers", self.portal)),
            "min" => self.window.set_minimized(true),
            "max" => {
                if full {
                    self.window.set_fullscreen(None);
                } else {
                    self.window.set_maximized(!self.window.is_maximized());
                }
                self.focus();
            }
            "drag" if !full => {
                if let Err(error) = self.window.drag_window() {
                    eprintln!("{error}");
                }
            }
            "resize" if !full && !self.window.is_maximized() => {
                let direction = match message["edge"].as_str() {
                    Some("nw") => ResizeDirection::NorthWest,
                    Some("ne") => ResizeDirection::NorthEast,
                    _ => ResizeDirection::North,
                };
                if let Err(error) = self.window.drag_resize_window(direction) {
                    eprintln!("{error}");
                }
            }
            _ => {}
        }
        true
    }

    fn page_says(&mut self, id: u32, message: &Value) -> bool {
        match message["cmd"].as_str().unwrap_or("") {
            "computer" => return self.name_tab(id, message),
            "ready" => {
                let on = id == self.active;
                if let Some(tab) = self.tab(id) {
                    note(tab.view.evaluate_script(&format!("window.sdmShell?.active?.({on})")));
                }
            }
            "state" => {
                if let Some(tab) = self.tab(id) {
                    tab.state = match message["state"].as_str() {
                        Some("live") => "live",
                        Some("ended") => "ended",
                        _ => "waiting",
                    };
                }
                self.render();
            }
            "grab" => {
                if let Some(tab) = self.tab(id) {
                    tab.grab = message["on"].as_bool().unwrap_or(false);
                }
                self.grab();
            }
            "close" => return self.close(id),
            "fullscreen" => {
                let next = match self.window.fullscreen() {
                    Some(_) => None,
                    None => Some(Fullscreen::Borderless(None)),
                };
                self.window.set_fullscreen(next);
                self.render();
            }
            _ => {}
        }
        true
    }

    /// The page says which computer it is for and waits for `go()`: one that is open already is shown instead, and
    /// a tab whose session has ended makes way for the new one.
    fn name_tab(&mut self, id: u32, message: &Value) -> bool {
        let device: String = message["device"].as_str().unwrap_or("").chars().take(64).collect();
        let name: String = message["name"].as_str().unwrap_or("Computer").chars().take(80).collect();
        let same = self.tabs.iter().find(|tab| tab.id != id && !device.is_empty() && tab.device == device).map(|tab| (tab.id, tab.state));
        match same {
            Some((other, state)) if state != "ended" => {
                self.select(other);
                return self.close(id);
            }
            Some((ended, _)) => {
                self.close(ended);
            }
            None => {}
        }
        if let Some(tab) = self.tab(id) {
            tab.name = name;
            tab.device = device;
            note(tab.view.evaluate_script("window.sdmShell?.go?.()"));
        }
        self.render();
        true
    }
}
