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
import '../backup/sheet.dart';
import '../backup/transfer.dart';
import '../core.dart';
import '../desktop.dart';
import '../files.dart';
import '../glyphs.dart';
import '../rows.dart';

class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  /// While a file is being read. Its question comes up when that is done, so
  /// nothing else may be asked by then.
  bool _importing = false;

  @override
  Widget build(BuildContext context) => SectionsView(
    children: [
      // One child, because a list drops those that scroll out of sight, and an
      // export with them.
      SectionColumn(
        children: [
          _LocalBackup(
            onImporting: (importing) => setState(() => _importing = importing),
          ),
          _DavBackup(importing: _importing),
        ],
      ),
    ],
  );
}

/// Settings and whole backups as files on this computer.
class _LocalBackup extends StatefulWidget {
  const _LocalBackup({required this.onImporting});

  final ValueChanged<bool> onImporting;

  @override
  State<_LocalBackup> createState() => _LocalBackupState();
}

class _LocalBackupState extends State<_LocalBackup> {
  /// Such as `export-full`. Only one runs at a time.
  String _task = '';
  Json? _progress;
  final _saved = <String, String>{};
  String _problem = '';

  Future<void> _export(Desktop desktop, String kind) async {
    if (_task.isNotEmpty) return;
    final Desktop(:core, :l) = desktop;
    final full = kind == 'full';
    final selection = full ? {'mode': 'full'} : await chooseExport(context);
    if (selection == null || !mounted || _task.isNotEmpty) return;
    setState(() {
      _task = 'export-$kind';
      _problem = '';
    });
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
      if (path == null || !mounted) return;
      _saved.remove(kind);
      if (full) {
        setState(() => _progress = {'phase': 'preparing', 'percent': 0});
        progress = core.events
            .where((event) => event.name == 'backup-export-progress')
            .listen((event) {
              if (mounted) setState(() => _progress = event.payload! as Json);
            });
      }
      await core.call('backup_export', {'path': path, 'selection': selection});
      _saved[kind] = path;
    } catch (failure) {
      _problem = l('backup.exportFailed', {
        'message': transferError(desktop, failure),
      });
    } finally {
      unawaited(progress?.cancel());
      _task = '';
      _progress = null;
      if (mounted) setState(() {});
    }
  }

  Future<void> _import(Desktop desktop, String kind) async {
    if (_task.isNotEmpty) return;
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
    if (!mounted || desktop.page.value != AppPage.backup) {
      return cancelBackup(desktop, backup);
    }
    await reviewBackup(context, desktop, backup);
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l) = desktop;
    return SettingSection(
      footer: l('backup.desc'),
      rows: [
        for (final (kind, glyph) in [
          ('config', AppGlyphs.sliders),
          ('full', AppGlyphs.backupRestore),
        ]) ...[
          SettingRow(
            glyph: glyph,
            title: l('backup.${kind}Title'),
            subtitle: l('backup.${kind}Desc'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: _task.isEmpty
                      ? () => _export(desktop, kind)
                      : null,
                  child: Text(
                    l(
                      _task != 'export-$kind'
                          ? 'backup.export'
                          : kind == 'full'
                          ? 'backup.packing'
                          : 'backup.exporting',
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _task.isEmpty
                      ? () => _import(desktop, kind)
                      : null,
                  child: Text(
                    l(
                      _task == 'import-$kind'
                          ? 'backup.importing'
                          : 'backup.import',
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_progress case final progress? when kind == 'full')
            _ProgressRow(
              title: l('backup.status.${progress['phase']}'),
              label: l('backup.fullProgressAria'),
              note: progress['phase'] == 'packingAudio'
                  ? l('backup.fileProgress', {
                      'done': progress['processedFiles']!,
                      'total': progress['totalFiles']!,
                      'doneBytes': readableBytes(
                        progress['processedBytes']! as int,
                      ),
                      'totalBytes': readableBytes(
                        progress['totalBytes']! as int,
                      ),
                    })
                  : l('backup.pleaseWait'),
              percent: progress['percent']! as int,
            )
          else if (_saved[kind] case final path?)
            SettingRow(
              glyph: AppGlyphs.checkCircle,
              title: l('backup.savedToLabel'),
              subtitle: path,
              trailing: IconButton(
                tooltip: l('backup.openFolder'),
                onPressed: () => desktop.core
                    .call('reveal_file_in_folder', {'filePath': path})
                    .catchError(desktop.error),
                icon: const GlyphIcon(AppGlyphs.openExternal),
              ),
            ),
        ],
        if (_problem.isNotEmpty) WarningRow(_problem),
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
    final last = prefs.json['webdav.lastResult'] as Json?;
    final running = _progress != null || _action == 'backup';
    final failure = last?['error'] as String? ?? '';
    return SettingSection(
      title: l('webdav.title'),
      footer: l('webdav.desc'),
      rows: [
        if (known)
          SettingRow(
            glyph: AppGlyphs.openExternal,
            title: (settings.confirmed ?? settings.url)
                .replaceFirst(RegExp('^https://', caseSensitive: false), '')
                .replaceFirst(RegExp(r'/+$'), ''),
            subtitle: _summary(desktop, settings, last),
            trailing: _state(context, desktop, last),
          ),
        if (_progress case final progress?)
          _ProgressRow(
            title: _phase(desktop, progress),
            label: l('webdav.progressAria'),
            percent: progress['percent']! as int,
          )
        else if (_problem.isNotEmpty)
          WarningRow(_problem)
        else if (known && !running && failure.isNotEmpty)
          WarningRow(davError(desktop, failure, settings.url))
        else if (known && last?['cleanupFailed'] == true)
          WarningRow(
            t(
              'Backup complete, but some old copies could not be removed.',
              '备份已完成，但未能清理部分旧备份。',
            ),
          ),
        if (allowed) ...[
          ToggleRow(
            glyph: AppGlyphs.clock,
            title: l('webdav.autoLabel'),
            value: settings.enabled,
            onChanged: _busy ? null : (_) => _run(desktop, 'toggle'),
          ),
          ActionRow(
            glyph: AppGlyphs.send,
            title: l(running ? 'webdav.backingUp' : 'webdav.backupNow'),
            onTap: _busy ? null : () => _run(desktop, 'backup'),
          ),
        ],
        if (known)
          ActionRow(
            glyph: AppGlyphs.backupRestore,
            title: l('webdav.restore'),
            onTap: _busy || widget.importing || !settings.hasPassword(prefs)
                ? null
                : () => _restore(desktop, settings),
          ),
        ActionRow(
          glyph: AppGlyphs.settings,
          title: l(allowed ? 'webdav.settingsTitle' : 'webdav.configure'),
          onTap: _busy || widget.importing
              ? null
              : () {
                  setState(() => _problem = '');
                  editDavSettings(context, desktop);
                },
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

  Widget _state(BuildContext context, Desktop desktop, Json? last) {
    final colors = context.colorScheme;
    if (_progress case final progress?) {
      return RowValue('${progress['percent']}%');
    }
    final (name, color) = switch (last?['ok']) {
      true => ('ok', colors.onSuccessContainer),
      false => ('failed', colors.onWarningContainer),
      _ => ('never', null),
    };
    return RowValue(desktop.l('webdav.state.$name'), color: color);
  }
}

class _ProgressRow extends StatelessWidget {
  const _ProgressRow({
    required this.title,
    required this.label,
    this.note,
    required this.percent,
  });

  final String title;

  /// What screen readers call the bar.
  final String label;
  final String? note;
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
          if (note case final note?) RowValue(note),
        ],
      ),
    ),
  );
}
