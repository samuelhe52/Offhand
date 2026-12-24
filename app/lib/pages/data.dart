import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../backup/dav.dart';
import '../backup/dav_browse.dart';
import '../backup/dav_settings.dart';
import '../backup/export.dart';
import '../backup/review.dart';
import '../backup/rows.dart';
import '../backup/transfer.dart';
import '../core.dart';
import '../desktop.dart';
import '../files.dart';
import '../glyphs.dart';
import '../rows.dart';
import '../shell/page.dart';

/// How long dictations, recordings and logs stay on this computer, and copies
/// of them elsewhere.
class DataPage extends StatefulWidget {
  const DataPage({super.key});

  @override
  State<DataPage> createState() => _DataPageState();
}

class _DataPageState extends State<DataPage> {
  /// While a file is being read. Its question comes up when that is done, so
  /// nothing else may be asked by then.
  bool _importing = false;

  @override
  Widget build(BuildContext context) => AppPageView(
    AppPage.data,
    sections: [
      const _Kept(),
      _LocalBackup(
        onImporting: (importing) => setState(() => _importing = importing),
      ),
      _DavBackup(importing: _importing),
    ],
  );
}

/// Every length of time that recordings and logs can be kept, in days.
const _lengths = {7: '7d', 15: '15d', 30: '1m', 90: '3m', -1: 'forever'};

String _length(Desktop desktop, int days) => switch (_lengths[days]) {
  final String name => desktop.l('settings.retention.$name'),
  // Set by hand, or by an old version.
  null => desktop.t('$days days', '$days 天'),
};

class _Kept extends StatelessWidget {
  const _Kept();

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :l) = desktop;
    final history = prefs.flag('historyEnabled');
    OptionsRow<int> length(String name, String title, List<int> choices) {
      final days = prefs.number(name);
      return OptionsRow(
        key: ValueKey(name),
        title: title,
        options: [
          for (final choice in {...choices, days})
            (choice, _length(desktop, choice)),
        ],
        value: days,
        onChanged: (days) => desktop.save({name: days}),
      );
    }

    return SettingSection(
      title: l('settings.storage.dictations'),
      rows: [
        PrefToggle('historyEnabled', title: l('settings.history.title')),
        if (history)
          PrefToggle(
            'audioRetentionEnabled',
            key: const ValueKey('audio'),
            title: l('settings.audio.title'),
          ),
        if (history && prefs.flag('audioRetentionEnabled'))
          length(
            'audioRetentionDays',
            l('settings.audio.retentionLabel'),
            const [7, 30, 90, -1],
          ),
        length('logRetentionDays', l('settings.log.title'), const [
          7,
          15,
          30,
          90,
        ]),
      ],
    );
  }
}

/// The page shows a [problem] itself, but only to someone who looks at it.
void _tellElsewhere(Desktop desktop, String problem) {
  if (desktop.page.value != AppPage.data) desktop.error(problem);
}

/// Settings and whole backups as files on this computer.
class _LocalBackup extends StatefulWidget {
  const _LocalBackup({required this.onImporting});

  final ValueChanged<bool> onImporting;

  @override
  State<_LocalBackup> createState() => _LocalBackupState();
}

class _LocalBackupState extends State<_LocalBackup> {
  /// Such as `import-full`. Only one runs at a time, and no import during an
  /// export.
  String _task = '';
  String _problem = '';

  Future<void> _export(Desktop desktop, String kind) async {
    if (_task.isNotEmpty || desktop.export.value != null) return;
    final Desktop(:core, :l) = desktop;
    final full = kind == 'full';
    final selection = full ? {'mode': 'full'} : await chooseExport(context);
    if (selection == null || !mounted || desktop.export.value != null) return;
    setState(() => _problem = '');
    desktop.export.value = (kind: kind, progress: null);
    StreamSubscription<Object?>? progress;
    try {
      final stamp = DateTime.now().toUtc().toIso8601String().substring(0, 19);
      final extension = full ? 'zip' : 'json';
      final path = await Files.save(
        title: l('backup.${kind}Title'),
        name:
            'offhand-${full ? 'backup' : 'config'}-'
            '${stamp.replaceAll(RegExp('[T:]'), '-')}.$extension',
        extensions: [extension],
      );
      if (path == null) return;
      if (full) {
        void show(Json progress) =>
            desktop.export.value = (kind: kind, progress: progress);
        show({'phase': 'preparing', 'percent': 0});
        progress = core.events
            .where((event) => event.name == 'backup-export-progress')
            .listen((event) => show(event.payload! as Json));
      }
      await core.call('backup_export', {'path': path, 'selection': selection});
      desktop.saved(path);
    } catch (failure) {
      _problem = l('backup.exportFailed', {
        'message': transferError(desktop, failure),
      });
      _tellElsewhere(desktop, _problem);
    } finally {
      unawaited(progress?.cancel());
      desktop.export.value = null;
      if (mounted) setState(() {});
    }
  }

