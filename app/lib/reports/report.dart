import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../editor.dart';
import '../files.dart';
import '../glyphs.dart';
import '../rows.dart';
import 'pictures.dart';
import '../shell/panel.dart';

const _issues = {
  'insert_failed': 'insertFailed',
  'no_text': 'noText',
  'wrong_text': 'wrongText',
  'shortcut_dead': 'shortcutDead',
  'overlay': 'overlay',
  'ai_result': 'aiResult',
  'crash': 'crash',
  'other': 'other',
};

/// Opens a form that saves a file for a bug report. Nothing is sent anywhere.
Future<void> showReport(BuildContext context) async {
  final root = Navigator.of(context, rootNavigator: true);
  final path = await showPanel<String>(
    context,
    ReportCard(desktop: Desktop.of(context)),
  );
  if (path == null || !root.mounted) return;
  await showFloatingDialog<void>(
    context: root.context,
    child: Builder(
      builder: (context) {
        final desktop = Desktop.of(context);
        return AlertDialog(
          title: desktop.l('diagnosticsReport.saved'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(desktop.t('Done', '完成')),
            ),
            TextButton(
              onPressed: () => desktop.reveal(path),
              child: Text(desktop.l('history.show')),
            ),
            TextButton(
              onPressed: () => desktop.openLink(
                'https://github.com/samuelhe52/Offhand/issues/new',
              ),
              child: Text(desktop.l('diagnosticsReport.openIssue')),
            ),
          ],
          child: Text(desktop.l('diagnosticsReport.sendToSupport')),
        );
      },
    ),
  );
}

class ReportCard extends StatefulWidget {
  const ReportCard({super.key, required this.desktop});

  final Desktop desktop;

  @override
  State<ReportCard> createState() => _ReportCardState();
}

class _ReportCardState extends State<ReportCard> {
  final _description = TextEditingController();
  String _issue = '';
  String _occurrence = 'today';
  List<Picture> _pictures = const [];

  /// Set when pictures were not added. It has to be closed before saving, so
  /// that nobody sends a report without a picture they chose.
  String _pictureProblem = '';

  /// `pictures` or `save` while that runs.
  String _task = '';
  String _problem = '';

  Json? _summary;
  int _asked = 0;
  bool _summarizing = false;
  bool _open = false;

  @override
  void initState() {
    super.initState();
    unawaited(_summarize(widget.desktop));
  }

  @override
  void dispose() {
    _description.dispose();
    dropPictures(_pictures);
    super.dispose();
  }

  Future<void> _summarize(Desktop desktop) async {
    final asked = ++_asked;
    _summarizing = true;
    Json? summary;
    try {
      summary = await desktop.core.call('diagnostic_preview', {
        'occurrence': _occurrence,
      }) as Json;
    } catch (_) {
      // The row says that there is no summary.
    }
    // Another time range may have been chosen since.
    if (!mounted || asked != _asked) return;
    setState(() {
      _summary = summary;
      _summarizing = false;
    });
  }

  void _edit(VoidCallback change) => setState(() {
    _problem = '';
    change();
  });

  Future<void> _add(Desktop desktop) async {
    if (_task.isNotEmpty) return;
    _edit(() {
      _task = 'pictures';
      _pictureProblem = '';
    });
    try {
      final paths = await Files.open(
        title: desktop.l('diagnosticsReport.screenshots'),
        extensions: const ['png', 'jpg', 'jpeg', 'gif', 'webp'],
        multiple: true,
      );
      final pictures = await addPictures(desktop, _pictures, paths);
      if (!mounted) return dropPictures(pictures.skip(_pictures.length));
      _pictures = pictures;
    } catch (failure) {
      _pictureProblem = '$failure';
    }
    if (mounted) setState(() => _task = '');
  }

  void _remove(Picture picture) => _edit(() {
    _pictures = [
      for (final other in _pictures)
        if (other != picture) other,
    ];
    dropPictures([picture]);
    _pictureProblem = '';
  });

  /// "Something else" says nothing by itself.
  bool get _complete =>
      _issue.isNotEmpty &&
      (_issue != 'other' || _description.text.trim().isNotEmpty);

