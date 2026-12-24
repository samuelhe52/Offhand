import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../fields.dart';
import '../files.dart';
import '../glyphs.dart';
import '../rows.dart';
import 'languages.dart';
import 'local_models.dart';

/// Language, processor and memory of the local models.
class LocalOptions extends StatefulWidget {
  const LocalOptions({
    super.key,
    required this.devices,
    required this.devicesFailed,
    required this.locked,
  });

  /// The graphics cards found, or null while that is unknown.
  final List<String>? devices;
  final bool devicesFailed;
  final bool locked;

  @override
  State<LocalOptions> createState() => _LocalOptionsState();
}

class _LocalOptionsState extends State<LocalOptions> {
  static const _presets = {
    600: 'local.unload.10m',
    1800: 'local.unload.30m',
    3600: 'local.unload.1h',
  };

  /// Stands for a time of one's own in the menu.
  static const _custom = -1;
  bool _editing = false;

  Future<void> _setIdle(Desktop desktop, int? seconds) async {
    if (!await desktop.save({'localAsr.unloadIdleSeconds': seconds})) return;
    if (mounted) setState(() => _editing = false);
    await desktop.refreshHealth().catchError(desktop.error);
  }

  String _duration(Desktop desktop, int seconds) {
    if (_presets[seconds] case final preset?) return desktop.l(preset);
    return [
      for (final (amount, unit) in [
        (seconds ~/ 3600, desktop.t('h', '时')),
        (seconds ~/ 60 % 60, desktop.t('min', '分')),
        (seconds % 60, desktop.t('s', '秒')),
      ])
        if (amount > 0) '$amount $unit',
    ].join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :t, :prefs) = desktop;
    final devices = widget.devices;
    final backend = widget.devicesFailed
        ? ('CheckFailed', 'Error')
        : devices == null
        ? ('Checking', 'Loading')
        : devices.isEmpty
        ? ('CpuOnly', 'Cpu')
        : ('GpuReady', 'Gpu');
    final accelerator = prefs.text('localAsr.accelerator', 'auto');
    final idle = prefs.json['localAsr.unloadIdleSeconds'] as int?;
    final languages =
        (desktop.localModel?['languages'] as List?)?.cast<String>() ?? const [];
    return SettingSection(
      rows: [
        OptionsRow(
          glyph: AppGlyphs.language,
          title: l('local.languageTitle'),
          subtitle: l('local.languageNote'),
          options: [
            ('auto', l('common.auto')),
            for (final code in languages) (code, languageName(desktop, code)),
          ],
          value: prefs.text('localAsr.language', 'auto'),
          onChanged: (code) => desktop.save({'localAsr.language': code}),
        ),
        OptionsRow(
          glyph: AppGlyphs.speed,
          title: l('local.backendTitle'),
          subtitle:
              '${l('local.backend${backend.$1}')} · '
              '${l('local.backendHint${backend.$2}')}',
          options: [('auto', l('common.auto')), ('cpu', 'CPU'), ('gpu', 'GPU')],
          value: accelerator,
          onChanged: widget.locked
              ? null
              : (id) => desktop.save({'localAsr.accelerator': id}),
        ),
        if (devices != null && devices.isNotEmpty && accelerator != 'cpu')
          OptionsRow(
            glyph: AppGlyphs.bolt,
            title: l('local.gpuDeviceTitle'),
            subtitle: l('local.gpuDeviceHint'),
            options: [
              ('', l('local.gpuDeviceAuto')),
              for (final device in devices) (device, device),
            ],
            value: prefs.text('localAsr.gpuDevice'),
            onChanged: widget.locked
                ? null
                : (device) => desktop.save({'localAsr.gpuDevice': device}),
          ),
        OptionsRow<int?>(
          glyph: AppGlyphs.clock,
          title: l('local.unloadTitle'),
          subtitle: [
            l('local.unloadDesc'),
            idle == null
                ? l('local.unloadNever')
                : idle == 0
                ? t('Now: memory is released after each use.', '当前：每次使用后释放内存。')
                : l('local.unloadAfter', {
                    'duration': _duration(desktop, idle),
                  }),
          ].join('\n'),
          options: [
            (null, l('local.unload.never')),
            (0, t('After each use', '每次使用后')),
            for (final seconds in {
              ..._presets.keys,
              if (idle != null && idle > 0) idle,
            })
              (seconds, _duration(desktop, seconds)),
            (_custom, t('Custom…', '自定义…')),
          ],
          value: _editing ? _custom : idle,
          onChanged: (seconds) => seconds == _custom
              ? setState(() => _editing = true)
              : _setIdle(desktop, seconds),
        ),
        if (_editing)
          _TimeRow(
            seconds: idle == null || idle == 0 ? 600 : idle,
            onCancel: () => setState(() => _editing = false),
            onSave: (seconds) => _setIdle(desktop, seconds),
          ),
      ],
    );
  }
}

