import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../core.dart';
import '../desktop.dart';
import '../records/bars.dart';
import '../records/figures.dart';
import '../records/history_watcher.dart';
import '../records/statistics.dart';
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

  String _range = '7d';

  /// What is on screen, which stays until the next answer is there: the range
  /// it is about, and its figures. `desktop.totals` has those of all time.
  ({String range, Statistics figures})? _shown;
  String _problem = '';
  int _query = 0;

  @override
  AppPage get page => AppPage.usage;

  @override
  void dispose() {
    _query++;
    super.dispose();
  }

  @override
  void reload() => unawaited(_load());

  Future<void> _load() async {
    final query = ++_query;
    final range = _range;
    _problem = '';
    if (_ranges[range] == 0) {
      _shown = (range: range, figures: desktop.totals);
      return;
    }
    try {
      final figures = await desktop.core.call('statistics', {
        'since': lastDays(_ranges[range]!).first.millisecondsSinceEpoch,
      });
      if (query != _query) return;
      setState(
        () => _shown = (range: range, figures: Statistics(figures! as Json)),
      );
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
    final desktop = Desktop.of(context);
    final Desktop(:l) = desktop;
    final shown = _shown;
    final all = shown?.figures.all ?? const Tally();
    return AppPageView(
      AppPage.usage,
      sections: [
        SegmentedControl(
          segments: [
            for (final range in _ranges.keys) (range, l('range.$range')),
          ],
          value: _range,
          onChanged: _choose,
        ),
        const SizedBox(key: ValueKey('gap'), height: 16),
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
        if (shown != null) ...[
          Padding(
            key: const ValueKey('words'),
            padding: const EdgeInsets.only(bottom: 12),
            child: FigureCard(child: _Words(shown.range, shown.figures, all)),
          ),
          if (all.words > 0)
            FigureCard(
              key: const ValueKey('saved'),
              // The menu brings its own space.
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
              child: _Saved(all),
            ),
          for (final (title, kind) in const [
            ('appUsage', 'apps'),
            ('promptPreset', 'presets'),
          ])
            if (shown.figures.counts(kind).take(_most).toList() case final rows
                when rows.isNotEmpty)
              SettingSection(
                key: ValueKey(kind),
                title: l('stats.$title'),
                rows: [
                  for (final MapEntry(:key, value: times) in rows)
                    SettingRow(
                      key: ValueKey(key),
                      title: key,
                      trailing: _Share(times, of: all.count),
                    ),
                ],
              ),
        ],
      ],
    );
  }
}

/// How many words, and when.
class _Words extends StatelessWidget {
  const _Words(this.range, this.figures, this.all);

  final String range;
  final Statistics figures;
  final Tally all;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final (bars, current) = _bars(desktop);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: 12,
          children: [
            Expanded(
              child: Figure(
                readableNumber(desktop, all.words),
                unit: desktop.t(all.words == 1 ? 'word' : 'words', '字'),
              ),
            ),
            Text(
              desktop.l('stats.dictations', {
                'count': readableNumber(desktop, all.count),
              }),
              style: context.listCaptionStyle,
            ),
          ],
        ),
        // Another range starts from nothing, as its bars mean something else.
        BarChart(key: ValueKey(range), bars, height: 120, current: current),
      ],
    );
  }

  (List<Bar>, int?) _bars(Desktop desktop) {
    final Desktop(:locale) = desktop;
    String tip(String time, int words) =>
        '$time · ${readableWords(desktop, words)}';
    if (range == 'today') {
      final hours = DateFormat.j(locale);
      return (
        [
          for (final (hour, words) in figures.hours.indexed)
            (
              value: words,
              label: hour % 6 == 0
                  ? hours.format(DateTime(2000, 1, 1, hour))
                  : '',
              tip: tip(hours.format(DateTime(2000, 1, 1, hour)), words),
            ),
        ],
        DateTime.now().hour,
      );
    }
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final first = figures.first ?? today;
    final span = range == 'all'
        ? DateTime.utc(today.year, today.month, today.day)
                  .difference(DateTime.utc(first.year, first.month, first.day))
                  .inDays +
              1
        : _UsagePageState._ranges[range]!;
    if (span > 60) return (_months(desktop, first, today, tip), null);
    final days = lastDays(math.max(7, span));
    final week = days.length <= 7;
    return (
      [
        for (final (index, day) in days.indexed)
          (
            value: figures.on(day).words,
            label: week
                ? DateFormat.E(locale).format(day)
                // Counted from today, which always has its name.
                : (days.length - 1 - index) % (days.length > 31 ? 14 : 7) == 0
                ? DateFormat.MMMd(locale).format(day)
                : '',
            tip: tip(
              DateFormat.MMMEd(locale).format(day),
              figures.on(day).words,
            ),
          ),
      ],
      days.length - 1,
    );
  }

  /// The last two years at most.
  List<Bar> _months(
    Desktop desktop,
    DateTime first,
    DateTime today,
    String Function(String time, int words) tip,
  ) {
    final months = math.min(
      24,
      (today.year - first.year) * 12 + today.month - first.month + 1,
    );
    final short = DateFormat.MMM(desktop.locale);
    return [
      for (var back = months - 1; back >= 0; back--)
        () {
          final month = DateTime(today.year, today.month - back);
          var words = 0;
          for (var day = month; day.month == month.month;) {
            words += figures.on(day).words;
            day = DateTime(day.year, day.month, day.day + 1);
          }
          return (
            value: words,
            label: months <= 12 || back.isEven && months <= 16 || back % 3 == 0
                ? short.format(month)
                : '',
            tip: tip(DateFormat.yMMM(desktop.locale).format(month), words),
          );
        }(),
    ];
  }
}

