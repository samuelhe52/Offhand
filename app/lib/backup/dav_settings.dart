import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../editor.dart';
import '../fields.dart';
import '../forms.dart';
import '../rows.dart';
import 'dav.dart';
import 'rows.dart';
import '../shell/panel.dart';

const _suggestedUrl = 'https://dav.jianguoyun.com/dav';

Future<void> editDavSettings(BuildContext context, Desktop desktop) =>
    showPanel<void>(context, DavSettingsSheet(desktop: desktop));

/// Nothing is saved before the person presses Save.
class DavSettingsSheet extends StatefulWidget {
  const DavSettingsSheet({super.key, required this.desktop});

  final Desktop desktop;

  @override
  State<DavSettingsSheet> createState() => _DavSettingsSheetState();
}

class _DavSettingsSheetState extends State<DavSettingsSheet> {
  late final DavSettings _draft = DavSettings.of(widget.desktop.prefs);
  late final bool _saved = _draft.url.isNotEmpty;
  final _password = TextEditingController();
  late final TextEditingController _url;
  late final _username = TextEditingController(text: _draft.username);

  /// What the form held when it opened.
  late final String _before;

  /// `test`, `save` or `remove` while that runs.
  String _task = '';

  /// Counts what was started or edited. A test that is no longer the latest
  /// says nothing.
  int _turn = 0;
  String _status = '';
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (!_saved) _draft.url = _suggestedUrl;
    _url = TextEditingController(text: _draft.url);
    _before = jsonEncode(_draft.json);
  }

  @override
  void dispose() {
    _url.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  /// A test of what was there before means nothing any more.
  void _edited() {
    _turn++;
    _task = _status = '';
  }

  /// Another address or account needs its own password and permission.
  void _changeAccount() => setState(() {
    _draft
      ..url = _url.text
      ..username = _username.text
      ..password = ''
      ..confirmed = null
      ..enabled = false;
    _password.clear();
    _edited();
  });

  void _changePassword(String password) => setState(() {
    _draft.password = password;
    _edited();
  });

  Future<void> _run(String task) async {
    final Desktop(:l) = widget.desktop;
    if (_task.isNotEmpty) return;
    final turn = ++_turn;
    setState(() {
      _task = task;
      _status = '';
    });
    final url = _draft.url;
    var failed = false;
    String status;
    try {
      if (task == 'test') {
        final found = await listBackups(widget.desktop, _draft.login);
        status = l('webdav.testOk', {'count': found.length});
      } else {
        await configureDav(widget.desktop, task == 'remove' ? null : _draft);
        if (mounted) Navigator.of(context).pop();
        return;
      }
    } catch (failure) {
      status = davError(widget.desktop, failure, url);
      failed = true;
    }
    if (!mounted || turn != _turn) return;
    setState(() {
      _task = '';
      _status = status;
      _failed = failed;
    });
  }

  Future<void> _remove() async {
    final t = widget.desktop.t;
    final agreed = await confirm(
      context,
      title: t('Forget server', '移除服务器'),
      message: t(
        'Offhand forgets the address and password. The backups on the server '
            'stay.',
        'Offhand 会忘记地址和密码，服务器上的备份会保留。',
      ),
      action: t('Confirm disconnect', '确认断开连接'),
    );
    if (agreed && mounted) await _run('remove');
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :t, :prefs) = desktop;
    final busy = _task.isNotEmpty;
    final url = _draft.url.trim();
    final problem = davUrlProblem(desktop, url);
    final canKeep = _draft.hasPassword(prefs);
    final ready =
        url.isNotEmpty &&
        problem.isEmpty &&
        _draft.username.trim().isNotEmpty &&
        (canKeep || _draft.password.isNotEmpty);
    return EditorPanel(
      phase: _task,
      title: l('webdav.settingsTitle'),
      // What is being saved stays as it was when that started.
      busy: busy && _task != 'test',
      dirty: jsonEncode(_draft.json) != _before,
      status: _status,
      failed: _failed,
      side: _saved
          ? DeleteButton(
              label: t('Forget server', '移除服务器'),
              onPressed: busy ? null : _remove,
            )
          : null,
      actions: [
        TextButton(
          onPressed: ready && !busy ? () => _run('test') : null,
          child: Text(l(_task == 'test' ? 'common.checking' : 'webdav.test')),
        ),
      ],
      save: l('common.save'),
      onSave: ready && !busy ? () => _run('save') : null,
      children: [
        _account(desktop, problem, canKeep: canKeep, ready: ready),
        SettingSection(
          rows: [
            CheckRow(
              title: t(
                'Offhand may add and delete backups in',
                '允许 Offhand 在这里添加和删除备份',
              ),
              subtitle: url.isEmpty || problem.isNotEmpty
                  ? null
                  : _draft.destination,
              value: _draft.confirmed == _draft.destination,
              onChanged: ready
                  ? (on) => setState(() {
                      _draft.confirmed = on ? _draft.destination : null;
                      if (!on) _draft.enabled = false;
                    })
                  : null,
            ),
          ],
        ),
        _contents(desktop),
        _schedule(desktop),
      ],
    );
  }

  Widget _account(
    Desktop desktop,
    String problem, {
    required bool canKeep,
    required bool ready,
  }) {
    final Desktop(:l, :t) = desktop;
    return SettingSection(
      footer: l('webdav.jianguoyunHint'),
      rows: [
        FieldRow(
          label: l('webdav.url'),
          note: problem.isEmpty
              ? t(
                  'An existing folder. Backups get one of their own in it.',
                  '填写已有的文件夹，备份会放在其中单独的文件夹里。',
                )
              : '',
          warnings: [problem],
          field: TextField(
            controller: _url,
            autocorrect: false,
            enableSuggestions: false,
            decoration: inRow(hint: _suggestedUrl),
            onChanged: (_) => _changeAccount(),
          ),
        ),
        FieldRow(
          label: l('webdav.username'),
          field: TextField(
            controller: _username,
            decoration: inRow(),
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => _changeAccount(),
          ),
        ),
        FieldRow(
          label: l('webdav.password'),
          field: SecretField(
            controller: _password,
            hint: canKeep ? t('Saved. Type to replace', '已保存，输入即可替换') : null,
            onChanged: _changePassword,
            onSubmitted: () {
              if (ready) _run('test');
            },
          ),
        ),
      ],
    );
  }

  Widget _contents(Desktop desktop) {
    final Desktop(:l, :t) = desktop;
    return SettingSection(
      title: l('webdav.contentTitle'),
      rows: [
        ToggleRow(
          title: l('webdav.includeHistory'),
          value: _draft.history,
          onChanged: (on) => setState(() => _draft.history = on),
        ),
        ToggleRow(
          title: l('webdav.includeAudio'),
          subtitle: !_draft.audio
              ? null
              : _draft.history
              ? l('webdav.audioOnHint')
              : t(
                  'Without the history, they come back as loose files.',
                  '不含历史记录时，录音会恢复为零散的文件。',
                ),
          value: _draft.audio,
          onChanged: (on) => setState(() => _draft.audio = on),
        ),
      ],
    );
  }

  Widget _schedule(Desktop desktop) {
    final Desktop(:l) = desktop;
    return SettingSection(
      footer: l('webdav.keepHint'),
      rows: [
        SegmentsRow(
          title: l('webdav.intervalLabel'),
          width: 220,
          segments: [
            for (final (hours, name) in davIntervals)
              (hours, l('webdav.interval.$name')),
          ],
          value: _draft.hours,
          onChanged: (hours) => setState(() => _draft.hours = hours),
        ),
        SegmentsRow(
          title: l('webdav.keepLabel'),
          width: 220,
          segments: [for (final count in davCounts) (count, '$count')],
          value: _draft.keep,
          onChanged: (count) => setState(() => _draft.keep = count),
        ),
      ],
    );
  }
}