  Future<void> _save(Desktop desktop) async {
    final Desktop(:core, :l, :t) = desktop;
    if (_task.isNotEmpty) return;
    _edit(() => _task = 'save');
    String? saved;
    try {
      final path = await Files.save(
        title: l('diagnosticsReport.title'),
        name: core.reportName,
        extensions: const ['zip'],
      );
      if (path != null) {
        await core.saveReport(
          frame({
            'issueType': _issue,
            'description': _description.text.trim(),
            'occurrence': _occurrence,
          }, _pictures),
          path,
        );
        saved = path;
      }
    } catch (failure) {
      _problem = switch ('$failure') {
        'invalid_screenshot' => l('diagnosticsReport.imageValidationFailed'),
        'zip_required' => t('Choose a file ending in .zip.', '请使用 .zip 文件扩展名。'),
        _ => t('The report could not be saved there.', '无法保存到这个位置。'),
      };
    }
    if (!mounted) return;
    if (saved != null) return Navigator.of(context).pop(saved);
    setState(() => _task = '');
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    String text(String key, [Map<String, Object> values = const {}]) =>
        desktop.l('diagnosticsReport.$key', values);
    final free = _task.isEmpty;
    return EditorPanel(
      title: text('title'),
      busy: !free,
      phase: (_task, _complete, _pictureProblem),
      dirty:
          _issue.isNotEmpty ||
          _description.text.trim().isNotEmpty ||
          _pictures.isNotEmpty,
      status: _problem.isNotEmpty || _complete
          ? _problem
          : _issue.isEmpty
          ? desktop.t('Choose what went wrong.', '请选择问题类型。')
          : desktop.t('Describe what happened.', '请描述发生了什么。'),
      failed: _problem.isNotEmpty,
      save: text(_task == 'save' ? 'packing' : 'download'),
      onSave: free && _complete && _pictureProblem.isEmpty
          ? () => _save(desktop)
          : null,
      children: [
        SettingSection(
          rows: [
            DecorationListItem(
              title: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final MapEntry(key: issue, value: name)
                        in _issues.entries)
                      Chip(
                        label: text('issue.$name'),
                        selected: _issue == issue,
                        onPressed: () =>
                            _edit(() => _issue = _issue == issue ? '' : issue),
                      ),
                  ],
                ),
              ),
            ),
            OptionsRow(
              title: text('when'),
              options: [
                ('within_1h', text('withinHour')),
                ('today', text('today')),
                ('older', text('older')),
              ],
              value: _occurrence,
              onChanged: (String occurrence) {
                _edit(() => _occurrence = occurrence);
                unawaited(_summarize(desktop));
              },
            ),
          ],
        ),
        NamedField(
          name: text('description'),
          text: _description,
          hint: text('descriptionPlaceholder'),
          lines: 3,
          maxLength: 8000,
          onChanged: () => _edit(() {}),
        ),
        SettingSection(rows: _attachments(context, desktop)),
      ],
    );
  }

  List<Widget> _attachments(BuildContext context, Desktop desktop) {
    String text(String key) => desktop.l('diagnosticsReport.$key');
    final small = context.listCaptionStyle;
    return [
      if (_pictures.isNotEmpty)
        DecorationListItem(
          key: const ValueKey('pictures'),
          title: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final picture in _pictures)
                  _Thumbnail(
                    picture: picture,
                    label: '${desktop.l('common.delete')} ${picture.name}',
                    onRemove: () => _remove(picture),
                  ),
              ],
            ),
          ),
        ),
      if (_pictures.length < pictureLimit)
        SettingRow(
          key: const ValueKey('add'),
          title: text('upload'),
          end: AppGlyphs.add,
          onTap: () => _add(desktop),
        ),
      if (_pictureProblem.isNotEmpty)
        WarningRow(
          key: const ValueKey('picture problem'),
          _pictureProblem,
          onDismiss: () => setState(() => _pictureProblem = ''),
        ),
      SettingRow(
        title: text('contents'),
        onTap: () => setState(() => _open = !_open),
        end: Glyphs.chevronDown,
        turned: _open,
      ),
      if (_open)
        DecorationListItem(
          key: const ValueKey('contents'),
          title: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: _summary == null
                ? Text(_summaryText(desktop), style: small)
                : Column(
                    spacing: 6,
                    children: [
                      for (final (name, value) in _contents(desktop, _summary!))
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 16,
                          children: [
                            Text(name, style: small),
                            Expanded(
                              child: Text(
                                value,
                                textAlign: TextAlign.end,
                                style: small.copyWith(
                                  color: context.colorScheme.onSurface,
                                ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
          ),
        ),
    ];
  }

  String _summaryText(Desktop desktop) {
    final summary = _summary;
    if (summary == null) {
      return desktop.l(
        'diagnosticsReport.${_summarizing ? 'loading' : 'unavailable'}',
      );
    }
    final counts = summary['summary']! as Json;
    return desktop.l('diagnosticsReport.summaryValue', {
      'events': summary['totalTimelineEntries']!,
      'errors': counts['errors']!,
      'warnings': counts['warnings']!,
    });
  }

  /// Everything in the file besides the log itself.
  List<(String, String)> _contents(Desktop desktop, Json summary) {
    final Desktop(:l, :t) = desktop;
    String text(String key, [Map<String, Object> values = const {}]) =>
        l('diagnosticsReport.$key', values);
    final system = summary['systemInfo']! as Json;
    final settings = summary['settings']! as Json;
    String flag(String name) =>
        settings[name] == true ? t('On', '开启') : t('Off', '关闭');
    final seconds = '${settings['aiMinDurationSec']}'.replaceFirst(
      RegExp(r'\.0$'),
      '',
    );
    return [
      (text('appVersion'), '${system['appVersion']}'),
      (text('platform'), '${system['platform']}'),
      (text('time'), '${summary['generatedAt']}'),
      (
        text('range'),
        text(switch (_occurrence) {
          'within_1h' => 'withinHour',
          final occurrence => occurrence,
        }),
      ),
      (
        text('filesScanned'),
        text('fileCount', {'count': summary['filesScanned']!}),
      ),
      (text('rangeStart'), summary['rangeStart'] as String? ?? text('none')),
      (text('rangeEnd'), summary['rangeEnd'] as String? ?? text('none')),
      (text('imageCount'), text('images', {'count': _pictures.length})),
      (text('summary'), _summaryText(desktop)),
      (
        l('workMode.title'),
        l(
          settings['workMode'] == 'cloud_api'
              ? 'mode.cloudApi'
              : desktop.health.mac
              ? 'mode.localMac'
              : 'mode.local',
        ),
      ),
      (l('titleBar.aiCleanup'), flag('aiEnabled')),
      (t('Minimum speech', '最短说话时长'), '$seconds s'),
      (t('Noise suppression', '降噪'), flag('micNoiseSuppression')),
      (
        l('settings.prefs.pasteMethod'),
        l('settings.prefs.pasteMethod.${settings['pasteMethod']}'),
      ),
      (l('settings.prefs.protectClipboard'), flag('protectClipboard')),
    ];
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({
    required this.picture,
    required this.label,
    required this.onRemove,
  });

  static const _size = 88.0;

  final Picture picture;
  final String label;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: _size,
    child: Column(
      spacing: 4,
      children: [
        Stack(
          alignment: AlignmentDirectional.topEnd,
          children: [
            ClipRSuperellipse(
              borderRadius: BorderRadius.circular(12),
              child: RawImage(
                image: picture.preview,
                width: _size,
                height: _size,
                fit: BoxFit.cover,
              ),
            ),
            IconButton.filled(
              tooltip: label,
              onPressed: onRemove,
              iconSize: 14,
              padding: const EdgeInsets.all(4),
              style: ButtonStyle(
                minimumSize: const Size.square(24),
                // Otherwise it takes the color of the row's icons.
                foregroundColor: WidgetStatePropertyAll(
                  context.colorScheme.onPrimary,
                ),
              ),
              icon: const GlyphIcon(Glyphs.close),
            ),
          ],
        ),
        Text(
          picture.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.listCaptionStyle,
        ),
      ],
    ),
  );
}
