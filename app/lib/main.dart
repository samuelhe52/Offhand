import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'core.dart';
import 'desktop.dart';
import 'glyphs.dart';
import 'look.dart';
import 'pages/about.dart';
import 'pages/appearance.dart';
import 'pages/general.dart';
import 'pages/home.dart';
import 'ui_strings.dart';
import 'window.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting();
  final desktop = Desktop(NativeCore());
  await desktop.load();
  runApp(OffhandApp(desktop: desktop));
}

/// The pages, in the order of the sidebar.
const _pages = [
  (id: 'home', glyph: AppGlyphs.dashboard, page: HomePage()),
  (id: 'general', glyph: AppGlyphs.settings, page: GeneralPage()),
  (id: 'appearance', glyph: AppGlyphs.appearance, page: AppearancePage()),
  (id: 'about', glyph: AppGlyphs.info, page: AboutPage()),
];

String _titleOf(Desktop desktop, String page) => desktop.l(switch (page) {
  'home' => 'nav.home',
  'general' => 'nav.settings',
  'appearance' => 'appearance.title',
  _ => 'nav.about',
});

class OffhandApp extends StatelessWidget {
  const OffhandApp({super.key, required this.desktop});

  final Desktop desktop;

  @override
  Widget build(BuildContext context) => DesktopScope(
    desktop: desktop,
    child: Builder(
      builder: (context) {
        final desktop = Desktop.of(context);
        final look = Look.of(desktop.prefs);
        return PrismApp(
          title: 'Offhand',
          debugShowCheckedModeBanner: false,
          themeMode: look.mode,
          theme: look.theme(Brightness.light),
          darkTheme: look.theme(Brightness.dark),
          liquidGlass: LiquidGlassQuality.standard,
          locale: desktop.chinese
              ? const Locale('zh', 'CN')
              : const Locale('en'),
          supportedLocales: const [Locale('en'), Locale('zh', 'CN')],
          localizationsDelegates: [
            UiStringsDelegate(chinese: desktop.chinese),
            GlobalWidgetsLocalizations.delegate,
          ],
          builder: (context, child) {
            final size = MediaQuery.sizeOf(context);
            return ViewScope(
              size: size,
              isMobile: size.width < 600,
              child: child!,
            );
          },
          home: const Shell(),
        );
      },
    ),
  );
}

/// The sidebar and the chosen page.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  final _scrolled = ValueNotifier(false);
  late final AppLifecycleListener _lifecycle;
  late final StreamSubscription<String> _menus;
  StreamSubscription<Notice>? _notices;
  late Desktop _desktop;
  ThemeMode? _mode;
  bool _expanded = true;
  int _page = 0;

  @override
  void initState() {
    super.initState();
    _menus = AppWindow.pages.listen((id) {
      final page = _pages.indexWhere((page) => page.id == id);
      if (page >= 0) setState(() => _page = page);
    });
    unawaited(AppWindow.connect());
    // Permissions change in System Settings while this window is behind it.
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(_desktop.reconnect()),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final desktop = _desktop = Desktop.of(context);
    _notices ??= desktop.notices.listen((notice) {
      if (!mounted) return;
      BannerHost.maybeOf(context)?.show(
        notice.text,
        level: notice.failed ? BannerLevel.error : BannerLevel.success,
      );
    });
    final mode = Look.of(desktop.prefs).mode;
    if (mode != _mode) AppWindow.setAppearance((_mode = mode).name);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    unawaited(_menus.cancel());
    unawaited(_notices?.cancel());
    _scrolled.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final colors = context.colorScheme;
    return Row(
      children: [
        // Half-transparent, so the system's blurred material shows through.
        Surface(
          color: colors.chromeSurface.withValues(alpha: 0.5),
          shape: BorderDirectional(end: Divider.createBorderSide(context)),
          child: NavigationSidebar(
            destinations: [
              for (final page in _pages)
                SidebarDestination(
                  glyph: page.glyph,
                  label: _titleOf(desktop, page.id),
                ),
            ],
            selectedIndex: _page,
            expanded: _expanded,
            onToggle: () => setState(() => _expanded = !_expanded),
            windowControls: const Size(78, 28),
            onSelected: (page) => setState(() => _page = page),
          ),
        ),
        Expanded(
          child: PrismScaffold(
            bar: ScaffoldBar(
              isCompact: false,
              listenable: _scrolled,
              loading: const _Never(),
              builder: (_) => AppBar(
                title: Text(_titleOf(desktop, _pages[_page].id)),
                actions: [_CleanupToggle(desktop: desktop)],
              ),
            ),
            body: desktop.ready
                ? IndexedStack(
                    index: _page,
                    children: [
                      for (final (index, page) in _pages.indexed)
                        // A hidden page must not animate or hold the focus.
                        TickerMode(
                          enabled: index == _page,
                          child: ExcludeFocus(
                            excluding: index != _page,
                            child: page.page,
                          ),
                        ),
                    ],
                  )
                : Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 16,
                      children: [
                        SelectableText(desktop.problem),
                        FilledButton(
                          onPressed: desktop.load,
                          child: Text(desktop.t('Try again', '重试')),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

/// AI cleanup for new dictations, within reach from every page.
class _CleanupToggle extends StatelessWidget {
  const _CleanupToggle({required this.desktop});

  final Desktop desktop;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: desktop.l('titleBar.aiCleanupToggle'),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        const GlyphIcon(AppGlyphs.sparkle, size: 18),
        Text(
          desktop.l('titleBar.aiCleanup'),
          style: AppTextStyle.footnote.of(context),
        ),
        Switch(
          value: desktop.prefs.flag('aiEnabled'),
          onChanged: (_) => desktop.command('toggle-default-ai'),
        ),
        SizedBox(width: context.listInsets.leading - Switch.edgeInset),
      ],
    ),
  );
}

class _Never extends ValueListenable<bool> {
  const _Never();

  @override
  bool get value => false;
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}
