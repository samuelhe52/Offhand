import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import 'figures.dart';
import 'statistics.dart';

/// Home shows the last year. Usage shows every calendar year, newest first.
class WordCalendar extends StatelessWidget {
  const WordCalendar(
    this.figures, {
    super.key,
    required this.today,
    required this.compact,
  });

  final Statistics figures;
  final DateTime today;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    // Use local date components, not instants: a step of one square is always
    // one civil day, even across a change of UTC offset.
    final end = DateTime.utc(today.year, today.month, today.day);
    final peak = figures.peak;
    if (compact) {
      // A year ending on leap day starts March 1, not March 2.
      final start = DateTime.utc(
        today.year - 1,
        today.month,
        today.month == 2 && today.day == 29 ? 29 : today.day + 1,
      );
      return _Year(figures, start, end, peak, compact: true);
    }
    final first = math.min(figures.first?.year ?? today.year, today.year);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 18,
      children: [
        for (var year = today.year; year >= first; year--)
          _Year(
            figures,
            DateTime.utc(year),
            year == today.year ? end : DateTime.utc(year, 12, 31),
            peak,
          ),
      ],
    );
  }
}

class _Year extends StatefulWidget {
  _Year(this.figures, this.start, this.end, this.peak, {this.compact = false});

  final Statistics figures;
  final DateTime start;
  final DateTime end;
  final int peak;
  final bool compact;

  late final length = end.difference(start).inDays + 1;
  late final offset = start.weekday - DateTime.monday;
  // Keep the months aligned across years, even early in January.
  late final _span = compact
      ? length
      : DateTime.utc(start.year + 1).difference(start).inDays;
  late final weeks = (offset + _span + 6) ~/ 7;

  DateTime day(int index) => start.add(Duration(days: index));

  @override
  State<_Year> createState() => _YearState();
}

class _YearState extends State<_Year> {
  int? _pointed;

  void _point(int? index) {
    if (_pointed != index) setState(() => _pointed = index);
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final _Year(:start, :end, :compact, :figures, :length, :offset, :weeks) =
        widget;
    final colors = context.colorScheme;
    final style = AppTextStyle.caption1
        .of(context)
        .copyWith(color: colors.onSurfaceVariant);
    final palette = [
      colors.onSurface.withValues(alpha: 0.09),
      for (final alpha in const [0.28, 0.48, 0.72, 1.0])
        colors.primary.withValues(alpha: alpha),
    ];
    final detail = DateFormat.yMMMEd(desktop.locale);
    late final empty = readableWords(desktop, 0);
    String tip(int index) {
      final date = widget.day(index);
      final words = figures.wordsOn(date);
      return '${detail.format(date)} · ${words == 0 ? empty : readableWords(desktop, words)}';
    }

    final pointed = _pointed;
    final month = DateFormat.MMM(desktop.locale);
    final weekday = DateFormat.E(desktop.locale);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 5,
      children: [
        Row(
          spacing: 8,
          children: [
            Text(
              compact
                  ? desktop.t('Past year', '最近一年')
                  : DateFormat.y(desktop.locale).format(start),
              style: style,
            ),
            if (pointed != null && pointed < length)
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(tip(pointed), style: style),
                ),
              )
            else ...[
              const Spacer(),
              Text(desktop.t('Less', '少'), style: style),
              Row(
                spacing: 2,
                children: [
                  for (final color in palette)
                    Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                ],
              ),
              Text(desktop.t('More', '多'), style: style),
            ],
          ],
        ),
        LayoutBuilder(
          builder: (context, box) {
            final side = compact ? 0.0 : 34.0;
            final cell = (box.maxWidth - side) / weeks;
            final step = (30 / (4 * cell)).ceil();
            final first = start.day == 1 ? start.month : start.month + 1;
            final labels = <Widget>[];
            for (var m = first; m < first + 12; m += step) {
              final date = DateTime.utc(start.year, m);
              final column = (date.difference(start).inDays + offset) ~/ 7;
              final x = side + column * cell;
              if (date.isAfter(end) || x + 30 > box.maxWidth) break;
              labels.add(
                Positioned(
                  left: x,
                  child: Text(month.format(date), style: style),
                ),
              );
            }
            return SizedBox(
              height: 20 + 7 * cell,
              child: Stack(
                children: [
                  ...labels,
                  if (!compact)
                    for (final row in const [1, 3, 5])
                      Positioned(
                        top: 20 + (row + 0.5) * cell,
                        child: FractionalTranslation(
                          translation: const Offset(0, -0.5),
                          child: Text(
                            weekday.format(widget.day(row - offset)),
                            style: style,
                          ),
                        ),
                      ),
                  Positioned.fill(
                    left: side,
                    top: 20,
                    child: MouseRegion(
                      onExit: (_) => _point(null),
                      onHover: (event) {
                        final p = event.localPosition;
                        final index =
                            (p.dx ~/ cell) * 7 + (p.dy ~/ cell) - offset;
                        _point(index >= 0 && index < length ? index : null);
                      },
                      child: CustomPaint(
                        painter: _Grid(
                          widget,
                          cell: cell,
                          colors: palette,
                          pointed: pointed,
                          locale: desktop.locale,
                          tip: tip,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Empty dates have a muted square. Before the first date and after the last
/// there is no square, no hit target and no screen reader entry.
class _Grid extends CustomPainter {
  const _Grid(
    this.year, {
    required this.cell,
    required this.colors,
    required this.pointed,
    required this.locale,
    required this.tip,
  });

  final _Year year;
  final double cell;
  final List<Color> colors;
  final int? pointed;
  final String locale;
  final String Function(int) tip;

  Rect _cell(int index) {
    final n = index + year.offset;
    return Rect.fromLTWH(n ~/ 7 * cell, n % 7 * cell, cell, cell);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final gap = cell < 8 ? 0.5 : 1.0;
    final ink = Paint();
    final length = year.length;
    for (var i = 0; i < length; i++) {
      final count = year.figures.wordsOn(year.day(i));
      final level = count == 0 ? 0 : (math.sqrt(count / year.peak) * 4).ceil();
      ink.color = colors[level];
      final rect = _cell(i).deflate(pointed == i ? 0 : gap);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(gap * 2)),
        ink,
      );
    }
  }

  @override
  SemanticsBuilderCallback? get semanticsBuilder {
    // The compact grid is part of the button that opens these details.
    if (year.compact) return null;
    final length = year.length;
    return (_) => [
      for (var i = 0; i < length; i++)
        CustomPainterSemantics(
          rect: _cell(i),
          properties: SemanticsProperties(
            label: tip(i),
            textDirection: TextDirection.ltr,
          ),
        ),
    ];
  }

  @override
  bool shouldRebuildSemantics(_Grid old) =>
      cell != old.cell ||
      year.figures != old.year.figures ||
      year.start != old.year.start ||
      year.end != old.year.end ||
      locale != old.locale;

  @override
  bool shouldRepaint(_Grid old) =>
      shouldRebuildSemantics(old) ||
      pointed != old.pointed ||
      colors.first != old.colors.first ||
      colors.last != old.colors.last;
}
