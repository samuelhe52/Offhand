import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../glyphs.dart';
import '../reports/log.dart';
import '../reports/report.dart';
import '../reports/status.dart';
import '../rows.dart';

class DiagnosticsPage extends StatefulWidget {
  const DiagnosticsPage({super.key});

  @override
  State<DiagnosticsPage> createState() => _DiagnosticsPageState();
}

class _DiagnosticsPageState extends State<DiagnosticsPage> {
  Desktop? _desktop;
  bool _checking = false;
  bool _reading = false;
  List<String>? _devices;
  Json? _log;
  String _logProblem = '';
  bool _answer = false;

  /// How often the page has been opened. It stays alive in between.
  int _visit = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_desktop != null) return;
    _desktop = Desktop.of(context);
    _desktop!.page.addListener(_opened);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _desktop?.page.removeListener(_opened);
    super.dispose();
  }

  void _opened() {
    if (_desktop!.page.value != 'diagnostics') return;
    setState(() => _visit++);
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (_checking) return;
    final desktop = _desktop!;
    setState(() => _checking = true);
    try {
      await Future.wait([
        desktop.refreshHealth(),
        desktop.weights(),
        _readLog(),
        if (desktop.prefs.text('workMode') == 'local') _findDevices(),
      ]);
    } catch (failure) {
      desktop.error(failure);
    }
    if (mounted) setState(() => _checking = false);
  }

  Future<void> _findDevices() async {
    try {
      _devices = (await _desktop!.core.call('accelerators') as List)
          .cast<String>();
    } catch (_) {
      _devices = null;
    }
  }

  Future<void> _readLog() async {
    if (_reading) return;
    setState(() {
      _reading = true;
      _logProblem = '';
    });
    try {
      _log = await _desktop!.core.call('diagnostic_log') as Json;
    } catch (failure) {
      _log = null;
      _logProblem = '$failure';
    }
    if (mounted) setState(() => _reading = false);
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :prefs, :health) = desktop;
    final sections = [
      SettingSection(
        title: l('diagnostics.systemStatus'),
        footer: prefs.flag('aiEnabled')
            ? null
            : l('diagnostics.aiDisabledHint'),
        rows: [
          for (final part in partsOf(
            desktop,
            devices: _devices,
            memory: (_log?['memoryMb'] as num?)?.toInt(),
            checking: _checking,
          ))
            SettingRow(
              leading: _statusIcon(context, part.status),
              title: part.name,
              subtitle: part.detail,
              trailing: const GlyphIcon(Glyphs.chevronForward),
              onTap: () => desktop.page.value = part.page,
            ),
          SettingRow(
            glyph: AppGlyphs.sync,
            title: l('diagnostics.${_checking ? 'checking' : 'refreshStatus'}'),
            onTap: _checking ? null : _refresh,
          ),
        ],
      ),
      SettingSection(
        title: l('diagnostics.faqTitle'),
        rows: [
          SettingRow(
            title: l('diagnostics.faq.insertQuestion'),
            trailing: GlyphIcon(
              _answer ? Glyphs.chevronDown : Glyphs.chevronForward,
            ),
            onTap: () => setState(() => _answer = !_answer),
          ),
          if (_answer)
            DecorationListItem(
              title: DefaultTextStyle.merge(
                style: context.listCaptionStyle,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    for (var step = 1; step <= 5; step++)
                      _Bold(
                        '$step. ${l('diagnostics.faq.insert$step'
                        '${health.mac && (step == 3 || step == 4) ? 'Mac' : ''}')}',
                      ),
                    Text(l('diagnostics.faq.insertFooter')),
                  ],
                ),
              ),
            ),
        ],
      ),
      LogSection(
        text: _log?['text'] as String? ?? '',
        problem: _logProblem,
        loading: _reading,
        onRefresh: _readLog,
      ),
      ReportSection(visit: _visit),
    ];
    // One child, because a list drops those that scroll out of sight, and what
    // was written in the report with them.
    return SectionsView(children: [SectionColumn(children: sections)]);
  }
}

/// Not a widget of its own, because rows leave the right space for a
/// [GlyphIcon] only when they get it directly.
GlyphIcon _statusIcon(BuildContext context, Status status) {
  final colors = context.colorScheme;
  final (glyph, color) = switch (status) {
    Status.ok => (AppGlyphs.checkCircle, colors.onSuccessContainer),
    Status.off => (AppGlyphs.block, null),
    Status.unknown => (AppGlyphs.info, null),
    Status.bad => (AppGlyphs.error, colors.error),
  };
  return GlyphIcon(glyph, color: color);
}

/// Shows `**text**` in bold.
class _Bold extends StatelessWidget {
  const _Bold(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        for (final (index, part) in text.split('**').indexed)
          TextSpan(
            text: part,
            style: index.isOdd
                ? TextStyle(
                    fontWeight: FontWeight.w600,
                    color: context.colorScheme.onSurface,
                  )
                : null,
          ),
      ],
    ),
  );
}
