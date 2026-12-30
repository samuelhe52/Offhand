//! Physical shortcut recognition. Only recognized actions cross the listener
//! boundary. In particular, the worker never queues native input for processing.

mod binding;
#[cfg(target_os = "macos")]
#[path = "macos.rs"]
mod native;
#[cfg(windows)]
#[path = "windows.rs"]
mod native;

use binding::{Chord, Key};
use std::sync::{
    atomic::{AtomicBool, Ordering},
    mpsc::{self, Sender},
    Arc, Mutex, MutexGuard,
};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant, SystemTime};

#[derive(Clone, Debug)]
pub struct Binding {
    pub action: String,
    pub shortcut: String,
    pub hold: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Edge {
    Down,
    Up,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Event {
    pub action: String,
    pub edge: Edge,
    /// Escape events may be queued while a different dictation starts.
    pub turn: Option<u64>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Escape {
    Disabled,
    Confirm(u64),
    Dismiss(u64),
}

const ESCAPE_WINDOW: Duration = Duration::from_millis(1500);

pub fn validate(bindings: &[Binding]) -> Result<(), String> {
    binding::check(bindings, cfg!(target_os = "macos")).map(drop)
}

pub struct Listener {
    shared: Arc<Shared>,
    worker: Option<JoinHandle<()>>,
}

pub fn listen(bindings: Vec<Binding>, send: Sender<Event>) -> Result<Listener, String> {
    let rules = compile(bindings)?;
    let shared = Arc::new(Shared {
        state: Mutex::new(State::new(rules, send)),
        stopping: AtomicBool::new(false),
        #[cfg(windows)]
        refresh: Default::default(),
    });
    let worker_state = Arc::clone(&shared);
    let (ready, startup) = mpsc::sync_channel(1);
    let worker = thread::Builder::new()
        .name("offhand-shortcuts".into())
        .spawn(move || {
            #[cfg(any(target_os = "macos", windows))]
            native::run(&worker_state, ready);
            #[cfg(not(any(target_os = "macos", windows)))]
            let _ = ready.send(Err::<(), _>(
                "Global shortcuts require macOS or Windows.".to_owned(),
            ));
            worker_state.lock().interrupt();
        })
        .map_err(|e| format!("Can't start the shortcut listener: {e}"))?;
    let listener = Listener {
        shared,
        worker: Some(worker),
    };
    startup
        .recv()
        .map_err(|_| "The shortcut listener stopped during startup.")??;
    Ok(listener)
}

impl Listener {
    /// Invalid replacements leave both the bindings and any in-flight hold intact.
    pub fn replace(&self, bindings: Vec<Binding>) -> Result<(), String> {
        let rules = compile(bindings)?;
        self.shared.lock().replace(rules);
        Ok(())
    }

    pub fn set_cleanup_enabled(&self, enabled: bool) {
        self.shared.lock().set_cleanup_enabled(enabled);
    }

    pub fn set_escape(&self, escape: Escape) {
        self.shared.lock().set_escape(escape);
    }

    /// Only claim Cmd+C / Ctrl+C in the foreground target where the card opened.
    pub fn set_copy_enabled(&self, enabled: bool) {
        #[cfg(any(target_os = "macos", windows))]
        {
            // Capture and dispose outside the hook's lock: Accessibility may
            // have to contact the target application during setup.
            let target = enabled.then(native::copy_target).flatten();
            let _previous = std::mem::replace(&mut self.shared.lock().copy, target);
        }
    }

    pub fn set_paused(&self, paused: bool) {
        self.shared.lock().pause(paused);
    }
}

impl Drop for Listener {
    fn drop(&mut self) {
        self.shared.stopping.store(true, Ordering::Release);
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
    }
}

struct Shared {
    state: Mutex<State>,
    stopping: AtomicBool,
    #[cfg(windows)]
    refresh: native::Refresh,
}

impl Shared {
    fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    // Both native loops periodically return to Rust. No cross-thread native
    // pointers or detached hooks survive shutdown, even with no input at all.
    fn tick(&self, last: &mut SystemTime, down: impl Fn(Key) -> bool) -> bool {
        if self.stopping.load(Ordering::Acquire) {
            return false;
        }
        let now = SystemTime::now();
        let mut state = self.lock();
        if now.duration_since(*last).unwrap_or_default() > Duration::from_secs(2) {
            state.interrupt(); // suspend/resume can lose an entire sequence
        } else {
            state.reconcile(down);
            if state
                .escape_until
                .is_some_and(|until| Instant::now() >= until)
            {
                state.disarm_escape();
            }
        }
        *last = now;
        true
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Phase {
    Idle,
    // Remember the actual sides, not the accelerator's wildcard sides.
    Tap(u16),
    Held(u16),
}

struct Rule {
    action: String,
    hold: bool,
    chord: Chord,
    phase: Phase,
}

fn compile(bindings: Vec<Binding>) -> Result<Vec<Rule>, String> {
    let chords = binding::check(&bindings, cfg!(target_os = "macos"))?;
    let mut rules: Vec<_> = bindings
        .into_iter()
        .filter(|b| !b.shortcut.is_empty())
        .zip(chords)
        .map(|(b, chord)| Rule {
            action: b.action,
            hold: b.hold,
            chord,
            phase: Phase::Idle,
        })
        .collect();
    // A relative binding can coincide with a global chord once the hold
    // modifiers are added. Give it priority only while it is active.
    rules.sort_by_key(|rule| rule.action != "toggle-ai");
    Ok(rules)
}

struct Press {
    key: Key,
    // A scanless Windows release still carries the layout's virtual key.
    #[cfg(any(windows, test))]
    vk: Option<u8>,
    #[cfg(any(windows, test))]
    time: Option<u32>,
    consumed: bool,
    missed: bool,
}

#[cfg(any(windows, test))]
#[derive(Clone, Copy)]
struct WindowsKey {
    key: Key,
    vk: u8,
    scan: u32,
    injected: bool,
    down: bool,
    time: u32, // milliseconds, wrapping
}

/// Windows silently removes a hook whose callback was once too slow, usually
/// after a stall or waking up. Input it never saw is the only evidence. Using
/// just the mouse looks the same, but reinstalling a working hook costs nothing.
#[cfg(any(windows, test))]
fn hook_lost(last_input: u32, last_callback: u32) -> bool {
    last_input.wrapping_sub(last_callback) as i32 > 5_000
}

#[cfg(any(windows, test))]
impl WindowsKey {
    // A held key repeats within a second even at the slowest setting.
    const REPEAT_GAP: u32 = 1_500;

    // Remapped mouse buttons and programmable keys commonly use SendInput.
    fn dedicated(vk: u8) -> bool {
        matches!(vk, 0x7c..=0x87 | 0xa6 | 0xa7)
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum CopyKey {
    Other,
    Pass,
    Recover,
}

impl CopyKey {
    fn classify(is_c: bool, target: Option<usize>, current: impl FnOnce() -> usize) -> Self {
        if !is_c {
            Self::Other
        } else if target.is_some_and(|id| id != 0 && id == current()) {
            Self::Recover
        } else {
            Self::Pass
        }
    }

    #[cfg(any(windows, test))]
    fn windows(vk: u8, target: Option<usize>, current: impl FnOnce() -> usize) -> Self {
        // Copy follows the layout. Press ownership and user bindings still
        // follow the physical position, even if the layout changes mid-press.
        Self::classify(vk == b'C', target, current)
    }
}
const COPY_MODIFIERS: u16 = if cfg!(target_os = "macos") {
    binding::META
} else {
    binding::CTRL
};

struct State {
    rules: Vec<Rule>,
    send: Sender<Event>,
    // Track Escape and C even while disabled: a repeat must not claim a key
    // whose initial down was passed to the editor.
    down: Vec<Press>,
    modifiers: u16,
    escape: Escape,
    escape_until: Option<Instant>,
    cleanup: bool,
    #[cfg(any(target_os = "macos", windows))]
    copy: Option<native::CopyTarget>,
    paused: bool,
    // Set when an Alt or Win chord lost its main key: Windows must see some
    // other key before the modifier goes up, or it opens a menu.
    #[cfg(any(windows, test))]
    mask: bool,
}

fn emit(send: &Sender<Event>, action: &str, edge: Edge) -> bool {
    send.send(Event {
        action: action.to_owned(),
        edge,
        turn: None,
    })
    .is_ok()
}

impl State {
    fn new(rules: Vec<Rule>, send: Sender<Event>) -> Self {
        Self {
            down: Vec::with_capacity(rules.len() + 11),
            rules,
            send,
            modifiers: 0,
            escape: Escape::Disabled,
            escape_until: None,
            cleanup: false,
            #[cfg(any(target_os = "macos", windows))]
            copy: None,
            paused: false,
            #[cfg(any(windows, test))]
            mask: false,
        }
    }

    fn set_escape(&mut self, escape: Escape) {
        if self.escape != escape {
            self.escape_until = None;
            self.escape = escape;
        }
    }

    fn escape_event(&self, turn: u64, action: &str, edge: Edge) -> bool {
        self.send
            .send(Event {
                action: action.into(),
                edge,
                turn: Some(turn),
            })
            .is_ok()
    }

    fn disarm_escape(&mut self) {
        if let (Some(_), Escape::Confirm(turn)) = (self.escape_until.take(), self.escape) {
            self.escape_event(turn, "cancel-hint", Edge::Up);
        }
    }

    // Decide here, before the OS routes either edge to the editor (docs-ai 035).
    fn press_escape(&mut self, now: Instant) -> bool {
        match self.escape {
            Escape::Disabled => false,
            Escape::Dismiss(turn) => self.escape_event(turn, "dismiss", Edge::Down),
            Escape::Confirm(turn) => {
                // Leave system chords alone, but allow Escape during push-to-talk.
                if self.modifiers != 0 {
                    let held = self.rules.iter().find_map(|rule| match rule.phase {
                        Phase::Held(bits) if rule.action == "hold" => Some(bits),
                        _ => None,
                    });
                    if held != Some(self.modifiers) {
                        self.disarm_escape();
                        return false;
                    }
                }
                if self.escape_until.take().is_some_and(|until| now < until) {
                    return self.escape_event(turn, "cancel", Edge::Down);
                }
                self.escape_until = Some(now + ESCAPE_WINDOW);
                self.escape_event(turn, "cancel-hint", Edge::Down);
                false
            }
        }
    }

    fn set_cleanup_enabled(&mut self, enabled: bool) {
        self.cleanup = enabled;
        if !enabled {
            for rule in &mut self.rules {
                if rule.action == "toggle-ai" {
                    rule.phase = Phase::Idle;
                }
            }
        }
    }

    fn pause(&mut self, paused: bool) {
        if paused && !self.paused {
            self.disarm_escape();
            self.finish_holds();
        }
        self.paused = paused;
    }

    fn replace(&mut self, mut rules: Vec<Rule>) {
        for old in &self.rules {
            if old.phase == Phase::Idle {
                continue;
            }
            if let Some(unchanged) = rules.iter_mut().find(|new| {
                new.action == old.action && new.hold == old.hold && new.chord == old.chord
            }) {
                unchanged.phase = old.phase;
            } else if matches!(old.phase, Phase::Held(_)) {
                emit(&self.send, &old.action, Edge::Up);
            }
        }
        // Preserve ownership of each in-flight key until its paired up. Neither
        // replacing nor leaving the shortcut editor turns a repeat into a press.
        self.down.reserve(rules.len() + 11);
        self.rules = rules;
    }

    fn finish_holds(&mut self) {
        for rule in &mut self.rules {
            if matches!(rule.phase, Phase::Held(_)) {
                emit(&self.send, &rule.action, Edge::Up);
            }
            rule.phase = Phase::Idle;
        }
    }

    fn interrupt(&mut self) {
        self.disarm_escape();
        self.finish_holds();
        self.down.clear();
        self.modifiers = 0;
    }

    fn reconcile(&mut self, still_down: impl Fn(Key) -> bool) {
        // Require two consecutive misses: an up may already be in the native
        // queue. Recovery ends holds but never manufactures a modifier tap.
        for i in (0..self.down.len()).rev() {
            let press = &mut self.down[i];
            if cfg!(windows) && press.consumed {
                // Only the independent release hook can recover a swallowed
                // key: the async keyboard state may never have gone down.
                continue;
            }
            if still_down(press.key) {
                press.missed = false;
            } else if press.missed {
                self.release(i, false);
            } else {
                press.missed = true;
            }
        }
    }

    #[cfg(any(windows, test))]
    fn recover_release(&mut self, key: Key) -> bool {
        let Some(i) = self.down.iter().position(|p| p.key == key) else {
            return false;
        };
        // End the hold and clear repeat ownership, but do not infer a tap.
        self.release(i, false)
    }

    // An already-held modifier qualifies subsequent chords, but isn't a new
    // press and must never arm a standalone tap or start recording.
    fn observe_modifier(&mut self, bit: u16) {
        if self.modifiers & bit == 0 {
            self.modifiers |= bit;
            self.down.push(Press {
                key: Key::Modifier(bit),
                #[cfg(any(windows, test))]
                vk: None,
                #[cfg(any(windows, test))]
                time: None,
                consumed: false,
                missed: false,
            });
        }
    }

    fn other_down(&mut self) {
        // A modifier used for typing, another shortcut, or a click wasn't tapped.
        for rule in &mut self.rules {
            if matches!(rule.phase, Phase::Tap(_)) {
                rule.phase = Phase::Idle;
            }
        }
    }

    fn copy_id(&self) -> Option<usize> {
        #[cfg(windows)]
        return self.copy;
        #[cfg(target_os = "macos")]
        return self.copy.as_ref().map(|t| t.pid);
        #[cfg(not(any(windows, target_os = "macos")))]
        None
    }

    #[cfg(any(windows, test))]
    fn windows_key(
        &mut self,
        event: WindowsKey,
        recovery: bool,
        foreground: impl FnOnce() -> usize,
    ) -> bool {
        let WindowsKey {
            key,
            vk,
            scan,
            injected,
            down,
            time,
        } = event;
        if !WindowsKey::dedicated(vk) {
            if scan == 0x21d {
                return false; // AltGr's extra left Ctrl, not the actual Ctrl key
            }
            if injected || scan == 0 {
                // Remote-desktop drivers can flag just the up as injected.
                // It may finish an existing hold but never start one or fire
                // a modifier tap. Without a scan code the position is unknown.
                if down {
                    return false;
                }
                let Some(i) = self.down.iter().position(|p| p.vk == Some(vk)) else {
                    return false;
                };
                return self.release(i, false);
            }
        }
        if recovery {
            return self.recover_release(key);
        }
        if !down {
            return self.input(key, false, false);
        }
        // A lost release would make every later press look like a repeat.
        if let Some(i) = self.down.iter().position(|p| p.key == key) {
            let last = self.down[i].time.replace(time);
            if last.is_some_and(|last| time.wrapping_sub(last) > WindowsKey::REPEAT_GAP) {
                self.release(i, false);
            }
        }
        let copy = CopyKey::windows(vk, self.copy_id(), foreground);
        let next = self.down.len();
        let consumed = self.key_input(key, true, false, copy);
        // Save the VK only for a newly tracked press, never for a repeat.
        if let Some(press) = self.down.get_mut(next) {
            press.vk = Some(vk);
            press.time = Some(time);
            self.mask |= consumed
                && !matches!(key, Key::Modifier(_))
                && self.modifiers & (binding::ALT | binding::META) != 0;
        }
        consumed
    }

    #[cfg(any(windows, test))]
    fn windows_button(&mut self, key: Key, down: bool) -> bool {
        // Buttons never repeat, so a second press means the release was lost.
        if down {
            self.recover_release(key);
        }
        self.input(key, down, false)
    }

    fn input(&mut self, key: Key, down: bool, repeat: bool) -> bool {
        self.key_input(key, down, repeat, CopyKey::Other)
    }

    fn key_input(&mut self, key: Key, down: bool, repeat: bool, copy: CopyKey) -> bool {
        if let Some(i) = self.down.iter().position(|p| p.key == key) {
            if !down {
                return self.release(i, true);
            }
            return self.down[i].consumed;
        }
        self.other_down();
        if !down {
            // A key pressed before the modifier can be released in the middle
            // of a chord. Do not mistake the modifier's subsequent up for a tap.
            return false;
        }
        if repeat {
            return false;
        }
        if key != Key::Escape {
            self.disarm_escape();
        }
        match key {
            Key::Modifier(bit) => self.modifiers |= bit,
            Key::Escape => (),
            _ if copy != CopyKey::Other => (),
            _ if !self.rules.iter().any(|r| r.chord.main == Some(key)) => return false,
            _ => (),
        }
        let consumed = !self.paused && self.press(key, copy);
        self.down.push(Press {
            key,
            #[cfg(any(windows, test))]
            vk: None,
            #[cfg(any(windows, test))]
            time: None,
            consumed,
            missed: false,
        });
        consumed
    }

    fn press(&mut self, key: Key, copy: CopyKey) -> bool {
        if key == Key::Escape {
            return self.press_escape(Instant::now());
        }
        if copy == CopyKey::Recover
            && self.modifiers & COPY_MODIFIERS != 0
            && self.modifiers & !COPY_MODIFIERS == 0
        {
            return emit(&self.send, "copy", Edge::Down);
        }
        // The secondary shortcut is recorded independently of push-to-talk.
        // Ignore only the physical keys that actually started the hold.
        let hold = if self.cleanup {
            self.rules.iter().find_map(|r| match r.phase {
                Phase::Held(bits) if r.action == "hold" => Some((bits, r.chord.main)),
                _ => None,
            })
        } else {
            None
        };
        let (held, held_main) = hold.unwrap_or_default();
        let mut consume = false;
        for rule in &mut self.rules {
            let secondary = rule.action == "toggle-ai";
            let modifiers = if secondary {
                if !self.cleanup {
                    continue;
                }
                let extra = self.modifiers & !held;
                if rule.chord.matches(extra) {
                    extra
                } else {
                    self.modifiers
                }
            } else {
                self.modifiers
            };
            if rule.phase != Phase::Idle || !rule.chord.matches(modifiers) {
                continue;
            }
            match (key, rule.chord.main) {
                (Key::Modifier(bit), main) => {
                    if main.is_none()
                        && self.down.iter().any(|p| {
                            !matches!(p.key, Key::Modifier(_))
                                && !(secondary && Some(p.key) == held_main)
                        })
                    {
                        // In the main-first order a longer hold can complete on
                        // this very edge. Don't also arm the modifier alone.
                        continue;
                    }
                    if rule.chord.modifiers & bit == 0 {
                        continue;
                    }
                    if let Some(main) = main {
                        // A hold can also be completed main-first. That main key
                        // already reached the editor; its repeats and up must too.
                        if !rule.hold || !self.down.iter().any(|p| p.key == main && !p.consumed) {
                            continue;
                        }
                    }
                    // On Windows passing a bare Alt through activates the menu
                    // instead of leaving the caret in the dictation target.
                    consume |= cfg!(windows)
                        && bit & binding::ALT != 0
                        && main.is_none()
                        && self.modifiers == bit;
                }
                (_, Some(main)) if main == key => (),
                _ => continue,
            }
            let sides = modifiers & rule.chord.modifiers;
            if !rule.hold && rule.chord.main.is_none() {
                // Delay only modifier taps: until release, this may still be
                // Cmd+C, an unrelated chord or a longer configured binding.
                rule.phase = Phase::Tap(sides);
            } else if emit(&self.send, &rule.action, Edge::Down) {
                if rule.hold {
                    rule.phase = Phase::Held(sides);
                }
                consume |= !matches!(key, Key::Modifier(_));
            }
            if secondary {
                break;
            }
        }
        consume
    }

    fn release(&mut self, i: usize, physical: bool) -> bool {
        let press = self.down.swap_remove(i);
        let bit = if let Key::Modifier(bit) = press.key {
            self.modifiers &= !bit;
            bit
        } else {
            0
        };
        for rule in &mut self.rules {
            match rule.phase {
                Phase::Held(sides) if sides & bit != 0 || rule.chord.main == Some(press.key) => {
                    emit(&self.send, &rule.action, Edge::Up);
                }
                Phase::Tap(sides) if sides & bit != 0 => {
                    if physical {
                        emit(&self.send, &rule.action, Edge::Down);
                    }
                }
                _ => continue,
            }
            rule.phase = Phase::Idle;
        }
        press.consumed
    }
}

#[cfg(test)]
mod tests;
