import 'package:flutter/widgets.dart';

import '../app_page.dart';
import '../core.dart';
import '../desktop.dart';
import '../engines/service_row.dart';
import '../rows.dart';
import '../shell/page.dart';
import 'prompt_field.dart';
import 'prompts.dart';

/// Lets AI read the text around the cursor and change selected text.
class SelectionPage extends StatelessWidget {
  const SelectionPage({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :library) = desktop;
    String c(String key) => desktop.l('settings.contextAware.$key');
    return AppPageView(
      AppPage.selection,
      sections: [
        SettingSection(
          footer: c('footer'),
          rows: [
            NeedsCleanup('contextAwareWritingEnabled', title: c('title')),
            if (prefs.flag('contextAwareWritingEnabled')) ...[
              ServiceRow(
                key: const ValueKey('service'),
                'contextSelectionAiProfileId',
                title: c('model'),
              ),
            ],
          ],
        ),
        if (prefs.flag('contextAwareWritingEnabled'))
          PromptField(
            key: const ValueKey('prompt'),
            name: 'contextSelectionEditPrompt',
            title: c('promptTitle'),
            ours:
                (library['selection']! as Json)[promptLanguage(prefs)]!
                    as String,
          ),
      ],
    );
  }
}
