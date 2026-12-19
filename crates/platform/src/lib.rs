use std::{
    ffi::c_void,
    ptr::{self, NonNull},
    sync::{Arc, Mutex},
    thread,
    time::{Duration, Instant},
};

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
    pub editable: Option<bool>,
    identity: Arc<Identity>,
    original: Info,
    read: TextRead,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Insertion {
    Confirmed,
    Unconfirmed,
    Blocked(String),
}

#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
pub struct Area {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

// Shared layout and flags: native/platform.h. Offsets are native text units,
// not Rust byte indices. Negative offsets never index into text.
#[repr(C)]
#[derive(Clone, Copy)]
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

// A verified console host can paste by command without exposing a caret.
const CONSOLE_NO_CARET: i64 = -3;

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
    fn si_prepare(identity: *const c_void, text: *const u8, size: usize) -> *mut c_void;
    fn si_publish(paste: *mut c_void, gate: *const c_void) -> bool;
    fn si_dispatch(paste: *const c_void, gate: *const c_void) -> bool;
    fn si_finish(paste: *mut c_void, restore: bool) -> bool;
    fn si_permissions(prompt: bool) -> bool;
    fn si_bell();
    fn si_ready_sound();
    fn si_input_muted(uid: *const u8, size: usize) -> bool;
    fn si_mute(changed: *mut *mut c_void) -> bool;
    fn si_unmute(changed: *mut c_void);
    fn si_area(area: *mut Area) -> bool;
    #[cfg(windows)]
    fn si_scale() -> f64;
    #[cfg(target_os = "macos")]
    fn si_window_pointer(window: usize, x: *mut f64, y: *mut f64) -> bool;
    #[cfg(target_os = "macos")]
    fn si_set_frame(window: usize, frame: Area);
    #[cfg(target_os = "macos")]
    fn si_will_terminate(callback: extern "C" fn());
}

// Called only inside si_capture; neither the Rust pointer nor native slices escape it.
#[no_mangle]
unsafe extern "C" fn si_field(output: *mut c_void, key: i32, text: *const u16, size: usize) {
    if size == 0 {
        return;
    }
    let fields = &mut *output.cast::<Fields>();
    let field = match key {
        0 => &mut fields.app,
        1 => &mut fields.process,
        2 => &mut fields.title,
        3 => &mut fields.selection,
        4 => &mut fields.before,
        5 => &mut fields.after,
        6 => &mut fields.bundle_id,
        7 => &mut fields.window_class,
        8 => &mut fields.automation_id,
        _ => return,
    };
    let mut units = std::slice::from_raw_parts(text, size);
    // A bounded surrounding range can split a surrogate pair at its outer
    // edge. Never coerce two malformed selections into the same replacement.
    if key == 4 && (0xdc00..=0xdfff).contains(&units[0]) {
        units = &units[1..];
    }
    if key == 5 && (0xd800..=0xdbff).contains(&units[size - 1]) {
        units = &units[..size - 1];
    }
    *field = if key == 3 {
        String::from_utf16(units).unwrap_or_default()
    } else {
        String::from_utf16_lossy(units)
    };
}

struct Identity(NonNull<c_void>);
// Immutable AX references, or copied Win32 handles and runtime ID integers. No COM
// apartment, UI object mutation or thread-bound clipboard handle crosses threads.
unsafe impl Send for Identity {}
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

/// The requested text scope also limits rechecks and paste confirmation.
pub fn target(read: TextRead) -> Result<Target, String> {
    let flags = DETAILS | read.flags();
    let Probe {
        identity,
        info,
        fields,
    } = capture(None, flags).ok_or("No foreground application is available.")?;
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
        editable: match info.editable {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        },
        identity: Arc::new(identity),
        original: info,
        read,
    })
}

