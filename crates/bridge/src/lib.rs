//! The core's C interface, for the native and Dart halves of the Flutter app.
//! `include/offhand.h` describes each function.
mod palette;

use offhand_app::{panel_may, App, Phase, Report, Shell, View};
use palette::{palette, Custom, Palette};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{
    ffi::{c_char, CStr, CString},
    path::{Path, PathBuf},
    ptr,
    sync::{Mutex, OnceLock},
};

type Listener = extern "C" fn(*mut c_char);

const ENGLISH: &str = include_str!("../strings/en.json");
const CHINESE: &str = include_str!("../strings/zh-CN.json");

static APP: OnceLock<App> = OnceLock::new();
static LISTENER: Mutex<Option<Listener>> = Mutex::new(None);
/// A failed save from before the window first opened. The rest is read again
/// then, but this would be lost.
static MISSED: Mutex<Option<Value>> = Mutex::new(None);

#[repr(C)]
#[derive(Clone, Copy)]
pub struct Callbacks {
    present: extern "C" fn(*const c_char),
    localize: extern "C" fn(bool),
    copy: extern "C" fn(*const c_char) -> bool,
    open_url: extern "C" fn(*const c_char) -> bool,
    open_path: extern "C" fn(*const c_char) -> bool,
    reveal: extern "C" fn(*const c_char) -> bool,
    opens_at_login: extern "C" fn() -> bool,
    set_open_at_login: extern "C" fn(bool) -> bool,
}

/// What the panel draws: the core's view, with its colors worked out.
#[derive(Serialize)]
struct Frame<'a> {
    #[serde(flatten)]
    view: &'a View,
    palette: Palette,
}

#[derive(Deserialize, Default)]
#[serde(default)]
struct Wave {
    wave: String,
    width: String,
    custom: Custom,
}

impl Wave {
    fn palette(&self) -> Palette {
        let bars = match self.width.as_str() {
            "medium" => 18,
            "long" => 24,
            _ => 12,
        };
        palette(&self.wave, bars, &self.custom)
    }
}

/// Text never holds a NUL here: JSON escapes it, and nothing else can.
fn owned(text: impl Into<Vec<u8>>) -> *mut c_char {
    CString::new(text).unwrap_or_default().into_raw()
}

fn text(raw: *const c_char) -> String {
    if raw.is_null() {
        return String::new();
    }
    unsafe { CStr::from_ptr(raw) }
        .to_string_lossy()
        .into_owned()
}

/// What an error says to the person. The core sends a code for the ones that
/// people meet, with what it is about after a colon. The code is the name of a
/// text, `error.<code>`. Everything else stays as it is, such as the words of a
/// service, or a code that the interface looks up itself.
fn worded(error: &str, chinese: bool) -> String {
    static TABLES: OnceLock<[Value; 2]> = OnceLock::new();
    let tables = TABLES.get_or_init(|| {
        [ENGLISH, CHINESE].map(|table| serde_json::from_str(table).unwrap_or_default())
    });
    let (code, about) = error.split_once(':').unwrap_or((error, ""));
    tables[usize::from(chinese)][format!("error.{code}")]
        .as_str()
        .map_or_else(|| error.into(), |text| text.replace("{it}", about))
}

fn answered(reply: Result<Value, String>) -> *mut c_char {
    let reply = match reply {
        Ok(value) => json!({ "ok": value }),
        Err(error) => json!({ "error": worded(&error, oh_in_chinese()) }),
    };
    owned(reply.to_string())
}

fn send(event: &str, payload: Value) {
    let listener = *LISTENER.lock().unwrap();
    if let Some(listener) = listener {
        listener(owned(
            json!({"event": event, "payload": payload}).to_string(),
        ));
    } else if event == "storage-error" {
        *MISSED.lock().unwrap() = Some(payload);
    }
}

fn pass(
    action: extern "C" fn(*const c_char) -> bool,
    text: &str,
    error: &str,
) -> Result<(), String> {
    let raw = CString::new(text).map_err(|e| e.to_string())?;
    if action(raw.as_ptr()) {
        Ok(())
    } else {
        Err(error.into())
    }
}

