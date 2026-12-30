use super::*;
use std::sync::mpsc::Receiver;

fn bind(action: &str, shortcut: &str, hold: bool) -> Binding {
    Binding {
        action: action.into(),
        shortcut: shortcut.into(),
        hold,
    }
}

fn setup(bindings: Vec<Binding>) -> (State, Receiver<Event>) {
    let (send, rx) = mpsc::channel();
    (State::new(compile(bindings).unwrap(), send), rx)
}

fn expect(rx: &Receiver<Event>, events: &[(&str, Edge)]) {
    for &(action, edge) in events {
        assert_eq!(
            rx.try_recv().unwrap(),
            Event {
                action: action.into(),
                edge,
                turn: None,
            }
        );
    }
    assert!(matches!(rx.try_recv(), Err(mpsc::TryRecvError::Empty)));
}

const LEFT_CTRL: Key = Key::Modifier(1);
const RIGHT_CTRL: Key = Key::Modifier(2);
const LEFT_META: Key = Key::Modifier(4);
const LEFT_ALT: Key = Key::Modifier(16);
const RIGHT_ALT: Key = Key::Modifier(32);
const K: Key = Key::Keyboard(if cfg!(target_os = "macos") { 40 } else { 0x4b });
const F4: Key = Key::Keyboard(if cfg!(target_os = "macos") { 118 } else { 0x73 });
const F5: Key = Key::Keyboard(if cfg!(target_os = "macos") { 96 } else { 0x74 });

#[test]
fn platform_keys_and_disabled_slots() {
    for mac in [false, true] {
        let mut bindings = vec![
            bind("off", "", false),
            bind("off", "", true),
            bind("ptt", "ControlLeft+MetaLeft", true),
        ];
        for key in [
            "XButton1", "XButton2", "MButton", "AltRight", "Space", "Insert",
        ] {
            bindings.push(bind(key, key, false));
        }
        for n in 1..=if mac { 20 } else { 24 } {
            bindings.push(bind("function", &format!("F{n}"), true));
        }
        let platform_keys: &[&str] = if mac {
            &["Fn", "MetaRight"]
        } else {
            &[
                "BrowserBack",
                "BrowserForward",
                "Pause",
                "CapsLock",
                "ScrollLock",
                "ContextMenu",
            ]
        };
        for key in platform_keys {
            let binding = bind(key, key, false);
            assert!(binding::check(std::slice::from_ref(&binding), !mac).is_err());
            bindings.push(binding);
        }
        binding::check(&bindings, mac).unwrap();
    }
}

#[test]
fn rejects_unsafe_keys_and_ambiguous_holds() {
    for key in [
        "Escape",
        "Ctrl+Esc",
        "F0",
        "F25",
        "KeyK",
        "1",
        "Alt++K",
        "Alt+Ctrl+K+L",
        "Ctrl+ControlLeft+KeyK",
        "ControlLeft+ControlRight",
        "Ctrl+XButton1",
    ] {
        assert!(validate(&[bind("hold", key, true)]).is_err(), "{key}");
    }
    for key in [
        "Ctrl+Alt+Delete",
        "Alt+F4",
        "Super+K",
        "AltLeft+Space",
        "Alt+Tab",
    ] {
        assert!(
            binding::check(&[bind("toggle", key, false)], false).is_err(),
            "{key}"
        );
    }
    for key in [
        "CommandOrControl+Space",
        "Cmd+Tab",
        "Option+Cmd+Escape",
        "Meta+Shift+4",
        "Alt+1",
        "Cmd+W",
        "Ctrl+A",
        "F21",
    ] {
        assert!(
            binding::check(&[bind("toggle", key, false)], true).is_err(),
            "{key}"
        );
    }
    assert!(validate(&[bind("cancel", "F5", false)]).is_err());
    assert!(validate(&[bind("copy", "F5", false)]).is_err());
    let mut conflict = [
        bind("hold", "ControlLeft", true),
        bind("toggle", "ControlLeft+MetaLeft", false),
    ];
    assert!(validate(&conflict).is_err());
    conflict.reverse();
    assert!(validate(&conflict).is_err());
}

