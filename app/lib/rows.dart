import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'desktop.dart';
import 'glyphs.dart';

/// A titled group of rows. Each row draws its own shape, so without the card
/// behind them the window shows through as faint lines where two rows meet.
class SettingSection extends StatelessWidget {
  const SettingSection({
    super.key,
    this.title,
    this.footer,
    required this.rows,
  });

  final String? title;
  final String? footer;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => generateSection(
    title: title,
    footer: footer,
    items: [
      DecoratedBox(
        decoration: ShapeDecoration(
          color: context.raisedSurfaceLevel.colorOf(context.colorScheme),
          shape: AppShape.all(AppCorner.listGroup),
        ),
        child: generateGroup(rows),
      ),
    ],
  );
}

/// A settings row, spaced the way FlClash spaces its own (`ListItem`): the
/// control at the end stands where the text of other rows ends.
class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    this.glyph,
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.trailingInset = 0,
    this.selected,
    this.onTap,
  });

  final Glyph? glyph;
  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;

  /// The empty space the control already has around what it draws.
  final double trailingInset;
  final bool? selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final insets = context.listInsets;
    final subtitle = this.subtitle;
    return DecorationListItem(
      leading: leading ?? (glyph == null ? null : GlyphIcon(glyph!)),
      useItemIcon: glyph != null,
      title: Text(title),
      subtitle: subtitle == null || subtitle.isEmpty ? null : Text(subtitle),
      trailing: trailing,
      isSelected: selected,
      contentPadding: EdgeInsetsDirectional.only(
        start: insets.leading,
        end: trailing == null
            ? insets.leading
            : insets.trailing - trailingInset,
      ),
      onPressed: onTap,
    );
  }
}

/// A click anywhere on the row flips the switch.
class ToggleRow extends StatelessWidget {
  const ToggleRow({
    super.key,
    this.glyph,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final Glyph? glyph;
  final String title;
  final String? subtitle;
  final bool value;

  /// Null while something else has to be turned on first.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    return SettingRow(
      glyph: glyph,
      title: title,
      subtitle: subtitle,
      trailingInset: Switch.edgeInset,
      trailing: Switch(value: value, onChanged: onChanged),
      onTap: onChanged == null ? null : () => onChanged(!value),
    );
  }
}

/// A switch for one saved setting.
class PrefToggle extends StatelessWidget {
  const PrefToggle(
    this.name, {
    super.key,
    this.glyph,
    required this.title,
    this.subtitle,
    this.or = false,
    this.enabled = true,
  });

  final String name;
  final Glyph? glyph;
  final String title;
  final String? subtitle;

  /// What an unset setting means.
  final bool or;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    return ToggleRow(
      glyph: glyph,
      title: title,
      subtitle: subtitle,
      value: desktop.prefs.flag(name, or: or),
      onChanged: enabled ? (on) => desktop.save({name: on}) : null,
    );
  }
}

/// The choices, with [value] ticked. A click on that one only closes the menu.
/// Taken as a change, it could reset the form around it.
PopupMenu optionsMenu<T>(
  List<(T, String)> options,
  T value,
  ValueChanged<T>? onChanged,
) => PopupMenu(
  items: [
    for (final (option, label) in options)
      PopupMenuItem(
        label: label,
        checked: option == value,
        onPressed: () {
          if (option != value) onChanged?.call(option);
        },
      ),
  ],
);

/// Shows `**text**` in bold.
class BoldText extends StatelessWidget {
  const BoldText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        for (final (index, part) in text.split('**').indexed)
          TextSpan(
            text: part,
            style: index.isOdd ? AppTextStyle.emphasis : null,
          ),
      ],
    ),
    style: style,
  );
}

/// A click anywhere on the row opens a menu of the choices.
class OptionsRow<T> extends StatelessWidget {
  const OptionsRow({
    super.key,
    this.glyph,
    required this.title,
    this.subtitle,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final Glyph? glyph;
  final String title;
  final String? subtitle;
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    PopupOpen? openMenu;
    final onChanged = this.onChanged;
    return SettingRow(
      glyph: glyph,
      title: title,
      subtitle: subtitle,
      trailingInset: 13.7,
      onTap: onChanged == null ? null : () => openMenu?.call(),
      trailing: PopupAnchor(
        bare: true,
        targetBuilder: (open) {
          openMenu = open;
          return TextButton(
            onPressed: onChanged == null ? null : open,
            style: ButtonStyle.from(
              foregroundColor: context.colorScheme.onSurfaceVariant,
              textStyle: context.listTitleStyle,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                Flexible(
                  child: PopupValueText(
                    options
                            .where((option) => option.$1 == value)
                            .firstOrNull
                            ?.$2 ??
                        '',
                    alignment: AlignmentDirectional.centerEnd,
                  ),
                ),
                const GlyphIcon(Glyphs.picker),
              ],
            ),
          );
        },
        popupBuilder: (_) => optionsMenu(options, value, onChanged),
      ),
    );
  }
}

/// A few choices side by side. A row measures its trailing widget, so the
/// control needs a fixed width.
class SegmentsRow<T> extends StatelessWidget {
  const SegmentsRow({
    super.key,
    this.glyph,
    required this.title,
    required this.width,
    required this.segments,
    required this.value,
    required this.onChanged,
  });

  final Glyph? glyph;
  final String title;
  final double width;
  final List<(T, String)> segments;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => SettingRow(
    glyph: glyph,
    title: title,
    trailing: SizedBox(
      width: width,
      child: SegmentedControl<T>(
        segments: segments,
        value: value,
        onChanged: onChanged,
      ),
    ),
  );
}

/// Something the person has to know or do before the page works.
class WarningRow extends StatelessWidget {
  const WarningRow(this.text, {super.key, this.onDismiss});

  final String text;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) => DecorationListItem(
    leading: GlyphIcon(
      AppGlyphs.error,
      color: context.colorScheme.onWarningContainer,
    ),
    title: Text(
      text,
      style: AppTextStyle.footnote
          .of(context)
          .copyWith(color: context.colorScheme.onWarningContainer),
    ),
    trailing: onDismiss == null
        ? null
        : IconButton(
            tooltip: Desktop.of(context).l('common.close'),
            onPressed: onDismiss,
            icon: const GlyphIcon(Glyphs.close),
          ),
  );
}

/// More about the row above it, in small print.
class ExplanationRow extends StatelessWidget {
  const ExplanationRow(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => DecorationListItem(
    title: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SelectableText(
        text,
        style: AppTextStyle.footnote
            .of(context)
            .copyWith(color: context.colorScheme.onSurfaceVariant),
      ),
    ),
  );
}

/// Shows or hides an [ExplanationRow].
class InfoButton extends StatelessWidget {
  const InfoButton({
    super.key,
    required this.label,
    required this.open,
    required this.onPressed,
  });

  final String label;
  final bool open;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label,
    isSelected: open,
    onPressed: onPressed,
    icon: const GlyphIcon(AppGlyphs.info),
  );
}
