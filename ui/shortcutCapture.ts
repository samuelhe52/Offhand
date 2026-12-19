const modifier = /^(Meta|Control|Alt|Shift)(Left|Right)?$/
const editing = /^(Key[A-Z]|Digit\d|Numpad\w+|Arrow(Up|Down|Left|Right)|Space|Comma|Period|Slash|Semicolon|Quote|BracketLeft|BracketRight|Backslash|Backquote|Minus|Equal|Enter|Tab|Backspace|Delete|Home|End|PageUp|PageDown)$/

// Both editors capture DOM codes, including the physical modifier sides.
export function shortcutCaptureError(codes: readonly string[], hold: boolean, mac: boolean) {
  if (hold) {
    if (codes.some(code => /^Shift(Left|Right)?$/.test(code))) {
      return mac ? 'shortcut.error.shiftReservedMac' : 'shortcut.error.shiftReserved'
    }
    return
  }
  if (!mac || codes.length !== 2) return
  const side = codes.find(code => modifier.test(code))
  const key = codes.find(code => editing.test(code))
  if (!side || !key) return
  if ((key === 'Space' && /^(Meta|Control)/.test(side)) ||
      (side.startsWith('Meta') && (key === 'Tab' || key === 'KeyQ'))) {
    return 'shortcut.error.reservedMac'
  }
  return 'shortcut.error.macSingleModifierReserved'
}