#[test]
fn shift_is_reserved_for_holds_but_safe_taps_still_work() {
    for mac in [true, false] {
        for shortcut in [
            "ShiftLeft",
            "ShiftRight",
            "ControlLeft+ShiftRight",
            "ShiftLeft+F8",
            "CommandOrControl+Shift+KeyK",
        ] {
            let hold = bind("hold", shortcut, true);
            let tap = bind("toggle", shortcut, false);
            assert!(binding::check(&[hold], mac).is_err(), "{shortcut}");
            binding::check(&[tap], mac).unwrap();
        }
    }
}

#[test]
fn mac_taps_cannot_steal_editing_chords_by_specifying_a_side() {
    for shortcut in [
        "MetaLeft+KeyW",
        "KeyC+MetaRight",
        "ControlLeft+KeyA",
        "AltRight+Digit2",
        "AltLeft+Comma",
        "ShiftLeft+Space",
        "ShiftRight+KeyK",
        "ControlRight+ArrowLeft",
        "MetaRight+Enter",
        "AltLeft+Numpad1",
        "CommandOrControl+W",
        "Option+Left",
    ] {
        assert!(
            binding::check(&[bind("toggle", shortcut, false)], true).is_err(),
            "{shortcut}"
        );
    }
    for shortcut in [
        "MetaRight",
        "ShiftLeft",
        "MetaLeft+ControlRight",
        "MetaLeft+ShiftRight+KeyW",
        "ControlRight+AltLeft+KeyW",
        "MetaLeft+F9",
        "AltRight+Insert",
        "Space",
    ] {
        binding::check(&[bind("toggle", shortcut, false)], true).unwrap();
    }
    binding::check(&[bind("hold", "ControlLeft+KeyK", true)], true).unwrap();
    binding::check(&[bind("toggle", "ControlLeft+KeyK", false)], false).unwrap();
    binding::check(&[bind("toggle", "ShiftLeft+KeyK", false)], false).unwrap();
    for mac in [true, false] {
        assert!(binding::check(&[bind("hold", "ShiftLeft+KeyK", true)], mac).is_err());
    }
}

#[test]
fn aliases_overlap_their_physical_sides_not_other_families() {
    for mac in [true, false] {
        let toggle = bind("toggle", "CommandOrControl+Shift+K", false);
        let control = bind("left", "ShiftRight+ControlLeft+KeyK", false);
        let right = bind("right", "KeyK+ShiftLeft+ControlRight", false);
        assert_eq!(binding::check(&[toggle, control.clone()], mac).is_ok(), mac);
        binding::check(&[control, right], mac).unwrap();
        for (first, second) in [
            ("Ctrl+Alt+Return", "Enter+Option+Control"),
            ("Ctrl+Shift+,", "Shift+Ctrl+Comma"),
            ("Ctrl+Shift+Up", "ControlLeft+ShiftRight+ArrowUp"),
        ] {
            assert!(
                binding::check(&[bind("a", first, false), bind("b", second, false)], mac).is_err()
            );
        }
    }
}

#[test]
fn modifier_tap_does_not_steal_chords_or_typing() {
    let (mut s, rx) = setup(vec![
        bind("toggle", "ControlLeft", false),
        bind("hold", "ControlLeft+MetaLeft", true),
    ]);
    s.input(LEFT_CTRL, true, false);
    s.input(LEFT_CTRL, true, false);
    expect(&rx, &[]);
    s.input(LEFT_META, true, false);
    s.input(LEFT_CTRL, false, false);
    s.input(LEFT_META, false, false);
    expect(&rx, &[("hold", Edge::Down), ("hold", Edge::Up)]);
    s.input(LEFT_CTRL, true, false);
    assert!(!s.input(K, true, false));
    assert!(!s.input(K, false, false));
    s.input(LEFT_CTRL, false, false);
    expect(&rx, &[]);
    s.input(LEFT_CTRL, true, false);
    s.input(LEFT_CTRL, false, false);
    s.input(LEFT_CTRL, false, false);
    expect(&rx, &[("toggle", Edge::Down)]);
}

