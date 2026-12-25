import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../core.dart';
import '../desktop.dart';
import '../glyphs.dart';
import '../permission_rows.dart';
import '../reports/licenses.dart';
import '../reports/log.dart';
import '../reports/report.dart';
import '../reports/status.dart';
import '../rows.dart';
import '../shell/page.dart';

/// Which version this is, what may keep dictation from working, and a report
/// for when that does not help.
class HelpPage extends StatefulWidget {
  const HelpPage({super.key});

  @override
  State<HelpPage> createState() => _HelpPageState();
}

class _HelpPageState extends State<HelpPage> {
  Desktop? _desktop;
  bool _reading = false;
  Json? _log;
  String _logProblem = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_desktop != null) return;
    _desktop = Desktop.of(context)..page.addListener(_visit);
    _visit();
  }

  @override
  void dispose() {
    _desktop?.page.removeListener(_visit);
    super.dispose();
  }

  /// Looks at everything again, also when the person comes back from another
  /// place.
  void _visit() {
    if (_desktop!.page.value != AppPage.help) return;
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
    final Desktop(:health, :l, :t) = desktop;
    return AppPageView(
      AppPage.help,
      sections: [
        SettingSection(
          footer: t(
            'AGPL-3.0. Began as a rewrite of SayIt by crosswk. Icons and '
                'interface parts are from FlClash and prism_ui by chen08209, '
                'GPL-3.0.',
            'AGPL-3.0。最初是对 crosswk 的 SayIt 的重写。图标和界面组件来自 '
                'chen08209 的 FlClash 与 prism_ui，GPL-3.0。',
          ),
          rows: [
            SettingRow(
              title: 'Offhand',
              subtitle: t('Version ${health.version}', '版本 ${health.version}'),
              trailingInset: blankAfterText,
              trailing: TextButton(
                onPressed: () =>
                    desktop.openLink('https://github.com/samuelhe52/Offhand'),
                child: Text(t('Source code', '源代码')),
              ),
            ),
            SettingRow(
              title: t('Licenses', '许可证'),
              end: Glyphs.chevronForward,
              onTap: () => showLicenses(context),
            ),
          ],
        ),
        if (health.translocated)
          SettingSection(
            key: const ValueKey('translocated'),
            rows: [WarningRow(l('permissions.translocated'))],
          ),
        SettingSection(
          key: const ValueKey('parts'),
          title: t('Status', '状态'),
          rows: [
            for (final part in partsOf(desktop))
              SettingRow(
                key: ValueKey(part.name),
                leading: _statusIcon(context, part.status),
                title: part.name,
                subtitle: part.detail,
                problem: part.status == Status.bad,
                end: Glyphs.chevronForward,
                onTap: () => desktop.open(part.page),
              ),
          ],
        ),
        if (health.mac) const PermissionSection(key: ValueKey('permissions')),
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