impl Info {
    fn obstruction(self, selection: Option<&str>) -> Option<&'static str> {
        if self.secure != 0 {
            return Some("Cannot dictate into a protected field.");
        }
        if self.editable != 1 {
            return Some("The focused control is not an editable text field.");
        }
        if (self.start, self.end) == (CONSOLE_NO_CARET, CONSOLE_NO_CARET) {
            return None;
        }
        // None means text reads were disabled. Some("") on a nonempty range
        // means a requested selection could not be read in full.
        if self.start < 0
            || self.end < self.start
            || (self.start != self.end && selection == Some(""))
        {
            return Some("The selection could not be verified.");
        }
        None
    }

    fn unchanged(self, selected: Option<&str>, now: Self, current: &str) -> bool {
        now.obstruction(selected.map(|_| current)).is_none()
            && (self.start, self.end) == (now.start, now.end)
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

struct Clipboard(Option<NonNull<c_void>>);

impl Clipboard {
    fn finish(mut self, restore: bool) -> Result<(), String> {
        let paste = self.0.take().unwrap();
        if unsafe { si_finish(paste.as_ptr(), restore) } {
            Ok(())
        } else {
            Err("Could not restore the previous clipboard.".into())
        }
    }
}

impl Drop for Clipboard {
    fn drop(&mut self) {
        if let Some(paste) = self.0 {
            unsafe {
                si_finish(paste.as_ptr(), true);
            }
        }
    }
}

// A second hotkey must not snapshot our own temporary clipboard as the user's.
static CLIPBOARD: Mutex<()> = Mutex::new(());
const DELIVERY_WINDOW: Duration = Duration::from_millis(500);

// Native code borrows the address of a Rust closure reference synchronously.
// Check *after* native preflight, immediately before the operation it authorizes.
#[no_mangle]
unsafe extern "C" fn si_authorize(gate: *const c_void) -> bool {
    let authorize = &*gate.cast::<&dyn Fn() -> bool>();
    authorize()
}

fn submit_paste(
    mut recheck: impl FnMut() -> Option<Info>,
    begin: impl Fn() -> bool,
    claim: impl Fn() -> bool,
    publish: impl FnOnce(&dyn Fn() -> bool) -> bool,
    dispatch: impl FnOnce(&dyn Fn() -> bool) -> bool,
) -> Result<Info, &'static str> {
    const CHANGED: &str = "The focused field or its selection changed.";
    recheck().ok_or(CHANGED)?;
    if !publish(&begin) {
        return Err("Clipboard publication was blocked.");
    }
    // Clipboard providers can stall or move the caret. Compare the original
    // element, range and (if requested) selected text again before claiming.
    let before = recheck().ok_or(CHANGED)?;
    if !dispatch(&claim) {
        return Err("The paste command was blocked.");
    }
    Ok(before)
}

/// The two synchronous decisions must not panic or perform I/O. Publication
/// does not reserve dispatch: either step can lose to cancellation or timeout.
pub fn insert(
    target: &Target,
    text: &str,
    protect_clipboard: bool,
    begin: impl Fn() -> bool,
    claim: impl Fn() -> bool,
) -> Result<Insertion, String> {
    use Insertion::*;
    if text.is_empty() || text.contains('\0') {
        return Ok(Blocked("There is no valid text to insert.".into()));
    }
    let selected = (target.read != TextRead::None).then_some(target.selection.as_str());
    if let Some(reason) = target.original.obstruction(selected) {
        return Ok(Blocked(reason.into()));
    }
    let _exclusive = CLIPBOARD
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    if recheck(target).is_none() {
        return Ok(Blocked("The focused field or its selection changed.".into()));
    }
    let paste =
        NonNull::new(unsafe { si_prepare(target.identity.0.as_ptr(), text.as_ptr(), text.len()) })
            .ok_or("Could not prepare a safe clipboard paste.")?;
    let clipboard = Clipboard(Some(paste));
    let outcome = deliver(target, text, paste, begin, claim);
    complete(outcome, protect_clipboard, |restore| clipboard.finish(restore))
}

fn deliver(
    target: &Target,
    text: &str,
    paste: NonNull<c_void>,
    begin: impl Fn() -> bool,
    claim: impl Fn() -> bool,
) -> Insertion {
    use Insertion::*;
    // Materializing promised clipboard formats may have taken time. Check the
    // actual element and selection again, not just the executable or window title.
    let before = match submit_paste(
        || recheck(target),
        begin,
        claim,
        |gate| unsafe { si_publish(paste.as_ptr(), ptr::from_ref(&gate).cast()) },
        |gate| unsafe { si_dispatch(paste.as_ptr(), ptr::from_ref(&gate).cast()) },
    ) {
        Ok(before) => before,
        Err(reason) => return Blocked(reason.into()),
    };

    let deadline = Instant::now() + DELIVERY_WINDOW;
    let units = insertion_units(text, before);
    let flags = target.read.flags() & LEFT;
    let mut outcome = Unconfirmed;
    // A delivered key event is not evidence of a paste. Give asynchronous editors
    // time to consume it, even if the accessibility provider has no caret API.
    for delay in [25, 50, 100, 150] {
        if before.start < 0 || Instant::now() >= deadline {
            break;
        }
        thread::sleep(Duration::from_millis(delay));
        let Some(after) = capture(Some(&target.identity), flags) else {
            break;
        };
        if before.confirms(after.info, units) && matching_tail(text, &after.fields.before) {
            outcome = Confirmed;
            break;
        }
    }
    if outcome == Unconfirmed {
        thread::sleep(deadline.saturating_duration_since(Instant::now()));
    }
    outcome
}

