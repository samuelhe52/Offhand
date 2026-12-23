use std::{
    ffi::c_void,
    ptr::{self, NonNull},
    sync::Mutex,
    thread,
    time::{Duration, Instant},
};

pub enum Destination<'a> {
    CopyOnly,
    #[cfg(target_os = "macos")]
    Cursor(&'a str),
    #[cfg(windows)]
    Editor(&'a super::Target),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Insertion {
    Confirmed,
    // An early clipboard read or lossy remote typing: no notice, no restore.
    // On Windows, a paste into an editor that cannot show the result.
    Quiet,
    Unconfirmed,
    Blocked,
    CopyFailed,
}

pub trait DeliveryPermit: Sync {
    fn begin(&self) -> bool;
    fn claim(&self) -> bool;
    fn active(&self) -> bool;
}

extern "C" {
    fn si_publish(text: *const u8, size: usize, protect: bool, gate: *const c_void) -> *mut c_void;
    fn si_finish(paste: *mut c_void, restore: bool) -> bool;
    #[cfg(windows)]
    fn si_dispatch(paste: *const c_void, identity: *const c_void, gate: *const c_void) -> i32;
}

// Native code borrows the closure synchronously, sometimes on the main queue.
// Authorize immediately before the operation, after any blocking preflight.
type Gate<'a> = dyn Fn() -> bool + Sync + 'a;

#[no_mangle]
unsafe extern "C" fn si_authorize(gate: *const c_void) -> bool {
    let authorize = &*gate.cast::<&Gate>();
    authorize()
}

struct Clipboard {
    raw: NonNull<c_void>,
    restore: bool,
}

impl Drop for Clipboard {
    fn drop(&mut self) {
        if !unsafe { si_finish(self.raw.as_ptr(), self.restore) } {
            // A failed restoration must not suggest repeating a delivered paste.
            use std::io::Write;
            let _ = writeln!(
                std::io::stderr().lock(),
                "Offhand: clipboard finalization failed"
            );
        }
    }
}

pub struct Delivery {
    pub outcome: Insertion,
    #[cfg(target_os = "macos")]
    late: Option<Clipboard>,
}

impl Delivery {
    /// After feedback, a late read can dismiss this turn's card. It must not
    /// hold up the next dictation, restore the clipboard or send another key.
    pub fn read_late(self) -> bool {
        #[cfg(target_os = "macos")]
        if let Some(paste) = self.late {
            return mac::late_read(&paste);
        }
        false
    }
}

// Do not replace our own text while the previous command is in flight.
static CLIPBOARD: Mutex<()> = Mutex::new(());

pub fn insert(
    destination: Destination<'_>,
    text: &str,
    protect: bool,
    permit: &impl DeliveryPermit,
) -> Delivery {
    let mut result = Delivery {
        outcome: Insertion::CopyFailed,
        #[cfg(target_os = "macos")]
        late: None,
    };
    if text.is_empty() || text.contains('\0') {
        return result;
    }
    let _exclusive = CLIPBOARD.lock().unwrap_or_else(|err| err.into_inner());
    let protect = protect && !matches!(destination, Destination::CopyOnly);
    let begin: &Gate = &|| permit.begin();
    let raw = unsafe {
        si_publish(
            text.as_ptr(),
            text.len(),
            protect,
            ptr::from_ref(&begin).cast(),
        )
    };
    let Some(raw) = NonNull::new(raw) else {
        return result;
    };
    let mut paste = Clipboard {
        raw,
        restore: false,
    };
    result.outcome = match destination {
        Destination::CopyOnly => Insertion::Blocked,
        #[cfg(target_os = "macos")]
        Destination::Cursor(method) => mac::send(&paste, method, text, permit),
        #[cfg(windows)]
        Destination::Editor(target) => send_windows(&paste, target, text, permit),
    };
    // Windows reports no clipboard reads. As in v0.2.7, half a second is enough.
    paste.restore = protect
        && permit.active()
        && (result.outcome == Insertion::Confirmed
            || cfg!(windows) && result.outcome == Insertion::Quiet);
    #[cfg(target_os = "macos")]
    if result.outcome == Insertion::Unconfirmed {
        result.late = Some(paste);
    }
    result
}

#[cfg(target_os = "macos")]
mod mac {
    use super::*;
    use Insertion::*;

    extern "C" {
        fn si_start_command(paste: *const c_void) -> bool;
        fn si_read_status(paste: *const c_void) -> i32;
        fn si_responsive(paste: *const c_void) -> bool;
        fn si_send(
            method: i32,
            text: *const u8,
            size: usize,
            gate: *const c_void,
            active: *const c_void,
        ) -> i32;
    }

    // Only a synchronous gate can borrow the handle on the main queue. The
    // provider synchronizes read status and the worker retains the lease.
    unsafe impl Sync for Clipboard {}

    impl Clipboard {
        fn start_command(&self) -> bool {
            unsafe { si_start_command(self.raw.as_ptr()) }
        }
        fn status(&self) -> i32 {
            unsafe { si_read_status(self.raw.as_ptr()) }
        }
    }

    // As in native/platform.h.
    const PASTE: i32 = 0;
    const APPLE_SCRIPT: i32 = 1;
    const TYPE_TEXT: i32 = 2;
    const TYPE_KEYS: i32 = 3;

    pub(super) fn send(
        paste: &Clipboard,
        method: &str,
        text: &str,
        permit: &impl DeliveryPermit,
    ) -> Insertion {
        if !super::super::permissions(false) {
            return Blocked;
        }
        let method = match method {
            "standard" => PASTE,
            "appleScript" => APPLE_SCRIPT,
            "directTyping" => TYPE_TEXT,
            "remoteTyping" => TYPE_KEYS,
            _ => return Blocked,
        };
        let uses_clipboard = matches!(method, PASTE | APPLE_SCRIPT);
        if method != TYPE_TEXT {
            thread::sleep(Duration::from_millis(50));
        }
        let gate: &Gate = &|| (!uses_clipboard || paste.start_command()) && permit.claim();
        let active: &Gate = &|| permit.active();
        let sent = unsafe {
            si_send(
                method,
                text.as_ptr(),
                text.len(),
                ptr::from_ref(&gate).cast(),
                ptr::from_ref(&active).cast(),
            )
        };
        match sent {
            1 if uses_clipboard => wait_for_read(paste, permit),
            1 => Confirmed,
            2 => Quiet,
            _ => Blocked,
        }
    }

    const POLL: Duration = Duration::from_millis(20);
    const LIMIT: Duration = Duration::from_secs(3);

    fn verdict(status: i32, elapsed: Duration, answering: Duration) -> Option<Insertion> {
        match status {
            1 => Some(Confirmed),
            -1 => Some(Quiet),
            _ if elapsed >= LIMIT
                || (elapsed >= Duration::from_secs(1)
                    && answering >= Duration::from_millis(500)) =>
            {
                Some(Unconfirmed)
            }
            _ => None,
        }
    }

    fn wait_for_read(paste: &Clipboard, permit: &impl DeliveryPermit) -> Insertion {
        let start = Instant::now();
        let mut next_probe = start;
        let mut since = None;
        loop {
            if !permit.active() {
                return Quiet;
            }
            let now = Instant::now();
            let elapsed = now.duration_since(start);
            let answering = since.map_or(Duration::ZERO, |t| now.duration_since(t));
            if let Some(outcome) = verdict(paste.status(), elapsed, answering) {
                // An early read can also mean the pasteboard manager cached the
                // value. Allow the receiving app time to fetch it in either case.
                if outcome != Unconfirmed {
                    thread::sleep(Duration::from_millis(250).saturating_sub(elapsed));
                }
                return outcome;
            }
            if now >= next_probe {
                if unsafe { si_responsive(paste.raw.as_ptr()) } {
                    since.get_or_insert(now);
                } else {
                    since = None;
                }
                next_probe = now + Duration::from_millis(100);
            }
            thread::sleep(POLL);
        }
    }

    pub(super) fn late_read(paste: &Clipboard) -> bool {
        let until = Instant::now() + LIMIT;
        loop {
            match paste.status() {
                1 => return true,
                0 if Instant::now() < until => thread::sleep(POLL),
                _ => return false,
            }
        }
    }

    #[test]
    fn early_reads_are_quiet_and_unresponsive_apps_get_more_time() {
        let ms = Duration::from_millis;
        assert_eq!(verdict(-1, ms(0), ms(0)), Some(Quiet));
        assert_eq!(verdict(0, ms(999), ms(900)), None);
        assert_eq!(verdict(0, ms(1000), ms(500)), Some(Unconfirmed));
        assert_eq!(verdict(0, ms(2000), ms(499)), None);
        assert_eq!(verdict(0, ms(3000), ms(0)), Some(Unconfirmed));
        assert_eq!(verdict(1, ms(3000), ms(0)), Some(Confirmed));
    }
}

/// The outcome of si_dispatch, unless the control can still show it.
#[cfg(any(windows, test))]
fn settled(sent: i32) -> Option<Insertion> {
    match sent {
        1 => None,
        // A stalled app may paste once it recovers, so it needs this clipboard.
        2 => Some(Insertion::Unconfirmed),
        _ => Some(Insertion::Blocked),
    }
}

#[test]
fn a_paste_into_a_stalled_windows_app_is_unconfirmed_not_quiet() {
    assert_eq!(settled(0), Some(Insertion::Blocked));
    assert_eq!(settled(1), None);
    assert_eq!(settled(2), Some(Insertion::Unconfirmed));
}

#[cfg(windows)]
fn send_windows(
    paste: &Clipboard,
    target: &super::Target,
    text: &str,
    permit: &impl DeliveryPermit,
) -> Insertion {
    use super::{capture, insertion_units, matching_tail, recheck, TextRead, LEFT};
    use Insertion::*;
    let selected = (target.read != TextRead::None).then_some(target.selection.as_str());
    if target.original.obstruction(selected).is_some() {
        return Blocked;
    }
    let Some(before) = recheck(target) else {
        return Blocked;
    };
    let gate: &Gate = &|| permit.claim();
    let sent = unsafe {
        si_dispatch(
            paste.raw.as_ptr(),
            target.identity.0.as_ptr(),
            ptr::from_ref(&gate).cast(),
        )
    };
    if let Some(outcome) = settled(sent) {
        return outcome;
    }
    let deadline = Instant::now() + Duration::from_millis(500);
    let units = insertion_units(text, before);
    let mut untouched = false;
    for delay in [25, 50, 100, 150] {
        if before.start < 0 || Instant::now() >= deadline {
            break;
        }
        thread::sleep(Duration::from_millis(delay));
        let Some(after) = capture(Some(&target.identity), target.read.flags() & LEFT) else {
            untouched = false;
            break;
        };
        if before.confirms(after.info, units) && matching_tail(text, &after.fields.before) {
            return Confirmed;
        }
        untouched = after.info == before;
    }
    thread::sleep(deadline.saturating_duration_since(Instant::now()));
    // Editors indent, autocorrect and count characters their own way. Only a
    // control that still looks exactly as it did suggests a dropped paste.
    if untouched {
        Unconfirmed
    } else {
        Quiet
    }
}
