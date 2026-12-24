import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../rows.dart';

/// A length of time, to the minute once there is one.
String readableTime(Desktop desktop, num seconds) {
  final Desktop(:l) = desktop;
  if (seconds < 59.5) {
    return l('stats.durationSeconds', {'sec': seconds.round()});
  }
  final minutes = (seconds / 60).round();
  return minutes < 60
      ? l('stats.durationMinutes', {'min': minutes})
      : l('stats.durationHours', {'hour': minutes ~/ 60, 'min': minutes % 60});
}

String readableNumber(Desktop desktop, int number) =>
    NumberFormat.decimalPattern(desktop.locale).format(number);

String readableWords(Desktop desktop, int words) {
  final number = readableNumber(desktop, words);
  return desktop.t(words == 1 ? '1 word' : '$number words', '$number 字');
}

/// The card behind numbers and charts, in the color of the groups of rows.
class FigureCard extends StatelessWidget {
  const FigureCard({
    super.key,
    this.glyph,
    this.title,
    this.end,
    this.label,
    this.onTap,
    this.padding = const EdgeInsets.all(20),
    required this.child,
  });

  final Glyph? glyph;
  final String? title;

  /// An icon after the title that says what a click does.
  final Glyph? end;

  /// What a screen reader calls the whole card, when it does something.
  final String? label;
  final VoidCallback? onTap;
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final shape = AppShape.all(AppCorner.listGroup);
    final title = this.title;
    final content = Padding(
      padding: padding,
      child: title == null
          ? child
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    if (glyph case final glyph?)
                      GlyphIcon(
                        glyph,
                        size: 18,
                        color: colors.onSurfaceVariant,
                      ),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.footnote
                            .of(context, emphasized: true)
                            .copyWith(color: colors.onSurfaceVariant),
                      ),
                    ),
                    if (end case final end?)
                      GlyphIcon(end, size: 18, color: colors.onSurfaceVariant),
                  ],
                ),
                child,
              ],
            ),
    );
    final card = DecoratedBox(
      decoration: ShapeDecoration(
        color: context.raisedSurfaceLevel.colorOf(colors),
        shape: shape,
      ),
      child: onTap == null
          ? content
          : PressRegion(
              onTap: onTap,
              shape: shape,
              overlay: PressRegion.pressOverlay,
              child: content,
            ),
    );
    return onTap == null
        ? card
        : Semantics(button: true, label: label, child: card);
  }
}

/// A large number and, smaller after it, what it counts.
class Figure extends StatelessWidget {
  const Figure(this.value, {super.key, this.unit = '', this.style});

  final String value;
  final String unit;
  final AppTextStyle? style;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: AlignmentDirectional.centerStart,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      spacing: 6,
      children: [
        SwapText(
          value,
          style: (style ?? AppTextStyle.title1)
              .of(context, emphasized: true)
              .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
        ),
        if (unit.isNotEmpty)
          Text(
            unit,
            style: AppTextStyle.subheadline
                .of(context)
                .copyWith(color: context.colorScheme.onSurfaceVariant),
          ),
      ],
    ),
  );
}
