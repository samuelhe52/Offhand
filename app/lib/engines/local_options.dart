import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../fields.dart';
import '../files.dart';
import '../glyphs.dart';
import '../rows.dart';
import 'local_models.dart';

/// What few people change: where the local models run, how long they stay in
/// memory, and where they come from and are kept.
class LocalOptions extends StatefulWidget {
  const LocalOptions({
    super.key,
    required this.devices,
    required this.locked,
    required this.hold,
  });

  /// The graphics cards found, or null while that is unknown.
  final List<String>? devices;
  final bool locked;
  final Hold hold;

  @override
  State<LocalOptions> createState() => _LocalOptionsState();
}

class _LocalOptionsState extends State<LocalOptions> {
  static const _times = [600, 1800, 3600, 14400];

  late Desktop _desktop;
  bool _open = false;

  /// Where the models are kept.
  ({String current, String usual})? _folder;
  bool _asked = false;
  bool _moving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _desktop = Desktop.of(context);
    if (!_asked) _ask('get');
    _asked = true;
  }

  Future<void> _setIdle(int? seconds) async {
    if (!await _desktop.save({'localAsr.unloadIdleSeconds': seconds})) return;
    await _desktop.refreshHealth().catchError(_desktop.error);
  }

  String _duration(int seconds) => [
    for (final (amount, unit) in [
      (seconds ~/ 3600, _desktop.t('h', '小时')),
      (seconds ~/ 60 % 60, _desktop.t('min', '分钟')),
      (seconds % 60, _desktop.t('s', '秒')),
    ])
      if (amount > 0) '$amount $unit',
  ].join(' ');

  Future<void> _ask(String action, [String? path]) async {
    try {
      final reply = await _desktop.core.call('model_folder', {
        'action': action,
        'path': ?path,
      }) as Map<String, Object?>;
      if (!mounted) return;
      setState(
        () => _folder = (
          current: reply['current']! as String,
          usual: reply['default']! as String,
        ),
      );
    } catch (failure) {
      _desktop.error(failure);
    }
  }

  bool get _locked => widget.locked || _desktop.download.value != null;

  /// Moves the models to a folder the person picks, or back.
  Future<void> _change({bool reset = false}) async {
    final Desktop(:l) = _desktop;
    String? path;
    if (!reset) {
      try {
        path = await Files.folder(title: l('local.pickDirTitle'));
      } catch (failure) {
        return _desktop.error(failure);
      }
      if (path == null || path == _folder?.current || !mounted) return;
    }
    final agreed = await confirm(
      context,
      title: l(
        reset ? 'local.restoreDefaultTitle' : 'local.changeLocationTitle',
      ),
      message:
          '${l('local.newLocation', {'dir': path ?? _folder!.usual})}\n\n'
          '${l('local.migrateNote')}',
      action: l('common.confirm'),
      destructive: false,
    );
    // A dictation or a download may have started in the meantime.
    if (!agreed || !mounted || _locked) return;
    await widget.hold(() async {
      setState(() => _moving = true);
      await _ask(reset ? 'reset' : 'move', path);
      try {
        await Future.wait([_desktop.weights(), _desktop.refreshHealth()]);
      } catch (failure) {
        _desktop.error(failure);
      }
      if (mounted) setState(() => _moving = false);
    });
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _desktop.download,
    builder: (context, _, _) => SettingSection(
      rows: [
        SettingRow(
          title: _desktop.l('voiceEngine.advanced'),
          end: Glyphs.chevronDown,
          turned: _open,
          onTap: () => setState(() => _open = !_open),
        ),
        if (_open) ..._rows(context),
      ],
    ),
  );

  List<Widget> _rows(BuildContext context) {
    final Desktop(:l, :t, :prefs) = _desktop;
    final devices = widget.devices;
    final accelerator = prefs.text('localAsr.accelerator');
    final idle = prefs['localAsr.unloadIdleSeconds'] as int?;
    return [
      OptionsRow(
        key: const ValueKey('accelerator'),
        title: l('local.backendTitle'),
        options: [('auto', l('common.auto')), ('cpu', 'CPU'), ('gpu', 'GPU')],
        value: accelerator,
        onChanged: widget.locked
            ? null
            : (id) => _desktop.save({'localAsr.accelerator': id}),
      ),
      if (devices != null && devices.length > 1 && accelerator != 'cpu')
        OptionsRow(
          key: const ValueKey('device'),
          title: l('local.gpuDeviceTitle'),
          options: [
            ('', l('local.gpuDeviceAuto')),
            for (final device in devices) (device, device),
          ],
          value: prefs.text('localAsr.gpuDevice'),
          onChanged: widget.locked
              ? null
              : (device) => _desktop.save({'localAsr.gpuDevice': device}),
        ),
      OptionsRow<int?>(
        key: const ValueKey('memory'),
        title: l('local.unloadTitle'),
        options: [
          (null, l('local.unload.never')),
          (0, t('After each use', '每次使用后')),
          for (final seconds in {
            ..._times,
            // Earlier versions took any time.
            if (idle != null && idle > 0) idle,
          }.toList()..sort())
            (seconds, _duration(seconds)),
        ],
        value: idle,
        onChanged: _setIdle,
      ),
      const DownloadSourceRow(key: ValueKey('source')),
      if (_folder case final folder?)
        SettingRow(
          key: const ValueKey('folder'),
          title: l('local.storageTitle'),
          subtitle: folder.current,
          trailingInset: blankAfterButton(context, AppGlyphs.folder),
          trailing: Row(
            key: ValueKey(_locked || _moving),
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              if (folder.current != folder.usual)
                TextButton(
                  onPressed: _locked ? null : () => _change(reset: true),
                  child: Text(l('local.restoreDefault')),
                ),
              TextButton(
                onPressed: _locked ? null : _change,
                child: _moving
                    ? const ActivityIndicator(size: 16)
                    : Text(l('local.changeLocation')),
              ),
              IconButton(
                tooltip: l('local.openModelFolder'),
                onPressed: () => openModelFolder(_desktop),
                icon: const GlyphIcon(AppGlyphs.folder),
              ),
            ],
          ),
        ),
    ];
  }
}
