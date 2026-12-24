import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'customize/prompts.dart';
import 'desktop.dart';

/// The name `crates/keys` uses for a physical key, or null for one it cannot
/// listen to. These are the names of the web's `KeyboardEvent.code`.
String? codeOf(PhysicalKeyboardKey key) => _codes[key];

final _codes = {
  for (final (index, key) in const [
    PhysicalKeyboardKey.keyA, PhysicalKeyboardKey.keyB, //
    PhysicalKeyboardKey.keyC, PhysicalKeyboardKey.keyD,
    PhysicalKeyboardKey.keyE, PhysicalKeyboardKey.keyF,
    PhysicalKeyboardKey.keyG, PhysicalKeyboardKey.keyH,
    PhysicalKeyboardKey.keyI, PhysicalKeyboardKey.keyJ,
    PhysicalKeyboardKey.keyK, PhysicalKeyboardKey.keyL,
    PhysicalKeyboardKey.keyM, PhysicalKeyboardKey.keyN,
    PhysicalKeyboardKey.keyO, PhysicalKeyboardKey.keyP,
    PhysicalKeyboardKey.keyQ, PhysicalKeyboardKey.keyR,
    PhysicalKeyboardKey.keyS, PhysicalKeyboardKey.keyT,
    PhysicalKeyboardKey.keyU, PhysicalKeyboardKey.keyV,
    PhysicalKeyboardKey.keyW, PhysicalKeyboardKey.keyX,
    PhysicalKeyboardKey.keyY, PhysicalKeyboardKey.keyZ,
  ].indexed)
    key: 'Key${String.fromCharCode(65 + index)}',
  for (final (index, key) in const [
    PhysicalKeyboardKey.digit0, PhysicalKeyboardKey.digit1, //
    PhysicalKeyboardKey.digit2, PhysicalKeyboardKey.digit3,
    PhysicalKeyboardKey.digit4, PhysicalKeyboardKey.digit5,
    PhysicalKeyboardKey.digit6, PhysicalKeyboardKey.digit7,
    PhysicalKeyboardKey.digit8, PhysicalKeyboardKey.digit9,
  ].indexed)
    key: 'Digit$index',
  for (final (index, key) in const [
    PhysicalKeyboardKey.numpad0, PhysicalKeyboardKey.numpad1, //
    PhysicalKeyboardKey.numpad2, PhysicalKeyboardKey.numpad3,
    PhysicalKeyboardKey.numpad4, PhysicalKeyboardKey.numpad5,
    PhysicalKeyboardKey.numpad6, PhysicalKeyboardKey.numpad7,
    PhysicalKeyboardKey.numpad8, PhysicalKeyboardKey.numpad9,
  ].indexed)
    key: 'Numpad$index',
  for (final (index, key) in const [
    PhysicalKeyboardKey.f1, PhysicalKeyboardKey.f2, //
    PhysicalKeyboardKey.f3, PhysicalKeyboardKey.f4,
    PhysicalKeyboardKey.f5, PhysicalKeyboardKey.f6,
    PhysicalKeyboardKey.f7, PhysicalKeyboardKey.f8,
    PhysicalKeyboardKey.f9, PhysicalKeyboardKey.f10,
    PhysicalKeyboardKey.f11, PhysicalKeyboardKey.f12,
    PhysicalKeyboardKey.f13, PhysicalKeyboardKey.f14,
    PhysicalKeyboardKey.f15, PhysicalKeyboardKey.f16,
    PhysicalKeyboardKey.f17, PhysicalKeyboardKey.f18,
    PhysicalKeyboardKey.f19, PhysicalKeyboardKey.f20,
    PhysicalKeyboardKey.f21, PhysicalKeyboardKey.f22,
    PhysicalKeyboardKey.f23, PhysicalKeyboardKey.f24,
  ].indexed)
    key: 'F${index + 1}',
  PhysicalKeyboardKey.controlLeft: 'ControlLeft',
  PhysicalKeyboardKey.controlRight: 'ControlRight',
  PhysicalKeyboardKey.metaLeft: 'MetaLeft',
  PhysicalKeyboardKey.metaRight: 'MetaRight',
  PhysicalKeyboardKey.altLeft: 'AltLeft',
  PhysicalKeyboardKey.altRight: 'AltRight',
  PhysicalKeyboardKey.shiftLeft: 'ShiftLeft',
  PhysicalKeyboardKey.shiftRight: 'ShiftRight',
  PhysicalKeyboardKey.space: 'Space',
  PhysicalKeyboardKey.insert: 'Insert',
  PhysicalKeyboardKey.tab: 'Tab',
  PhysicalKeyboardKey.enter: 'Enter',
  PhysicalKeyboardKey.backspace: 'Backspace',
  PhysicalKeyboardKey.delete: 'Delete',
  PhysicalKeyboardKey.arrowLeft: 'ArrowLeft',
  PhysicalKeyboardKey.arrowUp: 'ArrowUp',
  PhysicalKeyboardKey.arrowRight: 'ArrowRight',
  PhysicalKeyboardKey.arrowDown: 'ArrowDown',
  PhysicalKeyboardKey.home: 'Home',
  PhysicalKeyboardKey.end: 'End',
  PhysicalKeyboardKey.pageUp: 'PageUp',
  PhysicalKeyboardKey.pageDown: 'PageDown',
  PhysicalKeyboardKey.comma: 'Comma',
  PhysicalKeyboardKey.period: 'Period',
  PhysicalKeyboardKey.slash: 'Slash',
  PhysicalKeyboardKey.semicolon: 'Semicolon',
  PhysicalKeyboardKey.quote: 'Quote',
  PhysicalKeyboardKey.bracketLeft: 'BracketLeft',
  PhysicalKeyboardKey.bracketRight: 'BracketRight',
  PhysicalKeyboardKey.backslash: 'Backslash',
  PhysicalKeyboardKey.backquote: 'Backquote',
  PhysicalKeyboardKey.minus: 'Minus',
  PhysicalKeyboardKey.equal: 'Equal',
  PhysicalKeyboardKey.numpadAdd: 'NumpadAdd',
  PhysicalKeyboardKey.numpadSubtract: 'NumpadSubtract',
  PhysicalKeyboardKey.numpadMultiply: 'NumpadMultiply',
  PhysicalKeyboardKey.numpadDivide: 'NumpadDivide',
  PhysicalKeyboardKey.numpadDecimal: 'NumpadDecimal',
  PhysicalKeyboardKey.capsLock: 'CapsLock',
  PhysicalKeyboardKey.contextMenu: 'ContextMenu',
  PhysicalKeyboardKey.pause: 'Pause',
  PhysicalKeyboardKey.scrollLock: 'ScrollLock',
  PhysicalKeyboardKey.browserBack: 'BrowserBack',
  PhysicalKeyboardKey.browserForward: 'BrowserForward',
};

