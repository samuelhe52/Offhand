import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../rows.dart';

/// The frame of this folder's dialogs. The sections scroll between the title
/// and the buttons.
class TransferSheet extends StatelessWidget {
  const TransferSheet({
    super.key,
    required this.title,
    this.description,
    required this.sections,
    this.status = '',
    required this.actions,
    this.locked = false,
    this.phase,
  });

  final String title;
  final String? description;
  final List<Widget> sections;

  /// How it went, above the buttons.
  final String status;
  final List<Widget> actions;

  /// Clicking outside and Escape do nothing.
  final bool locked;

  /// Changes when a button starts something. The buttons are then new ones:
  /// prism_ui 0.2.0 fails an assertion when a button is disabled while its
  /// press still shows.
  final Object? phase;

  @override
  Widget build(BuildContext context) {
    final small = context.listCaptionStyle;
    return PopScope(
      canPop: !locked,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 22, 24, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(
                  title,
                  style: AppTextStyle.headline
                      .of(context)
                      .copyWith(color: context.colorScheme.onSurface),
                ),
                if (description case final description?)
                  Text(description, style: small),
              ],
            ),
          ),
          Flexible(
            child: TopInsetScope(
              inset: 0,
              child: SectionsView(shrinkWrap: true, children: sections),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 10, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                if (status.isNotEmpty)
                  Semantics(
                    liveRegion: true,
                    child: SelectableText(status, style: small),
                  ),
                Row(
                  key: ValueKey(phase),
                  mainAxisAlignment: MainAxisAlignment.end,
                  spacing: 8,
                  children: actions,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A row that does something, faded while it cannot.
class ActionRow extends StatelessWidget {
  const ActionRow({
    super.key,
    this.glyph,
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    required this.onTap,
  });

  final Glyph? glyph;
  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: onTap == null ? 0.45 : 1,
    child: SettingRow(
      glyph: glyph,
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
          child: Checkbox(
            value: value,
            onChanged: onChanged == null ? null : (on) => onChanged(on!),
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
