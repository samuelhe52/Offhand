import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../customize/context.dart';
import '../customize/rules.dart';
import '../desktop.dart';
import '../engines/voice_action.dart';
import '../look.dart';
import '../pages/ai.dart';
import '../pages/history.dart';
import '../pages/home.dart';
import '../pages/settings.dart';
import '../pages/speech.dart';
import '../pages/usage.dart';
import '../pages/words.dart';
import '../scale.dart';
import '../shortcut_capture.dart';
import '../welcome.dart';
import '../window.dart';
import 'panel.dart';
import 'sidebar.dart';

Widget _contents(AppPage page) => switch (page) {
  AppPage.home => const HomePage(),
  AppPage.history => const HistoryPage(),
  AppPage.words => const WordsPage(),
  AppPage.speech => const SpeechPage(),
  AppPage.ai => const AiPage(),
  AppPage.usage => const UsagePage(),
  AppPage.rules => const RulesPage(),
  AppPage.selection => const SelectionPage(),
  AppPage.translate => const VoiceActionPage(AppPage.translate),
  AppPage.ask => const VoiceActionPage(AppPage.ask),
  AppPage.general ||
  AppPage.appearance ||
  AppPage.data ||
  AppPage.help => const SettingsPage(),
};

/// The sidebar and the chosen page, or what comes before them.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  late final AppLifecycleListener _lifecycle;
  late final StreamSubscription<AppPage> _menus;
  late final StreamSubscription<void> _timeChanges;
  late Desktop _desktop;
  ThemeMode? _mode;
  bool _inField = false;

  @override
  void initState() {
    super.initState();
    _menus = AppWindow.pages.listen((page) => _desktop.open(page));
    _timeChanges = AppWindow.timeChanges.listen((_) => _desktop.timeChanged());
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
    _desktop = Desktop.of(context);
    final mode = Look.of(_desktop.prefs).mode;
    if (mode != _mode) AppWindow.setAppearance((_mode = mode).name);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_reportField);
    _lifecycle.dispose();
    unawaited(_menus.cancel());
    unawaited(_timeChanges.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final surface = SurfaceLevel.page.colorOf(context.colorScheme);
    if (!desktop.ready || !desktop.prefs.flag('onboardingComplete')) {
      // Neither puts anything into the title bar.
      final width = MediaQuery.sizeOf(context).width;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => AppWindow.setFreeSpace(sidebar: width, title: (0, 0)),
      );
    }
    if (!desktop.ready) {
      return ColoredBox(
        color: surface,
        child: _Problem(desktop: desktop),
      );
    }
    if (!desktop.prefs.flag('onboardingComplete')) {
      return ColoredBox(color: surface, child: const Welcome());
    }
    return const _Window();
  }
}

/// Why the settings did not load, with another try.
class _Problem extends StatelessWidget {
  const _Problem({required this.desktop});

  final Desktop desktop;

  @override
  Widget build(BuildContext context) => Center(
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
  );
}

class _Window extends StatefulWidget {
  const _Window();

  @override
  State<_Window> createState() => _WindowState();
}

class _WindowState extends State<_Window> {
  /// The page that each opened place shows. A place keeps it while another one
  /// is in front, and loads nothing before it is first opened.
  final _open = <AppPage, AppPage>{};
  final _navigators = {
    for (final place in AppPage.places) place: GlobalKey<NavigatorState>(),
  };

