import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../desktop.dart';
import '../rows.dart';
import '../shell/page.dart';
import '../shell/panel.dart';
import 'appearance.dart';
import 'data.dart';
import 'general.dart';
import 'help.dart';

/// Everything about the app itself, in tabs that stay in sight.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  ValueNotifier<AppPage>? _page;

  /// Stays while another place is in front.
  AppPage _tab = AppPage.general;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_page != null) return;
    _page = Desktop.of(context).page..addListener(_follow);
    _follow();
  }

  @override
  void dispose() {
    _page?.removeListener(_follow);
    super.dispose();
  }

  void _follow() {
    final page = _page!.value;
    if (page.isTab && page != _tab) setState(() => _tab = page);
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    return PageFrame(
      page: AppPage.general,
      body: (margin) => Builder(
        builder: (context) => Column(
          // From the bottom up, so that the tabs are drawn over the rows.
          verticalDirection: VerticalDirection.up,
          children: [
            Expanded(
              child: TopInsetScope(
                inset: 16,
                child: FadedTop(
                  child: AnimatedSwitcher(
                    duration: context.motionDuration(
                      const Duration(milliseconds: 180),
                    ),
                    layoutBuilder: swapsAt(Alignment.topCenter),
                    child: KeyedSubtree(
                      key: ValueKey(_tab),
                      child: switch (_tab) {
                        AppPage.appearance => const AppearancePage(),
                        AppPage.data => const DataPage(),
                        AppPage.help => const HelpPage(),
                        _ => const GeneralPage(),
                      },
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                margin,
                context.contentTopPadding,
                margin,
                0,
              ),
              child: SegmentedControl<AppPage>(
                segments: [
                  for (final tab in AppPage.tabs)
                    (
                      tab,
                      tab == AppPage.general
                          ? desktop.t('General', '通用')
                          : desktop.l(tab.title),
                    ),
                ],
                value: _tab,
                onChanged: desktop.open,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