#[test]
fn main_first_hold_does_not_also_arm_the_modifier() {
    let (mut s, rx) = setup(vec![
        bind("tap", "ControlLeft", false),
        bind("hold", "ControlLeft+KeyK", true),
    ]);
    assert!(!s.input(K, true, false));
    s.input(LEFT_CTRL, true, false);
    s.replace(
        compile(vec![
            bind("hold", "KeyK+ControlLeft", true),
            bind("tap", "ControlLeft", false),
            bind("new", "F4", false),
        ])
        .unwrap(),
    );
    expect(&rx, &[("hold", Edge::Down)]);
    assert!(!s.input(K, false, false));
    s.input(LEFT_CTRL, false, false);
    expect(&rx, &[("hold", Edge::Up)]);
}

#[test]
fn side_and_order_control_who_gets_the_paired_up() {
    let (mut s, rx) = setup(vec![bind("hold", "ControlLeft+KeyK", true)]);
    s.input(RIGHT_CTRL, true, false);
    assert!(!s.input(K, true, false));
    s.input(RIGHT_CTRL, false, false);
    expect(&rx, &[]);
    s.input(LEFT_CTRL, true, false); // key already passed to editor
    assert!(!s.input(K, true, true));
    assert!(!s.input(K, false, false));
    expect(&rx, &[("hold", Edge::Down), ("hold", Edge::Up)]);
    assert!(s.input(K, true, false));
    assert!(s.input(K, true, false));
    s.input(LEFT_CTRL, false, false);
    expect(&rx, &[("hold", Edge::Down), ("hold", Edge::Up)]);
    assert!(s.input(K, true, true));
    assert!(s.input(K, false, false));
    expect(&rx, &[]);
}

#[test]
fn autorepeat_and_extra_modifiers_never_turn_alt_f4_into_a_tap() {
    let (mut s, rx) = setup(vec![bind("toggle", "F4", false)]);
    s.input(RIGHT_ALT, true, false);
    assert!(!s.input(F4, true, false));
    s.input(RIGHT_ALT, false, false);
    assert!(!s.input(F4, true, true));
    assert!(!s.input(F4, false, false));
    assert!(!s.input(F4, true, true)); // first observed event is a repeat
    expect(&rx, &[]);
    for _ in 0..2 {
        assert!(s.input(F4, true, false));
        assert!(s.input(F4, true, true));
        assert!(s.input(F4, false, false));
        expect(&rx, &[("toggle", Edge::Down)]);
    }
}

#[test]
fn escape_gate_only_admits_a_fresh_press_even_during_a_hold() {
    let (mut s, rx) = setup(vec![bind("hold", "ControlRight", true)]);
    assert!(!s.input(Key::Escape, true, false));
    s.set_escape(Escape::Confirm(3));
    assert!(!s.input(Key::Escape, true, false));
    assert!(!s.input(Key::Escape, false, false));
    s.input(RIGHT_CTRL, true, false);
    expect(&rx, &[("hold", Edge::Down)]);
    assert!(!s.input(Key::Escape, true, false));
    assert!(!s.input(Key::Escape, true, true));
    assert!(!s.input(Key::Escape, true, false)); // Windows repeats have no flag
    assert!(!s.input(Key::Escape, false, false));
    assert_eq!(rx.try_recv().unwrap(), escape(3, "cancel-hint", Edge::Down));
    s.set_escape(Escape::Confirm(3)); // recording to processing
    assert!(s.input(Key::Escape, true, false));
    assert!(s.input(Key::Escape, true, true));
    s.set_escape(Escape::Disabled);
    assert!(s.input(Key::Escape, false, false));
    assert_eq!(rx.try_recv().unwrap(), escape(3, "cancel", Edge::Down));
    s.input(RIGHT_CTRL, false, false);
    assert!(!s.input(Key::Escape, true, false));
    expect(&rx, &[("hold", Edge::Up)]);
}

