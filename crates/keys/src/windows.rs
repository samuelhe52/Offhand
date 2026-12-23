use crate::{binding::Key, hook_lost, Shared, WindowsKey};
use std::{
    cell::{Cell, RefCell},
    io, mem, ptr,
    sync::{
        atomic::{AtomicU8, Ordering},
        mpsc::{self, SyncSender},
        Arc,
    },
    thread,
    time::{Duration, Instant, SystemTime},
};
use windows_sys::Win32::{
    System::{LibraryLoader::GetModuleHandleW, SystemInformation::GetTickCount},
    UI::{Input::KeyboardAndMouse::*, WindowsAndMessaging::*},
};

// Low-level hook callbacks run on the installing thread. There is no process-wide
// hook target that could outlive (or be overwritten by) a second Listener.
thread_local! {
    static LISTENER: RefCell<Option<Arc<Shared>>> = const { RefCell::new(None) };
    static LAST_KEY: Cell<u32> = const { Cell::new(0) };
}

/// Hooks run newest first, and the release hook must stay behind the primary
/// one. So the release thread reinstalls first, then the primary thread. The
/// release hook ignores its input while it is temporarily in front.
#[derive(Default)]
pub(super) struct Refresh(AtomicU8);
const SETTLED: u8 = 0;
const RELEASES: u8 = 1;
const PRIMARY: u8 = 2;

impl Refresh {
    fn is(&self, stage: u8) -> bool {
        self.0.load(Ordering::Acquire) == stage
    }
    fn set(&self, stage: u8) {
        self.0.store(stage, Ordering::Release);
    }
}

const MODIFIERS: [u8; 8] = [0xa2, 0xa3, 0x5b, 0x5c, 0xa4, 0xa5, 0xa0, 0xa1];

fn still_down(key: Key) -> bool {
    // Windows updates its async state *after* the hook. It cannot report a
    // suppressed button (including bare Alt), so only probe passed modifiers.
    if let Key::Modifier(bit) = key {
        let vk = MODIFIERS[bit.trailing_zeros() as usize];
        return unsafe { GetAsyncKeyState(vk.into()) < 0 };
    }
    true
}

fn position(vk: u8, scan: u32, extended: bool) -> Key {
    if let Some(i) = MODIFIERS.iter().position(|&v| v == vk) {
        return Key::Modifier(1 << i);
    }
    if vk == 0x1b {
        return Key::Escape;
    }
    // Preserve DOM key positions even if the active keyboard layout swaps Y/Z,
    // numbers or punctuation. No input-language translation or text APIs.
    let code = if extended {
        vk
    } else {
        match scan {
            0x02..=0x0b => b"1234567890"[(scan - 2) as usize],
            0x0c => 0xbd,
            0x0d => 0xbb,
            0x10..=0x19 => b"QWERTYUIOP"[(scan - 0x10) as usize],
            0x1a => 0xdb,
            0x1b => 0xdd,
            0x1e..=0x26 => b"ASDFGHJKL"[(scan - 0x1e) as usize],
            0x27 => 0xba,
            0x28 => 0xde,
            0x29 => 0xc0,
            0x2b => 0xdc,
            0x2c..=0x32 => b"ZXCVBNM"[(scan - 0x2c) as usize],
            0x33 => 0xbc,
            0x34 => 0xbe,
            0x35 => 0xbf,
            _ => vk,
        }
    };
    Key::Keyboard(code)
}

#[test]
fn distinguishes_letters_from_extended_and_modifier_keys() {
    assert_eq!(position(b'Z', 0x15, false), Key::Keyboard(b'Y'));
    assert_eq!(position(0x2e, 0x53, true), Key::Keyboard(0x2e));
    assert_eq!(position(0xa3, 0x1d, true), Key::Modifier(2));
}

// An unassigned key that no program acts on.
const MASK: u16 = 0xe8;

fn mask_menu() {
    let key = |flags| INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT {
                wVk: MASK,
                wScan: 0,
                dwFlags: flags,
                time: 0,
                dwExtraInfo: 0,
            },
        },
    };
    let keys = [key(0), key(KEYEVENTF_KEYUP)];
    unsafe { SendInput(2, keys.as_ptr(), mem::size_of::<INPUT>() as i32) };
}

