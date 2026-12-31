import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../desktop.dart';
import '../records/figures.dart';
import '../records/statistics.dart';
import '../records/word_chart.dart';
import '../rows.dart';
import '../shell/page.dart';

class UsagePage extends StatelessWidget {
  const UsagePage({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l) = desktop;
    final period = UsagePeriod(desktop);
    final all = period.total;
    return AppPageView(
      AppPage.usage,
      sections: [
        SegmentedControl(
          segments: [
            for (final range in usageDays.keys) (range, l('range.$range')),
          ],
          value: period.range,
          onChanged: (range) => desktop.save({'usageRange': range}),
        ),
        const SizedBox(key: ValueKey('gap'), height: 16),
        if (desktop.usageProblem.isNotEmpty)
          SettingSection(
            key: const ValueKey('problem'),
            rows: [
              WarningRow(
                desktop.usageProblem,
                action: TextButton(
                  onPressed: desktop.refreshHistory,
                  child: Text(l('common.retry')),
                ),
              ),
            ],
          ),
        Padding(
          key: const ValueKey('words'),
          padding: const EdgeInsets.only(bottom: 12),
          child: FigureCard(child: Growing(child: _Words(period))),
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
          if (period.figures.counts(kind, period.range) case final rows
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
    );
  }
}

/// How many words, and when.
class _Words extends StatelessWidget {
  const _Words(this.period);

  final UsagePeriod period;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final all = period.total;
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
        WordChart(period),
      ],
    );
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
