import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../desktop.dart';
import '../glyphs.dart';
import '../rows.dart';
import '../shell/page.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:health, :l, :t) = desktop;
    return AppPageView(
      AppPage.about,
      sections: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Column(
            spacing: 6,
            children: [
              Image.asset('assets/icon.png', width: 96, height: 96),
              const SizedBox(height: 6),
              Text(
                'Offhand',
                style: AppTextStyle.title2.of(context, emphasized: true),
              ),
              Text(
                t('Version ${health.version}', '版本 ${health.version}'),
                style: context.listCaptionStyle,
              ),
            ],
          ),
        ),
        if (health.translocated)
          SettingSection(
            key: const ValueKey('translocated'),
            rows: [WarningRow(l('permissions.translocated'))],
          ),
        SettingSection(
          key: const ValueKey('source'),
          footer: t(
            'AGPL-3.0. Began as a rewrite of SayIt by crosswk. Icons and '
                'interface parts are from FlClash and prism_ui by chen08209, '
                'GPL-3.0.',
            'AGPL-3.0。最初是对 crosswk 的 SayIt 的重写。图标和界面组件来自 '
                'chen08209 的 FlClash 与 prism_ui，GPL-3.0。',
          ),
          rows: [
            SettingRow(
              title: t('Source code', '源代码'),
              end: AppGlyphs.openExternal,
              onTap: () =>
                  desktop.openLink('https://github.com/samuelhe52/Offhand'),
            ),
          ],
        ),
      ],
    );
  }
}
