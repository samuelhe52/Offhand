import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../glyphs.dart';
import '../rows.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:health, :l, :t) = desktop;
    final quiet = context.colorScheme.onSurfaceVariant;
    return SectionsView(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Column(
            spacing: 6,
            children: [
              Image.asset('assets/icon.png', width: 80, height: 80),
              const SizedBox(height: 6),
              Text(
                'Offhand',
                style: AppTextStyle.title2.of(context, emphasized: true),
              ),
              Text(
                l('about.tagline'),
                style: AppTextStyle.subheadline
                    .of(context)
                    .copyWith(color: quiet),
              ),
              Text(
                t('Version ${health.version}', '版本 ${health.version}'),
                style: AppTextStyle.footnote.of(context).copyWith(color: quiet),
              ),
            ],
          ),
        ),
        if (health.translocated)
          SettingSection(rows: [WarningRow(l('permissions.translocated'))]),
        SettingSection(
          footer: t(
            'Free software under the AGPL-3.0 license. Began as a rewrite of '
                'SayIt by crosswk. Icons and interface parts come from FlClash '
                'and prism_ui by chen08209, under the GPL-3.0 license.',
            '基于 AGPL-3.0 许可的自由软件，最初是对 crosswk 的 SayIt 的重写。'
                '图标和界面组件来自 chen08209 的 FlClash 与 prism_ui，基于 GPL-3.0 许可。',
          ),
          rows: [
            SettingRow(
              glyph: AppGlyphs.openExternal,
              title: t('Source code', '源代码'),
              onTap: () =>
                  desktop.openLink('https://github.com/samuelhe52/Offhand'),
            ),
          ],
        ),
      ],
    );
  }
}
