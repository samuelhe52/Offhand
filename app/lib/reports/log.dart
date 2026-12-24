import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../glyphs.dart';
import '../rows.dart';

/// The end of the log, one line per event, newest first.
class LogSection extends StatefulWidget {
  const LogSection({
    super.key,
    required this.text,
    required this.problem,
    required this.loading,
    required this.onRefresh,
  });

  final String text;
  final String problem;
  final bool loading;
  final VoidCallback onRefresh;

  @override
  State<LogSection> createState() => _LogSectionState();
}

class _LogSectionState extends State<LogSection> {
  static const _filters = ['errors', 'warnings', 'all'];

  String _filter = 'errors';

  /// What each filter shows. A line is `[time] [level] [module] event`.
  late Map<String, List<String>> _lines = _sort();

  @override
  void didUpdateWidget(LogSection old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _lines = _sort();
  }

  Map<String, List<String>> _sort() {
    final all = widget.text.isEmpty
        ? const <String>[]
        : widget.text.split('\n');
    return {
      'errors': [...all.where((line) => line.contains('] [error] ['))],
      'warnings': [...all.where((line) => !line.contains('] [info] ['))],
      'all': all,
    };
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l) = desktop;
    final colors = context.colorScheme;
    final lines = _lines[_filter]!;
    final style = AppTextStyle.caption1
        .of(context)
        .copyWith(fontFamily: 'Menlo', color: colors.onSurfaceVariant);
    return SettingSection(
      title: l('diagnostics.runtimeLog'),
      footer: l('diagnostics.recentLog'),
      rows: [
        DecorationListItem(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              SegmentedControl(
                segments: [
                  for (final filter in _filters)
                    (
                      filter,
                      [
                        l('diagnostics.$filter'),
                        if (_lines[filter]!.isNotEmpty)
                          '(${_lines[filter]!.length})',
                      ].join(' '),
                    ),
                ],
                value: _filter,
                onChanged: (filter) => setState(() => _filter = filter),
              ),
              if (widget.problem.isNotEmpty || lines.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    widget.problem.isNotEmpty
                        ? l('diagnostics.readFailed', {
                            'message': widget.problem,
                          })
                        : l(
                            widget.loading
                                ? 'diagnostics.checking'
                                : switch (_filter) {
                                    'errors' => 'diagnostics.noErrors',
                                    'warnings' => 'diagnostics.noWarnings',
                                    _ => 'diagnostics.noLogs',
                                  },
                          ),
                    textAlign: TextAlign.center,
                    style: context.listCaptionStyle,
                  ),
                )
              else
                // There may be thousands of lines. Only those in view are laid
                // out.
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: SelectionArea(
                    child: ListView.builder(
                      primary: false,
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      itemCount: lines.length,
                      itemBuilder: (context, index) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          lines[index],
                          style: style.copyWith(
                            color: lines[index].contains('] [error] [')
                                ? colors.error
                                : lines[index].contains('] [warn] [')
                                ? colors.onWarningContainer
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        SettingRow(
          glyph: AppGlyphs.sync,
          title: l('diagnostics.refreshLog'),
          onTap: widget.loading ? null : widget.onRefresh,
        ),
        SettingRow(
          glyph: AppGlyphs.openExternal,
          title: l('diagnostics.openLogFolder'),
          onTap: () => unawaited(
            desktop.core.call('open_log_folder').catchError(desktop.error),
          ),
        ),
      ],
    );
  }
}
