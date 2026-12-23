use crate::Binding;

// Two bits per modifier family: a physical side, or both bits for an accelerator
// such as Ctrl+K, meaning either side. Fn has no right-hand counterpart.
pub(super) const CTRL: u16 = 0b11;
pub(super) const META: u16 = CTRL << 2;
pub(super) const ALT: u16 = CTRL << 4;
pub(super) const SHIFT: u16 = CTRL << 6;
pub(super) const FN: u16 = 1 << 8;
const FAMILIES: [u16; 5] = [CTRL, META, ALT, SHIFT, FN];

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub(super) enum Key {
    Modifier(u16),
    // A hardware position (Apple virtual key or Windows US-position VK), not text.
    Keyboard(u8),
    Mouse(u8), // 2 = middle, 3 = back, 4 = forward
    Escape,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) struct Chord {
    pub modifiers: u16,
    pub main: Option<Key>,
}

impl Chord {
    pub fn matches(self, actual: u16) -> bool {
        if matches!(self.main, Some(Key::Mouse(_))) {
            return true;
        }
        // A physical Fn press is also how users reach F-keys on a Mac.
        let actual = if self.main.is_some() && self.modifiers & FN == 0 {
            actual & !FN
        } else {
            actual
        };
        actual & !self.modifiers == 0
            && FAMILIES.iter().all(|family| {
                let pressed = actual & family;
                if self.modifiers & family == 0 {
                    pressed == 0
                } else {
                    pressed.is_power_of_two()
                }
            })
    }

    fn overlaps(self, other: Self) -> bool {
        self.main == other.main
            && FAMILIES.iter().all(|family| {
                let a = self.modifiers & family;
                let b = other.modifiers & family;
                a == b || a & b != 0
            })
    }

    // A hold cannot wait for key-up to find out whether a larger chord was intended.
    fn prefix_of(self, other: Self) -> bool {
        self.main.is_none()
            && FAMILIES.iter().all(|family| {
                let bits = self.modifiers & family;
                bits == 0 || bits & other.modifiers != 0
            })
    }
}

fn modifier(token: &str, mac: bool) -> Option<u16> {
    Some(match token {
        "controlleft" => 1,
        "controlright" => 2,
        "metaleft" => 4,
        "metaright" => 8,
        "altleft" => 16,
        "altright" => 32,
        "shiftleft" => 64,
        "shiftright" => 128,
        "fn" if mac => FN,
        "control" | "ctrl" => CTRL,
        "meta" | "super" | "win" | "windows" | "cmd" | "command" => META,
        "option" | "alt" => ALT,
        "shift" => SHIFT,
        "commandorcontrol" | "commandorctrl" | "cmdorctrl" | "cmdorcontrol" => {
            if mac {
                META
            } else {
                CTRL
            }
        }
        _ => return None,
    })
}

// The only translation from user shortcut names to native positions. The tap
// never converts a key event to characters, even with a non-US input source.
const MAC_FUNCTIONS: [u8; 20] = [
    122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
];
fn keyboard(token: &str, mac: bool) -> Option<Key> {
    const LETTERS: [u8; 26] = [
        0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16,
        6,
    ];
    const DIGITS: [u8; 10] = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25];
    const NUMPAD: [u8; 10] = [82, 83, 84, 85, 86, 87, 88, 89, 91, 92];
    let code = |apple, windows| Key::Keyboard(if mac { apple } else { windows });
    if let [letter @ b'a'..=b'z'] = *token.strip_prefix("key").unwrap_or(token).as_bytes() {
        return Some(code(
            LETTERS[(letter - b'a') as usize],
            letter.to_ascii_uppercase(),
        ));
    }
    if let [digit @ b'0'..=b'9'] = *token.strip_prefix("digit").unwrap_or(token).as_bytes() {
        return Some(code(DIGITS[(digit - b'0') as usize], digit));
    }
    if let Some([digit @ b'0'..=b'9']) = token.strip_prefix("numpad").map(str::as_bytes) {
        let n = *digit - b'0';
        return Some(code(NUMPAD[n as usize], 0x60 + n));
    }
    if let Some(number) = token.strip_prefix('f') {
        if !matches!(number.as_bytes().first(), Some(b'1'..=b'9')) {
            return None;
        }
        let n = number.parse::<u8>().ok()?.checked_sub(1)?;
        return if mac {
            Some(Key::Keyboard(*MAC_FUNCTIONS.get(n as usize)?))
        } else if n < 24 {
            Some(Key::Keyboard(0x70 + n))
        } else {
            None
        };
    }
    Some(match token {
        "mbutton" => Key::Mouse(2),
        "xbutton1" => Key::Mouse(3),
        "xbutton2" => Key::Mouse(4),
        "space" => code(49, 0x20),
        "insert" => code(114, 0x2d),
        "tab" => code(48, 9),
        "enter" | "return" => code(36, 13),
        "backspace" => code(51, 8),
        "delete" => code(117, 0x2e),
        "left" | "arrowleft" => code(123, 0x25),
        "up" | "arrowup" => code(126, 0x26),
        "right" | "arrowright" => code(124, 0x27),
        "down" | "arrowdown" => code(125, 0x28),
        "home" => code(115, 0x24),
        "end" => code(119, 0x23),
        "pageup" => code(116, 0x21),
        "pagedown" => code(121, 0x22),
        "comma" | "," => code(43, 0xbc),
        "period" | "." => code(47, 0xbe),
        "slash" | "/" => code(44, 0xbf),
        "semicolon" | ";" => code(41, 0xba),
        "quote" | "'" => code(39, 0xde),
        "bracketleft" | "[" => code(33, 0xdb),
        "bracketright" | "]" => code(30, 0xdd),
        "backslash" | "\\" => code(42, 0xdc),
        "backquote" | "`" => code(50, 0xc0),
        "minus" | "-" => code(27, 0xbd),
        "equal" | "=" => code(24, 0xbb),
        "numpadadd" => code(69, 0x6b),
        "numpadsubtract" => code(78, 0x6d),
        "numpadmultiply" => code(67, 0x6a),
        "numpaddivide" => code(75, 0x6f),
        "numpaddecimal" => code(65, 0x6e),
        "capslock" if !mac => Key::Keyboard(0x14),
        "contextmenu" if !mac => Key::Keyboard(0x5d),
        "pause" if !mac => Key::Keyboard(0x13),
        "scrolllock" if !mac => Key::Keyboard(0x91),
        "browserback" if !mac => Key::Keyboard(0xa6),
        "browserforward" if !mac => Key::Keyboard(0xa7),
        _ => return None,
    })
}

