import 'dart:async';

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

/// The saved services of one kind. A click uses one, and each says how its
/// last test went.
class ServiceSection extends StatefulWidget {
  const ServiceSection(this.kind, {super.key});

  final ServiceKind kind;

  @override
  State<ServiceSection> createState() => _ServiceSectionState();
}

class _ServiceSectionState extends State<ServiceSection> {
  late Desktop _desktop;

  /// The services being tested.
  final _testing = <Object?>{};

  ServiceKind get _kind => widget.kind;
  bool get _ai => _kind == ServiceKind.ai;

  String _l(String key, [Map<String, Object> values = const {}]) =>
      _desktop.l('${_kind.name}.$key', values);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _desktop = Desktop.of(context);
  }

  Json _without(Object? id) => {..._desktop.checks}..remove(id);

  void _use(Json service) =>
      unawaited(_desktop.edit((_) => {_kind.active: service['id']}));

  Future<bool> _delete(Json service) async {
    final agreed = await confirm(
      context,
      title: _desktop.t(
        'Delete ${_desktop.titleOf(_kind, service)}?',
        '删除「${_desktop.titleOf(_kind, service)}」？',
      ),
      message: _desktop.t('Its key is deleted too.', '它的密钥也会一起删除。'),
      action: _desktop.l('common.delete'),
    );
    if (!agreed || !mounted) return false;
    final id = service['id'];
    return _desktop.edit((_) {
      final rest = [
        for (final row in _desktop.services(_kind))
          if (row['id'] != id) row,
      ];
      return {
        _kind.list: rest,
        if (_desktop.prefs.text(_kind.active) == id)
          _kind.active: rest.firstOrNull?['id'] ?? '',
        'serviceChecks': _without(id),
      };
    });
  }

  /// Saves the service, and tests it if the change could have broken it.
  Future<bool> _submit(Json service) async {
    final id = service['id'];
    var changed = true;
    final saved = await _desktop.edit((_) {
      final services = [..._desktop.services(_kind)];
      final index = services.indexWhere((row) => row['id'] == id);
      if (index < 0) {
        services.add(service);
      } else {
        final before = services[index];
        services[index] = service;
        changed = {...before.keys, ...service.keys}
            .where((name) => name != 'name')
            .any((name) => (before[name] ?? '') != (service[name] ?? ''));
      }
      return {
        _kind.list: services,
        if (index < 0) _kind.active: id,
        if (index >= 0 && changed) 'serviceChecks': _without(id),
      };
    });
    if (saved && changed && mounted) _test([?_saved(id)]);
    return saved;
  }

  Json? _saved(Object? id) =>
      _desktop.services(_kind).where((row) => row['id'] == id).firstOrNull;

  /// Tests the services at the same time. The outcome is saved even if the
  /// person has left the page.
  void _test(List<Json> services) {
    final ready = [
      for (final service in services)
        if (_desktop.missing(service).isEmpty &&
            !_testing.contains(service['id']))
          service,
    ];
    if (ready.isEmpty) return;
    setState(() => _testing.addAll([for (final row in ready) row['id']]));
    for (final service in ready) {
      unawaited(_testOne(service));
    }
  }

  Future<void> _testOne(Json service) async {
    final desktop = _desktop;
    final check = await _check(desktop, service);
    // It says nothing about a service that has changed since.
    await desktop.edit(
      (_) => {
        if (desktop.unchanged(_kind, service))
          'serviceChecks': {...desktop.checks, '${service['id']}': check},
      },
    );
    _testing.remove(service['id']);
    if (!mounted) return;
    setState(() {});
    final now = _saved(service['id']);
    if (now != null && !desktop.unchanged(_kind, service)) _test([now]);
  }

  Future<Json> _check(Desktop desktop, Json service) async {
    final language = desktop.t('en', 'zh');
    final at = DateTime.now().millisecondsSinceEpoch;
    try {
      final reply = Fields(
        await desktop.core.call('test_service', {
          'kind': _kind.name,
          'profileId': service['id'],
          'language': language,
        }) as Json,
      );
      if (!_ai && reply.text('text').trim().isEmpty) {
        throw CoreError(desktop.l('asr.msg.emptyText'));
      }
      return {
        'ok': true,
        'at': at,
        'latencyMs': reply.number('elapsedMs'),
        if (!_ai) 'audioSec': clipSeconds[language],
        if (!_ai) 'tested': '${reply.text('model')} · ${reply.text('route')}',
      };
    } catch (failure) {
      return {'ok': false, 'at': at, 'reason': '$failure'};
    }
  }

  Future<void> _edit([Json? service]) => editService(
    context,
    kind: _kind,
    initial: service,
    submit: _submit,
    delete: service == null ? null : () => _delete(service),
  );

  @override
  Widget build(BuildContext context) {
    final services = _desktop.services(_kind);
    return SettingSection(
      title: _l('title'),
      actions: [
        if (services.length > 1)
          IconButtonData(
            glyph: AppGlyphs.sync,
            tooltip: _l('testAll'),
            onPressed: () => _test(services),
          ),
        if (services.isNotEmpty)
          IconButtonData(
            glyph: AppGlyphs.add,
            tooltip: _l('add'),
            onPressed: _edit,
          ),
      ],
      rows: [
        for (final service in services) _row(service),
        if (services.isEmpty)
          SettingRow(
            key: const ValueKey('empty'),
            glyph: AppGlyphs.add,
            title: _l('add'),
            onTap: _edit,
          ),
      ],
    );
  }

  Widget _row(Json service) {
    final id = service['id'];
    final active = _desktop.prefs.text(_kind.active) == id;
    final missing = _desktop.missing(service);
    final testing = _testing.contains(id);
    final check = Fields(_desktop.checks[id] as Json? ?? const {});
    final failed = check.json.isNotEmpty && !check.flag('ok') && !testing;
    return SettingRow(
      key: ValueKey(id),
      leading: RowCheck(shown: active),
      title: _desktop.titleOf(_kind, service),
      problem: missing.isNotEmpty || failed,
      subtitle: missing.isNotEmpty
          ? missing
          : failed
          ? check.text('reason', _desktop.l('common.unknownReason'))
          : _desktop.subtitleOf(_kind, service),
      onTap: active ? null : () => _use(service),
      trailingInset: blankAfterButton(context, AppGlyphs.edit),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          if (missing.isEmpty)
            _Check(
              check: check,
              testing: testing,
              onTap: () => _test([service]),
            ),
          IconButton(
            tooltip:
                '${_desktop.l('common.edit')} '
                '${_desktop.titleOf(_kind, service)}',
            onPressed: () => _edit(service),
            icon: const GlyphIcon(AppGlyphs.edit),
          ),
        ],
      ),
    );
  }
}

