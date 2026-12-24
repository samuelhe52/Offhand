import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../glyphs.dart';
import '../permission_rows.dart';
import '../rows.dart';
import '../shortcuts.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:health, :totals, :l, :t) = desktop;
    final blocked = health.mac && (!health.accessibility || !health.microphone);
    final characters = (totals['characters'] as num?)?.toInt() ?? 0;
    final seconds = (totals['seconds'] as num?)?.toDouble() ?? 0;
    final recent = [
      for (final row in desktop.recent)
        if (_text(row).trim().isNotEmpty) row,
    ];
    final warnings = [
      if (health.previousApp)
        t(
          'Offhand is still open and answers the same shortcut, so your text '
              'could appear twice. Quit it while you use this app.',
          'Offhand 仍在运行，也会响应同一个快捷键，文字可能出现两次。使用本应用时请先退出它。',
        ),
      if (!blocked && !health.keys && health.keyError.isNotEmpty)
        health.mac
            ? l('permissions.restartHint')
            : t('Shortcuts are not working: ', '快捷键无法使用：') + health.keyError,
    ];
    return SectionsView(
      children: [
        _Hint(
          l(
            seconds == 0 && characters == 0
                ? 'home.newUserHint'
                : 'home.subtitle',
          ),
        ),
        if (blocked)
          PermissionSection(
            title: t('Offhand needs your permission first', '请先授予 Offhand 权限'),
          ),
        if (warnings.isNotEmpty || desktop.unsaved.isNotEmpty)
          SettingSection(
            rows: [
              if (desktop.unsaved.isNotEmpty)
                WarningRow(desktop.unsaved, onDismiss: desktop.dismissUnsaved),
              for (final warning in warnings) WarningRow(warning),
            ],
          ),
        const ListSectionGap(),
        _Stats(characters: characters, seconds: seconds),
        if (recent.isNotEmpty)
          SettingSection(
            title: t('Recent dictations', '最近的听写'),
            rows: [
              for (final row in recent)
                _RecentRow(key: ValueKey(row['id']), row: row),
            ],
          ),
      ],
    );
  }
}

String _text(Json row) {
  final cleaned = row['llmText'] as String? ?? '';
  return cleaned.isNotEmpty ? cleaned : row['asrText'] as String? ?? '';
}

/// How to start, with the person's own shortcut in the sentence.
class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final [before, ...after] = text.split('{key}');
    final colors = context.colorScheme;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: context.listInsets.leading),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: before),
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: context.raisedSurfaceLevel.colorOf(colors),
                  shape: AppShape.full,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 2,
                  ),
                  child: Text(
                    shortcutName(
                      desktop,
                      desktop.prefs.text('shortcutHandsFree'),
                    ),
                    style: AppTextStyle.subheadline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                ),
              ),
            ),
            TextSpan(text: after.join()),
          ],
        ),
        style: AppTextStyle.callout
            .of(context)
            .copyWith(color: colors.onSurfaceVariant, height: 1.6),
      ),
    );
  }
}

class _Stats extends StatelessWidget {
  const _Stats({required this.characters, required this.seconds});

  final int characters;
  final double seconds;

  /// Typing speed that dictation is compared with, in characters a minute.
  static const _typing = 50;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final l = desktop.l;
    List<(String, String)> time(int minutes) => [
      if (minutes >= 60) ('${minutes ~/ 60}', l('home.unitHours')),
      if (minutes < 60 || minutes % 60 != 0)
        ('${minutes % 60}', l('home.unitMinutes')),
    ];
    final cards = [
      (AppGlyphs.clock, 'statTotalTime', time((seconds / 60).round())),
      (
        AppGlyphs.mic,
        'statChars',
        [(compact(desktop, characters), l('home.unitChars'))],
      ),
      (AppGlyphs.bolt, 'statSavedTime', time((characters / _typing).round())),
      (
        AppGlyphs.speed,
        'statSpeed',
        [
          (
            seconds > 60 ? '${(characters * 60 / seconds).round()}' : '0',
            l('home.unitCharsPerMinute'),
          ),
        ],
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 12.0;
        final columns = box.maxWidth >= 860 ? 4 : 2;
        final width = (box.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (glyph, label, values) in cards)
              SizedBox(
                width: width,
                child: _Stat(
                  glyph: glyph,
                  label: l('home.$label'),
                  values: values,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// A count short enough for a card: 12.3K, or 1.2万 in Chinese.
String compact(Desktop desktop, int count) {
  if (!desktop.chinese) return NumberFormat.compact(locale: 'en').format(count);
  if (count < 1000) return '$count';
  final scale = count >= 10000 ? 10000 : 1000;
  return desktop.l(
    scale == 10000 ? 'home.compactTenThousand' : 'home.compactThousand',
    {'value': (count / scale).toStringAsFixed(1)},
  );
}

class _Stat extends StatelessWidget {
  const _Stat({required this.glyph, required this.label, required this.values});

  final Glyph glyph;
  final String label;

  /// Numbers with their units.
  final List<(String, String)> values;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: context.raisedSurfaceLevel.colorOf(colors),
        shape: AppShape.all(AppCorner.listGroup),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Row(
              spacing: 8,
              children: [
                GlyphIcon(glyph, size: 20, color: colors.primary),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(color: colors.onSurfaceVariant),
                  ),
                ),
              ],
            ),
            Text.rich(
              TextSpan(
                children: [
                  for (final (value, unit) in values) ...[
                    TextSpan(text: value),
                    TextSpan(
                      text: ' $unit ',
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.pageTitle.of(context),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecentRow extends StatelessWidget {
  const _RecentRow({super.key, required this.row});

  final Json row;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final text = _text(row);
    final time = DateTime.fromMillisecondsSinceEpoch(
      (row['timestamp']! as num).toInt(),
    );
    final colors = context.colorScheme;
    return DecorationListItem(
      title: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        DateFormat.MMMd(desktop.chinese ? 'zh_CN' : 'en').add_jm().format(time),
        style: AppTextStyle.footnote
            .of(context)
            .copyWith(color: colors.onSurfaceVariant),
      ),
      trailing: IconButton(
        tooltip: desktop.l('record.copy'),
        onPressed: () => desktop.copy(text),
        icon: const GlyphIcon(Glyphs.copy),
      ),
    );
  }
}
