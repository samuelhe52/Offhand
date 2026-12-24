import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import 'core.dart';
import 'desktop.dart';

const _panel = Color(0xFF0B0B0C);
const _hairline = Color(0x1AFFFFFF);

/// A still of the recording panel. It is drawn again here because a native
/// window cannot sit inside a Flutter page.
class WavePreview extends StatelessWidget {
  const WavePreview({super.key, required this.palette});

  final WavePalette palette;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    return Column(
      children: [
        if (desktop.prefs.flag('streamingDisplayEnabled')) ...[
          const _Caption(),
          const SizedBox(height: 8),
        ],
        WavePill(
          bars: palette.bars,
          time: desktop.prefs.flag('overlayShowDuration', or: true) ? '3s' : '',
          timeColor: palette.timer,
        ),
      ],
    );
  }
}

/// The black pill with the waveform and the time. [samples] are the latest
/// microphone levels, or null for a still.
class WavePill extends StatelessWidget {
  const WavePill({
    super.key,
    required this.bars,
    this.samples,
    required this.time,
    required this.timeColor,
  });

  final List<Color> bars;
  final List<double>? samples;
  final String time;
  final Color timeColor;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 260),
    curve: const Cubic(0.22, 1, 0.36, 1),
    height: 38,
    padding: const EdgeInsets.symmetric(horizontal: 16),
    decoration: BoxDecoration(
      color: _panel,
      borderRadius: BorderRadius.circular(19),
      border: Border.all(color: _hairline),
      boxShadow: const [
        BoxShadow(
          color: Color(0x33000000),
          blurRadius: 12,
          offset: Offset(0, 5),
        ),
      ],
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CustomPaint(
          size: Size(bars.length * 4.5 - 2, 20),
          painter: _BarsPainter(bars, samples),
        ),
        if (time.isNotEmpty) ...[
          const SizedBox(width: 6),
          Text(
            time,
            style: TextStyle(
              color: timeColor,
              fontFamily: 'Menlo',
              fontFamilyFallback: const ['Consolas'],
              fontSize: 12,
            ),
          ),
        ],
      ],
    ),
  );
}

class _BarsPainter extends CustomPainter {
  const _BarsPainter(this.colors, [this.samples]);

  final List<Color> colors;
  final List<double>? samples;

  @override
  void paint(Canvas canvas, Size size) {
    for (final (index, color) in colors.indexed) {
      final at = 2 * index / (colors.length - 1) - 1;
      final level = switch (samples) {
        null => 0.55 + 0.45 * math.sin(index * 1.9).abs(),
        final samples => samples[samples.length - colors.length + index],
      };
      final height = math.max(3.0, 18 * level * (1 - 0.15 * at.abs()));
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(index * 4.5, (size.height - height) / 2, 2.5, height),
          const Radius.circular(2),
        ),
        Paint()..color = color.withValues(alpha: 0.7 + height / 60),
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      !listEquals(old.colors, colors) || !listEquals(old.samples, samples);
}

class _Caption extends StatelessWidget {
  const _Caption();

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(maxWidth: 420),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    decoration: BoxDecoration(
      color: _panel,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Text(
      Desktop.of(context).l('appearance.streamingPreviewText'),
      style: AppTextStyle.footnote
          .of(context)
          .copyWith(color: const Color(0xFFF8FAFC)),
    ),
  );
}

/// A waveform at the size of an icon, for choosing between them.
class WaveThumb extends StatelessWidget {
  const WaveThumb({super.key, required this.palette});

  static const _bars = 6;

  final WavePalette palette;

  @override
  Widget build(BuildContext context) {
    final colors = palette.bars;
    return Container(
      width: 48,
      height: 26,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: _hairline),
      ),
      child: CustomPaint(
        size: const Size(_bars * 4.5 - 2, 20),
        painter: _BarsPainter([
          for (var i = 0; i < _bars; i++)
            colors[i * (colors.length - 1) ~/ (_bars - 1)],
        ]),
      ),
    );
  }
}
