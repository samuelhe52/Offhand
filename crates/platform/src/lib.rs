#[cfg(windows)]
use std::sync::Arc;
use std::{
    ffi::c_void,
    ptr::{self, NonNull},
};

#[cfg(any(windows, test))]
mod editable;
mod paste;
pub use paste::{insert, Delivery, DeliveryPermit, Destination, Insertion};

#[derive(Clone)]
pub struct Target {
    pub app: String,
    pub process: String,
    pub bundle_id: String,
    pub title: String,
    pub window_class: String,
    pub automation_id: String,
    pub selection: String,
    pub before: String,
    pub after: String,
    pub secure: bool,
    #[cfg(windows)]
    identity: Arc<Identity>,
    #[cfg(windows)]
    original: Info,
    #[cfg(windows)]
    read: TextRead,
}

#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Area {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

// Shared layout and flags: native/platform.h. Offsets are native text units,
// not Rust byte indices. Negative offsets never index into text.
#[repr(C)]
#[derive(Clone, Copy, PartialEq)]
struct Info {
    start: i64,
    end: i64,
    length: i64,
    editable: i32,
    secure: i32,
}

const DETAILS: i32 = 1;
const SELECTED: i32 = 2;
const LEFT: i32 = 4;
const RIGHT: i32 = 8;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum TextRead {
    None,
    Selection,
    Context,
}

impl TextRead {
    fn flags(self) -> i32 {
        match self {
            Self::None => 0,
            Self::Selection => SELECTED,
            Self::Context => SELECTED | LEFT | RIGHT,
        }
    }
}

#[derive(Default)]
struct Fields {
    app: String,
    process: String,
    bundle_id: String,
    title: String,
    window_class: String,
    automation_id: String,
    selection: String,
    before: String,
    after: String,
}

extern "C" {
    fn si_capture(
        expected: *const c_void,
        flags: i32,
        info: *mut Info,
        fields: *mut c_void,
    ) -> *mut c_void;
    fn si_release(identity: *mut c_void);
    fn si_permissions(prompt: bool) -> bool;
    #[cfg(target_os = "macos")]
    fn si_running(bundle: *const std::ffi::c_char) -> bool;
    #[cfg(target_os = "macos")]
    fn si_control_settings() -> i32;
    fn si_bell();
    fn si_ready_sound();
    fn si_input_muted(uid: *const u8, size: usize) -> bool;
    fn si_mute(changed: *mut *mut c_void) -> bool;
    fn si_unmute(changed: *mut c_void);
    fn si_area(area: *mut Area) -> bool;
    #[cfg(windows)]
    fn si_scale() -> f64;
    #[cfg(windows)]
    fn si_foreground() -> usize;
    #[cfg(windows)]
    fn si_raise(window: usize, editor: usize);
    #[cfg(target_os = "macos")]
    fn si_window_pointer(window: usize, x: *mut f64, y: *mut f64) -> bool;
    #[cfg(target_os = "macos")]
    fn si_set_frame(window: usize, frame: Area);
    #[cfg(target_os = "macos")]
    fn si_will_terminate(callback: extern "C" fn());
}

/// What a piece of text from the native side is, as in native/platform.h.
mod field {
    pub const APP: i32 = 0;
    pub const PROCESS: i32 = 1;
    pub const TITLE: i32 = 2;
    pub const SELECTION: i32 = 3;
    pub const BEFORE: i32 = 4;
    pub const AFTER: i32 = 5;
    pub const BUNDLE_ID: i32 = 6;
    pub const WINDOW_CLASS: i32 = 7;
    pub const AUTOMATION_ID: i32 = 8;
}

