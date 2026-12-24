import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../fields.dart';
import '../glyphs.dart';
import '../rows.dart';
import 'service_editor.dart';
import 'services.dart';

typedef _Result = ({Json service, Json check, String text, String details});

/// The saved services of one kind: a click uses one, its menu does the rest.
class ServiceSection extends StatefulWidget {
  const ServiceSection(this.kind, {super.key});

  final ServiceKind kind;

  @override
  State<ServiceSection> createState() => _ServiceSectionState();
}

class _ServiceSectionState extends State<ServiceSection> {
  late Desktop _desktop;

  /// The services still being tested, out of [_total].
  final _testing = <Object?>{};
  int _total = 0;
  bool _writing = false;
  bool _help = false;
  ({String text, String details, bool warning})? _notice;

  ServiceKind get _kind => widget.kind;
  bool get _ai => _kind == ServiceKind.ai;
  bool get _busy => _writing || _total > 0;

  String _l(String key, [Map<String, Object> values = const {}]) =>
      _desktop.l('${_kind.name}.$key', values);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _desktop = Desktop.of(context);
  }

  void _say(String text, {String details = '', bool warning = false}) {
    if (!mounted) return;
    setState(() => _notice = (text: text, details: details, warning: warning));
  }

  Future<bool> _write(Json Function(Prefs prefs) patch) async {
    setState(() {
      _writing = true;
      _notice = null;
    });
    final saved = await _desktop.edit(patch);
    if (mounted) setState(() => _writing = false);
    return saved;
  }

  Json _without(Object? id) => {..._desktop.checks}..remove(id);

  Future<void> _delete(Json service) async {
    final agreed = await confirm(
      context,
      title: _l('deleteTitle'),
      message: _l('deleteBody', {'name': _desktop.titleOf(_kind, service)}),
      action: _desktop.l('common.delete'),
    );
    if (!agreed || !mounted) return;
    final id = service['id'];
    await _write((_) {
      final rest = [
        for (final row in _desktop.services(_kind))
          if (row['id'] != id) row,
      ];
      return {
        _kind.list: rest,
        if (_desktop.prefs.json[_kind.active] == id)
          _kind.active: rest.firstOrNull?['id'] ?? '',
        'serviceChecks': _without(id),
      };
    });
  }

  Future<bool> _submit(List<Json> rows, {bool test = false}) async {
    final first = rows.first;
    final saved = await _write((_) {
      final services = [..._desktop.services(_kind)];
      final index = services.indexWhere((row) => row['id'] == first['id']);
      final before = index < 0 ? null : services[index];
      if (before == null) {
        services.addAll(rows);
      } else {
        services.replaceRange(index, index + 1, rows);
      }
      return {
        _kind.list: services,
        if (before == null) _kind.active: first['id'],
        if (before != null &&
            {
              ...before.keys,
              ...first.keys,
            }.any((name) => (before[name] ?? '') != (first[name] ?? '')))
          'serviceChecks': _without(first['id']),
      };
    });
    if (!saved || !mounted) return saved;
    final ids = {for (final row in rows) row['id']};
    final services = [
      for (final row in _desktop.services(_kind))
        if (ids.contains(row['id'])) row,
    ];
    if (test) {
      _test(services);
      return true;
    }
    final missing = _desktop.missing(services.first);
    final count = {'count': rows.length};
    if (!_ai) {
      _say(
        missing.isEmpty
            ? _l('msg.saved')
            : _l('msg.savedWithMissing', {'missing': missing}),
        warning: missing.isNotEmpty,
      );
    } else if (missing.isNotEmpty) {
      _say(
        _l(first['model'] == '' ? 'msg.savedNoModel' : 'msg.savedNoKey', count),
        warning: true,
      );
    } else {
      _say(rows.length == 1 ? _l('msg.savedOne') : _l('msg.savedCount', count));
    }
    return true;
  }

  /// Tests the services at the same time. The outcome is saved even if the
  /// person has left the page.
  Future<void> _test(List<Json> services, {bool all = false}) async {
    final desktop = _desktop;
    final ready = [
      for (final service in services)
        if (desktop.missing(service).isEmpty) service,
    ];
    if (ready.isEmpty) {
      final title = desktop.titleOf(_kind, services.first);
      return _say(
        all
            ? _l('msg.nothingToTest')
            : _ai
            ? _l('msg.incompleteCard', {'title': title})
            : _l('msg.missingBeforeTest', {
                'label': title,
                'missing': desktop.missing(services.first),
              }),
        warning: true,
      );
    }
    setState(() {
      _notice = null;
      _total = ready.length;
      _testing.addAll([for (final service in ready) service['id']]);
    });
    final results = (await Future.wait(ready.map(_try))).toList();
    await desktop.edit((_) {
      // A result says nothing about a service that has changed since.
      results.removeWhere((each) => !desktop.unchanged(_kind, each.service));
      return {
        'serviceChecks': {
          ...desktop.checks,
          for (final each in results) each.service['id']! as String: each.check,
        },
      };
    });
    if (!mounted) return;
    setState(() => _total = 0);
    if (results.isEmpty) return;
    if (!all && services.length == 1) {
      final result = results.single;
      return _say(
        result.text,
        details: result.details,
        warning: result.check['ok'] != true,
      );
    }
    final passed = results.where((each) => each.check['ok'] == true).length;
    final failed = results.length - passed;
    _say(
      _l('msg.batchDone', {
        'parts': [
          for (final (name, count) in [
            ('batchOk', passed),
            ('batchFail', failed),
            ('batchSkipped', services.length - ready.length),
          ])
            if (count > 0) _l('msg.$name', {'count': count}),
        ].join(desktop.l('common.listSeparator')),
      }),
      details: [
        for (final result in results) result.text,
        if (results.length > 1) _l('msg.batchNote'),
      ].join('\n'),
      warning: failed > 0,
    );
  }

  Future<_Result> _try(Json service) async {
    final desktop = _desktop;
    final language = desktop.t('en', 'zh');
    final audio = _ai ? null : clipSeconds[language];
    final title = desktop.titleOf(_kind, service);
    final at = DateTime.now().millisecondsSinceEpoch;
    _Result result;
    try {
      final reply = Prefs(
        await desktop.core.call('test_service', {
          'kind': _kind.name,
          'profileId': service['id'],
          'language': language,
        }) as Json,
      );
      if (!_ai && reply.text('text').trim().isEmpty) {
        throw CoreError(_l('msg.emptyText'));
      }
      final ms = reply.number('elapsedMs', 0);
      final grade = desktop.grade(ms, audio);
      final time = {'latency': latency(ms), 'grade': grade.label};
      final tested = '${reply.text('model')} · ${reply.text('route')}';
      result = (
        service: service,
        check: {
          'ok': true,
          'at': at,
          'latencyMs': ms,
          if (!_ai) 'audioSec': audio,
          if (!_ai) 'tested': tested,
        },
        text: _ai
            ? _l(
                switch (grade.tone) {
                  Tone.bad => 'msg.tooSlow',
                  Tone.slow => 'msg.slow',
                  _ => 'msg.ok',
                },
                {'model': title, ...time},
              )
            : _l('msg.testOk', {
                'label': tested,
                'sec': audio!.toStringAsFixed(1),
                ...time,
              }),
        details: _ai
            ? [
                _l('detail.provider', {
                  'value': desktop.subtitleOf(_kind, service),
                }),
                _l('detail.model', {'value': service['model']!}),
                _l('detail.roundTrip', time),
                _l('detail.reply', {'value': reply.text('text')}),
                _l('detail.time', {'value': desktop.dateAndTime(at)}),
              ].join('\n')
            : _l('msg.testDetail', {'text': reply.text('text')}),
      );
    } catch (failure) {
      final message = {'message': '$failure'};
      result = (
        service: service,
        check: {'ok': false, 'at': at, 'reason': '$failure'},
        text: _ai
            ? _l('msg.modelFailed', {'model': title, ...message})
            : '$title: ${_l('msg.testFailed', message)}',
        details: '',
      );
    }
    _testing.remove(service['id']);
    if (mounted) setState(() {});
    return result;
  }

  /// The last test in a word, and what to know about it.
  ({String text, String hint, Tone tone}) _status(Json service) {
    final Desktop(:l, :t) = _desktop;
    if (_testing.contains(service['id'])) {
      return (
        text: _l('status.testing'),
        hint: _l('status.testingHint'),
        tone: Tone.plain,
      );
    }
    final missing = _desktop.missing(service);
    if (missing.isNotEmpty) {
      return (
        text: _l(_ai ? 'status.incomplete' : 'status.needsSetup'),
        hint: missing,
        tone: Tone.slow,
      );
    }
    final json = _desktop.checks[service['id']] as Json?;
    if (json == null) {
      return (
        text: _l('status.untested'),
        hint: t(
          'Not tested. Choose Test in the menu to see if it works.',
          '还没测试，可以在菜单中点「测试」试一下。',
        ),
        tone: Tone.plain,
      );
    }
    final check = Prefs(json);
    final ok = check.flag('ok');
    final at = check.number('at', 0);
    final when = _desktop.dateAndTime(at);
    final reason = check.text('reason', l('common.unknownReason'));
    final ms = json['latencyMs'] as num?;
    final grade = ms == null
        ? null
        : _desktop.grade(ms.round(), json['audioSec'] as num?);
    final stale =
        DateTime.now().millisecondsSinceEpoch - at >
        Duration.millisecondsPerDay;
    final verdict = _ai
        ? _l('status.whenKnown', {
                'when': when,
                'verdict': _l(ok ? 'status.verdictPass' : 'status.verdictFail'),
              }) +
              (ok ? '' : ': $reason')
        : ok
        ? [
            _l('status.availableHint', {'when': when}),
            if (check.text('tested') case final tested when tested.isNotEmpty)
              tested,
          ].join(' · ')
        : _l('status.unavailableHint', {'when': when, 'reason': reason});
    return (
      text: !ok
          ? _l('status.unavailable')
          : ms == null
          ? _l('status.available')
          : latency(ms.round()),
      hint: [
        verdict,
        if (grade != null) ' · ${grade.label}',
        if (stale) _ai ? ' · ${_l('status.staleNote')}' : _l('staleSuffix'),
      ].join(),
      tone: !ok
          ? Tone.bad
          : stale
          ? Tone.plain
          : grade?.tone ?? Tone.good,
    );
  }

  @override
  Widget build(BuildContext context) {
    final Desktop(:l, :prefs) = _desktop;
    final services = _desktop.services(_kind);
    final notice = _notice;
    return SettingSection(
      title: _l('title'),
      footer: _ai && !prefs.flag('aiEnabled')
          ? _l('inactiveAiOff')
          : _l('desc'),
      rows: [
        for (final service in services) _row(service),
        if (services.isEmpty) ExplanationRow(_l('empty')),
        SettingRow(
          glyph: AppGlyphs.add,
          title: l('common.new'),
          trailing: InfoButton(
            label: _l('helpAria'),
            open: _help,
            onPressed: () => setState(() => _help = !_help),
          ),
          onTap: _busy
              ? null
              : () => editService(context, kind: _kind, submit: _submit),
        ),
        if (_help) ExplanationRow(_l(_ai ? 'pickAdvice' : 'help')),
        if (services.isNotEmpty)
          SettingRow(
            glyph: AppGlyphs.sync,
            title: _total > 0
                ? _l('testingBatch', {
                    'done': _total - _testing.length,
                    'total': _total,
                  })
                : _l('testAll'),
            onTap: _busy ? null : () => _test(services, all: true),
          ),
        if (notice != null)
          _NoticeRow(
            text: notice.text,
            details: notice.details,
            warning: notice.warning,
            onClose: () => setState(() => _notice = null),
          ),
      ],
    );
  }

  Widget _row(Json service) {
    final Desktop(:l) = _desktop;
    final id = service['id'];
    final title = _desktop.titleOf(_kind, service);
    final active = _desktop.prefs.json[_kind.active] == id;
    final status = _status(service);
    final colors = context.colorScheme;
    final (color, ink) = switch (status.tone) {
      Tone.plain => (colors.surfaceContainerHighest, colors.onSurfaceVariant),
      Tone.good => (colors.successContainer, colors.onSuccessContainer),
      Tone.slow => (colors.warningContainer, colors.onWarningContainer),
      Tone.bad => (colors.errorContainer, colors.onErrorContainer),
    };
    return SettingRow(
      key: ValueKey(id),
      leading: SelectionCheck(visible: active),
      title: title,
      subtitle: _desktop.subtitleOf(_kind, service),
      onTap: _busy
          ? null
          : () {
              if (!active) _write((_) => {_kind.active: id});
            },
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          Flexible(
            child: Tooltip(
              message: status.hint,
              child: TonalChip(
                label: status.text,
                color: color,
                foregroundColor: ink,
              ),
            ),
          ),
          PopupAnchor(
            targetBuilder: (open) => IconButton(
              tooltip: _desktop.t('More actions', '更多操作'),
              onPressed: _busy ? null : open,
              icon: const GlyphIcon(Glyphs.more),
            ),
            popupBuilder: (_) => PopupMenu(
              items: [
                PopupMenuItem(
                  label: l('common.test'),
                  glyph: AppGlyphs.sync,
                  onPressed: () => _test([service]),
                ),
                PopupMenuItem(
                  label: l('common.edit'),
                  glyph: AppGlyphs.edit,
                  onPressed: () => editService(
                    context,
                    kind: _kind,
                    initial: service,
                    submit: _submit,
                  ),
                ),
                PopupMenuItem(
                  label: l('common.delete'),
                  glyph: AppGlyphs.delete,
                  danger: true,
                  onPressed: () => _delete(service),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// What came of the last change or test, until it is closed.
class _NoticeRow extends StatelessWidget {
  const _NoticeRow({
    required this.text,
    required this.details,
    required this.warning,
    required this.onClose,
  });

  final String text;
  final String details;
  final bool warning;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final color = warning
        ? colors.onWarningContainer
        : colors.onSuccessContainer;
    return DecorationListItem(
      leading: GlyphIcon(
        warning ? AppGlyphs.error : AppGlyphs.checkCircle,
        color: color,
      ),
      title: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: SelectableText.rich(
          TextSpan(
            style: AppTextStyle.footnote.of(context).copyWith(color: color),
            children: [
              TextSpan(text: text),
              if (details.isNotEmpty)
                TextSpan(
                  text: '\n$details',
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
            ],
          ),
        ),
      ),
      trailing: IconButton(
        tooltip: Desktop.of(context).l('common.close'),
        onPressed: onClose,
        icon: const GlyphIcon(Glyphs.close),
      ),
    );
  }
}
