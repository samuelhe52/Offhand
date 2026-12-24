import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';

/// How often something was dictated in each hour of the day.
class HoursChart extends StatelessWidget {
  const HoursChart(this.hours, {super.key});

  final List<int> hours;

  @override
  Widget build(BuildContext context) {
    final l = Desktop.of(context).l;
    final colors = context.colorScheme;
    final caption = context.listCaptionStyle;
    return Column(
      children: [
        SizedBox(
          height: 120,
          child: CustomPaint(
            painter: _Bars(
              hours,
              bar: colors.primary,
              line: Divider.colorOf(context),
              label: caption,
              name: (count) => l('stats.timesValue', {'count': count}),
            ),
            // The whole height of an hour answers the pointer, not only its bar.
            child: Row(
              children: [
                for (final (hour, count) in hours.indexed)
                  Expanded(
                    child: Tooltip(
                      message: l('stats.hourTooltip', {
                        'hour': hour,
                        'count': count,
                      }),
                      child: const SizedBox.expand(),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (final part in ['night', 'morning', 'afternoon', 'evening'])
              Expanded(
                child: Text(
                  l('stats.bucket.$part'),
                  textAlign: TextAlign.center,
                  style: caption,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _Bars extends CustomPainter {
  _Bars(
    this.hours, {
    required this.bar,
    required this.line,
    required this.label,
    required this.name,
  });

  static const _top = Radius.circular(4);

  final List<int> hours;
  final Color bar;
  final Color line;
  final TextStyle label;
  final String Function(int count) name;

  @override
  void paint(Canvas canvas, Size size) {
    final peak = hours.fold(0, math.max);
    final slot = size.width / hours.length;
    final width = math.min(24.0, slot * 0.7);
    // Room for the number above the highest bar.
    final height = size.height - 24;
    final paint = Paint()..color = bar;
    for (final (hour, count) in hours.indexed) {
      if (count == 0) continue;
      canvas.drawRRect(
        RRect.fromLTRBAndCorners(
          slot * (hour + 0.5) - width / 2,
          size.height - math.max(3, height * count / peak),
          slot * (hour + 0.5) + width / 2,
          size.height,
          topLeft: _top,
          topRight: _top,
        ),
        paint,
      );
    }
    final grid = Paint()..color = line;
    canvas.drawRect(Rect.fromLTWH(0, size.height, size.width, 1), grid);
    // The parts of the day named below.
    for (var part = 1; part < 4; part++) {
      canvas.drawRect(
        Rect.fromLTWH(size.width * part / 4, size.height, 1, 5),
        grid,
      );
    }
    if (peak == 0) return;
    final text = TextPainter(
      text: TextSpan(text: name(peak), style: label),
      textDirection: TextDirection.ltr,
    )..layout();
    final x = slot * (hours.indexOf(peak) + 0.5) - text.width / 2;
    text
      ..paint(canvas, Offset(x.clamp(0, size.width - text.width), 2))
      ..dispose();
  }

  @override
  bool shouldRepaint(_Bars old) =>
      old.hours != hours || old.bar != bar || old.label != label;
}
