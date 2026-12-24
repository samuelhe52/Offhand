import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'core.dart';
import 'desktop.dart';
import 'engines/local_models.dart';
import 'engines/service_section.dart';
import 'engines/services.dart';
import 'permission_rows.dart';
import 'rows.dart';
import 'shortcut_capture.dart';
import 'shortcut_row.dart';
import 'shortcuts.dart';

/// The guide a new profile starts with.
class Welcome extends StatefulWidget {
  const Welcome({super.key});

  @override
  State<Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<Welcome> {
  int _index = 0;

  /// The next step comes from the right, and the one before from the left.
  bool _forward = true;
  bool _saving = false;

  void _go(int steps) => setState(() {
    _index += steps;
    _forward = steps > 0;
  });

  Future<void> _finish(Desktop desktop) async {
    setState(() => _saving = true);
    await desktop.save({'onboardingComplete': true});
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l) = desktop;
    final steps = [
      const _Intro(),
      if (desktop.health.mac) const _Permissions(),
      const _ConfirmKey(),
      const _Try(),
    ];
    final last = _index == steps.length - 1;
    final idle = !_saving && !desktop.busy;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
          child: Column(
            children: [
              Expanded(
                child: AnimatedSwitcher(
                  duration: context.motionDuration(
                    const Duration(milliseconds: 260),
                  ),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) {
                    final arriving = child.key == ValueKey(_index);
                    return FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween(
                          begin: Offset(arriving == _forward ? 0.08 : -0.08, 0),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    );
                  },
                  child: Center(
                    key: ValueKey(_index),
                    child: SingleChildScrollView(child: steps[_index]),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Row(
                spacing: 8,
                children: [
                  ExcludeSemantics(
                    child: _Dots(count: steps.length, current: _index),
                  ),
                  const Spacer(),
                  if (_index > 0)
                    TextButton(
                      onPressed: idle ? () => _go(-1) : null,
                      child: Text(l('common.back')),
                    )
                  else
                    TextButton(
                      onPressed: _saving ? null : () => _finish(desktop),
                      child: Text(l('common.skip')),
                    ),
                  FilledButton(
                    onPressed: !idle
                        ? null
                        : last
                        ? () => _finish(desktop)
                        : () => _go(1),
                    child: Text(l(last ? 'welcome.start' : 'common.next')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.current});

  final int count;
  final int current;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    return Row(
      spacing: 6,
      children: [
        for (var i = 0; i < count; i++)
          AnimatedContainer(
            duration: context.motionDuration(const Duration(milliseconds: 200)),
            width: i == current ? 24 : 6,
            height: 6,
            decoration: BoxDecoration(
              color: i == current
                  ? colors.primary
                  : colors.onSurface.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.title, {this.text});

  final String title;
  final String? text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      spacing: 8,
      children: [
        Text(
          title,
          textAlign: TextAlign.center,
          style: AppTextStyle.title2.of(context, emphasized: true),
        ),
        if (text case final text?)
          Text(
            text,
            textAlign: TextAlign.center,
            style: AppTextStyle.callout
                .of(context)
                .copyWith(color: context.colorScheme.onSurfaceVariant),
          ),
      ],
    ),
  );
}

class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) {
    final l = Desktop.of(context).l;
    return Column(
      children: [
        Image.asset('assets/icon.png', width: 96, height: 96),
        const SizedBox(height: 24),
        _Heading(l('welcome.title'), text: l('welcome.subtitle')),
      ],
    );
  }
}

class _Permissions extends StatelessWidget {
  const _Permissions();

  @override
  Widget build(BuildContext context) {
    final l = Desktop.of(context).l;
    return Column(
      children: [
        _Heading(l('welcome.permissionsTitle')),
        const PermissionSection(),
      ],
    );
  }
}

/// Checks that the shortcut reaches the app, or takes another one. It listens
/// for as long as it is on screen.
class _ConfirmKey extends StatefulWidget {
  const _ConfirmKey();

  @override
  State<_ConfirmKey> createState() => _ConfirmKeyState();
}

class _ConfirmKeyState extends State<_ConfirmKey> with ShortcutCapture {
  bool _confirmed = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => beginCapture());
  }

  @override
  void resumed() => unawaited(beginCapture());

  @override
  void escaped() {}

  // So that the buttons below can still be reached from the keyboard.
  @override
  bool passes(String code) => const {'Tab', 'Enter'}.contains(code);

  @override
  Future<void> captured(String shortcut) async {
    final mac = desktop.health.mac;
    final problem =
        captureError(shortcut.split('+'), hold: false, mac: mac) ??
        // Alone, a letter would start a dictation whenever it is typed.
        (RegExp(r'^(Key[A-Z]|Digit\d|Arrow\w+)$').hasMatch(shortcut)
            ? 'shortcut.error.plainKeyAlone${mac ? 'Mac' : ''}'
            : null);
    setState(() => _error = problem == null ? '' : desktop.l(problem));
    if (problem != null) return;
    final kept = shortcut == desktop.prefs.text('shortcutHandsFree');
    final works = kept || await desktop.save({'shortcutHandsFree': shortcut});
    if (mounted && works) setState(() => _confirmed = true);
  }

  @override
  Widget build(BuildContext context) {
    final Desktop(:l, :prefs, :health) = desktop;
    final saved = prefs.text('shortcutHandsFree');
    final colors = context.colorScheme;
    final held = codes.isNotEmpty;
    final accent = held
        ? colors.primary
        : _confirmed
        ? colors.onSuccessContainer
        : colors.primary;
    return Column(
      children: [
        _Heading(
          l('welcome.hotkeyTitle'),
          text: _confirmed
              ? l('welcome.hotkeyConfirmed')
              : l('welcome.hotkeyPrompt', {
                  'key': shortcutName(desktop, saved),
                }),
        ),
        Semantics(
          liveRegion: true,
          child: AnimatedContainer(
            duration: context.motionDuration(const Duration(milliseconds: 150)),
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
            decoration: BoxDecoration(
              color: held ? accent : accent.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: accent.withValues(alpha: 0.4),
                width: 2,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                if (_confirmed && !held)
                  GlyphIcon(Glyphs.check, size: 20, color: accent),
                Flexible(
                  child: Text(
                    shortcutName(desktop, held ? codes.join('+') : saved),
                    textAlign: TextAlign.center,
                    style: AppTextStyle.headline
                        .of(context)
                        .copyWith(color: held ? colors.onPrimary : accent),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        _Keyboard(
          mac: health.mac,
          active: held ? codes.toSet() : saved.split('+').toSet(),
        ),
        const SizedBox(height: 14),
        if (_error.isNotEmpty)
          Text(
            _error,
            textAlign: TextAlign.center,
            style: AppTextStyle.footnote
                .of(context)
                .copyWith(color: colors.error),
          ),
      ],
    );
  }
}

/// The bottom two rows of a keyboard, to show which side a key is on.
class _Keyboard extends StatelessWidget {
  const _Keyboard({required this.mac, required this.active});

  final bool mac;
  final Set<String> active;

  static const _letters = [
    'ShiftLeft',
    'KeyZ', 'KeyX', 'KeyC', 'KeyV', 'KeyB', 'KeyN', 'KeyM', //
    'Comma', 'Period', 'Slash',
    'ShiftRight',
  ];
  static const _macRow = [
    'Fn', 'ControlLeft', 'AltLeft', 'MetaLeft', //
    'Space', 'MetaRight', 'AltRight',
  ];
  static const _windowsRow = [
    'ControlLeft', 'MetaLeft', 'AltLeft', //
    'Space', 'AltRight', 'ControlRight',
  ];

  String _legend(Desktop desktop, String code) =>
      switch (code.replaceFirst(RegExp(r'(Left|Right)$'), '')) {
        'Control' => mac ? '⌃' : 'Ctrl',
        'Meta' => mac ? '⌘' : 'Win',
        'Alt' => mac ? '⌥' : 'Alt',
        'Shift' => mac ? '⇧' : 'Shift',
        'Space' => desktop.l('keyName.Space'),
        'Comma' => '<',
        'Period' => '>',
        'Slash' => '?',
        'Fn' => 'fn',
        final name => name.replaceFirst('Key', ''),
      };

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final colors = context.colorScheme;
    final rows = [_letters, mac ? _macRow : _windowsRow];
    if (!rows.any((row) => row.any(active.contains))) {
      return const SizedBox.shrink();
    }
    return ExcludeSemantics(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: ShapeDecoration(
          color: context.raisedSurfaceLevel.colorOf(colors),
          shape: AppShape.all(AppCorner.listGroup),
        ),
        child: Column(
          spacing: 5,
          children: [
            for (final row in rows)
              Row(
                spacing: 4,
                children: [
                  for (final code in row)
                    Expanded(
                      flex: code == 'Space'
                          ? 40
                          : code.startsWith('Shift')
                          ? 19
                          : 10,
                      child: Container(
                        height: 30,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: active.contains(code)
                              ? colors.primary
                              : colors.onSurface.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          _legend(desktop, code),
                          maxLines: 1,
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(
                                color: active.contains(code)
                                    ? colors.onPrimary
                                    : colors.onSurface,
                              ),
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Sets up what recognizes speech, and lets the person try it.
class _Try extends StatelessWidget {
  const _Try();

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :prefs, :health, :localModel) = desktop;
    final local = prefs.text('workMode') == 'local';
    final saved = prefs.text('shortcutHandsFree');
    final installed = localModel != null && localModel['installed'] == true;
    final service = desktop.speechService;
    final ready =
        saved.isNotEmpty &&
        health.keys &&
        (!health.mac || health.microphone) &&
        (local
            ? installed
            : service != null && desktop.missing(service).isEmpty);
    return Column(
      children: [
        _Heading(l('welcome.tryTitle')),
        AnimatedSections(
          children: [
            SettingSection(
              rows: [
                SegmentsRow(
                  title: l('workMode.title'),
                  width: 280,
                  segments: [
                    ('local', l('mode.local${health.mac ? 'Mac' : ''}')),
                    ('cloud_api', l('mode.cloudApi')),
                  ],
                  value: local ? 'local' : 'cloud_api',
                  onChanged: (mode) => desktop.save({'workMode': mode}),
                ),
                if (local && localModel != null && !installed)
                  _Download(key: const ValueKey('download'), model: localModel),
              ],
            ),
            if (!local)
              const ServiceSection(ServiceKind.asr, key: ValueKey('services')),
            if (health.mac && !(health.keys && health.microphone))
              const PermissionSection(key: ValueKey('permissions')),
            if (saved.isEmpty)
              SettingSection(
                key: const ValueKey('shortcut'),
                rows: [
                  ShortcutRow(
                    name: 'shortcutHandsFree',
                    title: l('settings.shortcuts.handsFree'),
                  ),
                ],
              ),
            if (ready)
              Padding(
                key: const ValueKey('try'),
                padding: const EdgeInsets.only(top: 20),
                child: TextField(
                  autofocus: true,
                  minLines: 3,
                  maxLines: 3,
                  decoration: InputDecoration(
                    hintText: l('welcome.testPlaceholder', {
                      'key': shortcutName(desktop, saved),
                    }),
                    hintMaxLines: 3,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _Download extends StatelessWidget {
  const _Download({super.key, required this.model});

  final Json model;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final id = model['id']! as String;
    return ValueListenableBuilder(
      valueListenable: desktop.download,
      builder: (context, download, _) {
        final bytes = download?['bytes'] as num? ?? 0;
        final total = download?['total'] as num? ?? 1;
        final running = download?['id'] == id;
        return SettingRow(
          title: modelName(desktop, model),
          subtitle: running
              ? '${(100 * bytes / (total < 1 ? 1 : total)).floor()}%'
              : modelSize(model['bytes']),
          trailing: running
              ? TextButton(
                  onPressed: () => desktop.model('pause', id),
                  child: Text(desktop.t('Pause', '暂停')),
                )
              : FilledButton(
                  onPressed: download != null
                      ? null
                      : () => desktop.model('download', id),
                  child: Text(
                    (model['partial'] as num? ?? 0) > 0
                        ? desktop.t('Resume', '继续')
                        : desktop.l('local.download'),
                  ),
                ),
        );
      },
    );
  }
}
