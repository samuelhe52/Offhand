import 'package:flutter/widgets.dart';

import '../app_page.dart';
import '../desktop.dart';
import '../rows.dart';
import '../shell/page.dart';

/// Every length of time that recordings and logs can be kept, in days.
const _lengths = {7: '7d', 15: '15d', 30: '1m', 90: '3m', -1: 'forever'};

String _length(Desktop desktop, int days) => switch (_lengths[days]) {
  final String name => desktop.l('settings.retention.$name'),
  // Set by hand, or by an old version.
  null => desktop.t('$days days', '$days 天'),
};

/// What is kept now, in a few words.
String storageSummary(Desktop desktop) {
  final Desktop(:prefs, :l) = desktop;
  if (!prefs.flag('historyEnabled')) return l('settings.storage.off');
  if (!prefs.flag('audioRetentionEnabled')) return l('settings.storage.text');
  return l('settings.storage.audio', {
    'time': _length(desktop, prefs.number('audioRetentionDays')),
  });
}

/// How long dictations, recordings and logs stay on this computer.
class StoragePage extends StatelessWidget {
  const StoragePage({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :l) = desktop;
    final history = prefs.flag('historyEnabled');
    OptionsRow<int> length(String name, String title, List<int> choices) {
      final days = prefs.number(name);
      return OptionsRow(
        key: ValueKey(name),
        title: title,
        options: [
          for (final choice in {...choices, days})
            (choice, _length(desktop, choice)),
        ],
        value: days,
        onChanged: (days) => desktop.save({name: days}),
      );
    }

    return AppPageView(
      AppPage.storage,
      sections: [
        SettingSection(
          title: l('settings.storage.dictations'),
          rows: [
            PrefToggle('historyEnabled', title: l('settings.history.title')),
            if (history)
              PrefToggle(
                'audioRetentionEnabled',
                key: const ValueKey('audio'),
                title: l('settings.audio.title'),
              ),
            if (history && prefs.flag('audioRetentionEnabled'))
              length(
                'audioRetentionDays',
                l('settings.audio.retentionLabel'),
                const [7, 30, 90, -1],
              ),
          ],
        ),
        SettingSection(
          rows: [
            length('logRetentionDays', l('settings.log.title'), const [
              7,
              15,
              30,
              90,
            ]),
          ],
        ),
      ],
    );
  }
}
