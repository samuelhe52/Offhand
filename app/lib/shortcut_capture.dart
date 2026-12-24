import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'desktop.dart';
import 'shortcuts.dart';
import 'window.dart';

/// Records a new shortcut from the keys the person presses. The app's own
/// shortcuts pause in the meantime, so that pressing one does not start a
/// dictation.
mixin ShortcutCapture<T extends StatefulWidget> on State<T> {
  late Desktop desktop;
  late final AppLifecycleListener _lifecycle;
  late final StreamSubscription<bool> _focus;
  StreamSubscription<bool>? _fn;
  bool listening = false;
  bool _starting = false;

  /// What began last. One that goes away late must not turn the app's shortcuts
  /// on again under the next.
  static ShortcutCapture? _last;

  /// Whether the next keys and mouse buttons are for a shortcut.
  static bool get active => _last?.listening ?? false;

  /// The keys held down now, in the order they were pressed.
  final codes = <String>[];

  /// The person let go of [shortcut].
  void captured(String shortcut);

  /// The person pressed Escape.
  void escaped();

  /// The person clicked somewhere, perhaps on another shortcut.
  void clicked() {}

  /// The window is in front again.
  void resumed() {}

  /// Keys to leave to the window while nothing else is held.
  bool passes(String code) => false;

  @override
  void initState() {
    super.initState();
    // Something else takes the keyboard, so the rest of the keys go there. Of
    // a key held down, Flutter would later report that it was let go.
    _focus = AppWindow.focus.listen((here) => here ? resumed() : endCapture());
    _lifecycle = AppLifecycleListener(
      onInactive: endCapture,
      onResume: resumed,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    desktop = Desktop.of(context);
  }

  @override
  void dispose() {
    _stop();
    _lifecycle.dispose();
    unawaited(_focus.cancel());
    super.dispose();
  }

  Future<void> beginCapture() async {
    if (listening || _starting) return;
    _starting = true;
    _last = this;
    try {
      await desktop.core.call('shortcut_edit', {'paused': true});
    } catch (failure) {
      return desktop.error(failure);
    } finally {
      _starting = false;
    }
    if (!mounted) return _resume();
    // Before the focused control, which would take Space or Return as a click.
    FocusManager.instance.addEarlyKeyEventHandler(_key);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pointer);
    _fn = AppWindow.fnKey.listen((down) => down ? _down('Fn') : _up('Fn'));
    setState(() => listening = true);
  }

  void endCapture() {
    if (listening) setState(_stop);
  }

  void _stop() {
    if (!listening) return;
    FocusManager.instance.removeEarlyKeyEventHandler(_key);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointer);
    unawaited(_fn?.cancel());
    listening = false;
    codes.clear();
    unawaited(_resume());
  }

  Future<void> _resume() async {
    if (_last != this) return;
    try {
      await desktop.core.call('shortcut_edit', {'paused': false});
    } catch (failure) {
      desktop.error(failure);
    }
  }

  KeyEventResult _key(KeyEvent event) {
    if (event.physicalKey == PhysicalKeyboardKey.escape) {
      if (event is KeyDownEvent) {
        setState(codes.clear);
        escaped();
      }
      return KeyEventResult.handled;
    }
    final code = codeOf(event.physicalKey);
    if (code != null && codes.isEmpty && passes(code)) {
      return KeyEventResult.ignored;
    }
    if (code != null) {
      if (event is KeyDownEvent) _down(code);
      if (event is KeyUpEvent) _up(code);
    }
    return KeyEventResult.handled;
  }

  void _down(String code) {
    if (codes.contains(code)) return;
    setState(() {
      codes.add(code);
      // Many keyboards need Fn to reach F5. It is then not part of the shortcut.
      if (!codes.every(isModifier)) codes.remove('Fn');
    });
  }

  /// Letting go of any key ends the combination.
  void _up(String code) {
    if (!codes.contains(code)) return;
    final shortcut = codes.join('+');
    setState(codes.clear);
    captured(shortcut);
  }

  void _pointer(PointerEvent event) {
    if (event is! PointerDownEvent) return;
    final button = switch (event.buttons) {
      kMiddleMouseButton => 'MButton',
      kBackMouseButton => 'XButton1',
      kForwardMouseButton => 'XButton2',
      _ => null,
    };
    button == null ? clicked() : captured(button);
  }
}