fn complete(
    outcome: Insertion,
    protect: bool,
    finish: impl FnOnce(bool) -> Result<(), String>,
) -> Result<Insertion, String> {
    // Protection governs retention after a real command, not rollback. An
    // unconfirmed command may still be delivered and must not be retried.
    let restore = protect || matches!(outcome, Insertion::Blocked(_));
    if let Err(error) = finish(restore) {
        if outcome != Insertion::Confirmed {
            return Err(error);
        }
        // The caller must not suggest retrying text that is already in the editor.
        use std::io::Write;
        let _ = writeln!(std::io::stderr().lock(), "SayIt: {error}");
    }
    Ok(outcome)
}

fn insertion_units(text: &str, _before: Info) -> i64 {
    let units = text.encode_utf16().count() as i64;
    #[cfg(windows)]
    if _before.length >= 0 {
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
        emit(6, "org.example.browser");
        emit(7, "Chrome_WidgetWin_1");
        emit(8, "SearchBox");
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
        emit(4, &[0xdc00, 0x4e2d]);
        emit(5, &[0x6587, 0xd800]);
        emit(3, &[0x4e2d, 0xd800]);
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
        assert!(!range(-1, -1, 10).unchanged(None, range(-1, -1, 10), ""));
    }

    #[test]
    fn unprotected_clipboard_keeps_only_dispatched_text() {
        for (protect, outcome, expected) in [
            (false, Insertion::Blocked("focus changed".into()), "original"),
            (false, Insertion::Unconfirmed, "dictation"),
            (false, Insertion::Confirmed, "dictation"),
            (true, Insertion::Confirmed, "original"),
        ] {
            let mut board = "original";
            let saved = std::mem::replace(&mut board, "dictation");
            complete(outcome, protect, |restore| {
                if restore {
                    board = saved;
                }
                Ok(())
            })
            .unwrap();
            assert_eq!(board, expected);
        }
    }

    #[test]
    fn expiration_during_clipboard_publication_prevents_dispatch() {
        let active = std::cell::Cell::new(true);
        let mut sent = false;
        let result = submit_paste(
            || Some(range(2, 2, 10)),
            || true,
            || active.get(),
            |begin| {
                assert!(begin());
                active.set(false);
                true
            },
            |claim| {
                sent = claim();
                sent
            },
        );
        assert!(!sent);
        assert!(result.is_err());
    }

    #[test]
    fn movement_or_selected_text_change_during_publication_blocks_paste() {
        let original = range(2, 5, 10);
        for (after, text) in [(range(4, 7, 10), "cat"), (original, "dog")] {
            let published = std::cell::Cell::new(false);
            let mut sent = false;
            let result = submit_paste(
                || {
                    let (now, selected) = if published.get() {
                        (after, text)
                    } else {
                        (original, "cat")
                    };
                    original
                        .unchanged(Some("cat"), now, selected)
                        .then_some(now)
                },
                || true,
                || true,
                |begin| {
                    published.set(begin());
                    published.get()
                },
                |claim| {
                    sent = claim();
                    sent
                },
            );
            assert!(published.get());
            assert!(!sent);
            assert!(result.is_err());
        }
    }

    #[test]
    fn revoked_turn_cannot_publish_even_after_preparation() {
        let mut published = false;
        let result = submit_paste(
            || Some(range(2, 2, 10)),
            || false,
            || panic!("revoked turn claimed dispatch"),
            |begin| {
                published = begin();
                published
            },
            |_| panic!("revoked turn dispatched"),
        );
        assert!(result.is_err());
        assert!(!published);
    }

    #[test]
    fn a_copy_between_preparation_and_the_permit_wins() {
        let generation = std::cell::Cell::new(1);
        let result = submit_paste(
            || {
                generation.set(2);
                Some(range(2, 2, 10))
            },
            || true,
            || true,
            |begin| generation.get() == 1 && begin(),
            |_| panic!("newer clipboard would have been pasted"),
        );
        assert!(result.is_err());
    }

    #[test]
    fn console_without_caret_can_receive_a_command_but_cannot_confirm_it() {
        let console = range(CONSOLE_NO_CARET, CONSOLE_NO_CARET, -1);
        assert!(console.unchanged(None, console, ""));
        assert!(!console.unchanged(None, range(-1, -1, -1), ""));
        assert!(!console.unchanged(None, range(0, 0, -1), ""));
        assert!(!console.confirms(range(1, 1, -1), 4));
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
    fn restore_failure_does_not_turn_a_confirmed_paste_into_recovery() {
        assert_eq!(
            complete(Insertion::Confirmed, true, |_| Err("Clipboard busy".into())),
            Ok(Insertion::Confirmed)
        );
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
