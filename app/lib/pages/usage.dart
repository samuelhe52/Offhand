import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../core.dart';
import '../desktop.dart';
import '../records/figures.dart';
import '../records/history_watcher.dart';
import '../records/hours_chart.dart';
import '../rows.dart';
import '../shell/page.dart';

class UsagePage extends StatefulWidget {
  const UsagePage({super.key});

  @override
  State<UsagePage> createState() => _UsagePageState();
}

class _UsagePageState extends State<UsagePage> with HistoryWatcher {
  /// The choices, and how many days each looks back. 0 is everything.
  static const _ranges = {'today': 1, '7d': 7, '30d': 30, 'all': 0};

  /// Rows of one section at most, the most frequent first.
  static const _most = 8;

  String _range = 'all';

  /// The figures of some days, which stay until the next ones are there.
  /// `desktop.totals` has those of all time.
  Json? _some;
  String _problem = '';
  int _query = 0;
  Timer? _midnight;

  @override
  AppPage get page => AppPage.usage;

  @override
  void left() => _midnight?.cancel();

  @override
  void dispose() {
    _query++;
    _midnight?.cancel();
    super.dispose();
  }

  @override
  void reload() => unawaited(_load());

  Future<void> _load() async {
    final query = ++_query;
    _midnight?.cancel();
    _problem = '';
    final days = _ranges[_range]!;
    if (days == 0) return _some = null;
    // Days of the calendar: one can be shorter or longer than 24 hours.
    final now = DateTime.now();
    DateTime midnight(int offset) =>
        DateTime(now.year, now.month, now.day + offset);
    _midnight = Timer(midnight(1).difference(now), () => setState(reload));
    try {
      final figures = await desktop.core.call('statistics', {
        'since': midnight(1 - days).millisecondsSinceEpoch,
      });
      if (query != _query) return;
      setState(() => _some = figures! as Json);
    } catch (failure) {
      if (query != _query) return;
      setState(() => _problem = '$failure');
    }
  }

  void _choose(String range) {
    if (range == _range) return;
    setState(() {
      _range = range;
      reload();
    });
  }

  @override
  Widget build(BuildContext context) {
    final Desktop(:l, :totals, :locale) = Desktop.of(context);
    final figures = _Answer(_some ?? totals);
    final _Answer(:characters, :seconds, :count) = figures;
    final days = math.max(
      1,
      _range == 'all'
          ? figures.activeDays
          : math.min(figures.activeDays, _ranges[_range]!),
    );
    final format = NumberFormat.decimalPattern(locale);
    return AppPageView(
      AppPage.usage,
      actions: [
        SizedBox(
          width: 340,
          child: SegmentedControl(
            segments: [
              for (final range in _ranges.keys) (range, l('range.$range')),
            ],
            value: _range,
            onChanged: _choose,
          ),
        ),
        const SizedBox(width: 10),
      ],
      sections: [
        Figures(columns: 3, [
          ('totalChars', format.format(characters)),
          ('dictationTime', readableTime(desktop, seconds)),
          ('savedTime', readableTime(desktop, typingSeconds(characters))),
          ('historyRecords', format.format(count)),
          ('dailyAverage', NumberFormat('0.#').format(count / days)),
          ('avgSpeed', readableSpeed(desktop, characters, seconds)),
        ]),
        if (_problem.isNotEmpty)
          SettingSection(
            key: const ValueKey('problem'),
            rows: [
              WarningRow(
                _problem,
                action: TextButton(
                  onPressed: () => setState(reload),
                  child: Text(l('common.retry')),
                ),
              ),
            ],
          ),
        Column(
          key: const ValueKey('hours'),
          children: [
            ListHeader(title: l('stats.timeOfDay')),
            FigureCard(child: HoursChart(figures.hours)),
          ],
        ),
        for (final (title, kind) in const [
          ('promptPreset', 'presets'),
          ('appUsage', 'apps'),
        ])
          if (figures.counts(kind).take(_most).toList() case final rows
              when rows.isNotEmpty)
            SettingSection(
              key: ValueKey(kind),
              title: l('stats.$title'),
              rows: [
                for (final MapEntry(:key, value: times) in rows)
                  SettingRow(
                    key: ValueKey(key),
                    title: key.isEmpty ? l('stats.unknown') : key,
                    trailing: _Share(times, of: count),
                  ),
              ],
            ),
      ],
    );
  }
}

/// How many times, as a bar and a number.
class _Share extends StatelessWidget {
  const _Share(this.times, {required this.of});

  final int times;
  final int of;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      SizedBox(
        width: 200,
        child: TweenAnimationBuilder(
          tween: Tween(begin: 0.0, end: times / math.max(of, 1)),
          duration: context.motionDuration(const Duration(milliseconds: 420)),
          curve: Curves.easeOutCubic,
          builder: (_, part, _) =>
              LinearProgressIndicator(value: part, minHeight: 8),
        ),
      ),
      SizedBox(
        width: 72,
        child: Text(
          Desktop.of(context).l('stats.timesValue', {'count': times}),
          textAlign: TextAlign.end,
          style: context.listCaptionStyle,
        ),
      ),
    ],
  );
}

/// What the core's `statistics` answers.
extension type const _Answer(Json json) {
  num _number(String key) => json[key] as num? ?? 0;

  int get characters => _number('characters').toInt();
  double get seconds => _number('seconds').toDouble();
  int get count => _number('count').toInt();
  int get activeDays => _number('activeDays').toInt();
  List<int> get hours =>
      (json['hours'] as List?)?.cast<int>() ?? List.filled(24, 0);

  /// The most frequent first.
  List<MapEntry<String, int>> counts(String key) =>
      ((json[key] as Json?) ?? const {}).cast<String, int>().entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
}
