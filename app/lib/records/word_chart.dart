import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import '../desktop.dart';
import 'bars.dart';
import 'calendar.dart';
import 'figures.dart';
import 'statistics.dart';

/// Both pages use the same snapshot, including at midnight or during an edit.
class UsagePeriod {
  UsagePeriod(Desktop desktop)
    : range = desktop.prefs.text('usageRange'),
      figures = desktop.totals,
      today = desktop.today;

  final String range;
  final Statistics figures;
  final DateTime today;
  late final days = lastDays(usageDays[range]!, today);
  late final total = range == 'all'
      ? figures.all
      : days.fold(const Tally(), (sum, day) => sum + figures.on(day));
}

class WordChart extends StatelessWidget {
  const WordChart(this.period, {super.key, this.compact = false});

  final UsagePeriod period;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final UsagePeriod(:range, :figures, :today) = period;
    if (range == 'all') {
      return WordCalendar(figures, today: today, compact: compact);
    }
    final hour = range == 'today';
    return BarChart(
      key: ValueKey(range),
      hour ? _hours(desktop) : _days(desktop),
      height: compact ? 52 : 120,
      current: hour ? desktop.hour : period.days.length - 1,
    );
  }

  List<Bar> _hours(Desktop desktop) {
    final format = DateFormat.j(desktop.locale);
    return [
      for (final (hour, words) in period.figures.hours.indexed)
        if (format.format(DateTime(2000, 1, 1, hour)) case final time)
          (
            value: words,
            label: hour % 6 == 0 ? time : '',
            tip: '$time · ${readableWords(desktop, words)}',
          ),
    ];
  }

  List<Bar> _days(Desktop desktop) {
    final days = period.days;
    final week = days.length == 7;
    final label = week
        ? DateFormat.E(desktop.locale)
        : DateFormat.MMMd(desktop.locale);
    final date = DateFormat.MMMEd(desktop.locale);
    return [
      for (final (index, day) in days.indexed)
        if (period.figures.wordsOn(day) case final words)
          (
            value: words,
            label: week || (days.length - 1 - index) % (compact ? 14 : 7) == 0
                ? label.format(day)
                : '',
            tip: '${date.format(day)} · ${readableWords(desktop, words)}',
          ),
    ];
  }
}
