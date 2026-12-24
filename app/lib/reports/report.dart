import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../files.dart';
import '../glyphs.dart';
import '../rows.dart';
import 'pictures.dart';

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

/// A form that saves a file for a bug report. Nothing is sent anywhere.
class ReportSection extends StatefulWidget {
  const ReportSection({super.key, required this.visit});

  /// Changes when the summary of the log may be out of date.
  final int visit;

  @override
  State<ReportSection> createState() => _ReportSectionState();
}

class _ReportSectionState extends State<ReportSection> {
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
  bool _saved = false;

  Json? _summary;
  int _asked = 0;
  bool _summarizing = false;
  bool _open = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked == 0) unawaited(_summarize(Desktop.of(context)));
  }

  @override
  void didUpdateWidget(ReportSection old) {
    super.didUpdateWidget(old);
    if (old.visit != widget.visit) {
      unawaited(_summarize(Desktop.of(context)));
    }
  }

  @override
  void dispose() {
    _description.dispose();
    dropPictures(_pictures);
    super.dispose();
  }

  Future<void> _summarize(Desktop desktop) async {
    final asked = ++_asked;
    setState(() {
      _summary = null;
      _summarizing = true;
    });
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
    _saved = false;
    change();
  });

  void _clear() => _edit(() {
    _issue = '';
    _description.clear();
    dropPictures(_pictures);
    _pictures = const [];
    _pictureProblem = '';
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

  /// What is still missing, or nothing.
  String _missing(Desktop desktop) => _issue.isEmpty
      ? desktop.l('diagnosticsReport.issueTypeRequired')
      : _issue == 'other' && _description.text.trim().isEmpty
      ? desktop.l('diagnosticsReport.descriptionRequired')
      : '';

  Future<void> _save(Desktop desktop) async {
    final Desktop(:core, :l, :t) = desktop;
    if (_task.isNotEmpty || _missing(desktop).isNotEmpty) return;
    _edit(() => _task = 'save');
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
        if (!mounted) return;
        _clear();
        _saved = true;
      }
    } catch (failure) {
      _problem = switch ('$failure') {
        'Invalid screenshot' => l('diagnosticsReport.imageValidationFailed'),
        'ZIP extension required' => t(
          'Choose a file ending in .zip.',
          '请使用 .zip 文件扩展名。',
        ),
        _ => t(
          'Could not save diagnostics. Check the destination and try again.',
          '保存诊断包失败，请检查目标位置后重试。',
        ),
      };
    }
    if (mounted) setState(() => _task = '');
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :t) = desktop;
    String text(String key, [Map<String, Object> values = const {}]) =>
        l('diagnosticsReport.$key', values);
    final small = context.listCaptionStyle;
    final free = _task.isEmpty;
    final missing = _missing(desktop);
    return SettingSection(
      title: text('title'),
      footer: text('desc'),
      rows: [
        _Labelled(
          label: text('issueType'),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final MapEntry(key: issue, value: name) in _issues.entries)
                Chip(
                  label: text('issue.$name'),
                  selected: _issue == issue,
                  onPressed: free
                      ? () => _edit(() => _issue = _issue == issue ? '' : issue)
                      : null,
                ),
            ],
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
          onChanged: free
              ? (String occurrence) {
                  _edit(() => _occurrence = occurrence);
                  unawaited(_summarize(desktop));
                }
              : null,
        ),
        _Labelled(
          label:
              '${text('description')} '
              '${text(_issue == 'other' ? 'required' : 'optional')}',
          child: TextField(
            controller: _description,
            enabled: free,
            minLines: 2,
            maxLines: 8,
            maxLength: 8000,
            buildCounter: (
              _, {
              required currentLength,
              required maxLength,
              required isFocused,
            }) => null,
            onChanged: (_) => _edit(() {}),
            decoration: InputDecoration(
              hintText: text('descriptionPlaceholder'),
              hintMaxLines: 2,
            ),
          ),
        ),
        if (_pictures.isNotEmpty)
          _Labelled(
            label: text('screenshots'),
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final picture in _pictures)
                  _Thumbnail(
                    picture: picture,
                    label: '${text('delete')} ${picture.name}',
                    onRemove: free ? () => _remove(picture) : null,
                  ),
              ],
            ),
          ),
        if (_pictures.length < pictureLimit)
          SettingRow(
            glyph: AppGlyphs.photos,
            title: _task == 'pictures' ? l('common.checking') : text('upload'),
            subtitle: text('imageLimits', {'count': pictureLimit}),
            onTap: free ? () => _add(desktop) : null,
          ),
        if (_pictureProblem.isNotEmpty)
          SettingRow(
            glyph: AppGlyphs.error,
            title: _pictureProblem,
            trailing: TextButton(
              onPressed: () => setState(() => _pictureProblem = ''),
              child: Text(l('common.close')),
            ),
          ),
        SettingRow(
          glyph: AppGlyphs.logs,
          title: text('contents'),
          subtitle: _summaryText(desktop),
          onTap: () => setState(() => _open = !_open),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: text('refresh'),
                onPressed: _summarizing || !free
                    ? null
                    : () => _summarize(desktop),
                icon: const GlyphIcon(AppGlyphs.sync),
              ),
              GlyphIcon(_open ? Glyphs.chevronDown : Glyphs.chevronForward),
            ],
          ),
        ),
        if (_summary case final summary? when _open)
          DecorationListItem(
            title: Column(
              spacing: 6,
              children: [
                for (final (name, value) in _contents(desktop, summary))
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
        if (_problem.isNotEmpty) WarningRow(_problem),
        if (_saved)
          SettingRow(
            leading: GlyphIcon(
              AppGlyphs.checkCircle,
              color: context.colorScheme.onSuccessContainer,
            ),
            title: text('saved'),
            subtitle: text('sendToSupport'),
          ),
        DecorationListItem(
          title: Row(
            spacing: 8,
            children: [
              Expanded(child: Text(missing, style: small)),
              TextButton(
                onPressed: free ? _clear : null,
                child: Text(text('clear')),
              ),
              FilledButton(
                onPressed: free && missing.isEmpty && _pictureProblem.isEmpty
                    ? () => _save(desktop)
                    : null,
                child: Text(text(_task == 'save' ? 'packing' : 'download')),
              ),
            ],
          ),
        ),
      ],
    );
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
        l('diagnostics.health.workMode'),
        l(
          'diagnostics.mode.'
          '${settings['workMode'] == 'cloud_api' ? 'cloud' : 'local'}',
        ),
      ),
      (l('diagnostics.health.ai'), flag('aiEnabled')),
      (t('Minimum speech', '最短说话时长'), '$seconds s'),
      (t('Noise suppression', '降噪'), flag('micNoiseSuppression')),
      (
        l('settings.prefs.pasteMethod'),
        l('settings.prefs.pasteMethod.${settings['pasteMethod']}'),
      ),
      (l('settings.prefs.protectClipboard'), flag('protectClipboard')),
      (
        l('settings.prefs.showTranscriptOnFailure'),
        flag('showTranscriptOnFailure'),
      ),
    ];
  }
}

class _Labelled extends StatelessWidget {
  const _Labelled({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecorationListItem(
    title: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [Text(label), child],
    ),
  );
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
