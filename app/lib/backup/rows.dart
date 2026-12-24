import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../rows.dart';

/// A row that does something, faded while it cannot.
class ActionRow extends StatelessWidget {
  const ActionRow({
    super.key,
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    required this.onTap,
  });

  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: onTap == null ? 0.45 : 1,
    child: SettingRow(
      leading: leading,
      title: title,
      subtitle: subtitle,
      trailing: trailing,
      onTap: onTap,
    ),
  );
}

/// A row that chooses one of several things.
class CheckRow extends StatelessWidget {
  const CheckRow({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    return ActionRow(
      // As wide as the drawn box, to stand where icons do. A click beside it is
      // a click on the row.
      leading: SizedBox.square(
        dimension: 48 - 2 * Checkbox.edgeInset,
        child: OverflowBox(
          maxWidth: 48,
          maxHeight: 48,
          child: Semantics(
            label: title,
            child: Checkbox(
              value: value,
              onChanged: onChanged == null ? null : (on) => onChanged(on!),
            ),
          ),
        ),
      ),
      title: title,
      subtitle: subtitle,
      trailing: trailing,
      onTap: onChanged == null ? null : () => onChanged(!value),
    );
  }
}

/// The word or number at the end of a row.
class RowValue extends StatelessWidget {
  const RowValue(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: context.listCaptionStyle.copyWith(color: color));
}
