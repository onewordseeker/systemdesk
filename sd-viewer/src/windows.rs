use std::{
    cell::RefCell,
    path::PathBuf,
    ptr::{null, null_mut},
};

use tao::{platform::windows::WindowExtWindows, window::Window};
use windows_sys::Win32::{
    Foundation::{HWND, LPARAM, LRESULT, WPARAM},
    System::{LibraryLoader::GetModuleHandleW, RemoteDesktop::ProcessIdToSessionId, Threading::GetCurrentProcessId},
    UI::{
        HiDpi::{GetDpiForWindow, GetSystemMetricsForDpi},
        Input::KeyboardAndMouse::{GetAsyncKeyState, VK_CONTROL, VK_MENU, VK_SHIFT},
        Shell::{DefSubclassProc, SetWindowSubclass, ShellExecuteW},
        WindowsAndMessaging::{
            AllowSetForegroundWindow, CallNextHookEx, GetForegroundWindow, GetWindowLongPtrW, IsZoomed, MessageBoxW,
            SetWindowPos, SetWindowsHookExW, UnhookWindowsHookEx, GWL_STYLE, HHOOK, KBDLLHOOKSTRUCT, LLKHF_ALTDOWN,
            LLKHF_EXTENDED, LLKHF_INJECTED, MB_ICONWARNING, MB_OK, NCCALCSIZE_PARAMS, SM_CXPADDEDBORDER, SM_CYSIZEFRAME,
            SWP_FRAMECHANGED, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, SWP_NOZORDER, SW_SHOWNORMAL, WA_INACTIVE,
            WH_KEYBOARD_LL, WM_ACTIVATE, WM_KEYDOWN, WM_NCCALCSIZE, WM_SYSKEYDOWN, WS_THICKFRAME,
        },
    },
};

use crate::keys::{belongs_there, code_of, Key};

struct Grab {
    window: HWND,
    hook: HHOOK,
    /// keys held back and not yet let go
    held: Vec<&'static str>,
    out: Box<dyn Fn(Key)>,
}

