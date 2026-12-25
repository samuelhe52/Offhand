import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../shell/panel.dart';

/// Shows the license of the app and of everything it is built with.
Future<void> showLicenses(BuildContext context) =>
    showPanel<void>(context, const _Licenses());

class _Licenses extends StatefulWidget {
  const _Licenses();

  @override
  State<_Licenses> createState() => _LicensesState();
}

class _LicensesState extends State<_Licenses> {
  /// Names, and below them the paragraphs of their license.
  late final Future<List<(String, bool)>> _lines = _read();

  static Future<List<(String, bool)>> _read() async {
    final entries = await LicenseRegistry.licenses.toList();
    final own = entries.indexWhere((e) => e.packages.contains('Offhand'));
    if (own > 0) entries.insert(0, entries.removeAt(own));
    return [
      for (final entry in entries) ...[
        (entry.packages.join(', '), true),
        for (final paragraph in entry.paragraphs) (paragraph.text, false),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => Panel(
    title: Desktop.of(context).t('Licenses', '许可证'),
    body: FutureBuilder(
      future: _lines,
      builder: (context, read) {
        final lines = read.data ?? const [];
        final name = AppTextStyle.headline.of(context);
        final text = AppTextStyle.caption1
            .of(context)
            .copyWith(color: context.colorScheme.onSurfaceVariant);
        // There are thousands. Only those in view are laid out.
        return SelectionArea(
          child: ListView.builder(
            padding: EdgeInsets.fromLTRB(28, context.contentTopPadding, 28, 20),
            itemCount: lines.length,
            itemBuilder: (context, index) {
              final (line, isName) = lines[index];
              return Padding(
                padding: EdgeInsets.only(top: isName && index > 0 ? 28 : 8),
                child: Text(line, style: isName ? name : text),
              );
            },
          ),
        );
      },
    ),
  );
}
