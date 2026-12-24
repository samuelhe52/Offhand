import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../core.dart';
import '../desktop.dart';
import '../glyphs.dart';
import '../permission_rows.dart';
import '../reports/log.dart';
import '../reports/report.dart';
import '../reports/status.dart';
import '../rows.dart';
import '../shell/page.dart';

/// What may keep dictation from working, and a report for when that does not
/// help.
class DiagnosticsPage extends StatefulWidget {
  const DiagnosticsPage({super.key});

  @override
  State<DiagnosticsPage> createState() => _DiagnosticsPageState();
}

class _DiagnosticsPageState extends State<DiagnosticsPage> {
  Desktop? _desktop;
  bool _reading = false;
  Json? _log;
  String _logProblem = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_desktop != null) return;
    _desktop = Desktop.of(context);
    unawaited(
      Future.wait([_desktop!.refreshHealth(), _desktop!.weights()])
          .then<void>((_) {})
          .catchError(_desktop!.error),
    );
    unawaited(_readLog());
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
    final l = desktop.l;
    return AppPageView(
      AppPage.diagnostics,
      sections: [
        SettingSection(
          rows: [
            for (final part in partsOf(desktop))
              SettingRow(
                key: ValueKey(part.name),
                leading: _statusIcon(context, part.status),
                title: part.name,
                subtitle: part.detail,
                problem: part.status == Status.bad,
                end: Glyphs.chevronForward,
                onTap: () => desktop.page.value = part.page,
              ),
          ],
        ),
        if (desktop.health.mac)
          const PermissionSection(key: ValueKey('permissions')),
        LogSection(
          key: const ValueKey('log'),
          text: _log?['text'] as String? ?? '',
          problem: _logProblem,
          loading: _reading,
          onRefresh: _readLog,
        ),
        SettingSection(
          key: const ValueKey('report'),
          rows: [
            SettingRow(
              title: '${l('diagnosticsReport.title')}…',
              onTap: () => showReport(context),
            ),
          ],
        ),
      ],
    );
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
    Status.bad => (AppGlyphs.error, colors.onWarningContainer),
  };
  return GlyphIcon(glyph, color: color);
}
