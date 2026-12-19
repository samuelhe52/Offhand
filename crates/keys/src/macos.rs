use crate::{binding::Key, CopyKey, Shared};
use std::{ffi::c_void, ptr, sync::mpsc::SyncSender, time::SystemTime};

type Ref = *mut c_void;
type Callback = unsafe extern "C" fn(Ref, u32, Ref, Ref) -> Ref;

#[link(name = "ApplicationServices", kind = "framework")]
extern "C" {
    fn AXIsProcessTrusted() -> bool;
    fn CGEventTapCreate(
        location: u32,
        placement: u32,
        options: u32,
        mask: u64,
        callback: Callback,
        context: Ref,
    ) -> Ref;
    fn CGEventTapEnable(tap: Ref, enable: bool);
    fn CGEventTapIsEnabled(tap: Ref) -> bool;
    fn CGEventGetIntegerValueField(event: Ref, field: u32) -> i64;
    fn CGEventGetFlags(event: Ref) -> u64;
    fn CGEventSourceFlagsState(source: i32) -> u64;
    fn CGEventSourceKeyState(source: i32, code: u16) -> bool;
    fn CGEventSourceButtonState(source: i32, button: u32) -> bool;
}

#[link(name = "CoreFoundation", kind = "framework")]
extern "C" {
    static kCFRunLoopDefaultMode: Ref;
    fn CFRunLoopGetCurrent() -> Ref;
    fn CFRunLoopAddSource(run_loop: Ref, source: Ref, mode: Ref);
    fn CFRunLoopRemoveSource(run_loop: Ref, source: Ref, mode: Ref);
    fn CFRunLoopRunInMode(mode: Ref, seconds: f64, return_after_source: u8) -> i32;
    fn CFMachPortCreateRunLoopSource(allocator: Ref, port: Ref, order: isize) -> Ref;
    fn CFMachPortInvalidate(port: Ref);
    fn CFRelease(object: Ref);
}

const LEFT_DOWN: u32 = 1;
const RIGHT_DOWN: u32 = 3;
const KEY_DOWN: u32 = 10;
const KEY_UP: u32 = 11;
const FLAGS_CHANGED: u32 = 12;
const OTHER_DOWN: u32 = 25;
const OTHER_UP: u32 = 26;
const MASK: u64 = (1 << KEY_DOWN)
    | (1 << KEY_UP)
    | (1 << FLAGS_CHANGED)
    | (1 << OTHER_DOWN)
    | (1 << OTHER_UP)
    | (1 << LEFT_DOWN)
    | (1 << RIGHT_DOWN);
const FIELD_MOUSE_BUTTON: u32 = 3;
const FIELD_AUTOREPEAT: u32 = 8;
const FIELD_KEYCODE: u32 = 9;
const FIELD_TARGET_PID: u32 = 40;
const FIELD_SOURCE_PID: u32 = 41;
const ESCAPE: u8 = 53;
const COPY_KEY: Key = Key::Keyboard(8);

#[path = "macos_focus.rs"]
mod focus;
pub(super) use focus::{copy_target, CopyTarget};

// Carbon key positions, NX device-dependent flags, and device-independent
// family flags. The latter alone can't distinguish releasing just one side.
const MODIFIERS: [(u8, u64, u64); 9] = [
    (59, 0x0001, 1 << 18),
    (62, 0x2000, 1 << 18),
    (55, 0x0008, 1 << 20),
    (54, 0x0010, 1 << 20),
    (58, 0x0020, 1 << 19),
    (61, 0x0040, 1 << 19),
    (56, 0x0002, 1 << 17),
    (60, 0x0004, 1 << 17),
    (63, 1 << 23, 1 << 23),
];

fn flag_set(index: usize, flags: u64) -> bool {
    let (_, side, family) = MODIFIERS[index];
    flags & side != 0
        || (family != side && flags & family != 0 && flags & MODIFIERS[index ^ 1].1 == 0)
}

#[test]
fn releasing_one_command_side_preserves_the_other() {
    let command = 1 << 20;
    assert!(flag_set(2, command | 8 | 16));
    assert!(flag_set(3, command | 8 | 16));
    assert!(!flag_set(2, command | 16));
    assert!(flag_set(3, command | 16));
    assert!(!flag_set(8, 0));
    assert!(flag_set(8, 1 << 23));
}

fn still_down(key: Key) -> bool {
    // HID tracks physical buttons even if swallowed. Session state also sees
    // keyboard remappers, assistive devices and remote-control software.
    [1, 0].into_iter().any(|source| unsafe {
        match key {
            Key::Modifier(bit) => flag_set(
                bit.trailing_zeros() as usize,
                CGEventSourceFlagsState(source),
            ),
            Key::Keyboard(code) => CGEventSourceKeyState(source, code.into()),
            Key::Escape => CGEventSourceKeyState(source, ESCAPE.into()),
            Key::Mouse(button) => CGEventSourceButtonState(source, button.into()),
        }
    })
}

