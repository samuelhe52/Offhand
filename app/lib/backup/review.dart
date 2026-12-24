import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../glyphs.dart';
import '../rows.dart';
import '../shortcuts.dart';
import 'sheet.dart';
import 'transfer.dart';

/// Only this many of the person's own hotwords are used.
const _hotwordLimit = 1000;

const _kinds = [
  'appSettings', 'hotwordGroups', 'textReplacements', 'promptPresets', //
  'appPromptRules', 'history',
];

/// Lets go of a backup that was read and will not be imported.
Future<void> cancelBackup(Desktop desktop, Json backup) => desktop.core
    .call('backup_cancel', {'token': backup['token']})
    .catchError(desktop.error);

/// Shows what [backup], the answer of `backup_inspect` or `webdav_restore`,
/// would change, and imports it when the person agrees.
Future<void> reviewBackup(BuildContext context, Desktop desktop, Json backup) =>
    showFormSheet<void>(
      context: context,
      builder: (_) => ReviewSheet(desktop: desktop, backup: backup),
    );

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
  bool _keepMic = false;
  bool _acceptExpiry = false;
  Json? _done;
  String _problem = '';

  /// The microphone that stays in use, empty for the system's default. Null
  /// when the backup names none.
  late final _mic = widget.backup['mic'] as String?;
  late final _retention = widget.backup['shorterRetention'] as int?;
  bool get _agreed =>
      (_mic == null || _keepMic) && (_retention == null || _acceptExpiry);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A click beside it does nothing: the backup may have taken long to
    // download, and the click may only have brought the window back.
    SheetDismissScope.of(context)?.value = () => SynchronousFuture(null);
  }

  @override
  void dispose() {
    if (!_used) unawaited(cancelBackup(widget.desktop, widget.backup));
    super.dispose();
  }

  Future<void> _apply() async {
    final Desktop(:core, :l) = widget.desktop;
    if (_used || widget.desktop.busy || !_agreed) return;
    // The core takes a backup once, whether that succeeds or not.
    setState(() => _used = _busy = true);
    try {
      _done = await core.call('backup_apply', {
        'token': widget.backup['token'],
        'mic': _mic,
      }) as Json;
    } catch (failure) {
      _problem = l('backup.importFailed', {
        'message': transferError(widget.desktop, failure),
      });
    }
    _busy = false;
    if (mounted) setState(() {});
    if (_done != null) {
      await widget.desktop.refreshHealth().catchError(widget.desktop.error);
    }
  }

  Future<void> _openFolder() async {
    try {
      await widget.desktop.core.call('backup_open_folder', {
        'folder': _done!['folder'],
      });
    } catch (failure) {
      if (!mounted) return;
      setState(() => _problem = transferError(widget.desktop, failure));
    }
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :t) = desktop;
    final backup = widget.backup;
    final selected = backup['kind'] == 'selected';
    final archive = backup['kind'] == 'archive';
    final micName = _mic == ''
        ? l('mic.systemDefault')
        : desktop.mics.where((row) => row['id'] == _mic).firstOrNull?['name']
                  as String? ??
              l('mic.unavailable');
    final close = TextButton(
      onPressed: _busy ? null : () => Navigator.of(context).pop(),
      child: Text(
        l(_problem.isEmpty ? 'configTransfer.cancel' : 'configTransfer.close'),
      ),
    );
    if (_done case final done?) {
      return TransferSheet(
        phase: _busy,
        title: l('configTransfer.importDone'),
        description: t('Your changes are now in effect.', '更改已生效。'),
        status: _problem,
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l('configTransfer.close')),
          ),
        ],
        sections: [
          if (done['folder'] != null)
            SettingSection(
              footer: '${done['path']}',
              rows: [
                ExplanationRow(
                  t(
                    '${backup['unlinked']} recordings saved separately. They '
                        'are not linked to History.',
                    '${backup['unlinked']} 个录音已单独保存，不会关联到历史记录。',
                  ),
                ),
                SettingRow(
                  glyph: AppGlyphs.openExternal,
                  title: t('Open recordings folder', '打开录音文件夹'),
                  onTap: _openFolder,
                ),
              ],
            ),
        ],
      );
    }
    return TransferSheet(
      phase: _busy,
      title: l(
        archive ? 'configTransfer.fullDataTitle' : 'configTransfer.importTitle',
      ),
      description: selected
          ? l('configTransfer.selectedImportDesc')
          : archive
          ? t(
              'Review what this backup will replace or keep. This cannot be '
                  'undone.',
              '请确认此备份将覆盖或保留的内容。此操作无法撤销。',
            )
          : l('configTransfer.fullImportDesc'),
      locked: _busy,
      status: _problem.isNotEmpty || _busy
          ? _problem
          : desktop.busy
          ? t('Finish recording first.', '请先结束录音。')
          : _agreed
          ? ''
          : t('Check the boxes above to continue.', '请先勾选上方的确认项。'),
      actions: [
        close,
        if (_problem.isEmpty)
          FilledButton(
            onPressed: _used || desktop.busy || !_agreed ? null : _apply,
            child: Text(
              l(
                _busy
                    ? 'backup.importing'
                    : selected
                    ? 'configTransfer.confirmImport'
                    : 'configTransfer.overwriteImport',
              ),
            ),
          ),
      ],
      sections: [
        SettingSection(rows: [_source(desktop)]),
        SettingSection(
          footer: selected
              ? null
              : t(
                  'Local paths and WebDAV settings stay unchanged.',
                  '本地路径与 WebDAV 设置保持不变。',
                ),
          rows: _changes(context, desktop, archive: archive),
        ),
        if (_warnings(desktop) case final rows when rows.isNotEmpty)
          SettingSection(rows: rows),
        if (_retention case final days?)
          SettingSection(
            footer: t(
              'This backup shortens recording retention to $days days. The '
                  'next time Offhand opens, older recordings will be deleted. '
                  'History text will remain.',
              '此备份会将录音保留时间缩短到 $days 天。下次打开 Offhand '
                  '时将删除超过此期限的录音，保留历史文字。',
            ),
            rows: [
              CheckRow(
                title: t(
                  'Apply the shorter period and delete older recordings',
                  '应用较短的保留期限并删除过期录音',
                ),
                value: _acceptExpiry,
                onChanged: _used
                    ? null
                    : (on) => setState(() => _acceptExpiry = on),
              ),
            ],
          ),
        if (_mic != null)
          SettingSection(
            footer: t(
              'The old microphone ID cannot be used. Confirm this input, or '
                  'cancel to choose another in Settings.',
              '旧麦克风标识无法使用。请确认本机输入设备，或取消后在设置中另选设备。',
            ),
            rows: [
              CheckRow(
                title: t('Keep this input: ', '保留此输入设备：') + micName,
                value: _keepMic,
                onChanged: _used ? null : (on) => setState(() => _keepMic = on),
              ),
            ],
          ),
      ],
    );
  }

  Widget _source(Desktop desktop) {
    final backup = widget.backup;
    final date = DateTime.tryParse('${backup['exportedAt']}')?.toLocal();
    return SettingRow(
      glyph: AppGlyphs.backupRestore,
      title: backup['remote'] == true ? 'WebDAV' : '${backup['file']}',
      subtitle: date == null
          ? null
          : DateFormat.yMMMd(desktop.t('en', 'zh_CN')).add_jm().format(date),
    );
  }

  List<Widget> _changes(
    BuildContext context,
    Desktop desktop, {
    required bool archive,
  }) {
    final Desktop(:l, :t) = desktop;
    final backup = widget.backup;
    final selected = backup['kind'] == 'selected';
    final keep = t('Keep current', '保留本机数据');
    final clear = t('Clear', '清空');
    final present = (backup['sections']! as List).cast<Json>();
    final kinds = {for (final section in present) section['kind']};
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
    String name(String kind) =>
        kind == 'history' ? t('History', '历史记录') : l('configTransfer.$kind');
    String summary(Json section) {
      final total = section['total']! as int;
      if (selected) {
        return l('configTransfer.changeSummary', {
          for (final part in ['added', 'updated', 'skipped'])
            part: section[part]!,
        });
      }
      if (section['kind'] == 'appSettings') {
        return total > 0 ? t('Overwrite $total settings', '覆盖 $total 项') : keep;
      }
      return total > 0 ? t('Replace · $total', '覆盖 · $total') : clear;
    }

    return [
      for (final section in present)
        row(
          name('${section['kind']}'),
          summary(section),
          replaces: !selected && summary(section) != keep,
        ),
      if (archive) ...[
        for (final kind in _kinds)
          if (!kinds.contains(kind)) row(name(kind), keep),
        row(
          t('History recordings', '历史录音'),
          kinds.contains('history')
              ? linked > 0
                    ? t('Replace · $linked', '覆盖 · $linked')
                    : clear
              : _retention != null
              ? t('Shorter retention', '缩短保留时间')
              : keep,
          replaces: kinds.contains('history') || _retention != null,
        ),
        row(
          t('Unlinked recordings', '未关联的录音'),
          unlinked > 0
              ? t('Save separately · $unlinked', '单独保存 · $unlinked')
              : l('configTransfer.none'),
        ),
        if (unlinked > 0)
          ExplanationRow(
            t(
              'Unlinked clips go into a new folder. Use a local All data ZIP '
                  'for playback from History.',
              '未关联的录音将保存到新文件夹。若要在历史记录中播放，请使用本地「全部数据」ZIP 备份。',
            ),
          ),
      ],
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
    final hotwords = backup['hotwords']! as int;
    final shortcuts = (backup['shortcuts']! as List).cast<Json>();
    return [
      if (backup['kind'] != 'selected') ...[
        if (backup['providers'] == true)
          WarningRow(
            t(
              'Provider addresses and keys are included. Import only a file '
                  'you trust.',
              '包含供应商接口地址和密钥，请仅导入可信文件。',
            ),
          ),
        if (cleared > 0)
          WarningRow(
            t(
              '$cleared provider addresses are unsafe or unsupported. Their '
                  'addresses and keys will be cleared. Re-enter them before '
                  'use.',
              '$cleared 个供应商地址不安全或不受支持，将同时清除地址与密钥。使用前请重新填写。',
            ),
          ),
        if (backup['kind'] == 'archive')
          WarningRow(l('configTransfer.rollbackHint')),
      ],
      if (hotwords > _hotwordLimit)
        WarningRow(
          l('configTransfer.hotwordLimitWarning', {
            'current': hotwords,
            'limit': _hotwordLimit,
          }),
        ),
      if (shortcuts.isNotEmpty)
        WarningRow(
          [
            t(
              'These shortcuts are unavailable or conflict on this device. The '
                  'current bindings will stay in place. You can reassign them '
                  'after import.',
              '以下快捷键在本机不可用或有冲突，将保留当前绑定。导入后可重新设置。',
            ),
            for (final shortcut in shortcuts)
              '${_action(desktop, shortcut)}: '
                  '${shortcutName(desktop, '${shortcut['attempted']}')} · '
                  '${t('Keep', '保留')} '
                  '${shortcutName(desktop, '${shortcut['kept']}')}',
          ].join('\n'),
        ),
    ];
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
        return l('aiProofread.shortcutLabel');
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
