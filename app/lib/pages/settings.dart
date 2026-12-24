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

  static const _fade = Duration(milliseconds: 180);

  /// Stays while another place is in front.
  AppPage _tab = AppPage.general;

  /// Backups were looked at. They go on while another tab is.
  bool _data = false;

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
    if (!page.isTab || page == _tab) return;
    setState(() {
      _tab = page;
      _data = _data || page == AppPage.data;
    });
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
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AnimatedSwitcher(
                        duration: context.motionDuration(_fade),
                        layoutBuilder: swapsAt(Alignment.topCenter),
                        child: KeyedSubtree(
                          key: ValueKey(_tab),
                          child: switch (_tab) {
                            AppPage.appearance => const AppearancePage(),
                            AppPage.data => const SizedBox.expand(),
                            AppPage.help => const HelpPage(),
                            _ => const GeneralPage(),
                          },
                        ),
                      ),
                      if (_data)
                        _Kept(
                          shown: _tab == AppPage.data,
                          child: const DataPage(),
                        ),
                    ],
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

/// Fades like the other tabs, but keeps its state while it is out of sight.
class _Kept extends StatelessWidget {
  const _Kept({required this.shown, required this.child});

  final bool shown;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: shown ? 1 : 0),
    duration: context.motionDuration(_SettingsPageState._fade),
    builder: (_, opacity, child) => Offstage(
      offstage: opacity == 0,
      child: Opacity(opacity: opacity, child: child),
    ),
    child: ExcludeFocus(
      excluding: !shown,
      child: IgnorePointer(
        ignoring: !shown,
        child: TickerMode(enabled: shown, child: child),
      ),
    ),
  );
}