fn escape(turn: u64, action: &str, edge: Edge) -> Event {
    Event {
        turn: Some(turn),
        action: action.into(),
        edge,
    }
}

#[test]
fn escape_must_be_consecutive_and_in_the_same_active_turn() {
    let (mut s, rx) = setup(vec![]);
    s.set_escape(Escape::Confirm(1));
    for other in [K, LEFT_ALT] {
        assert!(!s.input(Key::Escape, true, false));
        assert!(!s.input(Key::Escape, false, false));
        assert!(!s.input(other, true, false));
        assert!(!s.input(other, false, false));
        assert_eq!(rx.try_recv().unwrap(), escape(1, "cancel-hint", Edge::Down));
        assert_eq!(rx.try_recv().unwrap(), escape(1, "cancel-hint", Edge::Up));
    }
    for turn in [1, 2] {
        s.set_escape(Escape::Confirm(turn));
        assert!(!s.input(Key::Escape, true, false));
        assert!(!s.input(Key::Escape, false, false));
        assert_eq!(
            rx.try_recv().unwrap(),
            escape(turn, "cancel-hint", Edge::Down)
        );
    }
    s.set_escape(Escape::Dismiss(2));
    assert!(s.input(Key::Escape, true, false));
    assert!(s.input(Key::Escape, false, false));
    assert_eq!(rx.try_recv().unwrap(), escape(2, "dismiss", Edge::Down));
    expect(&rx, &[]);
}

#[test]
fn windows_escape_requires_a_release_and_leaves_system_chords_alone() {
    let (mut s, rx) = setup(vec![]);
    s.set_escape(Escape::Confirm(8));
    let press = |time, down| WindowsKey {
        key: Key::Escape,
        vk: 0x1b,
        scan: 1,
        injected: false,
        down,
        time,
    };
    s.input(LEFT_CTRL, true, false);
    for time in [0, 50] {
        assert!(!s.windows_key(press(time, true), false, || 0));
        assert!(!s.windows_key(press(time + 1, false), false, || 0));
    }
    s.input(LEFT_CTRL, false, false);
    expect(&rx, &[]);
    for time in [100, 700, 750] {
        assert!(!s.windows_key(press(time, true), false, || 0));
    }
    assert!(!s.windows_key(press(760, false), false, || 0));
    assert_eq!(rx.try_recv().unwrap(), escape(8, "cancel-hint", Edge::Down));
    assert!(s.windows_key(press(900, true), false, || 0));
    assert!(s.windows_key(press(950, false), false, || 0));
    assert_eq!(rx.try_recv().unwrap(), escape(8, "cancel", Edge::Down));
    expect(&rx, &[]);
}

#[test]
fn escape_hint_expires_without_further_input() {
    let (mut state, rx) = setup(vec![]);
    state.set_escape(Escape::Confirm(4));
    assert!(!state.press_escape(Instant::now() - ESCAPE_WINDOW));
    let shared = Shared {
        state: Mutex::new(state),
        stopping: AtomicBool::new(false),
        #[cfg(windows)]
        refresh: Default::default(),
    };
    assert!(shared.tick(&mut SystemTime::now(), |_| false));
    for edge in [Edge::Down, Edge::Up] {
        assert_eq!(rx.try_recv().unwrap(), escape(4, "cancel-hint", edge));
    }
    expect(&rx, &[]);
}

#[test]
fn a_late_escape_rearms_even_before_the_next_listener_tick() {
    let (mut s, rx) = setup(vec![]);
    s.set_escape(Escape::Confirm(7));
    let now = Instant::now();
    assert!(!s.press_escape(now));
    assert!(!s.press_escape(now + ESCAPE_WINDOW));
    assert!(s.press_escape(now + ESCAPE_WINDOW + Duration::from_millis(200)));
    for action in ["cancel-hint", "cancel-hint", "cancel"] {
        assert_eq!(rx.try_recv().unwrap(), escape(7, action, Edge::Down));
    }
    expect(&rx, &[]);
}

