import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../fields.dart';
import '../rows.dart';
import 'dav.dart';
import 'sheet.dart';

const _suggestedUrl = 'https://dav.jianguoyun.com/dav';

Future<void> editDavSettings(BuildContext context, Desktop desktop) =>
    showFormSheet<void>(
      context: context,
      builder: (_) => DavSettingsSheet(desktop: desktop),
    );

/// Nothing is saved before the person presses Done.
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
  bool _shown = false;

  /// `test`, `save` or `remove` while that runs.
  String _task = '';
  String _status = '';

  @override
  void initState() {
    super.initState();
    if (!_saved) _draft.url = _suggestedUrl;
    _url = TextEditingController(text: _draft.url);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A click beside the sheet does nothing. Someone who comes back from
    // creating a password elsewhere could lose what they typed to it.
    SheetDismissScope.of(context)?.value = () => SynchronousFuture(null);
  }

  @override
  void dispose() {
    _url.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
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
    _shown = false;
    _status = '';
  });

  void _changePassword(String password) => setState(() {
    _draft.password = password;
    if (password.isEmpty) _shown = false;
    _status = '';
  });

  Future<void> _run(String task) async {
    final Desktop(:l) = widget.desktop;
    if (_task.isNotEmpty) return;
    setState(() {
      _task = task;
      _status = '';
    });
    try {
      if (task == 'test') {
        final found = await listBackups(widget.desktop, _draft.login);
        _status = l('webdav.testOk', {'count': found.length});
      } else {
        await configureDav(widget.desktop, task == 'remove' ? null : _draft);
        if (mounted) Navigator.of(context).pop();
        return;
      }
    } catch (failure) {
      _status = davError(widget.desktop, failure, _draft.url);
    }
    if (mounted) setState(() => _task = '');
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
    final locked = _task == 'save' || _task == 'remove';
    return TransferSheet(
      phase: _task,
      title: l('webdav.settingsTitle'),
      locked: locked,
      status: _status,
      actions: [
        TextButton(
          onPressed: ready && !busy ? () => _run('test') : null,
          child: Text(l(_task == 'test' ? 'common.checking' : 'webdav.test')),
        ),
        TextButton(
          onPressed: locked ? null : () => Navigator.of(context).pop(),
          child: Text(l('common.cancel')),
        ),
        FilledButton(
          onPressed: ready && !busy ? () => _run('save') : null,
          child: Text(l('webdav.done')),
        ),
      ],
      sections: [
        // What is being saved must stay as it was when that started.
        ExcludeFocus(
          excluding: busy,
          child: IgnorePointer(
            ignoring: busy,
            child: Opacity(
              opacity: busy ? 0.6 : 1,
              child: SectionColumn(
                children: [
                  _account(desktop, problem, canKeep: canKeep, ready: ready),
                  SettingSection(
                    footer: url.isEmpty || problem.isNotEmpty
                        ? null
                        : l('webdav.urlHint'),
                    rows: [
                      CheckRow(
                        title: t(
                          'Allow backups and removal of old Offhand copies '
                              'only in:',
                          '仅允许在以下目录备份和清理 Offhand 的旧备份：',
                        ),
                        subtitle: url.isEmpty || problem.isNotEmpty
                            ? null
                            : _draft.destination,
                        value: _draft.confirmed == _draft.destination,
                        onChanged: ready
                            ? (on) => setState(() {
                                _draft.confirmed = on
                                    ? _draft.destination
                                    : null;
                                if (!on) _draft.enabled = false;
                              })
                            : null,
                      ),
                    ],
                  ),
                  _contents(desktop),
                  _schedule(desktop),
                  if (_saved)
                    SettingSection(
                      rows: [
                        SettingRow(
                          title: t('Forget server', '移除服务器'),
                          onTap: _remove,
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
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
        _Field(
          label: l('webdav.url'),
          note: problem.isEmpty
              ? t(
                  'Enter an existing folder. Backups go into their own folder '
                      'inside it.',
                  '请填写已有文件夹的地址。备份会保存在其中的独立文件夹里。',
                )
              : problem,
          bad: problem.isNotEmpty,
          child: TextField(
            controller: _url,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(hintText: _suggestedUrl),
            onChanged: (_) => _changeAccount(),
          ),
        ),
        _Field(
          label: l('webdav.username'),
          child: TextField(
            controller: _username,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => _changeAccount(),
          ),
        ),
        _Field(
          label: l('webdav.password'),
          child: TextField(
            controller: _password,
            obscureText: !_shown,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: _changePassword,
            onSubmitted: (_) {
              if (ready) _run('test');
            },
            decoration: InputDecoration(
              hintText: canKeep ? t('Leave blank to keep', '留空保留已保存的密码') : null,
              suffixIcon: IconButton(
                tooltip: _shown
                    ? t('Hide password', '隐藏密码')
                    : t('Show password', '显示密码'),
                onPressed: _draft.password.isEmpty
                    ? null
                    : () => setState(() => _shown = !_shown),
                icon: GlyphIcon(_shown ? Glyphs.eyeOff : Glyphs.eye),
              ),
            ),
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
        SettingRow(
          title: l('webdav.includeConfig'),
          trailing: RowValue(l('webdav.always')),
        ),
        ToggleRow(
          title: l('webdav.includeHistory'),
          value: _draft.history,
          onChanged: (on) => setState(() => _draft.history = on),
        ),
        ToggleRow(
          title: l('webdav.includeAudio'),
          value: _draft.audio,
          onChanged: (on) => setState(() => _draft.audio = on),
        ),
        if (_draft.audio) WarningRow(l('webdav.audioOnHint')),
        if (_draft.audio && !_draft.history)
          ExplanationRow(
            t(
              'Without History, recordings restore as separate files without '
                  'linked playback.',
              '不含历史记录时，录音会恢复为独立文件，无法在历史记录中播放。',
            ),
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

class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    this.note,
    this.bad = false,
    required this.child,
  });

  final String label;
  final String? note;

  /// The note says why the text cannot be used.
  final bool bad;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecorationListItem(
    title: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Text(label, style: context.listCaptionStyle),
          child,
          if (note case final note?)
            Text(
              note,
              style: context.listCaptionStyle.copyWith(
                color: bad ? context.colorScheme.error : null,
              ),
            ),
        ],
      ),
    ),
  );
}