unsafe extern "C" fn callback(_: Ref, kind: u32, event: Ref, context: Ref) -> Ref {
    // The port and its source live only on the worker thread; run() invalidates
    // both before the worker releases this shared reference.
    let shared = &*context.cast::<Shared>();
    if matches!(kind, 0xffff_fffe | 0xffff_ffff) {
        shared.lock().interrupt(); // run() re-enables a disabled tap
        return event;
    }
    if event.is_null() {
        return event;
    }
    let source_pid = CGEventGetIntegerValueField(event, FIELD_SOURCE_PID);
    if source_pid == i64::from(std::process::id()) {
        return event; // never react to our own paste
    }
    let mut state = shared.lock();
    let consume = match kind {
        FLAGS_CHANGED => {
            let code = CGEventGetIntegerValueField(event, FIELD_KEYCODE);
            if let Some(i) = MODIFIERS.iter().position(|&(c, _, _)| i64::from(c) == code) {
                state.input(
                    Key::Modifier(1 << i),
                    flag_set(i, CGEventGetFlags(event)),
                    false,
                );
            } else {
                state.other_down();
            }
            false // swallowing flagsChanged does not remove flags on later keys
        }
        KEY_DOWN | KEY_UP => {
            let code = CGEventGetIntegerValueField(event, FIELD_KEYCODE);
            let Ok(code) = u8::try_from(code) else {
                return event;
            };
            let key = if code == ESCAPE {
                Key::Escape
            } else {
                Key::Keyboard(code)
            };
            // Hardware events have no posting process. An automation tool's
            // Cmd+C must neither claim the card nor release a physical C.
            if key == COPY_KEY
                && source_pid != 0
                && (state.copy.is_some() || state.down.iter().any(|p| p.key == key && p.consumed))
            {
                return event;
            }
            if kind == KEY_DOWN {
                // A modifier may already have been held when the tap started.
                // Fn is intentionally excluded: arrows and F-keys synthesize it.
                let flags = CGEventGetFlags(event);
                for (i, &(_, mask, _)) in MODIFIERS[..8].iter().enumerate() {
                    if flags & mask != 0 {
                        state.observe_modifier(1 << i);
                    }
                }
            }
            let copy = CopyKey::classify(
                kind == KEY_DOWN && key == COPY_KEY,
                state.copy_id(),
                || {
                    if state.copy.as_ref().is_some_and(CopyTarget::valid) {
                        CGEventGetIntegerValueField(event, FIELD_TARGET_PID) as usize
                    } else {
                        0
                    }
                },
            );
            state.key_input(
                key,
                kind == KEY_DOWN,
                CGEventGetIntegerValueField(event, FIELD_AUTOREPEAT) != 0,
                copy,
            )
        }
        OTHER_DOWN | OTHER_UP => {
            let button = CGEventGetIntegerValueField(event, FIELD_MOUSE_BUTTON);
            if (2..=4).contains(&button) {
                state.input(Key::Mouse(button as u8), kind == OTHER_DOWN, false)
            } else {
                if kind == OTHER_DOWN {
                    state.other_down();
                }
                false
            }
        }
        LEFT_DOWN | RIGHT_DOWN => {
            state.other_down();
            false
        }
        _ => false,
    };
    if consume {
        ptr::null_mut()
    } else {
        event
    }
}

pub(super) fn run(shared: &Shared, ready: SyncSender<Result<(), String>>) {
    const PERMISSION: &str = "Global shortcuts need Accessibility access. Open System Settings → Privacy & Security → Accessibility, enable SayIt, then retry.";
    unsafe {
        // AXIsProcessTrusted does not prompt. Never create an active tap before
        // consent: a failed creation can otherwise produce a system prompt.
        if !AXIsProcessTrusted() {
            let _ = ready.send(Err(PERMISSION.into()));
            return;
        }
        let tap = CGEventTapCreate(
            2, // annotated session: WindowServer has assigned the target PID
            0,
            0,
            MASK,
            callback,
            ptr::from_ref(shared).cast_mut().cast(),
        );
        if tap.is_null() {
            let _ = ready.send(Err(format!(
                "{PERMISSION} If already enabled, restart SayIt and check Input Monitoring."
            )));
            return;
        }
        let source = CFMachPortCreateRunLoopSource(ptr::null_mut(), tap, 0);
        if source.is_null() {
            let _ = ready.send(Err(
                "macOS couldn't attach the shortcut listener. Restart SayIt and retry.".into(),
            ));
        } else {
            let run_loop = CFRunLoopGetCurrent();
            CFRunLoopAddSource(run_loop, source, kCFRunLoopDefaultMode);
            CGEventTapEnable(tap, true);
            let mut last = SystemTime::now();
            if ready.send(Ok(())).is_ok() {
                while shared.tick(&mut last, still_down) {
                    if !CGEventTapIsEnabled(tap) {
                        CGEventTapEnable(tap, true);
                    }
                    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.15, 0);
                }
            }
            CGEventTapEnable(tap, false);
            CFRunLoopRemoveSource(run_loop, source, kCFRunLoopDefaultMode);
            CFRelease(source);
        }
        CFMachPortInvalidate(tap);
        CFRelease(tap);
    }
}
