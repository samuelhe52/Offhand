//! Which focused Windows controls accept a paste. Few of them can prove it:
//! WeChat draws its own editor, web editors report a plain group, and terminals
//! report text. The order and the names below come from v0.2.7, where each was
//! added after a paste failed in that app.

use std::sync::atomic::{AtomicBool, Ordering};

/// Shared layout: native/platform.h. Names are NUL-terminated.
#[repr(C)]
pub(crate) struct Control {
    process: [u16; 260],
    window: [u16; 256],
    control: [u16; 256],
    /// UI Automation control type, or 0 when UIA cannot see the control.
    kind: i32,
    /// ValuePattern: -1 not supported, 0 writable, 1 read-only.
    read_only: i32,
    caret: bool,
    focusable: bool,
    /// It belongs to Offhand itself.
    own: bool,
}

static OWN_FIELD: AtomicBool = AtomicBool::new(false);

/// Says whether a text field on Offhand's own pages has the keyboard. Flutter
/// keeps a caret in its window either way.
pub fn own_field(focused: bool) {
    OWN_FIELD.store(focused, Ordering::Relaxed);
}

#[cfg(windows)]
#[no_mangle]
unsafe extern "C" fn si_accepts_text(control: *const Control) -> bool {
    (*control).accepts_text()
}

const COMBO_BOX: i32 = 50003;
const EDIT: i32 = 50004;
const TEXT: i32 = 50020;
const CUSTOM: i32 = 50025;
const GROUP: i32 = 50026;
const DOCUMENT: i32 = 50030;
const PANE: i32 = 50033;

// Button, CheckBox, Hyperlink, Image, Menu, MenuBar, MenuItem, ProgressBar,
// RadioButton, ScrollBar, Slider, StatusBar, Tab, TabItem, ToolBar,
// SplitButton, Header, HeaderItem, TitleBar, Separator.
const NOT_TEXT: [i32; 20] = [
    50000, 50002, 50005, 50006, 50009, 50010, 50011, 50012, 50013, 50014, 50015, 50017, 50018,
    50019, 50021, 50031, 50034, 50035, 50037, 50038,
];

const DESKTOP: [&str; 4] = ["progman", "workerw", "shelldll_defview", "syslistview32"];
const EDITORS: [&str; 4] = ["edit", "scintilla", "texteditorsid", "_wwg"];
const TERMINALS: [&str; 2] = ["consolewindowclass", "cascadia_hosting_window_class"];
const CHROMIUM: [&str; 3] = [
    "chrome_widgetwin_1",
    "chrome_renderwidgethostview",
    "intermediate d3d window",
];

// Apps whose editors give none of the evidence above. WeChat 4.1 renamed
// WeChat.exe to Weixin.exe; older versions and its developer tools did not.
const APPS: [&str; 29] = [
    "notepad",
    "winword",
    "excel",
    "powerpnt",
    "outlook",
    "code",
    "devenv",
    "idea64",
    "trae",
    "cursor",
    "windsurf",
    "kiro",
    "chrome",
    "msedge",
    "firefox",
    "opera",
    "brave",
    "teams",
    "wechat",
    "weixin",
    "dingtalk",
    "slack",
    "windowsterminal",
    "cmd",
    "powershell",
    "mobaxterm",
    "putty",
    "securecrt",
    "xshell",
];

fn name(units: &[u16]) -> String {
    let end = units.iter().position(|&c| c == 0).unwrap_or(units.len());
    String::from_utf16_lossy(&units[..end]).to_lowercase()
}