  Future<void> _import(Desktop desktop, String kind) async {
    if (_task.isNotEmpty || desktop.export.value != null) return;
    final Desktop(:core, :l) = desktop;
    setState(() {
      _task = 'import-$kind';
      _problem = '';
    });
    widget.onImporting(true);
    Json? backup;
    try {
      final chosen = await Files.open(
        title: l('backup.${kind}Title'),
        extensions: [kind == 'full' ? 'zip' : 'json'],
      );
      if (chosen.isEmpty || !mounted) return;
      backup =
          await core.call('backup_inspect', {'path': chosen.first}) as Json;
    } catch (failure) {
      _problem = l('backup.importFailed', {
        'message': transferError(desktop, failure),
      });
      _tellElsewhere(desktop, _problem);
    } finally {
      _task = '';
      if (mounted) {
        setState(() {});
        widget.onImporting(false);
      }
    }
    if (backup == null) return;
    // Reading a large file takes a while. Nobody expects the question on
    // another page.
    if (!mounted || desktop.page.value != AppPage.data) {
      return cancelBackup(desktop, backup);
    }
    await reviewBackup(context, desktop, backup);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: Desktop.of(context).export,
    builder: (context, export, _) => _build(
      Desktop.of(context),
      export == null ? _task : 'export-${export.kind}',
      export?.progress,
    ),
  );

  Widget _build(Desktop desktop, String task, Json? progress) {
    final Desktop(:l) = desktop;
    return SettingSection(
      title: l('backup.local'),
      rows: [
        for (final kind in const ['config', 'full'])
          SettingRow(
            title: l('backup.${kind}Title'),
            trailingInset: blankAfterText,
            trailing: Row(
              key: ValueKey(task),
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                for (final (action, work) in [
                  ('export', _export),
                  ('import', _import),
                ])
                  TextButton(
                    onPressed: task.isEmpty ? () => work(desktop, kind) : null,
                    child: task == '$action-$kind'
                        ? const ActivityIndicator(size: 16)
                        : Text(l('backup.$action')),
                  ),
              ],
            ),
          ),
        if (progress != null)
          _ProgressRow(
            key: const ValueKey('progress'),
            title: progress['phase'] == 'packingAudio'
                ? l('backup.fileProgress', {
                    'done': progress['processedFiles']!,
                    'total': progress['totalFiles']!,
                    'doneBytes': readableBytes(
                      progress['processedBytes']! as int,
                    ),
                    'totalBytes': readableBytes(progress['totalBytes']! as int),
                  })
                : l('backup.status.${progress['phase']}'),
            label: l('backup.fullProgressAria'),
            percent: progress['percent']! as int,
          ),
        if (_problem.isNotEmpty)
          WarningRow(key: const ValueKey('problem'), _problem),
      ],
    );
  }
}

/// Backups to the person's own online storage.
class _DavBackup extends StatefulWidget {
  const _DavBackup({required this.importing});

  final bool importing;

  @override
  State<_DavBackup> createState() => _DavBackupState();
}

class _DavBackupState extends State<_DavBackup> {
  StreamSubscription<Object?>? _events;
  Json? _progress;

  /// `backup` or `toggle` while that runs.
  String _action = '';
  String _problem = '';