fn parse(binding: &Binding, mac: bool) -> Result<Chord, &'static str> {
    let mut chord = Chord {
        modifiers: 0,
        main: None,
    };
    let mut generic = false;
    for token in binding
        .shortcut
        .to_ascii_lowercase()
        .split('+')
        .map(str::trim)
    {
        if token.is_empty() {
            return Err("Missing key between separators.");
        }
        if matches!(token, "escape" | "esc") {
            return Err("Escape is reserved for cancellation.");
        }
        if let Some(bits) = modifier(token, mac) {
            if FAMILIES
                .iter()
                .any(|family| bits & family != 0 && chord.modifiers & family != 0)
            {
                return Err("Choose just one side of each modifier.");
            }
            generic |= !bits.is_power_of_two();
            chord.modifiers |= bits;
        } else {
            let key = keyboard(token, mac).ok_or("This key isn't available on this platform.")?;
            if chord.main.replace(key).is_some() {
                return Err("Use at most one non-modifier key.");
            }
        }
    }
    let m = chord.modifiers;
    let has = |mask| m & mask != 0;
    let count = FAMILIES.iter().filter(|&&family| has(family)).count();
    if binding.hold && has(SHIFT) {
        return Err("Shift can't be used for push-to-talk. Choose another key.");
    }
    let Some(main) = chord.main else {
        if count == 1 && !mac && has(META) {
            return Err("The Windows key alone opens Start.");
        }
        if count == 1 && generic {
            return Err("Choose a left or right modifier, or add another key.");
        }
        return Ok(chord);
    };
    let Key::Keyboard(code) = main else {
        return if count == 0 {
            Ok(chord)
        } else {
            Err("Mouse buttons must be used alone.")
        };
    };
    if has(FN) {
        return Err("Use Fn alone or with other modifiers, not a typing key.");
    }
    let standalone = if mac {
        matches!(code, 49 | 114) || MAC_FUNCTIONS.contains(&code)
    } else {
        matches!(
            code,
            0x13 | 0x14 | 0x20 | 0x2d | 0x5d | 0x70..=0x87 | 0x91 | 0xa6 | 0xa7
        )
    };
    if count == 0 && !standalone {
        return Err("Add a modifier so this key still works while typing.");
    }
    if mac {
        if (has(META | CTRL) && code == 49 && (binding.hold || !has(ALT | SHIFT)))
            || (has(META)
                && (matches!(code, 48 | 12) || has(SHIFT) && matches!(code, 20 | 21 | 23)))
        {
            return Err("This combination is reserved by macOS.");
        }
        // A side-specific modifier still steals the editor's ordinary chord.
        if !binding.hold && count == 1 && (!standalone || code == 49) {
            return Err(
                "Use two modifiers or a function key to avoid overriding editing shortcuts.",
            );
        }
    } else if has(META)
        || has(CTRL) && has(ALT) && code == 0x2e
        || has(ALT) && matches!(code, 0x73 | 9 | 0x20)
    {
        return Err("This combination is reserved by Windows.");
    }
    Ok(chord)
}

pub(super) fn check(bindings: &[Binding], mac: bool) -> Result<Vec<Chord>, String> {
    let mut chords: Vec<Chord> = Vec::with_capacity(bindings.len());
    let enabled = bindings.iter().filter(|b| !b.shortcut.is_empty());
    for binding in enabled.clone() {
        if binding.action.trim().is_empty() || matches!(binding.action.as_str(), "cancel" | "copy")
        {
            return Err(
                "Choose a shortcut action other than the reserved cancel or copy actions.".into(),
            );
        }
        let chord =
            parse(binding, mac).map_err(|reason| format!("{}: {reason}", binding.shortcut))?;
        for (old, prior) in chords.iter().zip(enabled.clone()) {
            if chord.overlaps(*old)
                || binding.hold && chord.prefix_of(*old)
                || prior.hold && old.prefix_of(chord)
            {
                return Err(format!(
                    "{} ({}) conflicts with {} ({}). Choose different shortcuts.",
                    binding.shortcut, binding.action, prior.shortcut, prior.action
                ));
            }
        }
        chords.push(chord);
    }
    Ok(chords)
}
