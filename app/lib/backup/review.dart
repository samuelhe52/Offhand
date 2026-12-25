import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../customize/words.dart';
import '../desktop.dart';
import '../rows.dart';
import '../shortcuts.dart';
import '../editor.dart';
import 'rows.dart';
import 'transfer.dart';
import '../shell/panel.dart';

/// Lets go of a backup that was read and will not be imported.
Future<void> cancelBackup(Desktop desktop, Json backup) => desktop.core
    .call('backup_cancel', {'token': backup['token']})
    .catchError(desktop.error);

/// Shows what [backup], the answer of `backup_inspect` or `webdav_restore`,
/// would change, and imports it when the person agrees. The card stays when
/// somebody clicks beside it, because the download may have taken long and the
/// click may only have brought the window back.
Future<void> reviewBackup(
  BuildContext context,
  Desktop desktop,
  Json backup,
) async {
  final root = Navigator.of(context, rootNavigator: true);
  final done = await showPanel<Json>(
    context,
    ReviewSheet(desktop: desktop, backup: backup),
    stays: true,
  );
  if (done == null || !root.mounted) return;
  final folder = done['folder'] as String?;
  if (folder == null) {
    desktop.inform(desktop.l('configTransfer.importDone'));
    return;
  }
  await showFloatingDialog<void>(
    context: root.context,
    dismissible: false,
    child: _RecoveryFolder(folder: folder, path: done['path']! as String),
  );
}

/// Recordings that belong to no dictation in the backup.
String _apart(Desktop desktop) =>
    desktop.t('Recordings without a dictation', '没有对应听写的录音');

class _RecoveryFolder extends StatefulWidget {
  const _RecoveryFolder({required this.folder, required this.path});

  final String folder;
  final String path;

  @override
  State<_RecoveryFolder> createState() => _RecoveryFolderState();
}

class _RecoveryFolderState extends State<_RecoveryFolder> {
  bool _opening = false;
  String _problem = '';

  Future<void> _open(Desktop desktop) async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _problem = '';
    });
    try {
      await desktop.core.call('backup_open_folder', {'folder': widget.folder});
    } catch (failure) {
      _problem = transferError(desktop, failure);
    }
    if (mounted) setState(() => _opening = false);
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    return AlertDialog(
      title: desktop.l('configTransfer.importDone'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(desktop.t('Done', '完成')),
        ),
        TextButton(
          key: ValueKey(_opening),
          onPressed: _opening ? null : () => _open(desktop),
          child: Text(desktop.t('Open folder', '打开文件夹')),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Text(_apart(desktop)),
          if (_problem.isNotEmpty)
            Semantics(
              liveRegion: true,
              child: Text(
                _problem,
                style: TextStyle(color: context.colorScheme.onWarningContainer),
              ),
            ),
          Text(widget.path),
        ],
      ),
    );
  }
}

class ReviewSheet extends StatefulWidget {
  const ReviewSheet({super.key, required this.desktop, required this.backup});

  final Desktop desktop;
  final Json backup;

  @override
  State<ReviewSheet> createState() => _ReviewSheetState();
}

class _ReviewSheetState extends State<ReviewSheet> {
  bool _used = false;
  bool _busy = false;
  bool _acceptExpiry = false;
  String _problem = '';

  /// The days after which recordings go, when that is sooner than now.
  late final _retention = widget.backup['shorterRetention'] as int?;
  bool get _agreed => _retention == null || _acceptExpiry;

  @override
  void dispose() {
    if (!_used) unawaited(cancelBackup(widget.desktop, widget.backup));
    super.dispose();
  }

