import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../customize/context.dart';
import '../customize/parts.dart';
import '../customize/rules.dart';
import '../customize/sortable.dart';
import '../customize/styles.dart';
import '../customize/text.dart';
import '../desktop.dart';
import '../fields.dart';
import '../rows.dart';
import '../shortcut_row.dart';

/// How AI and simple rules change what was recognized.
class CleanupPage extends StatelessWidget {
  const CleanupPage({super.key});

  @override
  Widget build(BuildContext context) => SliverPage(
    sections: [
      const _Cleanup(),
      const ContextSection(),
      stylesSection(context),
      rulesSection(context),
      const FormattingSection(),
      replacementsSection(context),
    ],
  );
}

class _Cleanup extends StatelessWidget {
  const _Cleanup();

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :l, :t) = desktop;
    final ai = prefs.flag('aiEnabled');
    // The shortcut can turn cleanup on for one dictation.
    final possible = ai || prefs.text('shortcutToggleAi').isNotEmpty;
    return ActiveModel(
      builder: (model, {required known}) => SettingSection(
        title: l('titleBar.aiCleanup'),
        footer: l('aiInstructions.subtitle'),
        rows: [
          PrefToggle(
            'aiEnabled',
            title: l('titleBar.aiCleanup'),
            subtitle: l('aiProofread.${ai ? 'on' : 'off'}Desc'),
          ),
          ShortcutRow(
            name: 'shortcutToggleAi',
            title: l('aiProofread.shortcutLabel'),
            subtitle: l(
              'aiProofread.shortcutDesc${desktop.health.mac ? 'Mac' : ''}',
            ),
          ),
          _ShortSpeech(enabled: possible),
          if (model?['integrated'] == true)
            WarningRow(
              t(
                'Omni can still rewrite short speech during recognition.',
                'Omni 在识别时仍可能改写短语音。',
              ),
            ),
          ToggleRow(
            title: l('hotwordInject.title'),
            subtitle: l(
              possible
                  ? 'hotwordInject.desc'
                  : 'aiInstructions.requiresAiCleanup',
            ),
            value: possible && prefs.flag('injectHotwordsToPrompt'),
            onChanged: possible
                ? (on) => desktop.save({'injectHotwordsToPrompt': on})
                : null,
          ),
        ],
      ),
    );
  }
}

/// How long the person has to speak before AI edits what they said.
class _ShortSpeech extends StatelessWidget {
  const _ShortSpeech({required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :l, :t) = desktop;
    final saved = prefs.json['aiMinDurationSec'] as num? ?? 0;
    final seconds = saved == saved.roundToDouble() ? saved.toInt() : saved;
    return SettingRow(
      title: l('aiProofread.minDurationLabel'),
      subtitle: enabled
          ? [
              seconds == 0
                  ? t('Any speech', '有说话就整理')
                  : l('aiProofread.minDurationActiveHint', {
                      'seconds': seconds,
                    }),
              l('aiProofread.minDurationDesc'),
              t(
                'Count only speech, not pauses. Set 0–300 seconds. At 0, '
                    'silence is still skipped.',
                '只计算实际说话的时间，不计停顿。可设 0–300 秒；设为 0 也会跳过静音。',
              ),
            ].join(' · ')
          : l('aiProofread.minDurationDisabled'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          SizedBox(
            width: 72,
            child: SavedField(
              value: '$seconds',
              enabled: enabled,
              dense: true,
              onSave: (text) async {
                final typed = text.trim().isEmpty
                    ? 0
                    : num.tryParse(text.trim());
                if (typed == null || !typed.isFinite) return false;
                final next = typed.round().clamp(0, 300);
                return next == saved ||
                    await desktop.save({'aiMinDurationSec': next});
              },
            ),
          ),
          Text(l('aiProofread.seconds'), style: context.listValueStyle),
        ],
      ),
    );
  }
}
