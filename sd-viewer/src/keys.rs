//! The keys that this computer's own system would act on (Windows key, Alt+Tab…) and that belong to the computer being
//! helped while the mouse is over its picture. The names are the browser's key codes, which the agent understands.

#![cfg_attr(not(windows), allow(dead_code))]

pub struct Key {
    pub code: &'static str,
    pub down: bool,
    pub ctrl: bool,
    pub alt: bool,
    pub meta: bool,
    pub shift: bool,
}

/// by scan code, the same table as the agent's (enterprise: agent/src/screen/windows.rs)
const PLAIN: &[(u32, &str)] = &[
    (0x01, "Escape"), (0x02, "Digit1"), (0x03, "Digit2"), (0x04, "Digit3"), (0x05, "Digit4"), (0x06, "Digit5"), (0x07, "Digit6"), (0x08, "Digit7"), (0x09, "Digit8"), (0x0A, "Digit9"), (0x0B, "Digit0"),
    (0x0C, "Minus"), (0x0D, "Equal"), (0x0E, "Backspace"), (0x0F, "Tab"), (0x10, "KeyQ"), (0x11, "KeyW"), (0x12, "KeyE"), (0x13, "KeyR"), (0x14, "KeyT"), (0x15, "KeyY"), (0x16, "KeyU"), (0x17, "KeyI"),
    (0x18, "KeyO"), (0x19, "KeyP"), (0x1A, "BracketLeft"), (0x1B, "BracketRight"), (0x1C, "Enter"), (0x1D, "ControlLeft"), (0x1E, "KeyA"), (0x1F, "KeyS"), (0x20, "KeyD"), (0x21, "KeyF"), (0x22, "KeyG"),
    (0x23, "KeyH"), (0x24, "KeyJ"), (0x25, "KeyK"), (0x26, "KeyL"), (0x27, "Semicolon"), (0x28, "Quote"), (0x29, "Backquote"), (0x2A, "ShiftLeft"), (0x2B, "Backslash"), (0x2C, "KeyZ"), (0x2D, "KeyX"),
    (0x2E, "KeyC"), (0x2F, "KeyV"), (0x30, "KeyB"), (0x31, "KeyN"), (0x32, "KeyM"), (0x33, "Comma"), (0x34, "Period"), (0x35, "Slash"), (0x36, "ShiftRight"), (0x37, "NumpadMultiply"), (0x38, "AltLeft"),
    (0x39, "Space"), (0x3A, "CapsLock"), (0x3B, "F1"), (0x3C, "F2"), (0x3D, "F3"), (0x3E, "F4"), (0x3F, "F5"), (0x40, "F6"), (0x41, "F7"), (0x42, "F8"), (0x43, "F9"), (0x44, "F10"), (0x45, "NumLock"),
    (0x46, "ScrollLock"), (0x47, "Numpad7"), (0x48, "Numpad8"), (0x49, "Numpad9"), (0x4A, "NumpadSubtract"), (0x4B, "Numpad4"), (0x4C, "Numpad5"), (0x4D, "Numpad6"), (0x4E, "NumpadAdd"),
    (0x4F, "Numpad1"), (0x50, "Numpad2"), (0x51, "Numpad3"), (0x52, "Numpad0"), (0x53, "NumpadDecimal"), (0x56, "IntlBackslash"), (0x57, "F11"), (0x58, "F12"),
];
const EXTENDED: &[(u32, &str)] = &[
    (0x1C, "NumpadEnter"), (0x1D, "ControlRight"), (0x35, "NumpadDivide"), (0x37, "PrintScreen"), (0x38, "AltRight"), (0x45, "NumLock"), (0x47, "Home"), (0x48, "ArrowUp"), (0x49, "PageUp"),
    (0x4B, "ArrowLeft"), (0x4D, "ArrowRight"), (0x4F, "End"), (0x50, "ArrowDown"), (0x51, "PageDown"), (0x52, "Insert"), (0x53, "Delete"), (0x5B, "MetaLeft"), (0x5C, "MetaRight"), (0x5D, "ContextMenu"),
];

pub fn code_of(scan: u32, extended: bool) -> Option<&'static str> {
    let find = |table: &[(u32, &'static str)]| table.iter().find(|(s, _)| *s == scan).map(|(_, code)| *code);
    // Windows marks some ordinary keys (the right Shift among them) as extended
    if extended { find(EXTENDED).or_else(|| find(PLAIN)) } else { find(PLAIN) }
}

/// Whether this system would act on the key itself, so that it has to be held back and sent on.
pub fn belongs_there(code: &str, windows_held: bool, alt: bool, ctrl: bool) -> bool {
    matches!(code, "MetaLeft" | "MetaRight")
        || windows_held
        || (alt && matches!(code, "Tab" | "Escape" | "F4" | "Space"))
        || (ctrl && code == "Escape")
}

#[cfg(test)]
mod tests {
    use super::{belongs_there, code_of};

    #[test]
    fn names_the_keys() {
        assert_eq!(code_of(0x5B, true), Some("MetaLeft"));
        assert_eq!(code_of(0x0F, false), Some("Tab"));
        assert_eq!(code_of(0x36, true), Some("ShiftRight"));
        assert_eq!(code_of(0x1C, true), Some("NumpadEnter"));
        assert_eq!(code_of(0x1C, false), Some("Enter"));
        assert_eq!(code_of(0x7F, false), None);
    }

    #[test]
    fn holds_back_only_the_system_keys() {
        assert!(belongs_there("MetaLeft", false, false, false));
        assert!(belongs_there("KeyE", true, false, false));
        assert!(belongs_there("Tab", false, true, false));
        assert!(belongs_there("F4", false, true, false));
        assert!(belongs_there("Escape", false, false, true));
        assert!(!belongs_there("Tab", false, false, false));
        assert!(!belongs_there("KeyC", false, false, true));
        assert!(!belongs_there("AltLeft", false, true, false));
    }
}