  Desktop? _desktop;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_desktop != null) return;
    _desktop = Desktop.of(context)
      ..open = _goTo
      ..page.addListener(_closeMenus);
  }

  @override
  void dispose() {
    _desktop?.page.removeListener(_closeMenus);
    _desktop?.closed();
    super.dispose();
  }

  ValueNotifier<AppPage> get _page => _desktop!.page;

  /// A menu covers only its place, so another one can be chosen while it is
  /// open.
  void _closeMenus() {
    for (final navigator in _navigators.values) {
      navigator.currentState?.popUntil((route) => route is! PopupRoute);
    }
  }

  /// A backup restored in Settings may have turned off cursor context while
  /// its panel was open in AI.
  AppPage _available(AppPage page) =>
      page == AppPage.selection &&
          !_desktop!.prefs.flag('contextAwareWritingEnabled')
      ? AppPage.ai
      : page;

  /// Another place comes back as it was left. The one that is already in front
  /// closes its panels.
  void _choose(AppPage place) {
    if (_page.value.place == place) {
      _close(place);
    } else {
      _page.value = _available(_open[place] ?? place);
    }
  }

  /// Shows [requested], unless a panel in its place holds unsaved text.
  /// The person then sees that one, and is asked about it.
  Future<void> _goTo(AppPage requested) async {
    final page = _available(requested);
    final place = page.place;
    if (_open[place] != page && !await _close(place)) {
      _page.value = _open[place] ?? place;
      return;
    }
    _page.value = page;
  }

  /// Closes the panels of [place], and says whether all of them did. One that
  /// stays after a click beside it stays here too.
  Future<bool> _close(AppPage place) async {
    final navigator = _navigators[place]!.currentState;
    while (navigator != null && navigator.canPop()) {
      late Route<dynamic> top;
      navigator.popUntil((route) {
        top = route;
        return true;
      });
      if (top case PanelRoute(stays: true)) return false;
      await navigator.maybePop();
      if (top.isCurrent) return false;
    }
    return true;
  }

  void _back(AppPage place) => _navigators[place]!.currentState?.maybePop();

  /// What a page needs beside the open sidebar.
  static const _leastPage = 480.0;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final colors = context.colorScheme;
    final windows = desktop.health.windows;
    return ValueListenableBuilder(
      valueListenable: desktop.page,
      builder: (context, page, _) {
        final current = page.place;
        _open[current] = page;
        final roomy =
            MediaQuery.sizeOf(context).width >= Sidebar.width + _leastPage;
        final collapsed = desktop.prefs.flag('sidebarCollapsed');
        return CallbackShortcuts(
          bindings: {
            SingleActivator(
              LogicalKeyboardKey.bracketLeft,
              meta: !windows,
              control: windows,
            ): () =>
                _back(current),
            // For a panel that does not have the keyboard.
            const SingleActivator(LogicalKeyboardKey.escape): unlessComposing(
              () => _back(current),
            ),
          },
          // Has the keyboard when nothing in the window does, as after a place
          // with a text field is left. The keys above would be lost otherwise.
          child: FocusScope(
            autofocus: true,
            child: Listener(
              onPointerDown: (event) {
                // It can also be the shortcut that is being chosen.
                if (event.buttons == kBackMouseButton &&
                    !ShortcutCapture.active) {
                  _back(current);
                }
              },
              child: Row(
                children: [
                  // Half-transparent on a Mac, where the system's blurred
                  // material shows through.
                  Surface(
                    color: windows
                        ? colors.chromeSurface
                        : colors.chromeSurface.withValues(alpha: 0.5),
                    shape: BorderDirectional(
                      end: Divider.createBorderSide(context),
                    ),
                    child: Sidebar(
                      current: current,
                      // Below the buttons that macOS puts over it.
                      top: windows ? 12 : 48 / interfaceScale,
                      windowButtons: windows ? 0 : 78 / interfaceScale,
                      collapsed: collapsed || !roomy,
                      onToggle: roomy
                          ? () => desktop.save({'sidebarCollapsed': !collapsed})
                          : null,
                      onSelected: _choose,
                    ),
                  ),
                  Expanded(
                    child: ColoredBox(
                      color: SurfaceLevel.page.colorOf(colors),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          for (final place in AppPage.places)
                            if (_open[place] case final page?)
                              _Place(
                                key: ValueKey(place),
                                shown: place == current,
                                child: _Pages(
                                  navigator: _navigators[place]!,
                                  place: place,
                                  page: page,
                                  desktop: desktop,
                                ),
                              ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Lets a place arrive the same way every time, and keeps it still while
/// another one is in front.
class _Place extends StatefulWidget {
  const _Place({super.key, required this.shown, required this.child});

  final bool shown;
  final Widget child;

  @override
  State<_Place> createState() => _PlaceState();
}

class _PlaceState extends State<_Place> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );
  late final _arrival = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller.isDismissed && widget.shown) _arrive();
  }

  @override
  void didUpdateWidget(_Place old) {
    super.didUpdateWidget(old);
    if (widget.shown && !old.shown) _arrive();
  }

  void _arrive() => context.disableAnimations
      ? _controller.value = 1
      : _controller.forward(from: 0);

  @override
  void dispose() {
    _arrival.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Offstage(
    offstage: !widget.shown,
    // A hidden page must not animate or hold the focus.
    child: TickerMode(
      enabled: widget.shown,
      child: ExcludeFocus(
        excluding: !widget.shown,
        child: FadeTransition(
          opacity: _arrival,
          child: AnimatedBuilder(
            animation: _arrival,
            builder: (context, child) => Transform.translate(
              offset: Offset(0, 10 * (1 - _arrival.value)),
              child: child,
            ),
            child: widget.child,
          ),
        ),
      ),
    ),
  );
}

/// A place and the panel that is open over it.
class _Pages extends StatelessWidget {
  const _Pages({
    required this.navigator,
    required this.place,
    required this.page,
    required this.desktop,
  });

  final GlobalKey<NavigatorState> navigator;
  final AppPage place;
  final AppPage page;
  final Desktop desktop;

  @override
  Widget build(BuildContext context) => HeroControllerScope.none(
    child: Navigator(
      key: navigator,
      pages: [_Route(place), if (page.isPanel) _Route(page)],
      onDidRemovePage: (removed) {
        // Closed by its back button or a swipe, and not by choosing another.
        if (removed.key == ValueKey(desktop.page.value)) {
          desktop.page.value = place;
        }
      },
    ),
  );
}

class _Route extends Page<void> {
  _Route(this.page) : super(key: ValueKey(page), name: page.name);

  final AppPage page;

  @override
  Route<void> createRoute(BuildContext context) => !page.isPanel
      ? PageRouteBuilder(
          settings: this,
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
          pageBuilder: (_, _, _) => _contents(page),
        )
      : PanelRoute(context, settings: this, builder: (_) => _contents(page));
}
