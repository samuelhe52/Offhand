import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'rows.dart';
import 'shortcut_capture.dart';
import 'shortcuts.dart';

/// Shows a shortcut and records a new one.
class ShortcutRow extends StatefulWidget {
  const ShortcutRow({
    super.key,
    required this.name,
    required this.title,
    this.subtitle,
    this.glyph,
    this.info,
    this.clearable = true,
    this.value,
    this.onChanged,
  });

  /// The setting that holds the shortcut.
  final String name;
  final String title;
  final String? subtitle;
  final Glyph? glyph;
  final Widget? info;
  final bool clearable;

  /// A shortcut that is saved later, together with other changes.
  final String? value;
  final ValueChanged<String>? onChanged;

  @override
  State<ShortcutRow> createState() => _ShortcutRowState();
}

class _ShortcutRowState extends State<ShortcutRow> with ShortcutCapture {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A page that is not on screen stands still, and must not take keys.
    if (!TickerMode.valuesOf(context).enabled) _leave();
  }

  /// Not at once: this can run while the page is being built.
  void _leave() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) endCapture();
  });

  @override
  void escaped() => endCapture();

  @override
  void clicked() => endCapture();

  @override
  void captured(String shortcut) {
    endCapture();
    final problem = captureError(
      shortcut.split('+'),
      hold: widget.name == 'shortcutPTT',
      mac: desktop.health.mac,
    );
    if (problem != null) return desktop.error(desktop.l(problem));
    _save(shortcut);
  }

  void _save(String shortcut) {
    if (widget.onChanged case final onChanged?) return onChanged(shortcut);
    unawaited(desktop.save({widget.name: shortcut}));
  }

  @override
  Widget build(BuildContext context) {
    final saved = widget.value ?? desktop.prefs.text(widget.name);
    final label = !listening
        ? shortcutName(desktop, saved)
        : codes.isEmpty
        ? desktop.t('Press keys · Esc cancels', '按下按键 · Esc 取消')
        : shortcutName(desktop, codes.join('+'));
    return SettingRow(
      glyph: widget.glyph,
      title: widget.title,
      subtitle: widget.subtitle,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          ?widget.info,
          if (widget.clearable && saved.isNotEmpty && !listening)
            IconButton(
              tooltip: desktop.t('Clear', '清除'),
              onPressed: desktop.busy ? null : () => _save(''),
              icon: const GlyphIcon(Glyphs.close),
            ),
          // A combination of several named keys can be longer than the row.
          Flexible(
            child: Semantics(
              label: widget.title,
              child: listening
                  ? FilledButton(onPressed: endCapture, child: Text(label))
                  : TextButton(
                      onPressed: desktop.busy ? null : beginCapture,
                      child: Text(label, maxLines: 2, textAlign: TextAlign.end),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
