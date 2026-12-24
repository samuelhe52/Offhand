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
          child: TweenAnimationBuilder(
            tween: _HoursTween(end: hours),
            duration: context.motionDuration(const Duration(milliseconds: 420)),
            curve: Curves.easeOutCubic,
            builder: (context, heights, child) => CustomPaint(
              painter: _Bars(
                heights,
                bar: colors.primary,
                line: Divider.colorOf(context),
              ),
              child: child,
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

/// Goes from the bars of one time to those of another. They start at nothing.
class _HoursTween extends Tween<List<double>> {
  _HoursTween({required List<int> end}) : super(end: _parts(end));

  /// The height of each bar, as a part of the highest one.
  static List<double> _parts(List<int> hours) {
    final peak = math.max(1, hours.fold(0, math.max));
    return [for (final count in hours) count / peak];
  }

  @override
  List<double> lerp(double t) => [
    for (final (hour, part) in end!.indexed)
      (begin?[hour] ?? 0) + (part - (begin?[hour] ?? 0)) * t,
  ];
}

class _Bars extends CustomPainter {
  const _Bars(this.heights, {required this.bar, required this.line});

  static const _top = Radius.circular(4);

  final List<double> heights;
  final Color bar;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    final slot = size.width / heights.length;
    final width = math.min(24.0, slot * 0.7);
    final paint = Paint()..color = bar;
    for (final (hour, part) in heights.indexed) {
      if (part <= 0) continue;
      canvas.drawRRect(
        RRect.fromLTRBAndCorners(
          slot * (hour + 0.5) - width / 2,
          size.height - math.max(3, size.height * part),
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
  }

  @override
  bool shouldRepaint(_Bars old) =>
      old.heights != heights || old.bar != bar || old.line != line;
}