/// How the last test went. A click tests again.
class _Check extends StatelessWidget {
  const _Check({
    required this.check,
    required this.testing,
    required this.onTap,
  });

  /// Empty before the first test.
  final Fields check;
  final bool testing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l) = desktop;
    final colors = context.colorScheme;
    final duration = context.motionDuration(const Duration(milliseconds: 200));
    final tested = check.json.isNotEmpty;
    final ok = check.flag('ok');
    final ms = (check.json['latencyMs'] as num?)?.round();
    final at = check.number('at');
    // A result from yesterday says little about today.
    final old =
        DateTime.now().millisecondsSinceEpoch - at >
        Duration.millisecondsPerDay;
    final tone = testing || !tested || (ok && old)
        ? Tone.plain
        : !ok
        ? Tone.bad
        : ms == null
        ? Tone.good
        : desktop.grade(ms, check.json['audioSec'] as num?);
    final (color, ink) = switch (tone) {
      Tone.plain => (
        colors.onSurface.withValues(alpha: 0.06),
        colors.onSurfaceVariant,
      ),
      Tone.good => (colors.successContainer, colors.onSuccessContainer),
      Tone.slow => (colors.warningContainer, colors.onWarningContainer),
      Tone.bad => (colors.errorContainer, colors.onErrorContainer),
    };
    final text = !tested
        ? l('common.test')
        : !ok
        ? l('asr.status.unavailable')
        : ms == null
        ? l('asr.status.available')
        : latency(ms);
    return Semantics(
      // Apart from the row, which does something else or nothing.
      container: true,
      button: true,
      child: Tooltip(
        message: !tested
            ? l('common.test')
            : desktop.t(
                'Tested ${desktop.dateAndTime(at)}. Click to test again',
                '测试于 ${desktop.dateAndTime(at)}，点击重新测试',
              ),
        child: PressRegion(
          onTap: testing ? null : onTap,
          shape: AppShape.full,
          overlay: PressRegion.hoverOverlay,
          child: AnimatedContainer(
            duration: duration,
            height: 30,
            constraints: const BoxConstraints(minWidth: 72),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            decoration: ShapeDecoration(color: color, shape: AppShape.full),
            child: AnimatedSwitcher(
              duration: duration,
              layoutBuilder: swapsAt(Alignment.center),
              child: testing
                  ? ActivityIndicator(
                      key: const ValueKey('testing'),
                      size: 16,
                      semanticLabel: l('asr.status.testing'),
                    )
                  : Text(
                      text,
                      key: ValueKey(text),
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(color: ink),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
