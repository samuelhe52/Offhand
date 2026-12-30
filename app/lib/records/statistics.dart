import 'dart:math' as math;

import '../core.dart';

/// Days in each Usage range. All time has no lower bound.
const usageDays = {'today': 1, '7d': 7, '30d': 30, 'all': 0};

/// How much was dictated in one day or in several.
class Tally {
  const Tally({
    this.count = 0,
    this.words = 0,
    this.typed = 0,
    this.talking = 0,
    this.waiting = 0,
  });

  factory Tally.of(Json json) => Tally(
    count: json['count']! as int,
    words: json['words']! as int,
    typed: (json['typed']! as num).toDouble(),
    talking: (json['talking']! as num).toDouble(),
    waiting: (json['waiting']! as num).toDouble(),
  );

  final int count;
  final int words;

  /// The words by how long they take to type. A Chinese character counts as a
  /// word, but has fewer keys.
  final double typed;

  /// Seconds of speech, and then of waiting for the text.
  final double talking;
  final double waiting;

  double get dictating => talking + waiting;

  /// Seconds it would take to type the same at [speed] words a minute.
  double typingAt(int speed) => typed / speed * 60;

  double savedAt(int speed) => math.max(0, typingAt(speed) - dictating);

  Tally operator +(Tally other) => Tally(
    count: count + other.count,
    words: words + other.words,
    typed: typed + other.typed,
    talking: talking + other.talking,
    waiting: waiting + other.waiting,
  );
}

/// What the core's `statistics` answers.
extension type const Statistics(Json json) {
  Json _part(String key) => json[key] as Json? ?? const {};

  Tally on(DateTime day) => switch (_part('days')[_name(day)]) {
    final Json day => Tally.of(day),
    _ => const Tally(),
  };

  int wordsOn(DateTime day) =>
      (_part('days')[_name(day)] as Json?)?['words'] as int? ?? 0;

  int get peak => _part('days').values
      .fold(0, (peak, day) => math.max(peak, (day! as Json)['words']! as int));

  static String _name(DateTime day) =>
      '${day.year}-${'${day.month}'.padLeft(2, '0')}-'
      '${'${day.day}'.padLeft(2, '0')}';

  /// All saved History, including entries dated ahead of the local clock.
  Tally get all {
    final future = json['future'] as Json?;
    return _part('days').values.fold(
      future == null ? const Tally() : Tally.of(future),
      (sum, day) => sum + Tally.of(day! as Json),
    );
  }

  /// The day of the first dictation.
  DateTime? get first {
    String? first;
    for (final day in _part('days').keys) {
      if (first == null || day.compareTo(first) < 0) first = day;
    }
    return first == null ? null : DateTime.parse(first);
  }

  /// Today's words by local hour, even in the lifetime figures.
  List<int> get hours =>
      (json['hours'] as List?)?.cast<int>() ?? List.filled(24, 0);

  /// How many dictations each app or style had, the most frequent first.
  List<MapEntry<String, int>> counts(String key, String range) => [
    for (final row in _part(key)[range] as List? ?? const [])
      MapEntry(row[0] as String, row[1] as int),
  ];
}

/// Today and the [count] - 1 days before it, by the calendar: a day can have
/// more or less than 24 hours.
List<DateTime> lastDays(int count, DateTime today) => [
  for (var back = count - 1; back >= 0; back--)
    DateTime.utc(today.year, today.month, today.day - back),
];