thread_local! {
    static GRAB: RefCell<Option<Grab>> = const { RefCell::new(None) };
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

pub fn data_dir() -> Option<PathBuf> {
    Some(PathBuf::from(std::env::var_os("LOCALAPPDATA")?).join("SystemDesk").join("Viewer"))
}

pub fn session() -> u32 {
    let mut session = 0;
    // on failure the session stays 0, which only means the name is not per session
    unsafe { ProcessIdToSessionId(GetCurrentProcessId(), &mut session) };
    session
}

/// Windows lets only the program in front put a window in front; this passes that on to the running viewer.
pub fn let_the_other_come_forward() {
    unsafe { AllowSetForegroundWindow(u32::MAX) };
}

pub fn open_url(url: &str) {
    unsafe { ShellExecuteW(null_mut(), wide("open").as_ptr(), wide(url).as_ptr(), null(), null(), SW_SHOWNORMAL) };
}

pub fn alert(text: &str) {
    unsafe { MessageBoxW(null_mut(), wide(text).as_ptr(), wide("SystemDesk Viewer").as_ptr(), MB_OK | MB_ICONWARNING) };
}

/// Takes the title bar away (the tab bar is there instead) and remembers where held-back keys go.
pub fn frame(window: &Window, out: impl Fn(Key) + 'static) {
    let hwnd = window.hwnd() as HWND;
    GRAB.set(Some(Grab { window: hwnd, hook: null_mut(), held: Vec::new(), out: Box::new(out) }));
    unsafe {
        SetWindowSubclass(hwnd, Some(on_message), 0x5344, 0);
        SetWindowPos(hwnd, null_mut(), 0, 0, 0, 0, SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
    }
}

unsafe extern "system" fn on_message(hwnd: HWND, message: u32, wparam: WPARAM, lparam: LPARAM, _id: usize, _data: usize) -> LRESULT {
    if message == WM_NCCALCSIZE && wparam != 0 {
        // the sides and the bottom stay as Windows works them out (they resize the window); only the top is taken back
        let params = lparam as *mut NCCALCSIZE_PARAMS;
        let top = (*params).rgrc[0].top;
        let result = DefSubclassProc(hwnd, message, wparam, lparam);
        (*params).rgrc[0].top = top;
        // a maximized window reaches past the screen by the width of its frame; in full screen there is no frame
        if GetWindowLongPtrW(hwnd, GWL_STYLE) as u32 & WS_THICKFRAME != 0 && IsZoomed(hwnd) != 0 {
            let dpi = GetDpiForWindow(hwnd);
            (*params).rgrc[0].top += GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
        }
        return result;
    }
    if message == WM_ACTIVATE && (wparam & 0xffff) as u32 == WA_INACTIVE {
        GRAB.with_borrow_mut(|grab| {
            if let Some(grab) = grab {
                grab.let_go();
            }
        });
    }
    DefSubclassProc(hwnd, message, wparam, lparam)
}

/// The keyboard hook is only there while the mouse is over a live picture in the tab in front. Windows calls it only
/// because the program does not ask for raw keyboard input (see `main`).
pub fn grab_keys(on: bool) {
    GRAB.with_borrow_mut(|grab| {
        let Some(grab) = grab else { return };
        if on && grab.hook.is_null() {
            grab.hook = unsafe { SetWindowsHookExW(WH_KEYBOARD_LL, Some(on_key), GetModuleHandleW(null()), 0) };
        } else if !on && !grab.hook.is_null() {
            unsafe { UnhookWindowsHookEx(grab.hook) };
            grab.hook = null_mut();
            grab.let_go();
        }
    });
}

impl Grab {
    /// Nothing is left pressed on the other computer.
    fn let_go(&mut self) {
        for code in std::mem::take(&mut self.held) {
            (self.out)(Key { code, down: false, ctrl: false, alt: false, meta: false, shift: false });
        }
    }

    unsafe fn take(&mut self, event: &KBDLLHOOKSTRUCT, down: bool) -> bool {
        if GetForegroundWindow() != self.window {
            return false;
        }
        let Some(code) = code_of(event.scanCode, event.flags & LLKHF_EXTENDED != 0) else { return false };
        let pressed = |key: u16| GetAsyncKeyState(key.into()) < 0;
        let (ctrl, alt) = (pressed(VK_CONTROL), event.flags & LLKHF_ALTDOWN != 0 || pressed(VK_MENU));
        let windows_held = self.held.iter().any(|held| held.starts_with("Meta"));
        match (down, self.held.iter().position(|held| *held == code)) {
            (true, None) if belongs_there(code, windows_held, alt, ctrl) => self.held.push(code),
            (true, Some(_)) => {}
            (false, Some(at)) => {
                self.held.remove(at);
            }
            _ => return false,
        }
        let meta = self.held.iter().any(|held| held.starts_with("Meta"));
        (self.out)(Key { code, down, ctrl, alt, meta, shift: pressed(VK_SHIFT) });
        true
    }
}

unsafe extern "system" fn on_key(code: i32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    if code >= 0 {
        let event = &*(lparam as *const KBDLLHOOKSTRUCT);
        // what another program types is left alone: a computer helped from itself would go round in circles
        let from_the_keyboard = event.flags & LLKHF_INJECTED == 0 || cfg!(debug_assertions);
        let down = matches!(wparam as u32, WM_KEYDOWN | WM_SYSKEYDOWN);
        let taken = from_the_keyboard
            && GRAB.with(|grab| grab.try_borrow_mut().is_ok_and(|mut grab| grab.as_mut().is_some_and(|grab| grab.take(event, down))));
        if taken {
            return 1;
        }
    }
    CallNextHookEx(null_mut(), code, wparam, lparam)
}
