import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app_page.dart';
import 'core.dart';
import 'desktop.dart';
import 'glyphs.dart';
import 'look.dart';
import 'pages/about.dart';
import 'pages/appearance.dart';
import 'pages/backup.dart';
import 'pages/cleanup.dart';
import 'pages/diagnostics.dart';
import 'pages/general.dart';
import 'pages/history.dart';
import 'pages/home.dart';
import 'pages/hotwords.dart';
import 'pages/providers.dart';
import 'pages/speech.dart';
import 'pages/usage.dart';
import 'ui_strings.dart';
import 'welcome.dart';
import 'window.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting();
  final desktop = Desktop(NativeCore());
  final show = FlutterError.onError;
  FlutterError.onError = (details) {
    show?.call(details);
    desktop.broke();
  };
  PlatformDispatcher.instance.onError = (_, _) {
    desktop.broke();
    // The system prints it.
    return false;
  };
  await desktop.load();
  runApp(OffhandApp(desktop: desktop));
}

Widget _contents(AppPage page) => switch (page) {
  AppPage.home => const HomePage(),
  AppPage.history => const HistoryPage(),
  AppPage.speech => const SpeechPage(),
  AppPage.hotwords => const HotwordsPage(),
  AppPage.cleanup => const CleanupPage(),
  AppPage.providers => const ProvidersPage(),
  AppPage.general => const GeneralPage(),
  AppPage.appearance => const AppearancePage(),
  AppPage.backup => const BackupPage(),
  AppPage.usage => const UsagePage(),
  AppPage.diagnostics => const DiagnosticsPage(),
  AppPage.about => const AboutPage(),
};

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
  late final StreamSubscription<AppPage> _menus;
  StreamSubscription<Notice>? _notices;
  late Desktop _desktop;
  ThemeMode? _mode;
  bool _expanded = true;
  bool _inField = false;

  /// Pages load what they show when first opened, and then keep their place.
  final _opened = {AppPage.home};

  @override
  void initState() {
    super.initState();
    _menus = AppWindow.pages.listen((page) => _desktop.page.value = page);
    unawaited(AppWindow.connect());
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(_desktop.returned()),
    );
    FocusManager.instance.addListener(_reportField);
  }

  /// A dictation can only go to a text field here. On Windows the core cannot
  /// see whether one has the keyboard.
  void _reportField() {
    final focus = FocusManager.instance.primaryFocus;
    final field = focus?.context
        ?.findAncestorStateOfType<EditableTextState>()
        ?.widget;
    final inField = field != null && !field.readOnly;
    if (!_desktop.health.windows || inField == _inField) return;
    _inField = inField;
    unawaited(_desktop.core.call('own_field', {'focused': inField}));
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
    FocusManager.instance.removeListener(_reportField);
    _lifecycle.dispose();
    unawaited(_menus.cancel());
    unawaited(_notices?.cancel());
    _scrolled.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    if (desktop.ready && !desktop.prefs.flag('onboardingComplete')) {
      return ColoredBox(
        color: SurfaceLevel.page.colorOf(context.colorScheme),
        child: const Welcome(),
      );
    }
    return ValueListenableBuilder(
      valueListenable: desktop.page,
      builder: (context, page, _) {
        _opened.add(page);
        return _build(context, desktop, page);
      },
    );
  }

  Widget _build(BuildContext context, Desktop desktop, AppPage current) {
    final colors = context.colorScheme;
    return Row(
      children: [
        // Half-transparent on a Mac, where the system's blurred material shows
        // through.
        Surface(
          color: desktop.health.windows
              ? colors.chromeSurface
              : colors.chromeSurface.withValues(alpha: 0.5),
          shape: BorderDirectional(end: Divider.createBorderSide(context)),
          child: NavigationSidebar(
            destinations: [
              for (final page in AppPage.values)
                SidebarDestination(
                  glyph: page.glyph,
                  // The page's own title is longer than the sidebar is wide.
                  label: desktop.l(
                    page == AppPage.backup ? 'nav.backup' : page.title,
                  ),
                ),
            ],
            selectedIndex: current.index,
            expanded: _expanded,
            onToggle: () => setState(() => _expanded = !_expanded),
            windowControls: desktop.health.windows
                ? Size.zero
                : const Size(78, 28),
            onSelected: (index) => desktop.page.value = AppPage.values[index],
          ),
        ),
        Expanded(
          child: PrismScaffold(
            bar: ScaffoldBar(
              isCompact: false,
              listenable: _scrolled,
              loading: const _Never(),
              builder: (_) => AppBar(
                title: Text(desktop.l(current.title)),
                actions: [if (desktop.ready) _CleanupToggle(desktop: desktop)],
              ),
            ),
            body: desktop.ready
                ? IndexedStack(
                    index: current.index,
                    children: [
                      for (final page in AppPage.values)
                        // A hidden page must not animate or hold the focus.
                        TickerMode(
                          enabled: page == current,
                          child: ExcludeFocus(
                            excluding: page != current,
                            child: _opened.contains(page)
                                ? _contents(page)
                                : const SizedBox.shrink(),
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
