import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app_page.dart';
import 'rows.dart';
import 'shortcut_capture.dart';
import 'shortcuts.dart';

/// Shows a shortcut and records a new one in its place. What goes wrong is
/// said in the row, which keeps listening for a better choice.
class ShortcutRow extends StatefulWidget {
  const ShortcutRow({
    super.key,
    required this.name,
    required this.title,
    this.clearable = true,
    this.value,
    this.onChanged,
  });

  /// The setting that holds the shortcut, for a style with its ID.
  final String name;
  final String title;
  final bool clearable;

  /// A shortcut that is saved later, together with other changes.
  final String? value;
  final ValueChanged<String>? onChanged;

  @override
  State<ShortcutRow> createState() => _ShortcutRowState();
}

class _ShortcutRowState extends State<ShortcutRow> with ShortcutCapture {
  /// The style that loses this shortcut when it is saved.
  String _loser = '';

  /// Why the last try was refused.
  String _problem = '';

  /// The person clicked during a dictation, which has the keys.
  bool _waits = false;

  /// The click that comes next is on this row, which answers it itself.
  bool _own = false;

  /// A combination that something else has, until the person decides.
  ({String shortcut, ShortcutUse owner})? _taken;

  ValueNotifier<AppPage>? _page;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _page ??= desktop.page..addListener(_leave);
  }

  @override
  void dispose() {
    _page?.removeListener(_leave);
    super.dispose();
  }

  /// A page that is not in front must not take keys. Not at once: the page can
  /// change while it is being built.
  void _leave() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) endCapture();
  });

  @override
  void endCapture() {
    super.endCapture();
    if (mounted && (_problem.isNotEmpty || _taken != null)) {
      setState(() {
        _problem = '';
        _taken = null;
      });
    }
  }

  @override
  void escaped() => endCapture();

  @override
  void clicked() {
    if (!_own) endCapture();
    _own = false;
  }

  void _begin() {
    if (desktop.busy) {
      return setState(() => _waits = true);
    }
    if (listening) return endCapture();
    setState(() {
      _waits = false;
      _problem = _loser = '';
      _taken = null;
    });
    unawaited(beginCapture());
  }

  @override
  void captured(String shortcut) {
    final hold = widget.name == 'shortcutPTT';
    final problem = captureError(
      shortcut.split('+'),
      hold: hold,
      mac: desktop.health.mac,
    );
    if (problem != null) {
      setState(() => _problem = desktop.l(problem));
      return;
    }
    final owner = desktop.shortcutOwner(
      shortcut,
      hold: hold,
      except: widget.name,
    );
    if (owner != null && widget.onChanged != null) {
      // Saving takes it from another style, but not from anything else.
      final style = owner.without.keys.every((key) => key == 'presetShortcuts');
      if (style) unawaited(_save(shortcut));
      setState(
        () =>
            style ? _loser = owner.names : _problem = _usedBy(shortcut, owner),
      );
      return;
    }
    if (owner != null) {
      super.endCapture();
      setState(() {
        _problem = '';
        _taken = (shortcut: shortcut, owner: owner);
      });
      return;
    }
    unawaited(_save(shortcut));
  }

  Future<void> _save(String shortcut, [Map<String, Object?>? also]) async {
    if (widget.onChanged case final onChanged?) {
      endCapture();
      return onChanged(shortcut);
    }
    final refused = await desktop.attempt({widget.name: shortcut, ...?also});
    if (!mounted) return;
    if (refused.isEmpty) return endCapture();
    setState(() => _problem = refused);
  }

  void _take() {
    final (:shortcut, :owner) = _taken!;
    setState(() => _taken = null);
    unawaited(_save(shortcut, owner.without));
  }

  String _usedBy(String shortcut, ShortcutUse owner) {
    final keys = shortcutKeys(desktop, shortcut).join(' ');
    return desktop.t(
      '$keys is already used by ${owner.names}.',
      '$keys 已用于「${owner.names}」。',
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = desktop.t;
    final saved = widget.value ?? desktop.prefs.text(widget.name);
    final taken = _taken;
    final waits = _waits && desktop.busy;
    return Listener(
      onPointerDown: (_) => _own = listening,
      child: SettingRow(
        title: widget.title,
        problem: _problem.isNotEmpty || taken != null || waits,
        subtitle: taken != null
            ? _usedBy(taken.shortcut, taken.owner)
            : _problem.isNotEmpty
            ? _problem
            : waits
            ? t('Finish the dictation first.', '请先结束当前的听写。')
            : listening
            ? t(
                'Press the keys, then let go. Esc cancels.',
                '按下按键后松开，按 Esc 取消。',
              )
            : _loser.isNotEmpty
            ? t('No longer for $_loser.', '不再用于「$_loser」。')
            // Otherwise macOS answers the key too.
            : saved.split('+').contains('Fn') && desktop.health.mac
            ? desktop.l('settings.shortcuts.fnHint')
            : null,
        onTap: taken == null ? _begin : null,
        // There is no room for the keys beside the buttons.
        trailing: AnimatedSwitcher(
          duration: context.motionDuration(_Keys._duration),
          layoutBuilder: swapsAt(AlignmentDirectional.centerEnd),
          child: taken != null
              ? Row(
                  key: const ValueKey('taken'),
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: endCapture,
                      child: Text(desktop.l('common.cancel')),
                    ),
                    FilledButton(
                      onPressed: _take,
                      child: Text(t('Use it here', '改用于此')),
                    ),
                  ],
                )
              : _Keys(
                  key: const ValueKey('keys'),
                  label: '${widget.title}, ${shortcutName(desktop, saved)}',
                  keys: shortcutKeys(
                    desktop,
                    listening ? codes.join('+') : saved,
                  ),
                  listening: listening,
                  refused: _problem.isNotEmpty && listening,
                  placeholder: listening
                      ? t('Press keys', '请按键')
                      : desktop.l('shortcut.notSet'),
                  onTap: _begin,
                  clear: t('Clear', '清除'),
                  onClear: widget.clearable && saved.isNotEmpty && !listening
                      ? () {
                          if (desktop.busy) return _begin();
                          setState(() => _loser = '');
                          unawaited(_save(''));
                        }
                      : null,
                ),
        ),
      ),
    );
  }
}

