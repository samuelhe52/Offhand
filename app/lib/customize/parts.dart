import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../rows.dart';

/// A paragraph in a group of rows. Text between `**` is bold.
class NoteRow extends StatelessWidget {
  const NoteRow(this.text, {super.key, this.warning = false, this.trailing});

  final String text;
  final bool warning;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    return DecorationListItem(
      trailing: trailing,
      title: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text.rich(
          TextSpan(
            children: [
              for (final (index, part) in text.split('**').indexed)
                TextSpan(
                  text: part,
                  style: index.isOdd ? AppTextStyle.emphasis : null,
                ),
            ],
          ),
          style: AppTextStyle.footnote
              .of(context)
              .copyWith(
                color: warning
                    ? colors.onWarningContainer
                    : colors.onSurfaceVariant,
              ),
        ),
      ),
    );
  }
}

/// A switch with a button that explains it in a row below.
class HelpedToggle {
  const HelpedToggle({
    required this.title,
    required this.subtitle,
    required this.help,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final String help;
  final bool value;
  final ValueChanged<bool>? onChanged;

  List<Widget> rows(
    Desktop desktop, {
    required bool open,
    required VoidCallback onHelp,
  }) => [
    SettingRow(
      title: title,
      subtitle: subtitle,
      trailingInset: Switch.edgeInset,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InfoButton(
            label: desktop.l('settings.helpAria', {'label': title}),
            open: open,
            onPressed: onHelp,
          ),
          Switch(value: value, onChanged: onChanged, semanticLabel: title),
        ],
      ),
      onTap: onChanged == null ? null : () => onChanged!(!value),
    ),
    if (open) ExplanationRow(help),
  ];
}

/// The cloud speech model in use, or null for a local one. `known` is false
/// until the core has answered.
class ActiveModel extends StatefulWidget {
  const ActiveModel({super.key, required this.builder});

  final Widget Function(Json? model, {required bool known}) builder;

  @override
  State<ActiveModel> createState() => _ActiveModelState();
}

class _ActiveModelState extends State<ActiveModel> {
  Object? _question;
  Json? _model;
  bool _known = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final desktop = Desktop.of(context);
    final cloud = desktop.prefs.text('workMode') == 'cloud_api';
    // A recording can change which protocol the core uses for a service.
    final question = cloud
        ? ('${desktop.speechService}', desktop.historyVersion)
        : 'local';
    if (question == _question) return;
    _question = question;
    if (cloud) {
      unawaited(_ask(desktop.core, question));
    } else {
      _model = null;
      _known = true;
    }
  }

  Future<void> _ask(Core core, Object question) async {
    Json? model;
    try {
      model = await core.call('active_model') as Json?;
    } catch (_) {
      // The page says that the details did not load.
    }
    if (!mounted || question != _question) return;
    setState(() {
      _model = model;
      _known = true;
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(_model, known: _known);
}