const C: Key = Key::Keyboard(if cfg!(target_os = "macos") { 8 } else { b'C' });
const COPY_MOD: Key = if cfg!(target_os = "macos") {
    LEFT_META
} else {
    RIGHT_CTRL
};

#[test]
fn copy_gate_only_claims_a_fresh_c_and_keeps_its_paired_up() {
    let (mut s, rx) = setup(vec![]);
    assert!(!s.input(COPY_MOD, true, false));
    assert!(!s.key_input(C, true, false, CopyKey::Pass));
    // Windows repeats have no repeat flag. Enabling the card mid-press
    // must not claim the remaining events.
    assert!(!s.key_input(C, true, false, CopyKey::Recover));
    assert!(!s.key_input(C, false, false, CopyKey::Recover));
    expect(&rx, &[]);
    assert!(s.key_input(C, true, false, CopyKey::Recover));
    assert!(s.key_input(C, true, false, CopyKey::Recover));
    assert!(!s.input(COPY_MOD, false, false));
    assert!(s.key_input(C, true, false, CopyKey::Pass));
    assert!(s.key_input(C, false, false, CopyKey::Pass));
    assert!(!s.key_input(C, false, false, CopyKey::Pass));
    assert!(!s.input(COPY_MOD, true, false));
    assert!(!s.key_input(C, true, false, CopyKey::Pass));
    assert!(!s.key_input(C, false, false, CopyKey::Pass));
    expect(&rx, &[("copy", Edge::Down)]);
}

#[test]
fn recovery_copy_never_steals_from_an_unknown_or_changed_foreground() {
    let (mut s, rx) = setup(vec![]);
    s.input(COPY_MOD, true, false);
    let mut input = |target, current, down| {
        let copy = CopyKey::classify(true, target, || current);
        s.key_input(C, down, false, copy)
    };
    for (target, current) in [(None, 0), (None, 5), (Some(5), 0), (Some(5), 7)] {
        assert!(!input(target, current, true));
        assert!(!input(target, current, false));
    }
    assert!(!input(Some(5), 7, true));
    assert!(!input(Some(5), 5, true));
    assert!(!input(Some(5), 5, false));
    expect(&rx, &[]);
    assert!(input(Some(5), 5, true));
    assert!(input(Some(5), 7, false));
    expect(&rx, &[("copy", Edge::Down)]);
}

#[test]
fn recovery_uses_layout_c_but_configured_shortcuts_keep_physical_positions() {
    let (mut s, rx) = setup(vec![bind("hold", "AltRight+KeyK", true)]);
    let mut input = |key, vk, down| {
        let copy = CopyKey::windows(vk, Some(5), || 5);
        s.key_input(key, down, false, copy)
    };
    input(COPY_MOD, 0, true);
    assert!(!input(C, b'J', true));
    assert!(!input(C, b'J', false));
    assert!(input(K, b'C', true));
    assert!(input(K, b'J', false)); // layout changed during the press
    input(COPY_MOD, 0, false);
    expect(&rx, &[("copy", Edge::Down)]);
    input(RIGHT_ALT, 0, true);
    assert!(input(K, b'C', true));
    assert!(input(K, b'C', false));
    expect(&rx, &[("hold", Edge::Down), ("hold", Edge::Up)]);
}

#[test]
fn copy_requires_exact_platform_modifiers_and_respects_the_shortcut_editor() {
    let (mut s, rx) = setup(vec![]);
    let other = if cfg!(target_os = "macos") {
        RIGHT_CTRL
    } else {
        LEFT_META
    };
    for mods in [vec![], vec![other], vec![COPY_MOD, Key::Modifier(64)]] {
        for &key in &mods {
            assert!(!s.input(key, true, false));
        }
        assert!(!s.key_input(C, true, false, CopyKey::Recover));
        assert!(!s.key_input(C, false, false, CopyKey::Recover));
        for key in mods {
            assert!(!s.input(key, false, false));
        }
    }
    s.pause(true);
    assert!(!s.input(COPY_MOD, true, false));
    assert!(!s.key_input(C, true, false, CopyKey::Recover));
    assert!(!s.key_input(C, false, false, CopyKey::Recover));
    s.pause(false);
    assert!(!s.key_input(C, true, true, CopyKey::Recover));
    expect(&rx, &[]);
}