// Called only inside si_capture; neither the Rust pointer nor native slices escape it.
#[no_mangle]
unsafe extern "C" fn si_field(output: *mut c_void, key: i32, text: *const u16, size: usize) {
    if size == 0 {
        return;
    }
    let fields = &mut *output.cast::<Fields>();
    let field = match key {
        field::APP => &mut fields.app,
        field::PROCESS => &mut fields.process,
        field::TITLE => &mut fields.title,
        field::SELECTION => &mut fields.selection,
        field::BEFORE => &mut fields.before,
        field::AFTER => &mut fields.after,
        field::BUNDLE_ID => &mut fields.bundle_id,
        field::WINDOW_CLASS => &mut fields.window_class,
        field::AUTOMATION_ID => &mut fields.automation_id,
        _ => return,
    };
    let mut units = std::slice::from_raw_parts(text, size);
    // A bounded surrounding range can split a surrogate pair at its outer
    // edge. Never coerce two malformed selections into the same replacement.
    if key == field::BEFORE && (0xdc00..=0xdfff).contains(&units[0]) {
        units = &units[1..];
    }
    if key == field::AFTER && (0xd800..=0xdbff).contains(&units[size - 1]) {
        units = &units[..size - 1];
    }
    *field = if key == field::SELECTION {
        String::from_utf16(units).unwrap_or_default()
    } else {
        String::from_utf16_lossy(units)
    };
    #[cfg(windows)]
    if matches!(key, 3..=5) {
        *field = plain(field);
    }
}

// Windows controls separate lines with CR LF, or in Word and RichEdit a lone CR.
#[cfg(any(windows, test))]
fn plain(text: &str) -> String {
    text.replace("\r\n", "\n")
        .replace('\r', "\n")
        .replace('\0', "")
}

struct Identity(NonNull<c_void>);
// Only copied Win32 handles and runtime ID integers cross threads.
#[cfg(windows)]
unsafe impl Send for Identity {}
#[cfg(windows)]
unsafe impl Sync for Identity {}

impl Drop for Identity {
    fn drop(&mut self) {
        unsafe { si_release(self.0.as_ptr()) }
    }
}

struct Probe {
    identity: Identity,
    info: Info,
    fields: Fields,
}

fn capture(expected: Option<&Identity>, flags: i32) -> Option<Probe> {
    let expected = expected.map_or(ptr::null(), |id| id.0.as_ptr().cast_const());
    let mut info = Info {
        start: -1,
        end: -1,
        length: -1,
        editable: -1,
        secure: 0,
    };
    let mut fields = Fields::default();
    let raw = unsafe {
        si_capture(
            expected,
            flags,
            &mut info,
            ptr::from_mut(&mut fields).cast(),
        )
    };
    Some(Probe {
        identity: Identity(NonNull::new(raw)?),
        info,
        fields,
    })
}

/// Context is for AI and app rules. Only Windows retains a delivery target.
pub fn target(read: TextRead) -> Result<Target, String> {
    let flags = DETAILS | read.flags();
    let Probe {
        identity,
        info,
        fields,
    } = capture(None, flags).ok_or("No foreground application is available.")?;
    #[cfg(target_os = "macos")]
    drop(identity);
    Ok(Target {
        app: fields.app,
        process: fields.process,
        bundle_id: fields.bundle_id,
        title: fields.title,
        window_class: fields.window_class,
        automation_id: fields.automation_id,
        selection: fields.selection,
        before: fields.before,
        after: fields.after,
        secure: info.secure != 0,
        #[cfg(windows)]
        identity: Arc::new(identity),
        #[cfg(windows)]
        original: info,
        #[cfg(windows)]
        read,
    })
}

#[cfg(any(windows, test))]
impl Info {
    fn obstruction(self, selection: Option<&str>) -> Option<&'static str> {
        if self.secure != 0 {
            return Some("Cannot dictate into a protected field.");
        }
        if self.editable != 1 {
            return Some("The focused control is not an editable text field.");
        }
        // Terminals, WeChat and many web editors never report a caret, so its
        // absence is no reason to refuse. None means text reads were disabled.
        // Some("") on a nonempty range means a requested selection could not be
        // read in full.
        if self.start < -1
            || self.end < self.start
            || (self.start != self.end && selection == Some(""))
        {
            return Some("The selection could not be verified.");
        }
        None
    }

    fn unchanged(self, selected: Option<&str>, now: Self, current: &str) -> bool {
        // An editor may report its caret only after the first query, but once
        // it reports a selection that was not there before, do not replace it.
        let steady = if self.start < 0 && self.start == self.end {
            now.start == now.end
        } else {
            (self.start, self.end) == (now.start, now.end)
        };
        now.obstruction(selected.map(|_| current)).is_none()
            && steady
            && selected.is_none_or(|text| text == current)
    }

    fn confirms(self, now: Self, units: i64) -> bool {
        if self.start < 0 || now.secure != 0 || now.start != now.end || units <= 0 {
            return false;
        }
        self.start.checked_add(units) == Some(now.start)
            && (self.length < 0
                || now.length < 0
                || (self.length - (self.end - self.start)).checked_add(units) == Some(now.length))
    }
}