/// The field that shows the keys. It is as wide in every row, so that they
/// line up.
class _Keys extends StatelessWidget {
  const _Keys({
    super.key,
    required this.label,
    required this.keys,
    required this.listening,
    required this.refused,
    required this.placeholder,
    required this.onTap,
    required this.clear,
    required this.onClear,
  });

  /// What screen readers call it. The button that clears it has its own name.
  final String label;
  final List<String> keys;
  final bool listening;
  final bool refused;
  final String placeholder;
  final VoidCallback? onTap;
  final String clear;
  final VoidCallback? onClear;

  static const _duration = Duration(milliseconds: 180);

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final accent = refused ? colors.onWarningContainer : colors.primary;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: context.motionDuration(_duration),
          curve: Curves.easeOut,
          width: 210,
          height: 38,
          decoration: ShapeDecoration(
            color: listening
                ? accent.withValues(alpha: 0.12)
                : insetColor(context),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(
                width: 1.5,
                color: listening ? accent : accent.withValues(alpha: 0),
              ),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  container: true,
                  button: true,
                  label: label,
                  onTap: onTap,
                  excludeSemantics: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: AnimatedSwitcher(
                        duration: context.motionDuration(_duration),
                        layoutBuilder: swapsAt(
                          AlignmentDirectional.centerStart,
                        ),
                        child: keys.isEmpty
                            ? Padding(
                                key: ValueKey(placeholder),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                child: Text(
                                  placeholder,
                                  style: AppTextStyle.subheadline
                                      .of(context)
                                      .copyWith(
                                        color: listening
                                            ? accent
                                            : colors.onSurfaceVariant,
                                      ),
                                ),
                              )
                            : Row(
                                key: ValueKey(keys.join('+')),
                                mainAxisSize: MainAxisSize.min,
                                spacing: 4,
                                children: [for (final key in keys) KeyCap(key)],
                              ),
                      ),
                    ),
                  ),
                ),
              ),
              if (onClear != null)
                Semantics(
                  container: true,
                  button: true,
                  label: clear,
                  onTap: onClear,
                  excludeSemantics: true,
                  child: Tooltip(
                    message: clear,
                    child: PressRegion(
                      onTap: onClear,
                      shape: AppShape.full,
                      overlay: PressRegion.hoverOverlay,
                      child: Padding(
                        padding: const EdgeInsets.all(9),
                        child: GlyphIcon(
                          Glyphs.close,
                          size: 16,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One key, drawn like one.
class KeyCap extends StatelessWidget {
  const KeyCap(this.name, {super.key});

  final String name;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    return Container(
      constraints: const BoxConstraints(minWidth: 28),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: ShapeDecoration(
        color: context.raisedSurfaceLevel.colorOf(colors),
        shape: AppShape.all(6),
        shadows: [
          BoxShadow(
            color: colors.shadow.withValues(alpha: 0.18),
            blurRadius: 1.5,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          name,
          style: AppTextStyle.subheadline
              .of(context)
              .copyWith(color: colors.onSurface),
        ),
      ),
    );
  }
}
