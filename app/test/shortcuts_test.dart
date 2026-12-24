import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/desktop.dart';
import 'package:offhand/shortcuts.dart';

import 'fake_core.dart';

void main() {
  test('physical keys have the names the core listens for', () {
    expect(codeOf(PhysicalKeyboardKey.keyA), 'KeyA');
    expect(codeOf(PhysicalKeyboardKey.keyZ), 'KeyZ');
    expect(codeOf(PhysicalKeyboardKey.digit0), 'Digit0');
    expect(codeOf(PhysicalKeyboardKey.digit9), 'Digit9');
    expect(codeOf(PhysicalKeyboardKey.f1), 'F1');
    expect(codeOf(PhysicalKeyboardKey.f20), 'F20');
    expect(codeOf(PhysicalKeyboardKey.metaRight), 'MetaRight');
    expect(codeOf(PhysicalKeyboardKey.audioVolumeUp), isNull);
  });

  test('holds and presses have different limits', () {
    String? press(String keys) =>
        captureError(keys.split('+'), hold: false, mac: true);
    expect(press('MetaRight'), isNull);
    expect(press('F5'), isNull);
    expect(press('ControlLeft+AltLeft+KeyD'), isNull);
    expect(press('MetaLeft+Space'), 'shortcut.error.reservedMac');
    expect(press('MetaLeft+KeyQ'), 'shortcut.error.reservedMac');
    expect(press('AltLeft+KeyE'), 'shortcut.error.macSingleModifierReserved');
    expect(
      captureError(['ShiftLeft'], hold: true, mac: true),
      'shortcut.error.shiftReservedMac',
    );
    expect(captureError(['Fn'], hold: true, mac: true), isNull);
  });

  test('shortcuts are named in words', () async {
    final desktop = Desktop(FakeCore());
    await desktop.load();
    addTearDown(desktop.dispose);
    expect(shortcutName(desktop, ''), 'Not set');
    expect(shortcutName(desktop, 'Fn'), 'Fn 🌐');
    expect(
      shortcutName(desktop, 'ControlLeft+AltRight+KeyD'),
      'Left ⌃ Control + Right ⌥ Option + D',
    );
  });
}