#[cfg(windows)]
fn recheck(target: &Target) -> Option<Info> {
    let selected = (target.read != TextRead::None).then_some(target.selection.as_str());
    let flags = if selected.is_some_and(|s| !s.is_empty()) {
        SELECTED
    } else {
        0
    };
    let probe = capture(Some(&target.identity), flags)?;
    target
        .original
        .unchanged(selected, probe.info, &probe.fields.selection)
        .then_some(probe.info)
}

#[cfg(windows)]
fn insertion_units(text: &str, before: Info) -> i64 {
    let units = text.encode_utf16().count() as i64;
    if before.length >= 0 {
        // Classic Edit offsets include the extra CR in CF_UNICODETEXT.
        let bytes = text.as_bytes();
        let extra = bytes
            .iter()
            .enumerate()
            .filter(|&(i, b)| *b == b'\n' && (i == 0 || bytes[i - 1] != b'\r'))
            .count();
        return units + extra as i64;
    }
    units
}

#[cfg(any(windows, test))]
fn matching_tail(text: &str, observed: &str) -> bool {
    // Providers may return fewer characters than requested. Only compare the
    // overlap, and accept caret evidence alone when reading is disabled.
    let relevant = |c: &char| !cfg!(windows) || *c != '\r';
    text.chars()
        .rev()
        .filter(relevant)
        .zip(observed.chars().rev().filter(relevant))
        .all(|(a, b)| a == b)
}

#[cfg(target_os = "macos")]
pub fn on_terminate(callback: extern "C" fn()) {
    unsafe { si_will_terminate(callback) }
}

pub fn permissions(prompt: bool) -> bool {
    unsafe { si_permissions(prompt) }
}

/// Whether another app with this bundle identifier is open.
pub fn is_running(bundle: &str) -> bool {
    #[cfg(target_os = "macos")]
    return std::ffi::CString::new(bundle).is_ok_and(|id| unsafe { si_running(id.as_ptr()) });
    #[cfg(windows)]
    {
        let _ = bundle;
        false
    }
}

pub fn control_settings() -> &'static str {
    #[cfg(target_os = "macos")]
    match unsafe { si_control_settings() } {
        2 => return "protectionOverride",
        1 => return "deviceControl",
        _ => (),
    }
    "accessibility"
}
pub fn bell() {
    unsafe { si_bell() }
}
pub fn ready() {
    unsafe { si_ready_sound() }
}

const HOST_PREFIX: &str = if cfg!(windows) {
    "wasapi:"
} else {
    "coreaudio:"
};

fn microphone_uid(id: &str) -> Option<&str> {
    if id.is_empty() {
        return Some("");
    }
    let uid = id.strip_prefix(HOST_PREFIX)?;
    (!uid.is_empty() && !uid.contains('\0')).then_some(uid)
}

/// An explicit device that has disappeared or has no mute property is not
/// evidence that a recording is muted. Only the empty ID follows the default.
pub fn input_muted(id: &str) -> bool {
    microphone_uid(id).is_some_and(|uid| unsafe { si_input_muted(uid.as_ptr(), uid.len()) })
}

#[must_use = "dropping this guard restores the output device"]
pub struct OutputMute(Option<NonNull<c_void>>);
// The restore token identifies the original endpoint, not a live COM interface.
unsafe impl Send for OutputMute {}

pub fn mute_output() -> Result<OutputMute, String> {
    let mut changed = ptr::null_mut();
    if unsafe { si_mute(&mut changed) } {
        Ok(OutputMute(NonNull::new(changed)))
    } else {
        Err("The default audio output could not be muted.".into())
    }
}

