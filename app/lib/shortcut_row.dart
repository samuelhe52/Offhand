import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'desktop.dart';
import 'rows.dart';
import 'shortcuts.dart';
import 'window.dart';

/// Shows a shortcut and records a new one. The app's own shortcuts pause in the
/// meantime, so that pressing one does not start a dictation.
class ShortcutRow extends StatefulWidget {
  const ShortcutRow({
    super.key,
    required this.name,
    required this.title,
    this.subtitle,
    this.glyph,
    this.info,
    this.value,
    this.onChanged,
  });

  /// The setting that holds the shortcut.
  final String name;

  /// A shortcut that is saved later, together with other changes.
  final String? value;
  final ValueChanged<String>? onChanged;
  final String title;
  final String? subtitle;
  final Glyph? glyph;
  final Widget? info;

  @override
  State<ShortcutRow> createState() => _ShortcutRowState();
}

class _ShortcutRowState extends State<ShortcutRow> {
  late Desktop _desktop;
  late final AppLifecycleListener _lifecycle;
  StreamSubscription<bool>? _fn;
  bool _listening = false;
  final _codes = <String>[];

  @override
  void initState() {
    super.initState();
    // Another app takes the keyboard, so the rest of the keys go there.
    _lifecycle = AppLifecycleListener(onInactive: _end);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _desktop = Desktop.of(context);
  }

  @override
  void dispose() {
    _end();
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _begin() async {
    if (_listening) return _end();
    try {
      await _desktop.core.call('shortcut_edit', {'paused': true});
    } catch (failure) {
      return _desktop.error(failure);
    }
    if (!mounted) return _resume();
    FocusManager.instance.addEarlyKeyEventHandler(_key);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pointer);
    _fn = AppWindow.fnKey.listen((down) => down ? _down('Fn') : _up('Fn'));
    setState(() => _listening = true);
  }

  void _end() {
    if (!_listening) return;
    FocusManager.instance.removeEarlyKeyEventHandler(_key);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointer);
    unawaited(_fn?.cancel());
    _listening = false;
    _codes.clear();
    unawaited(_resume());
    if (mounted) setState(() {});
  }

  Future<void> _resume() async {
    try {
      await _desktop.core.call('shortcut_edit', {'paused': false});
    } catch (failure) {
      _desktop.error(failure);
    }
  }

  /// Takes every key, so that Escape does not also close a dialog.
  KeyEventResult _key(KeyEvent event) {
    if (event.physicalKey == PhysicalKeyboardKey.escape) {
      if (event is KeyDownEvent) _end();
      return KeyEventResult.handled;
    }
    final code = codeOf(event.physicalKey);
    if (code != null) {
      if (event is KeyDownEvent) _down(code);
      if (event is KeyUpEvent) _up(code);
    }
    return KeyEventResult.handled;
  }

  void _down(String code) {
    if (!_codes.contains(code)) setState(() => _codes.add(code));
  }

  /// Letting go of any key ends the combination.
  void _up(String code) {
    if (_codes.contains(code)) _store(_codes.join('+'));
  }

  void _pointer(PointerEvent event) {
    if (event is! PointerDownEvent) return;
    final button = switch (event.buttons) {
      kMiddleMouseButton => 'MButton',
      kBackMouseButton => 'XButton1',
      kForwardMouseButton => 'XButton2',
      _ => null,
    };
    if (button != null) _store(button);
  }

  void _store(String shortcut) {
    _end();
    final problem = captureError(
      shortcut.split('+'),
      hold: widget.name == 'shortcutPTT',
      mac: _desktop.health.mac,
    );
    if (problem != null) return _desktop.error(_desktop.l(problem));
    if (widget.onChanged case final onChanged?) return onChanged(shortcut);
    unawaited(_desktop.save({widget.name: shortcut}));
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final saved = widget.value ?? desktop.prefs.text(widget.name);
    final label = !_listening
        ? shortcutName(desktop, saved)
        : _codes.isEmpty
        ? desktop.t('Press keys · Esc cancels', '按下按键 · Esc 取消')
        : shortcutName(desktop, _codes.join('+'));
    return SettingRow(
      glyph: widget.glyph,
      title: widget.title,
      subtitle: widget.subtitle,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          ?widget.info,
          if (saved.isNotEmpty && !_listening)
            IconButton(
              tooltip: desktop.t('Clear', '清除'),
              onPressed: desktop.busy ? null : () => _store(''),
              icon: const GlyphIcon(Glyphs.close),
            ),
          // A combination of several named keys can be longer than the row.
          Flexible(
            child: Semantics(
              label: widget.title,
              child: _listening
                  ? FilledButton(onPressed: _end, child: Text(label))
                  : TextButton(
                      onPressed: desktop.busy ? null : _begin,
                      child: Text(label, maxLines: 2, textAlign: TextAlign.end),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
