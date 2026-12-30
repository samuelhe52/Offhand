import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// One bar: how high, the name below it if there is room for one, and what it
/// says under the pointer.
typedef Bar = ({num value, String label, String tip});

/// Bars beside each other. The one under the pointer stands out.
class BarChart extends StatefulWidget {
  const BarChart(this.bars, {super.key, required this.height, this.current});

  final List<Bar> bars;

  /// Without the names below.
  final double height;

  /// The bar of today or of this hour, in the full color. Without one, all are.
  final int? current;

  @override
  State<BarChart> createState() => _BarChartState();
}

class _BarChartState extends State<BarChart> {
  int? _pointed;

  @override
  void didUpdateWidget(BarChart old) {
    super.didUpdateWidget(old);
    if (widget.bars.length != old.bars.length) _pointed = null;
  }

  @override
  Widget build(BuildContext context) {
    final BarChart(:bars, :height, :current) = widget;
    final colors = context.colorScheme;
    final style = AppTextStyle.caption1
        .of(context)
        .copyWith(color: colors.onSurfaceVariant);
    final strong = _pointed ?? current;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        SizedBox(
          height: height,
          child: TweenAnimationBuilder(
            tween: _HeightsTween(end: [for (final bar in bars) bar.value]),
            duration: context.motionDuration(const Duration(milliseconds: 420)),
            curve: Curves.easeOutCubic,
            builder: (_, heights, child) => CustomPaint(
              painter: _Bars(
                heights,
                strong: strong,
                bar: colors.primary,
                empty: colors.onSurface.withValues(alpha: 0.1),
              ),
              child: child,
            ),
            // The whole height answers the pointer, not only the bar.
            child: Row(
              children: [
                for (final (index, bar) in bars.indexed)
                  Expanded(
                    child: MouseRegion(
                      onEnter: (_) => setState(() => _pointed = index),
                      onExit: (_) => setState(() {
                        if (_pointed == index) _pointed = null;
                      }),
                      child: Tooltip(
                        message: bar.tip,
                        preferBelow: false,
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (bars.any((bar) => bar.label.isNotEmpty))
          // The tooltips already say these.
          ExcludeSemantics(
            child: Row(
              children: [
                for (final (index, bar) in bars.indexed)
                  Expanded(
                    child: SizedBox(
                      height:
                          MediaQuery.textScalerOf(context)
                              .scale(style.fontSize!) *
                          style.height!,
                      // A name can be wider than its bar.
                      child: OverflowBox(
                        minWidth: 0,
                        maxWidth: double.infinity,
                        alignment: bars.length <= 7
                            ? Alignment.center
                            : index == 0
                            ? Alignment.centerLeft
                            : index == bars.length - 1
                            ? Alignment.centerRight
                            : Alignment.center,
                        child: Text(
                          bar.label,
                          softWrap: false,
                          style: index == current
                              ? style.copyWith(color: colors.onSurface)
                              : style,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Goes from the bars of one time to those of another. They start at nothing.
class _HeightsTween extends Tween<List<double>> {
  _HeightsTween({required List<num> end}) : super(end: _parts(end));

  /// The height of each bar, as a part of the highest one.
  static List<double> _parts(List<num> values) {
    final peak = values.fold<num>(1, math.max);
    return [for (final value in values) value / peak];
  }

  @override
  List<double> lerp(double t) {
    final begin = this.begin;
    final from = begin != null && begin.length == end!.length ? begin : null;
    return [
      for (final (index, part) in end!.indexed)
        (from?[index] ?? 0) + (part - (from?[index] ?? 0)) * t,
    ];
  }
}

class _Bars extends CustomPainter {
  const _Bars(
    this.heights, {
    required this.strong,
    required this.bar,
    required this.empty,
  });

  static const _least = 3.0;

  final List<double> heights;
  final int? strong;
  final Color bar;
  final Color empty;

  @override
  void paint(Canvas canvas, Size size) {
    final slot = size.width / heights.length;
    final width = math.min(28.0, math.max(slot * 0.68, slot - 6));
    for (final (index, part) in heights.indexed) {
      final top = size.height - math.max(_least, size.height * part);
      final round = Radius.circular(math.min(5, width / 3));
      canvas.drawRRect(
        RRect.fromLTRBAndCorners(
          slot * (index + 0.5) - width / 2,
          top,
          slot * (index + 0.5) + width / 2,
          size.height,
          topLeft: round,
          topRight: round,
          bottomLeft: const Radius.circular(2),
          bottomRight: const Radius.circular(2),
        ),
        Paint()
          ..color = part <= 0
              ? empty
              : strong == null || strong == index
              ? bar
              : bar.withValues(alpha: 0.38),
      );
    }
  }

  @override
  bool shouldRepaint(_Bars old) =>
      old.heights != heights ||
      old.strong != strong ||
      old.bar != bar ||
      old.empty != empty;
}