impl Drop for OutputMute {
    fn drop(&mut self) {
        if let Some(token) = self.0 {
            unsafe { si_unmute(token.as_ptr()) }
        }
    }
}

#[cfg(windows)]
pub fn monitor_scale() -> f64 {
    unsafe { si_scale() }
}

#[cfg(windows)]
pub fn foreground() -> usize {
    unsafe { si_foreground() }
}

/// Lift the overlay above other topmost windows without activating it. If it
/// has taken the foreground anyway, hand that back to the editor.
#[cfg(windows)]
pub fn raise(window: usize, editor: usize) {
    unsafe { si_raise(window, editor) }
}

pub fn area() -> Option<Area> {
    let mut area = Area::default();
    unsafe { si_area(&mut area) }.then_some(area)
}

/// Current pointer relative to the content's top-left corner, in AppKit points.
#[cfg(target_os = "macos")]
pub fn window_pointer(native_window: usize) -> Option<(f64, f64)> {
    let (mut x, mut y) = (0., 0.);
    unsafe { si_window_pointer(native_window, &mut x, &mut y) }.then_some((x, y))
}

#[cfg(target_os = "macos")]
pub fn set_frame(native_window: usize, x: f64, y: f64, width: f64, height: f64) {
    if native_window != 0
        && width > 0.0
        && height > 0.0
        && [x, y, width, height].iter().all(|n| n.is_finite())
    {
        unsafe {
            si_set_frame(
                native_window,
                Area {
                    x,
                    y,
                    width,
                    height,
                },
            )
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn range(start: i64, end: i64, length: i64) -> Info {
        Info {
            start,
            end,
            length,
            editable: 1,
            secure: 0,
        }
    }

    #[test]
    fn device_ids_keep_embedded_colons_and_never_fall_back_to_default() {
        assert_eq!(microphone_uid(""), Some(""));
        assert_eq!(
            microphone_uid(&format!("{HOST_PREFIX}USB:1:2")),
            Some("USB:1:2")
        );
        assert_eq!(microphone_uid(HOST_PREFIX), None);
        assert_eq!(microphone_uid("unknown:device"), None);
    }

    #[test]
    fn rule_metadata_stays_separate_from_document_text_and_identity() {
        let mut fields = Fields::default();
        let mut emit = |key, text: &str| {
            let units: Vec<_> = text.encode_utf16().collect();
            unsafe {
                si_field(
                    ptr::from_mut(&mut fields).cast(),
                    key,
                    units.as_ptr(),
                    units.len(),
                )
            }
        };
        emit(field::BUNDLE_ID, "org.example.browser");
        emit(field::WINDOW_CLASS, "Chrome_WidgetWin_1");
        emit(field::AUTOMATION_ID, "SearchBox");
        assert_eq!(fields.window_class, "Chrome_WidgetWin_1");
        assert_eq!(fields.automation_id, "SearchBox");
        assert_eq!(fields.bundle_id, "org.example.browser");
        assert!(fields.selection.is_empty() && fields.before.is_empty() && fields.after.is_empty());
    }

    #[test]
    fn selection_only_never_requests_adjacent_text() {
        assert_eq!(TextRead::None.flags(), 0);
        assert_eq!(TextRead::Selection.flags(), SELECTED);
        assert_eq!(TextRead::Context.flags(), SELECTED | LEFT | RIGHT);
    }

    #[test]
    fn truncated_surrogate_pairs_do_not_corrupt_context_or_hide_stale_selections() {
        let mut fields = Fields::default();
        let mut emit = |key: i32, units: &[u16]| unsafe {
            si_field(
                ptr::from_mut(&mut fields).cast(),
                key,
                units.as_ptr(),
                units.len(),
            )
        };
        emit(field::BEFORE, &[0xdc00, 0x4e2d]);
        emit(field::AFTER, &[0x6587, 0xd800]);
        emit(field::SELECTION, &[0x4e2d, 0xd800]);
        assert_eq!(fields.before, "中");
        assert_eq!(fields.after, "文");
        assert!(fields.selection.is_empty());
    }

    #[cfg(windows)]
    #[test]
    fn classic_edit_counts_only_missing_carriage_returns() {
        assert_eq!(insertion_units("a\nb\r\nc", range(0, 0, 0)), 7);
        assert!(matching_tail("a\nb", "prior text a\r\nb"));
    }

    #[test]
    fn replacement_requires_both_original_range_and_exact_text() {
        let original = range(2, 5, 10);
        assert!(!original.unchanged(Some("cat"), range(6, 9, 10), "cat"));
        assert!(!original.unchanged(Some("cat"), original, "dog"));
        assert!(original.obstruction(Some("")).is_some());
        assert!(!range(2, 2, 10).unchanged(Some(""), original, "cat"));
        assert!(range(-2, -2, 10).obstruction(None).is_some());
    }

    #[test]
    fn an_editor_without_a_caret_accepts_a_paste_but_cannot_confirm_it() {
        let hidden = range(-1, -1, -1);
        assert!(hidden.unchanged(None, hidden, ""));
        assert!(hidden.unchanged(Some(""), range(7, 7, -1), ""));
        assert!(!hidden.unchanged(None, range(7, 9, -1), ""));
        assert!(!hidden.unchanged(None, range(-2, -2, -1), ""));
        assert!(!hidden.unchanged(
            None,
            Info {
                editable: 0,
                ..hidden
            },
            ""
        ));
        assert!(!range(7, 7, -1).unchanged(None, hidden, ""));
        assert!(!hidden.confirms(range(1, 1, -1), 4));
    }

    #[test]
    fn a_selection_at_an_unknown_position_is_replaced_only_if_it_was_there_before() {
        let caret = range(-1, -1, -1);
        let selection = range(-1, 0, -1);
        // Without an original selection, recheck never reads the text of a new one.
        assert!(!caret.unchanged(Some(""), selection, ""));
        assert!(!caret.unchanged(None, selection, ""));
        assert!(!range(7, 7, -1).unchanged(Some(""), selection, ""));

        assert!(selection.unchanged(Some("cat"), selection, "cat"));
        assert!(!selection.unchanged(Some("cat"), selection, "dog"));
        assert!(!selection.unchanged(Some("cat"), caret, ""));
        // With text reads disabled, it can only be compared by its presence.
        assert!(selection.unchanged(None, selection, ""));
        assert!(!selection.unchanged(None, caret, ""));
        assert!(!selection.unchanged(None, range(-2, -2, -1), ""));
        assert!(!selection.confirms(range(3, 3, -1), 4));
    }

    #[test]
    fn context_uses_plain_line_breaks() {
        assert_eq!(plain("a\r\nb\rc\nd\0"), "a\nb\nc\nd");
    }

    #[test]
    fn private_dictation_can_replace_only_a_stable_known_selection() {
        let original = range(2, 5, 10);
        assert_eq!(original.obstruction(None), None);
        assert!(original.unchanged(None, original, ""));
        assert!(!original.unchanged(None, range(3, 6, 10), ""));
        assert!(!original.unchanged(None, range(2, 2, 10), ""));
        assert!(!original.unchanged(
            None,
            Info {
                secure: 1,
                ..original
            },
            ""
        ));
        assert!(original.confirms(range(6, 6, 11), 4));
    }

    #[test]
    fn protected_or_read_only_replacement_is_never_authorized() {
        let start = range(1, 1, 3);
        assert!(!start.unchanged(None, Info { secure: 1, ..start }, ""));
        assert!(!start.unchanged(
            None,
            Info {
                editable: 0,
                ..start
            },
            ""
        ));
    }

    #[test]
    fn equal_length_replacement_can_be_verified_but_not_a_dropped_paste() {
        let start = range(10, 13, 42);
        let units = "𐐷a".encode_utf16().count() as i64;
        assert!(start.confirms(range(13, 13, 42), units));
        assert!(!start.confirms(start, units));
        assert!(!start.confirms(range(13, 13, 45), units));
        assert!(!range(-1, -1, -1).confirms(range(2, 2, -1), units));
        assert!(!matching_tail("𐐷a", "previous𐐷b"));
        assert!(matching_tail("before文本", "文本"));
    }
}