  bool get _busy => _action.isNotEmpty || _progress != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_events == null) unawaited(_watch(Desktop.of(context)));
  }

  @override
  void dispose() {
    unawaited(_events?.cancel());
    super.dispose();
  }

  /// Listens before asking, so that a backup already running is not missed.
  Future<void> _watch(Desktop desktop) async {
    var changed = false;
    _events = desktop.core.events
        .where((event) => event.name == 'webdav-backup-progress')
        .listen((event) {
          changed = true;
          setState(() {
            _progress = event.payload as Json?;
            if (_progress != null) _problem = '';
          });
        });
    try {
      final current = await desktop.core.call('webdav_progress') as Json?;
      if (mounted && !changed) setState(() => _progress = current);
    } catch (failure) {
      desktop.error(failure);
    }
  }

  Future<void> _run(Desktop desktop, String action) async {
    if (_busy) return;
    setState(() {
      _action = action;
      _problem = '';
    });
    final settings = DavSettings.of(desktop.prefs);
    try {
      if (action == 'backup') {
        await desktop.core.call('webdav_backup_now');
      } else {
        await configureDav(desktop, settings..enabled = !settings.enabled);
      }
    } catch (failure) {
      _problem = davError(desktop, failure, settings.url);
      _tellElsewhere(desktop, _problem);
    }
    if (mounted) setState(() => _action = '');
  }

  Future<void> _restore(Desktop desktop, DavSettings settings) async {
    setState(() => _problem = '');
    final backup = await chooseDavBackup(context, desktop, settings);
    if (backup == null) return;
    if (!mounted) return cancelBackup(desktop, backup);
    await reviewBackup(context, desktop, backup);
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :t, :prefs) = desktop;
    final settings = DavSettings.of(prefs);
    final allowed = settings.confirmed != null;
    final known = settings.url.isNotEmpty;
    final last = prefs['webdav.lastResult'] as Json?;
    final running = _progress != null || _action == 'backup';
    final failure = last?['error'] as String? ?? '';
    void set() {
      setState(() => _problem = '');
      editDavSettings(context, desktop);
    }

    final locked = _busy || widget.importing;
    final problem = _problem.isNotEmpty
        ? _problem
        : !known || running
        ? ''
        : failure.isNotEmpty
        ? davError(desktop, failure, settings.url)
        : last?['cleanupFailed'] == true
        ? t(
            'Backed up, but some old copies could not be removed',
            '备份已完成，但未能清理部分旧备份',
          )
        : '';
    return SettingSection(
      title: l('webdav.title'),
      rows: [
        if (!known)
          SettingRow(
            key: const ValueKey('add'),
            glyph: AppGlyphs.add,
            title: l('webdav.configure'),
            onTap: set,
          ),
        if (known)
          SettingRow(
            key: const ValueKey('server'),
            title: (settings.confirmed ?? settings.url)
                .replaceFirst(RegExp('^https://', caseSensitive: false), '')
                .replaceFirst(RegExp(r'/+$'), ''),
            subtitle: problem.isNotEmpty
                ? problem
                : _summary(desktop, settings, last),
            problem: problem.isNotEmpty,
            trailingInset: blankAfterButton(context, AppGlyphs.edit),
            trailing: IconButton(
              tooltip: l('webdav.settingsTitle'),
              onPressed: locked ? null : set,
              icon: const GlyphIcon(AppGlyphs.edit),
            ),
            onTap: locked ? null : set,
          ),
        if (_progress case final progress?)
          _ProgressRow(
            key: const ValueKey('progress'),
            title: _phase(desktop, progress),
            label: l('webdav.progressAria'),
            percent: progress['percent']! as int,
          ),
        if (allowed)
          ToggleRow(
            key: const ValueKey('automatic'),
            title: l('webdav.autoLabel'),
            value: settings.enabled,
            onChanged: _busy ? null : (_) => _run(desktop, 'toggle'),
          ),
        if (allowed)
          ActionRow(
            key: const ValueKey('now'),
            title: l(running ? 'webdav.backingUp' : 'webdav.backupNow'),
            onTap: _busy ? null : () => _run(desktop, 'backup'),
          ),
        if (known)
          ActionRow(
            key: const ValueKey('restore'),
            title: l('webdav.restore'),
            onTap: locked || !settings.hasPassword(prefs)
                ? null
                : () => _restore(desktop, settings),
          ),
      ],
    );
  }

  static String _phase(Desktop desktop, Json progress) {
    final phase = '${progress['phase']}';
    final uploading = phase == 'uploading' || phase == 'verifying';
    return desktop.l('${uploading ? 'webdav' : 'backup'}.status.$phase');
  }

  String _summary(Desktop desktop, DavSettings settings, Json? last) {
    final Desktop(:l, :t) = desktop;
    final kind = switch ((settings.history, settings.audio)) {
      (true, true) => 'all',
      (true, false) => 'configHistory',
      (false, true) => 'configAudio',
      _ => 'config',
    };
    final interval = davIntervals
        .where((interval) => interval.$1 == settings.hours)
        .firstOrNull;
    return [
      if (settings.confirmed == null)
        t('Backups are off', '未开启备份')
      else
        l('webdav.summary.$kind'),
      if (settings.enabled && interval != null)
        l('webdav.interval.${interval.$2}'),
      if (last != null)
        DateFormat.MMMd(desktop.locale)
            .add_jm()
            .format(DateTime.fromMillisecondsSinceEpoch(last['at']! as int)),
      if (last?['ok'] == true) readableBytes(last!['bytes']! as int),
    ].join(' · ');
  }
}

class _ProgressRow extends StatelessWidget {
  const _ProgressRow({
    super.key,
    required this.title,
    required this.label,
    required this.percent,
  });

  final String title;

  /// What screen readers call the bar.
  final String label;
  final int percent;

  @override
  Widget build(BuildContext context) => DecorationListItem(
    title: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: context.listSubtitleStyle)),
              RowValue('$percent%'),
            ],
          ),
          Semantics(
            label: label,
            value: '$percent%',
            child: LinearProgressIndicator(value: percent / 100),
          ),
        ],
      ),
    ),
  );
}