pub(super) type CopyTarget = usize;

pub(super) fn copy_target() -> Option<CopyTarget> {
    let window = unsafe { GetForegroundWindow() };
    (!window.is_null()).then_some(window as usize)
}

unsafe extern "system" fn keyboard<const RECOVERY: bool>(
    code: i32,
    message: usize,
    data: isize,
) -> isize {
    let down = matches!(message as u32, WM_KEYDOWN | WM_SYSKEYDOWN);
    if !RECOVERY {
        LAST_KEY.set(GetTickCount());
    }
    if code == 0 && (!RECOVERY || !down) {
        let event = &*(data as *const KBDLLHOOKSTRUCT);
        let vk = event.vkCode as u8;
        let key = if WindowsKey::dedicated(vk) {
            Key::Keyboard(vk)
        } else {
            position(vk, event.scanCode, event.flags & LLKHF_EXTENDED != 0)
        };
        let input = WindowsKey {
            key,
            vk,
            scan: event.scanCode,
            injected: event.flags & (LLKHF_INJECTED | LLKHF_LOWER_IL_INJECTED) != 0,
            down,
            time: event.time,
        };
        let (consumed, mask) = LISTENER.with_borrow(|s| {
            let Some(s) = s.as_ref().filter(|s| !RECOVERY || s.refresh.is(SETTLED)) else {
                return (false, false);
            };
            let mut state = s.lock();
            let consumed = state.windows_key(input, RECOVERY, || GetForegroundWindow() as usize);
            (consumed, mem::take(&mut state.mask))
        });
        // The keys come back through this hook, so the state must be unlocked.
        if mask {
            mask_menu();
        }
        if consumed {
            return 1;
        }
    }
    CallNextHookEx(ptr::null_mut(), code, message, data)
}

unsafe extern "system" fn mouse<const RECOVERY: bool>(
    code: i32,
    message: usize,
    data: isize,
) -> isize {
    let msg = message as u32;
    if code == 0
        && (!RECOVERY || matches!(msg, WM_XBUTTONUP | WM_MBUTTONUP))
        && matches!(
            msg,
            WM_XBUTTONDOWN
                | WM_XBUTTONUP
                | WM_MBUTTONDOWN
                | WM_MBUTTONUP
                | WM_LBUTTONDOWN
                | WM_RBUTTONDOWN
        )
    {
        let event = &*(data as *const MSLLHOOKSTRUCT);
        if event.flags & LLMHF_INJECTED == 0 {
            let button = match msg {
                WM_XBUTTONDOWN | WM_XBUTTONUP => match event.mouseData >> 16 {
                    1 => Some(3),
                    2 => Some(4),
                    _ => None,
                },
                WM_MBUTTONDOWN | WM_MBUTTONUP => Some(2),
                _ => None,
            };
            if let Some(button) = button {
                let down = matches!(msg, WM_XBUTTONDOWN | WM_MBUTTONDOWN);
                let key = Key::Mouse(button);
                if LISTENER.with_borrow(|s| {
                    s.as_ref().is_some_and(|s| {
                        if RECOVERY {
                            s.refresh.is(SETTLED) && s.lock().recover_release(key)
                        } else {
                            s.lock().windows_button(key, down)
                        }
                    })
                }) {
                    return 1;
                }
            } else if !RECOVERY {
                LISTENER.with_borrow(|s| {
                    if let Some(s) = s {
                        s.lock().other_down();
                    }
                });
            }
        }
    }
    CallNextHookEx(ptr::null_mut(), code, message, data)
}

fn failure() -> String {
    format!("Windows couldn't install global shortcuts ({}). Check app restrictions, then restart Offhand in your interactive desktop session.", io::Error::last_os_error())
}