#[test]
fn a_captured_copy_cannot_start_another_hold_before_key_up() {
    let (mut s, rx) = setup(vec![bind("hold", "AltRight+KeyC", true)]);
    s.input(COPY_MOD, true, false);
    assert!(s.key_input(C, true, false, CopyKey::Recover));
    s.input(COPY_MOD, false, false);
    s.input(RIGHT_ALT, true, false);
    assert!(s.input(C, false, false));
    expect(&rx, &[("copy", Edge::Down)]);
    assert!(s.input(C, true, false));
    assert!(s.input(C, false, false));
    expect(&rx, &[("hold", Edge::Down), ("hold", Edge::Up)]);
}

#[test]
fn only_paired_windows_synthetic_releases_finish_a_hold() {
    for recovery in [false, true] {
        for (scan, injected) in [(0, false), (0x25, true)] {
            let (mut s, rx) = setup(vec![bind("hold", "ControlLeft+KeyK", true)]);
            s.input(LEFT_CTRL, true, false);
            // On a non-US layout the physical K position may produce VK_C.
            let physical = WindowsKey {
                key: K,
                vk: b'C',
                scan: 0x25,
                injected: false,
                down: true,
                time: 0,
            };
            let synthetic = WindowsKey {
                key: if scan == 0 { C } else { K },
                scan,
                injected,
                ..physical
            };
            let up = WindowsKey {
                down: false,
                ..synthetic
            };
            assert!(!s.windows_key(synthetic, false, || 0));
            assert!(!s.windows_key(up, recovery, || 0));
            expect(&rx, &[]);
            assert!(s.windows_key(physical, false, || 0));
            assert!(!s.windows_key(WindowsKey { vk: b'J', ..up }, recovery, || 0));
            expect(&rx, &[("hold", Edge::Down)]);
            assert!(s.windows_key(up, recovery, || 0));
            assert!(!s.windows_key(up, !recovery, || 0));
            expect(&rx, &[("hold", Edge::Up)]);
            assert!(s.windows_key(physical, false, || 0));
            expect(&rx, &[("hold", Edge::Down)]);
        }
    }
}

#[test]
fn a_synthetic_modifier_release_cannot_fire_a_tap() {
    let (mut s, rx) = setup(vec![bind("toggle", "AltRight", false)]);
    let key = WindowsKey {
        key: RIGHT_ALT,
        vk: 0xa5,
        scan: 0x38,
        injected: false,
        down: true,
        time: 0,
    };
    s.windows_key(key, false, || 0);
    s.windows_key(
        WindowsKey {
            down: false,
            injected: true,
            ..key
        },
        false,
        || 0,
    );
    expect(&rx, &[]);
    s.windows_key(key, false, || 0);
    s.windows_key(WindowsKey { down: false, ..key }, false, || 0);
    expect(&rx, &[("toggle", Edge::Down)]);
}

#[test]
fn a_press_after_a_lost_release_is_not_mistaken_for_a_repeat() {
    let (mut s, rx) = setup(vec![
        bind("toggle", "F4", false),
        bind("hold", "XButton2", true),
    ]);
    let key = |time| WindowsKey {
        key: F4,
        vk: 0x73,
        scan: 0x3e,
        injected: false,
        down: true,
        time,
    };
    let start = u32::MAX - 600; // the tick count wraps every 49 days
    assert!(s.windows_key(key(start), false, || 0));
    for repeat in [1_000, 1_033, 2_500] {
        assert!(s.windows_key(key(start.wrapping_add(repeat)), false, || 0));
    }
    expect(&rx, &[("toggle", Edge::Down)]);
    assert!(s.windows_key(key(start.wrapping_add(4_001)), false, || 0));
    expect(&rx, &[("toggle", Edge::Down)]);

    let side = Key::Mouse(4);
    assert!(s.windows_button(side, true));
    assert!(s.windows_button(side, true));
    assert!(s.windows_button(side, false));
    let turn = [("hold", Edge::Down), ("hold", Edge::Up)];
    expect(&rx, &[turn, turn].concat());
}