impl Shell for Callbacks {
    fn emit(&self, event: &str, payload: Value) {
        let payload = match payload.as_str() {
            Some(error) if event == "storage-error" => worded(error, oh_in_chinese()).into(),
            _ => payload,
        };
        send(event, payload)
    }
    fn present(&self, view: &View) {
        let wave = Wave {
            wave: view.wave.clone(),
            width: view.width.clone(),
            custom: serde_json::from_value(view.custom.clone()).unwrap_or_default(),
        };
        let frame = Frame {
            view,
            palette: wave.palette(),
        };
        let Ok(mut frame) = serde_json::to_value(frame) else {
            return;
        };
        if view.phase == Phase::Error {
            frame["detail"] = worded(&view.detail, oh_in_chinese()).into();
        }
        if let Ok(raw) = CString::new(frame.to_string()) {
            (self.present)(raw.as_ptr());
        }
        send("session", frame);
    }
    fn copy(&self, text: String) -> Result<(), String> {
        pass(self.copy, &text, "Could not copy the text")
    }
    fn open_url(&self, url: &str) -> Result<(), String> {
        pass(self.open_url, url, "Could not open the link")
    }
    fn open_path(&self, path: &Path) -> Result<(), String> {
        pass(
            self.open_path,
            &path.to_string_lossy(),
            "Could not open the folder",
        )
    }
    fn reveal(&self, path: &Path) -> Result<(), String> {
        pass(
            self.reveal,
            &path.to_string_lossy(),
            "Could not show the file",
        )
    }
    fn opens_at_login(&self) -> Result<bool, String> {
        Ok((self.opens_at_login)())
    }
    fn set_open_at_login(&self, on: bool) -> Result<(), String> {
        if (self.set_open_at_login)(on) {
            Ok(())
        } else {
            let system = if cfg!(windows) { "Windows" } else { "macOS" };
            Err(format!("{system} did not change the login item"))
        }
    }
    fn localize(&self, chinese: bool) {
        (self.localize)(chinese)
    }
}

#[no_mangle]
pub extern "C" fn oh_open(folder: *const c_char, shell: Callbacks) -> *mut c_char {
    let opened = match App::open(PathBuf::from(text(folder)), shell) {
        Ok(opened) => opened,
        Err(error) => return owned(json!({ "error": error }).to_string()),
    };
    let reply = json!({
        "chinese": opened.chinese,
        "mayHide": opened.may_hide,
        "startHidden": opened.start_hidden,
    });
    if APP.set(opened.app).is_err() {
        return owned(json!({ "error": "Offhand is already open" }).to_string());
    }
    owned(reply.to_string())
}

#[no_mangle]
pub extern "C" fn oh_strings(chinese: bool) -> *mut c_char {
    owned(if chinese { CHINESE } else { ENGLISH })
}

#[no_mangle]
pub extern "C" fn oh_in_chinese() -> bool {
    APP.get().is_some_and(App::in_chinese)
}

#[no_mangle]
pub extern "C" fn oh_listen(event: Listener) {
    *LISTENER.lock().unwrap() = Some(event);
    if let Some(payload) = MISSED.lock().unwrap().take() {
        send("storage-error", payload)
    }
}

#[no_mangle]
pub extern "C" fn oh_call(
    id: i64,
    name: *const c_char,
    args: *const c_char,
    reply: extern "C" fn(i64, *mut c_char),
) {
    let Some(app) = APP.get() else {
        return reply(id, answered(Err("Offhand is still starting".into())));
    };
    match serde_json::from_str(&text(args)) {
        Ok(args) => app.call(&text(name), args, move |result| reply(id, answered(result))),
        Err(error) => reply(id, answered(Err(error.to_string()))),
    }
}

/// # Safety
/// `length` must point to a `size_t`.
#[no_mangle]
pub unsafe extern "C" fn oh_recording(id: *const c_char, length: *mut usize) -> *mut u8 {
    let Some(Ok(bytes)) = APP.get().map(|app| app.recording(&text(id))) else {
        return ptr::null_mut();
    };
    let bytes = bytes.into_boxed_slice();
    *length = bytes.len();
    Box::into_raw(bytes).cast()
}

/// # Safety
/// The arguments must come from one call of `oh_recording`.
#[no_mangle]
pub unsafe extern "C" fn oh_free_bytes(bytes: *mut u8, length: usize) {
    if !bytes.is_null() {
        drop(Box::from_raw(ptr::slice_from_raw_parts_mut(bytes, length)));
    }
}

/// # Safety
/// `report` must point to `length` bytes.
#[no_mangle]
pub unsafe extern "C" fn oh_report(
    report: *const u8,
    length: usize,
    path: *const c_char,
) -> *mut c_char {
    let raw = std::slice::from_raw_parts(report, length);
    let saved = APP
        .get()
        .ok_or_else(|| "Offhand is still starting".to_string())
        .and_then(|app| app.report(raw))
        .and_then(|report| report.save(Path::new(&text(path))));
    saved.map_or_else(owned, |()| ptr::null_mut())
}

#[no_mangle]
pub extern "C" fn oh_report_name() -> *mut c_char {
    owned(Report::file_name())
}