final _modifier = RegExp(r'^(Meta|Control|Alt|Shift)(Left|Right)?$');

/// Whether a key can be held together with another one.
bool isModifier(String code) => code == 'Fn' || _modifier.hasMatch(code);

final _editing = RegExp(
  r'^(Key[A-Z]|Digit\d|Numpad\w+|Arrow(Up|Down|Left|Right)|Space|Comma|Period|'
  'Slash|Semicolon|Quote|BracketLeft|BracketRight|Backslash|Backquote|Minus|'
  r'Equal|Enter|Tab|Backspace|Delete|Home|End|PageUp|PageDown)$',
);

/// The text that explains why a combination cannot be used, or null. The core
/// checks again; this catches the choices that need more than one sentence.
String? captureError(
  List<String> codes, {
  required bool hold,
  required bool mac,
}) {
  if (hold) {
    if (!codes.any((code) => code.startsWith('Shift'))) return null;
    return mac
        ? 'shortcut.error.shiftReservedMac'
        : 'shortcut.error.shiftReserved';
  }
  if (!mac || codes.length != 2) return null;
  final side = codes.where(_modifier.hasMatch).firstOrNull;
  final key = codes.where(_editing.hasMatch).firstOrNull;
  if (side == null || key == null) return null;
  final reserved =
      (key == 'Space' && RegExp('^(Meta|Control)').hasMatch(side)) ||
      (side.startsWith('Meta') && (key == 'Tab' || key == 'KeyQ'));
  return reserved
      ? 'shortcut.error.reservedMac'
      : 'shortcut.error.macSingleModifierReserved';
}