#[test]
fn a_swallowed_alt_or_win_chord_is_masked_once() {
    let (mut s, _rx) = setup(vec![
        bind("toggle", "Alt+Shift+KeyK", false),
        bind("ask", "Control+Shift+KeyK", false),
    ]);
    let k = |down| WindowsKey {
        key: K,
        vk: b'K',
        scan: 0x25,
        injected: false,
        down,
        time: 0,
    };
    s.input(Key::Modifier(64), true, false);
    s.input(LEFT_ALT, true, false);
    assert!(s.windows_key(k(true), false, || 0));
    assert!(std::mem::take(&mut s.mask));
    assert!(s.windows_key(k(true), false, || 0));
    assert!(s.windows_key(k(false), false, || 0));
    s.input(LEFT_ALT, false, false);
    s.input(LEFT_CTRL, true, false);
    assert!(s.windows_key(k(true), false, || 0));
    assert!(!s.mask);
}

#[test]
fn a_hook_is_lost_only_when_input_outlives_it() {
    assert!(!hook_lost(10_000, 10_000));
    assert!(!hook_lost(15_000, 10_000));
    assert!(hook_lost(15_001, 10_000));
    assert!(!hook_lost(10_000, 90_000)); // the hook ran after the reported input
    assert!(hook_lost(4_000, u32::MAX - 2_000));
}

#[test]
fn secondary_release_finishes_consumed_holds_once_and_rearms_a_missed_tap() {
    let (mut s, rx) = setup(vec![
        bind("hold", "F4", true),
        bind("mouse", "MButton", true),
        bind("toggle", "AltRight", false),
    ]);
    for (key, action) in [(F4, "hold"), (Key::Mouse(2), "mouse")] {
        assert!(s.input(key, true, false));
        assert!(s.input(key, true, false));
        assert!(!s.recover_release(K));
        expect(&rx, &[(action, Edge::Down)]);
        assert!(s.recover_release(key));
        assert!(!s.input(key, false, false));
        expect(&rx, &[(action, Edge::Up)]);
        assert!(s.input(key, true, false));
        assert!(s.input(key, false, false));
        assert!(!s.recover_release(key));
        expect(&rx, &[(action, Edge::Down), (action, Edge::Up)]);
    }
    s.input(RIGHT_ALT, true, false);
    s.recover_release(RIGHT_ALT);
    expect(&rx, &[]);
    s.input(RIGHT_ALT, true, false);
    s.input(RIGHT_ALT, false, false);
    expect(&rx, &[("toggle", Edge::Down)]);
}

#[test]
fn editor_and_replace_finish_holds_without_retriggering() {
    let (mut s, rx) = setup(vec![bind("hold", "XButton2", true)]);
    let key = Key::Mouse(4);
    s.set_escape(Escape::Confirm(1));
    s.input(LEFT_CTRL, true, false);
    assert!(s.input(key, true, false));
    s.pause(true);
    expect(&rx, &[("hold", Edge::Down), ("hold", Edge::Up)]);
    assert!(s.input(key, false, false));
    assert!(!s.input(Key::Escape, true, false));
    assert!(!s.input(key, true, false));
    s.pause(false);
    assert!(!s.input(key, true, false));
    assert!(!s.input(key, false, false));
    expect(&rx, &[]);
    assert!(s.input(key, true, false));
    s.replace(compile(vec![bind("new", "XButton2", false)]).unwrap());
    assert!(s.input(key, true, false));
    assert!(s.input(key, false, false));
    assert!(s.input(key, true, false));
    expect(
        &rx,
        &[
            ("hold", Edge::Down),
            ("hold", Edge::Up),
            ("new", Edge::Down),
        ],
    );
}

