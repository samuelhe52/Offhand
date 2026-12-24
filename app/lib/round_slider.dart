import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// A thin track with a round handle, as on a Mac. The kit's own puts the first
/// and the last step on the rounded ends of its track.
class RoundSlider extends SliderShape {
  RoundSlider(BuildContext context) : _colors = context.colorScheme;

  final ColorScheme _colors;

  static const _track = 6.0;
  static const _handle = 10.0;
  static const _step = 1.5;

  @override
  double get height => 36;

  /// Room for the handle and its shadow when it grows under the pointer.
  @override
  double get thumbInset => _handle + 3;

  @override
  void paint(
    Canvas canvas,
    Size size, {
    required double value,
    required double activation,
    required bool enabled,
    required int? divisions,
    required TextDirection textDirection,
  }) {
    final middle = size.height / 2;
    final travel = size.width - thumbInset * 2;
    double at(double part) =>
        thumbInset +
        travel * (textDirection == TextDirection.ltr ? part : 1 - part);
    final handle = Offset(at(value), middle);
    void line(double from, double to, Color color) => canvas.drawLine(
      Offset(from, middle),
      Offset(to, middle),
      Paint()
        ..color = color
        ..strokeWidth = _track
        ..strokeCap = StrokeCap.round,
    );
    final faint = _colors.onSurface;
    // The round ends of the line are around the first and the last step.
    line(at(0), at(1), faint.withValues(alpha: 0.12));
    line(
      at(0),
      handle.dx,
      enabled ? _colors.primary : faint.withValues(alpha: 0.38),
    );
    for (var step = 0; step <= (divisions ?? -1); step++) {
      final part = step / divisions!;
      canvas.drawCircle(
        Offset(at(part), middle),
        _step,
        Paint()
          ..color = part <= value
              ? _colors.onPrimary.withValues(alpha: 0.7)
              : faint.withValues(alpha: 0.35),
      );
    }
    final radius = _handle + activation;
    canvas
      ..drawCircle(
        handle + const Offset(0, 1),
        radius,
        Paint()
          ..color = const Color(0x40000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
      )
      ..drawCircle(handle, radius, Paint()..color = const Color(0xFFFFFFFF));
  }
}