#[no_mangle]
pub extern "C" fn oh_palette(settings: *const c_char) -> *mut c_char {
    let wave: Wave = serde_json::from_str(&text(settings)).unwrap_or_default();
    owned(serde_json::to_string(&wave.palette()).unwrap_or_default())
}

#[no_mangle]
pub extern "C" fn oh_panel(
    name: *const c_char,
    args: *const c_char,
    failed: extern "C" fn(*mut c_char),
) {
    let (Some(app), name) = (APP.get(), text(name)) else {
        return;
    };
    let args = serde_json::from_str(&text(args)).unwrap_or(Value::Null);
    if !panel_may(&name, &args) {
        return failed(owned("Open Offhand to use this command"));
    }
    app.call(&name, args, move |result| {
        if let Err(error) = result {
            failed(owned(worded(&error, oh_in_chinese())))
        }
    });
}

/// Main thread only. Windows has no panel to place.
#[cfg(target_os = "macos")]
#[no_mangle]
pub extern "C" fn oh_place(window: usize, width: f64, height: f64) {
    if let Some(area) = offhand_platform::area() {
        let height = height.min((area.height - 18.).max(1.));
        offhand_platform::set_frame(
            window,
            area.x + (area.width - width) * 0.5,
            area.y + area.height - height - 18.,
            width,
            height,
        );
    }
}

#[no_mangle]
pub extern "C" fn oh_command(action: *const c_char) {
    if let Some(app) = APP.get() {
        let _ = app.command(&text(action), None);
    }
}

#[no_mangle]
pub extern "C" fn oh_pause_shortcuts(paused: bool) {
    if let Some(app) = APP.get() {
        app.pause_shortcuts(paused)
    }
}

#[no_mangle]
pub extern "C" fn oh_stop() {
    if let Some(app) = APP.get() {
        app.stop()
    }
}

/// # Safety
/// `text` must come from this library, and only once.
#[no_mangle]
pub unsafe extern "C" fn oh_free(text: *mut c_char) {
    if !text.is_null() {
        drop(CString::from_raw(text));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn taken(raw: *mut c_char) -> String {
        let copy = text(raw);
        unsafe { oh_free(raw) };
        copy
    }

    #[test]
    fn text_crosses_whole_even_with_a_nul_in_it() {
        let said = "a\0b 你好 \"quoted\"";
        let reply = taken(answered(Ok(json!({ "text": said }))));
        let reply: Value = serde_json::from_str(&reply).unwrap();
        assert_eq!(reply["ok"]["text"], said);
    }

    #[test]
    fn a_code_becomes_words_and_anything_else_stays() {
        for (error, english, chinese) in [
            (
                "dictation_running",
                "Finish the dictation first.",
                "请先结束听写。",
            ),
            (
                "model_damaged:Tiny",
                "Tiny is damaged. Download it again.",
                "Tiny 已损坏，请重新下载。",
            ),
            ("download_paused", "download_paused", "download_paused"),
            (
                "HTTP 401: bad key",
                "HTTP 401: bad key",
                "HTTP 401: bad key",
            ),
        ] {
            assert_eq!(worded(error, false), english);
            assert_eq!(worded(error, true), chinese);
        }
    }

    #[test]
    fn both_languages_have_the_same_keys() {
        let keys = |chinese| {
            let table: Value = serde_json::from_str(&taken(oh_strings(chinese))).unwrap();
            table
                .as_object()
                .unwrap()
                .keys()
                .cloned()
                .collect::<Vec<_>>()
        };
        assert_eq!(keys(true), keys(false));
    }

    #[test]
    fn a_failed_save_waits_for_the_first_window() {
        static HEARD: Mutex<Vec<String>> = Mutex::new(Vec::new());
        extern "C" fn listener(raw: *mut c_char) {
            HEARD.lock().unwrap().push(taken(raw));
        }
        send("history-changed", Value::Null);
        send("storage-error", "disk full".into());
        oh_listen(listener);
        *LISTENER.lock().unwrap() = None;
        let heard = HEARD.lock().unwrap();
        assert_eq!(heard.len(), 1);
        assert!(heard[0].contains("disk full"));
    }

    #[test]
    fn requests_before_the_profile_opens_get_an_error() {
        static REPLY: Mutex<Option<(i64, String)>> = Mutex::new(None);
        extern "C" fn reply(id: i64, raw: *mut c_char) {
            *REPLY.lock().unwrap() = Some((id, taken(raw)));
        }
        oh_call(7, c"session".as_ptr(), c"{}".as_ptr(), reply);
        let (id, reply) = REPLY.lock().unwrap().take().unwrap();
        assert_eq!(id, 7);
        assert!(reply.contains("\"error\""));
    }
}