/// How long the same would have taken to type.
class _Saved extends StatelessWidget {
  const _Saved(this.all);

  final Tally all;

  static const _speeds = [20, 30, 40, 50, 60, 70, 80, 100, 120];

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :prefs, :t) = desktop;
    final colors = context.colorScheme;
    final speed = prefs.number('typingSpeed');
    final typing = all.typingAt(speed);
    final most = math.max(1, math.max(typing, all.dictating));
    Widget bar(String name, double seconds, Color color) => Row(
      children: [
        SizedBox(width: 92, child: Text(name, style: context.listCaptionStyle)),
        Expanded(
          child: TweenAnimationBuilder(
            tween: Tween(begin: 0.0, end: seconds / most),
            duration: context.motionDuration(const Duration(milliseconds: 420)),
            curve: Curves.easeOutCubic,
            builder: (_, part, _) => Align(
              alignment: AlignmentDirectional.centerStart,
              child: FractionallySizedBox(
                widthFactor: part.clamp(0, 1),
                child: Container(
                  height: 10,
                  decoration: ShapeDecoration(
                    color: color,
                    shape: AppShape.full,
                  ),
                ),
              ),
            ),
          ),
        ),
        SizedBox(
          width: 84,
          child: Text(
            readableTime(desktop, seconds),
            textAlign: TextAlign.end,
            style: context.listCaptionStyle,
          ),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Figure(
          readableTime(desktop, all.savedAt(speed)),
          unit: l('stats.saved'),
        ),
        bar(l('stats.dictating'), all.dictating, colors.primary),
        bar(
          l('stats.typing'),
          typing,
          colors.onSurface.withValues(alpha: 0.24),
        ),
        // The rest of the card is a guess without this.
        MenuField<int>(
          title: l('stats.typingSpeed'),
          options: [
            for (final each in {..._speeds, speed}.toList()..sort())
              (
                each,
                // As many keys, in characters.
                l('stats.speedValue', {
                  'value': desktop.chinese ? (each * 1.5).round() : each,
                }),
              ),
          ],
          value: speed,
          onChanged: (speed) => desktop.save({'typingSpeed': speed}),
        ),
      ],
    );
  }
}

/// Which part of all dictations, as a bar and a number.
class _Share extends StatelessWidget {
  const _Share(this.times, {required this.of});

  final int times;
  final int of;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final part = times / math.max(of, 1);
    return Tooltip(
      message: desktop.l('stats.dictations', {
        'count': readableNumber(desktop, times),
      }),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 100,
            child: TweenAnimationBuilder(
              tween: Tween(begin: 0.0, end: part),
              duration: context.motionDuration(
                const Duration(milliseconds: 420),
              ),
              curve: Curves.easeOutCubic,
              builder: (_, part, _) =>
                  LinearProgressIndicator(value: part, minHeight: 8),
            ),
          ),
          SizedBox(
            width: 52,
            child: Text(
              part < 0.01 ? '<1%' : '${(part * 100).round()}%',
              textAlign: TextAlign.end,
              style: context.listCaptionStyle,
            ),
          ),
        ],
      ),
    );
  }
}