  Future<void> _apply() async {
    final desktop = widget.desktop;
    if (_used || desktop.busy || !_agreed) return;
    // The core takes a backup once, whether that succeeds or not.
    setState(() => _used = _busy = true);
    final Json done;
    try {
      done = await desktop.core.call('backup_apply', {
        'token': widget.backup['token'],
        // The microphone in use stays. The core only wants to hear which.
        'mic': widget.backup['mic'],
      }) as Json;
    } catch (failure) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _problem = desktop.l('backup.importFailed', {
          'message': transferError(desktop, failure),
        });
      });
      return;
    }
    if (mounted) Navigator.of(context).pop(done);
    await desktop.refreshHealth().catchError(desktop.error);
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :t) = desktop;
    final kind = widget.backup['kind'];
    final selected = kind == 'selected';
    return EditorPanel(
      phase: (_busy, _agreed),
      title: l(
        kind == 'archive'
            ? 'configTransfer.fullDataTitle'
            : 'configTransfer.importTitle',
      ),
      description: _source(desktop),
      busy: _busy,
      failed: _problem.isNotEmpty,
      status: _problem.isEmpty && desktop.busy && !_busy
          ? t('Finish recording first.', '请先结束录音。')
          : _problem,
      save: _problem.isNotEmpty
          ? null
          : l(
              _busy
                  ? 'backup.importing'
                  : selected
                  ? 'configTransfer.confirmImport'
                  : 'configTransfer.overwriteImport',
            ),
      onSave: _used || desktop.busy || !_agreed ? null : _apply,
      children: [
        SettingSection(
          footer: selected
              ? l('configTransfer.selectedImportDesc')
              : t(
                  'Everything else stays as it is. This cannot be undone.',
                  '其余内容保持不变。此操作无法撤销。',
                ),
          rows: _changes(context, desktop),
        ),
        if (_warnings(desktop) case final rows when rows.isNotEmpty)
          SettingSection(rows: rows),
        if (_retention case final days?)
          SettingSection(
            rows: [
              CheckRow(
                title: t(
                  'Delete recordings older than $days days',
                  '删除超过 $days 天的录音',
                ),
                subtitle: t(
                  'When Offhand next opens. Their text stays.',
                  '下次打开 Offhand 时删除，文字会保留。',
                ),
                value: _acceptExpiry,
                onChanged: _used
                    ? null
                    : (on) => setState(() => _acceptExpiry = on),
              ),
            ],
          ),
      ],
    );
  }

  /// Where the backup is from, and when it was made.
  String _source(Desktop desktop) {
    final backup = widget.backup;
    final date = DateTime.tryParse('${backup['exportedAt']}')?.toLocal();
    return [
      backup['remote'] == true ? 'WebDAV' : '${backup['file']}',
      if (date != null) DateFormat.yMMMd(desktop.locale).add_jm().format(date),
    ].join(' · ');
  }

  /// What will be different. What stays is not listed.
  List<Widget> _changes(BuildContext context, Desktop desktop) {
    final Desktop(:l, :t) = desktop;
    final backup = widget.backup;
    final selected = backup['kind'] == 'selected';
    final sections = (backup['sections']! as List).cast<Json>();
    final linked = backup['linked']! as int;
    final unlinked = backup['unlinked']! as int;

    Widget row(String title, String value, {bool replaces = false}) =>
        SettingRow(
          title: title,
          trailing: RowValue(
            value,
            color: replaces ? context.colorScheme.onWarningContainer : null,
          ),
        );
    String replaced(int count) => count > 0
        ? t('$count, replacing yours', '覆盖为 $count 项')
        : t('Cleared', '清空');

    return [
      for (final section in sections)
        if (selected ||
            section['kind'] != 'appSettings' ||
            section['total'] != 0)
          row(
            section['kind'] == 'history'
                ? l('nav.history')
                : l('configTransfer.${section['kind']}'),
            selected
                ? l('configTransfer.changeSummary', {
                    for (final part in ['added', 'updated', 'skipped'])
                      part: section[part]!,
                  })
                : replaced(section['total']! as int),
            replaces: !selected,
          ),
      if (sections.any((section) => section['kind'] == 'history'))
        row(l('webdav.includeAudio'), replaced(linked), replaces: true),
      if (unlinked > 0)
        row(
          _apart(desktop),
          t('$unlinked, in a new folder', '$unlinked 个，存入新文件夹'),
        ),
    ];
  }

  List<Widget> _warnings(Desktop desktop) {
    final Desktop(:l, :t) = desktop;
    final backup = widget.backup;
    final cleared =
        (backup['sections']! as List)
                .cast<Json>()
                .where((section) => section['kind'] == 'appSettings')
                .firstOrNull?['cleared']
            as int? ??
        0;
    final words = backup['hotwords']! as int;
    final shortcuts = (backup['shortcuts']! as List).cast<Json>();
    return [
      if (backup['kind'] == 'archive')
        WarningRow(l('configTransfer.rollbackHint')),
      if (backup['kind'] != 'selected' && backup['providers'] == true)
        WarningRow(
          t(
            'It sets which services hear and read you. Import only a file you '
                'trust.',
            '文件会更改处理语音和文字的服务，请仅导入可信文件。',
          ),
        ),
      if (cleared > 0)
        WarningRow(
          t(
            '$cleared service addresses are not safe. They and their API keys '
                'are left out.',
            '$cleared 个服务地址不安全，地址和 API Key 都不会导入。',
          ),
        ),
      if (words > wordLimit)
        WarningRow(
          l('configTransfer.hotwordLimitWarning', {
            'current': words,
            'limit': wordLimit,
          }),
        ),
      for (final shortcut in shortcuts)
        WarningRow(
          t(
            '${shortcutName(desktop, '${shortcut['attempted']}')} cannot be '
                'used here. “${_action(desktop, shortcut)}” keeps '
                '${_kept(desktop, shortcut)}.',
            '${shortcutName(desktop, '${shortcut['attempted']}')} 在本机不可用，'
                '「${_action(desktop, shortcut)}」保留${_kept(desktop, shortcut)}。',
          ),
        ),
    ];
  }

  String _kept(Desktop desktop, Json shortcut) {
    final kept = '${shortcut['kept']}';
    return kept.isEmpty
        ? desktop.t('no shortcut', '未设置')
        : shortcutName(desktop, kept);
  }

  String _action(Desktop desktop, Json shortcut) {
    final Desktop(:l) = desktop;
    final action = '${shortcut['action']}';
    switch (action) {
      case 'toggle':
        return l('settings.shortcuts.handsFree');
      case 'hold':
        return l('settings.shortcuts.ptt');
      case 'toggle-ai':
        return l('settings.shortcuts.toggleAi');
      case 'ask':
        return l('voiceActions.ask.title');
      case 'translate':
        return l('voiceActions.translate.title');
    }
    final id = action.replaceFirst('preset:', '');
    if (desktop.has('builtinPreset.$id')) return l('builtinPreset.$id');
    final name = shortcut['preset'] as String? ?? '';
    return name.isEmpty ? id : name;
  }
}
