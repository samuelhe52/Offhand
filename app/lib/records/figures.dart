import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../rows.dart';

/// Typing speed that dictation is compared with, in characters a minute.
const _typing = 50;

int typingSeconds(int characters) => 60 * (characters / _typing).round();

/// A length of time in its two largest units.
String readableTime(Desktop desktop, num seconds) {
  final Desktop(:l) = desktop;
  final whole = seconds.round();
  final hour = whole ~/ 3600, min = whole ~/ 60 % 60, sec = whole % 60;
  return hour > 0
      ? l('stats.durationHours', {'hour': hour, 'min': min})
      : min > 0
      ? l('stats.durationMinutes', {'min': min, 'sec': sec})
      : l('stats.durationSeconds', {'sec': sec});
}

String readableSpeed(Desktop desktop, int characters, num seconds) =>
    desktop.l('stats.speedValue', {
      // Too little speech says nothing about the speed.
      'value': seconds > 60 ? (characters * 60 / seconds).round() : 0,
    });

/// The card behind numbers and charts, in the color of the groups of rows.
class FigureCard extends StatelessWidget {
  const FigureCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(
      color: context.raisedSurfaceLevel.colorOf(context.colorScheme),
      shape: AppShape.all(AppCorner.listGroup),
    ),
    child: Padding(
      padding: EdgeInsets.all(context.listInsets.leading),
      child: child,
    ),
  );
}

/// Numbers under their names, in columns.
class Figures extends StatelessWidget {
  const Figures(this.values, {super.key, required this.columns});

  /// The name of each in `stats.`, and its value.
  final List<(String, String)> values;

  /// Half of them when there is little room.
  final int columns;

  @override
  Widget build(BuildContext context) {
    final l = Desktop.of(context).l;
    return FigureCard(
      child: LayoutBuilder(
        builder: (context, box) {
          const gap = 20.0;
          final columns = box.maxWidth >= 640
              ? this.columns
              : (this.columns / 2).ceil();
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final (name, value) in values)
                SizedBox(
                  width: (box.maxWidth - gap * (columns - 1)) / columns,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text(l('stats.$name'), style: context.listCaptionStyle),
                      SwapText(value, style: AppTextStyle.headline.of(context)),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