pub(super) fn run(shared: &Arc<Shared>, ready: SyncSender<Result<(), String>>) {
    // Hooks run newest first. Install a release-only hook on its own pump
    // *before* the primary hook. Normally a consumed up never reaches it,
    // and a passed up has already been removed. If Windows skips the primary
    // hook, the downstream hook can still finish the tracked press before
    // the next down. Raw Input registration would displace Tao's listener.
    thread::scope(|scope| {
        let (tx, rx) = mpsc::sync_channel(1);
        let worker = thread::Builder::new()
            .name("offhand-releases".into())
            .spawn_scoped(scope, move || {
                pump::<true>(shared, tx);
                shared.stopping.store(true, Ordering::Release);
            });
        if let Err(error) = worker {
            let _ = ready.send(Err(format!(
                "Can't start shortcut release tracking: {error}"
            )));
            return;
        }
        match rx.recv() {
            Ok(Ok(())) => pump::<false>(shared, ready),
            Ok(Err(error)) => {
                let _ = ready.send(Err(error));
            }
            Err(_) => {
                let _ = ready.send(Err(
                    "Shortcut release tracking stopped during startup.".into()
                ));
            }
        }
        shared.stopping.store(true, Ordering::Release);
    });
}

struct Hooks([HHOOK; 2]);

impl Hooks {
    fn install<const RECOVERY: bool>() -> Option<Self> {
        unsafe {
            let module = GetModuleHandleW(ptr::null());
            let keyboard = SetWindowsHookExW(WH_KEYBOARD_LL, Some(keyboard::<RECOVERY>), module, 0);
            if keyboard.is_null() {
                return None;
            }
            let mouse = SetWindowsHookExW(WH_MOUSE_LL, Some(mouse::<RECOVERY>), module, 0);
            if mouse.is_null() {
                UnhookWindowsHookEx(keyboard);
                return None;
            }
            Some(Self([keyboard, mouse]))
        }
    }
}

impl Drop for Hooks {
    fn drop(&mut self) {
        for hook in self.0 {
            unsafe { UnhookWindowsHookEx(hook) };
        }
    }
}

fn keyboard_hook_lost() -> bool {
    let mut input = LASTINPUTINFO {
        cbSize: mem::size_of::<LASTINPUTINFO>() as u32,
        dwTime: 0,
    };
    let known = unsafe { GetLastInputInfo(&mut input) } != 0;
    known && hook_lost(input.dwTime, LAST_KEY.get())
}

fn pump<const RECOVERY: bool>(shared: &Arc<Shared>, ready: SyncSender<Result<(), String>>) {
    let Some(mut hooks) = Hooks::install::<RECOVERY>() else {
        let _ = ready.send(Err(failure()));
        return;
    };
    let timer = unsafe { SetTimer(ptr::null_mut(), 0, 150, None) };
    if timer == 0 {
        let _ = ready.send(Err(failure()));
        return;
    }
    LISTENER.set(Some(Arc::clone(shared)));
    LAST_KEY.set(unsafe { GetTickCount() });
    if !RECOVERY {
        for (i, &vk) in MODIFIERS.iter().enumerate() {
            if unsafe { GetAsyncKeyState(vk.into()) } < 0 {
                shared.lock().observe_modifier(1 << i);
            }
        }
    }
    let mut last = SystemTime::now();
    let mut refreshed = Instant::now();
    let mut msg = MSG::default();
    if ready.send(Ok(())).is_ok() {
        while unsafe { GetMessageW(&mut msg, ptr::null_mut(), 0, 0) } > 0 {
            if msg.message != WM_TIMER || msg.wParam != timer {
                unsafe { DispatchMessageW(&msg) };
                continue;
            }
            let running = if RECOVERY {
                !shared.stopping.load(Ordering::Acquire)
            } else {
                shared.tick(&mut last, still_down)
            };
            if !running {
                break;
            }
            // Replacing the hooks between messages neither skips nor repeats a key.
            if shared.refresh.is(if RECOVERY { RELEASES } else { PRIMARY }) {
                match Hooks::install::<RECOVERY>() {
                    Some(new) => hooks = new,
                    // The new release hook would stay in front. Try again on the next tick.
                    None if !RECOVERY => continue,
                    None => {}
                }
                shared.refresh.set(if RECOVERY { PRIMARY } else { SETTLED });
            } else if !RECOVERY
                && shared.refresh.is(SETTLED)
                && refreshed.elapsed() >= Duration::from_secs(60)
                && keyboard_hook_lost()
            {
                refreshed = Instant::now();
                shared.refresh.set(RELEASES);
            }
        }
    }
    unsafe { KillTimer(ptr::null_mut(), timer) };
    LISTENER.set(None);
    drop(hooks);
}
