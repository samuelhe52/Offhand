import 'package:flutter/widgets.dart';

import '../app_page.dart';
import '../customize/prompts.dart';
import '../customize/styles.dart';
import '../customize/text.dart';
import '../desktop.dart';
import '../engines/languages.dart';
import '../engines/service_section.dart';
import '../engines/services.dart';
import '../rows.dart';
import '../shell/page.dart';

/// How the recognized words are changed before they are inserted, and by whom.
class AiPage extends StatelessWidget {
  const AiPage({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :l, :t, :appRules) = desktop;
    final rules = appRules.where((rule) => rule['enabled'] == true).length;
    return AppPageView(
      AppPage.ai,
      sections: [
        const ServiceSection(ServiceKind.ai),
        // Also while cleanup is off: its shortcut and the title bar can turn it
        // on for the next dictation.
        stylesSection(context),
        const SettingSection(
          key: ValueKey('every-style'),
          rows: [EveryStyleRow()],
        ),
        const FormattingSection(key: ValueKey('formatting')),
        SettingSection(
          key: const ValueKey('context'),
          footer: l('settings.contextAware.footer'),
          rows: [
            NeedsCleanup(
              'contextAwareWritingEnabled',
              title: l('settings.contextAware.title'),
            ),
            if (prefs.flag('contextAwareWritingEnabled'))
              const PageRow(AppPage.selection, key: ValueKey('selection')),
          ],
        ),
        SettingSection(
          key: const ValueKey('more'),
          rows: [
            PageRow(
              AppPage.rules,
              subtitle: rules == 0 ? null : t('$rules on', '已打开 $rules 个'),
            ),
            PageRow(
              AppPage.translate,
              subtitle: languageName(
                desktop,
                prefs.text('translate.targetLanguage'),
              ),
            ),
            const PageRow(AppPage.ask),
          ],
        ),
        SettingSection(
          key: const ValueKey('prompts'),
          rows: [
            const _ShortSpeech(),
            OptionsRow(
              title: l('promptPreset.promptLanguage'),
              options: [
                ('zh-CN', l('promptPreset.languageZh')),
                ('en', l('promptPreset.languageEn')),
              ],
              value: promptLanguage(prefs),
              onChanged: (language) =>
                  desktop.save({'ai.builtinPromptLanguage': language}),
            ),
          ],
        ),
      ],
    );
  }
}

/// How long the person has to speak before AI edits what they said.
class _ShortSpeech extends StatelessWidget {
  const _ShortSpeech();

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :l, :t) = desktop;
    final saved = prefs['aiMinDurationSec']! as num;
    return OptionsRow<num>(
      title: l('aiProofread.minDurationLabel'),
      options: [
        // The saved one may be from when any number could be typed.
        for (final seconds in {0, 1, 2, 3, 5, 10, saved}.toList()..sort())
          (
            seconds,
            seconds == 0
                ? t('Never', '从不')
                : l('aiProofread.minDurationActiveHint', {
                    'seconds': seconds == seconds.roundToDouble()
                        ? seconds.toInt()
                        : seconds,
                  }),
          ),
      ],
      value: saved,
      onChanged: (seconds) => desktop.save({'aiMinDurationSec': seconds}),
    );
  }
}
