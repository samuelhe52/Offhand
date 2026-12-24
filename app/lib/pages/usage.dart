import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../records/history_watcher.dart';
import '../records/hours_chart.dart';
import '../rows.dart';

class UsagePage extends StatefulWidget {
  const UsagePage({super.key});

  @override
  State<UsagePage> createState() => _UsagePageState();
}

class _UsagePageState extends State<UsagePage> with HistoryWatcher {
  /// The choices, and how many days each looks back. 0 is everything.
  static const _ranges = {'today': 1, '7d': 7, '30d': 30, 'all': 0};

  String _range = 'all';

  /// The figures of the chosen days, or null while they load. `desktop.totals`
  /// has those of all time.
  Json? _chosen;
  String _problem = '';
  int _query = 0;
  Timer? _midnight;

  @override
  String get page => 'usage';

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
    if (days == 0) return;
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
      setState(() => _chosen = figures! as Json);
    } catch (failure) {
      if (query != _query) return;
      setState(() => _problem = '$failure');
    }
  }

  void _choose(String range) {
    if (range == _range) return;
    setState(() {
      _range = range;
      _chosen = null;
      reload();
    });
  }

  @override
  Widget build(BuildContext context) {
    final Desktop(:l, :totals) = Desktop.of(context);
    final figures = _range == 'all' ? totals : _chosen;
    return SectionsView(
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: context.listInsets.leading),
          child: Text(l('stats.desc'), style: context.listCaptionStyle),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: SizedBox(
              width: 420,
              child: SegmentedControl(
                segments: [
                  for (final range in _ranges.keys) (range, l('range.$range')),
                ],
                value: _range,
                onChanged: _choose,
              ),
            ),
          ),
        ),
        if (_problem.isNotEmpty)
          SettingSection(
            rows: [
              WarningRow(_problem),
              SettingRow(
                title: l('common.retry'),
                onTap: () => setState(reload),
              ),
            ],
          )
        else if (figures == null)
          const Padding(
            padding: EdgeInsets.all(48),
            child: Center(child: ActivityIndicator(size: 28)),
          )
        else
          ..._figures(context, _Figures(figures)),
      ],
    );
  }

  List<Widget> _figures(BuildContext context, _Figures figures) {
    final Desktop(:l, :chinese) = desktop;
    final locale = chinese ? 'zh_CN' : 'en';
    final format = NumberFormat.decimalPattern(locale);
    final _Figures(:characters, :seconds, :count, :transcripts) = figures;
    final days = math.max(
      1,
      _range == 'all'
          ? figures.activeDays
          : math.min(figures.activeDays, _ranges[_range]!),
    );
    String time(num seconds) {
      final whole = seconds.round();
      final hour = whole ~/ 3600, min = whole ~/ 60 % 60, sec = whole % 60;
      return hour > 0
          ? l('stats.durationHours', {'hour': hour, 'min': min})
          : min > 0
          ? l('stats.durationMinutes', {'min': min, 'sec': sec})
          : l('stats.durationSeconds', {'sec': sec});
    }

    final since = figures.first;
    return [
      _Card(
        child: _Metrics([
          ('totalChars', format.format(characters)),
          (
            'historyRecords',
            l('stats.recordsValue', {'count': format.format(count)}),
          ),
          ('dictationTime', time(seconds)),
          // Compared with typing 50 characters a minute.
          ('savedTime', time(60 * (characters / 50).round())),
          (
            'avgChars',
            format.format(
              transcripts > 0 ? (characters / transcripts).round() : 0,
            ),
          ),
          (
            'avgSpeed',
            l('stats.speedValue', {
              'value': seconds > 60 ? (characters * 60 / seconds).round() : 0,
            }),
          ),
          ('longestTake', figures.longest > 0 ? time(figures.longest) : '-'),
          (
            'dailyAverage',
            l('stats.dailyAverageValue', {
              'records': NumberFormat('0.#').format(count / days),
              'chars': (characters / days).round(),
            }),
          ),
        ]),
      ),
      if (_range == 'all' && since > 0)
        ListFooter(
          text: l('stats.sinceHint', {
            'date': DateFormat.yMd(locale)
                .format(DateTime.fromMillisecondsSinceEpoch(since)),
            'days': math.max(
              1,
              ((DateTime.now().millisecondsSinceEpoch - since) / 86400000)
                  .ceil(),
            ),
          }),
        ),
      ListHeader(title: l('stats.timeOfDay')),
      _Card(child: HoursChart(figures.hours)),
      _shares('workMode', figures.counts('modes'), count),
      _shares('promptPreset', figures.counts('presets'), count),
      _shares('appUsage', figures.counts('apps'), count),
    ];
  }

  Widget _shares(String title, List<MapEntry<String, int>> rows, int total) {
    final l = desktop.l;
    String name(String key) => switch ((title, key)) {
      (_, '') => l('stats.unknown'),
      ('workMode', 'cloud_api') => l('mode.cloudApi'),
      ('workMode', 'local') => l('mode.local'),
      ('workMode', 'server') => l('record.modeServer'),
      _ => key,
    };
    return SettingSection(
      title: l('stats.$title'),
      rows: [
        if (rows.isEmpty) ExplanationRow(l('history.empty')),
        for (final MapEntry(:key, value: count) in rows)
          SettingRow(
            title: name(key),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 160,
                  child: LinearProgressIndicator(
                    value: count / math.max(total, 1),
                    minHeight: 8,
                  ),
                ),
                SizedBox(
                  width: 72,
                  child: Text(
                    l('stats.timesValue', {'count': count}),
                    textAlign: TextAlign.end,
                    style: AppTextStyle.footnote.of(context),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// What the core's `statistics` answers.
extension type const _Figures(Json json) {
  num _number(String key) => json[key] as num? ?? 0;

  int get characters => _number('characters').toInt();
  double get seconds => _number('seconds').toDouble();
  int get count => _number('count').toInt();
  int get transcripts => _number('transcripts').toInt();
  int get activeDays => _number('activeDays').toInt();
  double get longest => _number('longest').toDouble();

  /// When the first one was made.
  int get first => _number('first').toInt();
  List<int> get hours =>
      (json['hours'] as List?)?.cast<int>() ?? List.filled(24, 0);

  /// The most frequent first.
  List<MapEntry<String, int>> counts(String key) =>
      ((json[key] as Json?) ?? const {}).cast<String, int>().entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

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

class _Metrics extends StatelessWidget {
  const _Metrics(this.values);

  /// The name of each in `stats.`, and its value.
  final List<(String, String)> values;

  @override
  Widget build(BuildContext context) {
    final l = Desktop.of(context).l;
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 20.0;
        final columns = box.maxWidth >= 700 ? 4 : 2;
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
                    Text(value, style: AppTextStyle.headline.of(context)),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