impl Control {
    fn accepts_text(&self) -> bool {
        let process = name(&self.process);
        let window = name(&self.window);
        let control = name(&self.control);
        let classes = [control.as_str(), window.as_str()];
        // The desktop can report a caret, but a paste there goes nowhere.
        if process.contains("explorer") && classes.iter().any(|c| DESKTOP.contains(c)) {
            return false;
        }
        if self.own && control == "flutterview" {
            return OWN_FIELD.load(Ordering::Relaxed);
        }
        if self.caret
            || EDITORS
                .iter()
                .any(|e| classes.iter().any(|c| c.contains(e)))
        {
            return true;
        }
        // A terminal reports its screen as text, never as editable. Its own
        // search box and settings are ordinary controls.
        if TERMINALS.contains(&window.as_str()) && !matches!(self.kind, EDIT | COMBO_BOX) {
            return matches!(self.kind, 0 | TEXT | DOCUMENT | PANE);
        }
        if matches!(self.kind, EDIT | DOCUMENT | COMBO_BOX)
            || (matches!(self.kind, CUSTOM | GROUP | PANE) && self.read_only >= 0)
        {
            return self.read_only != 1;
        }
        // Unlike v0.2.7, refuse these in the apps below too. The text would
        // vanish there without a notice.
        if NOT_TEXT.contains(&self.kind) {
            return false;
        }
        // contenteditable editors such as Notion and Slack are only groups.
        if self.kind != 0
            && self.focusable
            && CHROMIUM
                .iter()
                .any(|name| classes.iter().any(|c| c.contains(name)))
        {
            return true;
        }
        APPS.iter().any(|app| process.contains(app))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const BUTTON: i32 = 50000;
    const WINDOW: i32 = 50032;

    fn control(process: &str, window: &str, control: &str) -> Control {
        fn units<const N: usize>(text: &str) -> [u16; N] {
            let mut out = [0; N];
            for (slot, unit) in out.iter_mut().zip(text.encode_utf16()) {
                *slot = unit;
            }
            out
        }
        Control {
            process: units(process),
            window: units(window),
            control: units(control),
            kind: 0,
            read_only: -1,
            caret: false,
            focusable: false,
            own: false,
        }
    }

    #[test]
    fn its_own_pages_say_themselves_whether_a_text_field_is_in_use() {
        let page = Control {
            caret: true,
            own: true,
            ..control("Offhand.exe", "OffhandWindow", "FLUTTERVIEW")
        };
        assert!(!page.accepts_text());
        own_field(true);
        assert!(page.accepts_text());
        own_field(false);
        assert!(!page.accepts_text());
        // The name in a dialog for saving a file, and another Flutter app.
        for other in [
            Control {
                own: true,
                ..control("Offhand.exe", "#32770", "Edit")
            },
            Control { own: false, ..page },
        ] {
            assert!(other.accepts_text());
        }
    }

    // Observed in WeChat 4.1.13.65: one HWND, no caret, and UIA sees only the window.
    fn wechat(process: &str) -> Control {
        let class = "Qt51514QWindowIcon";
        Control {
            kind: WINDOW,
            ..control(process, class, class)
        }
    }

    #[test]
    fn wechat_is_known_only_by_its_process_name() {
        for process in ["Weixin.exe", "WeChat.exe", "wechatdevtools.exe"] {
            assert!(wechat(process).accepts_text(), "{process}");
        }
        assert!(!wechat("qbittorrent.exe").accepts_text());
        let hidden = Control {
            kind: 0,
            ..wechat("qbittorrent.exe")
        };
        assert!(!hidden.accepts_text());
    }

    #[test]
    fn desktop_icons_are_refused_even_while_one_is_being_renamed() {
        for (window, class) in [("Progman", "SysListView32"), ("WorkerW", "Edit")] {
            let renaming = Control {
                caret: true,
                ..control("explorer.exe", window, class)
            };
            assert!(!renaming.accepts_text());
        }
        let search = Control {
            kind: EDIT,
            ..control(
                "explorer.exe",
                "CabinetWClass",
                "Windows.UI.Input.InputSite",
            )
        };
        assert!(search.accepts_text());
    }

    #[test]
    fn native_editors_need_no_accessibility_support() {
        for class in [
            "WindowsForms10.EDIT.app.0.141b42a_r6_ad1",
            "RICHEDIT50W",
            "Scintilla",
            "_WwG",
        ] {
            assert!(control("app.exe", "Main", class).accepts_text(), "{class}");
        }
        assert!(!control("app.exe", "Main", "Canvas").accepts_text());
        let caret = Control {
            caret: true,
            kind: PANE,
            ..control("app.exe", "Main", "Canvas")
        };
        assert!(caret.accepts_text());
    }

    #[test]
    fn web_editors_without_a_value_are_accepted_but_page_controls_are_not() {
        let page = |kind, read_only, focusable| Control {
            kind,
            read_only,
            focusable,
            ..control("app.exe", "Chrome_WidgetWin_1", "Chrome_WidgetWin_1")
        };
        assert!(page(GROUP, -1, true).accepts_text());
        assert!(page(EDIT, 0, true).accepts_text());
        // A page being read is a document whose value is its address.
        assert!(!page(DOCUMENT, 1, true).accepts_text());
        assert!(!page(GROUP, 1, true).accepts_text());
        assert!(!page(BUTTON, -1, true).accepts_text());
        assert!(!page(GROUP, -1, false).accepts_text());
    }

    #[test]
    fn a_control_without_text_is_refused_even_in_a_known_app() {
        const CHECK_BOX: i32 = 50002;
        const LINK: i32 = 50005;
        const TAB_ITEM: i32 = 50019;
        for process in ["chrome.exe", "msedge.exe", "slack.exe", "Code.exe"] {
            let focused = |kind| Control {
                kind,
                focusable: true,
                ..control(process, "Chrome_WidgetWin_1", "Chrome_WidgetWin_1")
            };
            for kind in [BUTTON, CHECK_BOX, LINK, TAB_ITEM] {
                assert!(!focused(kind).accepts_text(), "{process} {kind}");
            }
            assert!(focused(GROUP).accepts_text(), "{process}");
        }
        // Without a Chromium window, only the program list would accept these.
        for kind in [BUTTON, TAB_ITEM] {
            let button = Control {
                kind,
                ..wechat("Weixin.exe")
            };
            assert!(!button.accepts_text());
        }
    }

    #[test]
    fn terminals_accept_a_paste_into_their_screen_but_not_their_buttons() {
        for class in ["ConsoleWindowClass", "CASCADIA_HOSTING_WINDOW_CLASS"] {
            let screen = |kind| Control {
                kind,
                read_only: 1,
                ..control("WindowsTerminal.exe", class, class)
            };
            for kind in [0, TEXT, DOCUMENT, PANE] {
                assert!(screen(kind).accepts_text(), "{class} {kind}");
            }
            assert!(!screen(BUTTON).accepts_text());
        }
        // A console window belongs to whichever program runs in it.
        assert!(control("claude.exe", "ConsoleWindowClass", "ConsoleWindowClass").accepts_text());
        assert!(control("putty.exe", "PuTTY", "PuTTY").accepts_text());
    }

    #[test]
    fn code_editors_that_report_a_bare_pane_are_known_by_name() {
        for process in ["Trae.exe", "Cursor.exe", "Windsurf.exe", "Kiro.exe"] {
            let pane = Control {
                kind: PANE,
                ..control(process, "Chrome_WidgetWin_1", "Chrome_WidgetWin_1")
            };
            assert!(pane.accepts_text(), "{process}");
        }
    }
}