/// A saved shortcut in the person's words, such as "Right ⌥ Option".
String shortcutName(Desktop desktop, String shortcut) {
  final mac = desktop.health.mac;
  if (shortcut.isEmpty) return desktop.l('shortcut.notSet');
  return shortcut
      .split('+')
      .map((code) {
        for (final key in [if (mac) 'keyName.mac.$code', 'keyName.$code']) {
          if (desktop.has(key)) return desktop.l(key);
        }
        return switch (code) {
          'Meta' => mac ? '⌘' : 'Win',
          'Shift' => mac ? '⇧' : 'Shift',
          'Control' => mac ? '⌃' : 'Ctrl',
          'Alt' => mac ? '⌥' : 'Alt',
          _ => code.replaceFirst(RegExp('^(Key|Digit)'), ''),
        };
      })
      .join(' + ');
}

/// The keys of a shortcut one by one, with only the symbol of those that have
/// one: "Right ⌥".
List<String> shortcutKeys(Desktop desktop, String shortcut) => [
  if (shortcut.isNotEmpty)
    for (final code in shortcut.split('+'))
      shortcutName(desktop, code).replaceFirst(_word, ''),
];

final _word = RegExp(r'(?<=[⌘⌥⌃⇧]) \w+$');

/// The settings that hold a shortcut, and what each is called.
const shortcutTitles = [
  ('shortcutHandsFree', 'settings.shortcuts.handsFree'),
  ('shortcutPTT', 'settings.shortcuts.ptt'),
  ('shortcutToggleAi', 'settings.shortcuts.toggleAi'),
  ('shortcutTranslate', 'voiceActions.translate.title'),
  ('shortcutAsk', 'voiceActions.ask.title'),
];

/// Everything a shortcut is used for, and the change that frees it.
typedef ShortcutUse = ({String names, Map<String, Object?> without});

extension ShortcutUses on Desktop {
  /// What other than the setting [except] has [shortcut], or one that would
  /// always start with it. The core refuses such a pair, without saying what a
  /// person can do about it.
  ShortcutUse? shortcutOwner(
    String shortcut, {
    required bool hold,
    required String except,
  }) {
    final names = <String>[];
    final without = <String, Object?>{};
    for (final (name, title) in shortcutTitles) {
      final other = prefs.text(name);
      if (name == except || other.isEmpty) continue;
      if (_clash(shortcut, hold, other, name == 'shortcutPTT')) {
        names.add(l(title));
        without[name] = '';
      }
    }
    final saved = prefs.map('presetShortcuts');
    final kept = {...saved};
    for (final MapEntry(:key, :value) in saved.entries) {
      if (except == 'presetShortcuts.$key') continue;
      if (!_clash(shortcut, hold, '$value', false)) continue;
      names.add(
        styles.where((style) => style.id == key).firstOrNull?.name ?? key,
      );
      without['presetShortcuts'] = kept..remove(key);
    }
    if (names.isEmpty) return null;
    return (names: names.join(t(' and ', '」和「')), without: without);
  }
}

/// The order in which the keys were pressed does not matter.
bool sameKeys(String one, String two) =>
    setEquals(one.split('+').toSet(), two.split('+').toSet());

bool _clash(String one, bool holdOne, String two, bool holdTwo) {
  final (a, b) = (one.split('+').toSet(), two.split('+').toSet());
  // Held keys count from the moment they are down, so nothing longer can
  // start with them.
  bool begins(Set<String> held, Set<String> keys) =>
      held.every(isModifier) && keys.containsAll(held);
  return sameKeys(one, two) ||
      holdOne && begins(a, b) ||
      holdTwo && begins(b, a);
}