#[test]
fn lost_release_ends_a_hold_once_without_synthesizing_a_tap() {
    let (mut s, rx) = setup(vec![
        bind("hold", "ControlRight", true),
        bind("toggle", "ControlLeft", false),
    ]);
    s.input(RIGHT_CTRL, true, false);
    s.reconcile(|_| false);
    s.reconcile(|_| true);
    expect(&rx, &[("hold", Edge::Down)]);
    s.reconcile(|_| false);
    s.reconcile(|_| false);
    s.input(RIGHT_CTRL, false, false);
    s.input(LEFT_CTRL, true, false);
    s.interrupt();
    s.input(LEFT_CTRL, false, false);
    expect(&rx, &[("hold", Edge::Up)]);
}

#[test]
fn cleanup_is_scoped_to_recording_and_preserves_press_ownership() {
    let (mut s, rx) = setup(vec![
        bind("hold", "AltRight", true),
        bind("toggle-ai", "F4", false),
    ]);
    s.input(RIGHT_ALT, true, false);
    assert!(!s.input(F4, true, false));
    s.set_cleanup_enabled(true);
    assert!(!s.input(F4, true, true));
    assert!(!s.input(F4, false, false));
    expect(&rx, &[("hold", Edge::Down)]);
    for _ in 0..2 {
        assert!(s.input(F4, true, false));
        assert!(s.input(F4, true, true));
        assert!(s.input(F4, false, false));
        expect(&rx, &[("toggle-ai", Edge::Down)]);
    }
    s.input(RIGHT_ALT, false, false);
    s.set_cleanup_enabled(false);
    expect(&rx, &[("hold", Edge::Up)]);
    assert!(!s.input(F4, true, false));
    assert!(!s.input(F4, false, false));
    expect(&rx, &[]);
    s.set_cleanup_enabled(true); // hands-free
    assert!(s.input(F4, true, false));
    s.set_cleanup_enabled(false);
    assert!(s.input(F4, false, false));
    expect(&rx, &[("toggle-ai", Edge::Down)]);
}

#[test]
fn modifier_cleanup_taps_ignore_the_ptt_key_but_not_other_activity() {
    let (mut s, rx) = setup(vec![
        bind("hold", "AltRight+F5", true),
        bind("toggle-ai", "ControlLeft", false),
    ]);
    s.input(RIGHT_ALT, true, false);
    s.input(F5, true, false);
    s.set_cleanup_enabled(true);
    s.input(LEFT_CTRL, true, false);
    s.input(LEFT_CTRL, false, false);
    expect(&rx, &[("hold", Edge::Down), ("toggle-ai", Edge::Down)]);
    s.input(LEFT_CTRL, true, false);
    s.input(K, true, false);
    s.input(K, false, false);
    s.input(LEFT_CTRL, false, false);
    expect(&rx, &[]);
    s.input(LEFT_CTRL, true, false);
    s.set_cleanup_enabled(false);
    s.set_cleanup_enabled(true);
    s.input(LEFT_CTRL, false, false);
    s.input(F5, false, false);
    s.input(RIGHT_ALT, false, false);
    expect(&rx, &[("hold", Edge::Up)]);
}

#[test]
fn cleanup_chord_does_not_also_fire_a_global_action() {
    let (mut s, rx) = setup(vec![
        bind("hold", "ControlLeft+F4", true),
        bind("preset:one", "ControlLeft+ShiftRight+F5", false),
        bind("toggle-ai", "ShiftRight+F5", false),
    ]);
    let shift = Key::Modifier(128);
    s.input(LEFT_CTRL, true, false);
    s.input(F4, true, false);
    s.set_cleanup_enabled(true);
    s.input(shift, true, false);
    assert!(s.input(F5, true, false));
    s.input(F5, false, false);
    s.input(shift, false, false);
    s.input(F4, false, false);
    s.input(LEFT_CTRL, false, false);
    expect(
        &rx,
        &[
            ("hold", Edge::Down),
            ("toggle-ai", Edge::Down),
            ("hold", Edge::Up),
        ],
    );
}
