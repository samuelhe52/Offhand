import 'package:flutter/widgets.dart';

import '../app_page.dart';
import '../desktop.dart';
import '../look.dart';
import '../rows.dart';
import '../shell/page.dart';
import '../shortcut_row.dart';
import '../shortcuts.dart';
import 'storage.dart';

class GeneralPage extends StatelessWidget {
  const GeneralPage({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :health, :l, :t) = desktop;
    final mac = health.mac;
    final paste = prefs.text('pasteMethod');
    final blocked = mac && (!health.accessibility || !health.microphone);
    return AppPageView(
      AppPage.general,
      sections: [
        SettingSection(
          rows: [
            PageRow(
              AppPage.appearance,
              subtitle: l('theme.${Look.of(prefs).mode.name}'),
            ),
            PageRow(AppPage.storage, subtitle: storageSummary(desktop)),
            const PageRow(AppPage.backup),
          ],
        ),
        const ShortcutSection(),
        SettingSection(
          title: l('settings.dictation.title'),
          rows: [
            PrefToggle(
              'readySoundEnabled',
              title: l('settings.prefs.readySound'),
            ),
            PrefToggle(
              'muteSystemAudioWhileRecording',
              title: l('settings.prefs.muteSystemAudio'),
            ),
            if (mac)
              OptionsRow(
                title: l('settings.prefs.pasteMethod'),
                // Only what has to be arranged for it outside the app.
                subtitle: const {'appleScript', 'remoteTyping'}.contains(paste)
                    ? l('settings.prefs.pasteMethod.${paste}Desc')
                    : null,
                options: [
                  for (final method in const [
                    'standard',
                    'appleScript',
                    'directTyping',
                    'remoteTyping',
                  ])
                    (method, l('settings.prefs.pasteMethod.$method')),
                ],
                value: paste,
                onChanged: (method) => desktop.save({'pasteMethod': method}),
              ),
            PrefToggle(
              'protectClipboard',
              title: l('settings.prefs.protectClipboard'),
            ),
            PrefToggle(
              'showTranscriptOnFailure',
              title: l('settings.prefs.showTranscriptOnFailure'),
            ),
          ],
        ),
        SettingSection(
          title: l('settings.app.title'),
          rows: [
            OptionsRow(
              title: l('settings.general.language.title'),
              options: [
                ('system', l('language.auto')),
                ('zh-CN', l('language.zhCN')),
                ('en', l('language.en')),
              ],
              value: prefs.text('ui.language'),
              onChanged: (language) => desktop.save({'ui.language': language}),
            ),
            PrefToggle(
              'launchAtLogin',
              title: l('settings.app.autoLaunch${mac ? 'Mac' : ''}'),
            ),
            PrefToggle('startHidden', title: l('settings.app.startHidden')),
          ],
        ),
        SettingSection(
          rows: [
            PageRow(
              AppPage.diagnostics,
              subtitle: blocked ? t('A permission is missing', '缺少权限') : null,
              problem: blocked,
            ),
            PageRow(
              AppPage.about,
              subtitle: t('Version ${health.version}', '版本 ${health.version}'),
            ),
          ],
        ),
      ],
    );
  }
}

/// Every shortcut of the app.
class ShortcutSection extends StatelessWidget {
  const ShortcutSection({super.key});

  @override
  Widget build(BuildContext context) {
    final l = Desktop.of(context).l;
    return SettingSection(
      title: l('settings.shortcuts.title'),
      rows: [
        for (final (name, title) in shortcutTitles)
          ShortcutRow(name: name, title: l(title)),
        SettingRow(
          title: l('settings.shortcuts.cancel'),
          trailing: const KeyCap('Esc'),
        ),
      ],
    );
  }
}