/// Hours, minutes and seconds.
class _TimeRow extends StatefulWidget {
  const _TimeRow({
    required this.seconds,
    required this.onCancel,
    required this.onSave,
  });

  final int seconds;
  final VoidCallback onCancel;
  final ValueChanged<int> onSave;

  @override
  State<_TimeRow> createState() => _TimeRowState();
}

class _TimeRowState extends State<_TimeRow> {
  late final _parts = [
    for (final amount in [
      widget.seconds ~/ 3600,
      widget.seconds ~/ 60 % 60,
      widget.seconds % 60,
    ])
      TextEditingController(text: '$amount'),
  ];

  /// Null unless every field is filled in and the time is allowed.
  int? get _seconds {
    final [hours, minutes, seconds] = [
      for (final part in _parts) int.tryParse(part.text),
    ];
    if (hours == null || minutes == null || seconds == null) return null;
    if (minutes > 59 || seconds > 59) return null;
    final total = hours * 3600 + minutes * 60 + seconds;
    return total < 1 || total > Duration.secondsPerDay ? null : total;
  }

  @override
  void dispose() {
    for (final part in _parts) {
      part.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Desktop(:l, :t) = Desktop.of(context);
    final seconds = _seconds;
    return DecorationListItem(
      title: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final (part, unit) in [
              (_parts[0], t('h', '时')),
              (_parts[1], t('min', '分')),
              (_parts[2], t('s', '秒')),
            ]) ...[
              SizedBox(
                width: 56,
                child: TextField(
                  controller: part,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(2),
                  ],
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) {
                    if (_seconds case final seconds?) widget.onSave(seconds);
                  },
                ),
              ),
              Text(unit),
            ],
            TextButton(
              onPressed: widget.onCancel,
              child: Text(l('common.cancel')),
            ),
            FilledButton(
              onPressed: seconds == null ? null : () => widget.onSave(seconds),
              child: Text(l('common.save')),
            ),
          ],
        ),
      ),
      subtitle: Text(
        t(
          'Choose 1 second to 24 hours. Changes apply to time already idle.',
          '范围为 1 秒到 24 小时，计入已经空闲的时间。',
        ),
      ),
    );
  }
}

/// Where the local models are kept.
class ModelStorage extends StatefulWidget {
  const ModelStorage({super.key, required this.locked, required this.hold});

  final bool locked;
  final Hold hold;

  @override
  State<ModelStorage> createState() => _ModelStorageState();
}

class _ModelStorageState extends State<ModelStorage> {
  late Desktop _desktop;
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
  Widget build(BuildContext context) {
    final Desktop(:l) = _desktop;
    final folder = _folder;
    return ValueListenableBuilder(
      valueListenable: _desktop.download,
      builder: (context, _, _) => SettingSection(
        title: l('local.storageTitle'),
        footer: l('local.storageHelp'),
        rows: [
          if (folder == null)
            SettingRow(
              glyph: AppGlyphs.sync,
              title: l('local.reload'),
              onTap: () => _ask('get'),
            )
          else ...[
            SettingRow(
              glyph: AppGlyphs.folder,
              title: folder.current,
              subtitle: folder.current == folder.usual
                  ? null
                  : l('local.storageCustom'),
              trailingInset: 8,
              trailing: IconButton(
                tooltip: l('local.openDir'),
                onPressed: () => openModelFolder(_desktop),
                icon: const GlyphIcon(AppGlyphs.openExternal),
              ),
            ),
            SettingRow(
              glyph: AppGlyphs.edit,
              title: l(_moving ? 'common.processing' : 'local.changeLocation'),
              onTap: _locked ? null : _change,
            ),
            if (folder.current != folder.usual)
              SettingRow(
                glyph: AppGlyphs.backupRestore,
                title: l('local.restoreDefault'),
                onTap: _locked ? null : () => _change(reset: true),
              ),
          ],
        ],
      ),
    );
  }
}
