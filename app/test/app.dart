import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:offhand/app_page.dart';
import 'package:offhand/core.dart';
import 'package:offhand/desktop.dart';
import 'package:offhand/main.dart';
import 'package:offhand/scale.dart';
import 'package:offhand/shell/panel.dart';
import 'package:offhand/shell/sidebar.dart';
import 'package:prism_ui/prism_ui.dart' show IconButton, SegmentedControl;

import 'fake_core.dart';

final _screen = GlobalKey();

/// Tests run as if on Android unless told otherwise.
void testApp(
  String name,
  WidgetTesterCallback body, {
  TargetPlatform platform = TargetPlatform.macOS,
  bool skip = false,
}) => testWidgets(
  name,
  body,
  variant: TargetPlatformVariant.only(platform),
  skip: skip,
);

/// Chinese in the usual window, and English, which is longer, in the least
/// room there can be.
const _layouts = [
  Layout('light', Size(1120, 768), 1, inChinese: true),
  Layout('dark', Size(800, 600), 1.4, inChinese: false),
];

/// Runs [body] in each layout, with the settings for it. Text that does not
/// fit fails a test by itself.
void testLayout(
  String name,
  Future<void> Function(WidgetTester tester, Layout layout) body,
) {
  for (final layout in _layouts) {
    testApp('$name: $layout', (tester) => body(tester, layout));
  }
}

class Layout {
  const Layout(this.theme, this.size, this.scale, {required this.inChinese});

  final String theme;
  final Size size;
  final double scale;
  final bool inChinese;

  Json get prefs => {'theme': theme, 'interfaceScale': scale};

  @override
  String toString() => '${inChinese ? 'zh' : 'en'}-$theme';
}

/// Opens the app on [core] in a window of [size], at [page], and answers what
/// the native window would.
Future<Desktop> openApp(
  WidgetTester tester,
  FakeCore core, {
  AppPage page = AppPage.home,
  Size size = const Size(1120, 768),
}) async {
  tester.view.physicalSize = size;
  // As `ScaledBinding` does it.
  tester.view.devicePixelRatio = interfaceScale;
  addTearDown(tester.view.reset);
  answer(tester, 'offhand/window', (_) => null);
  await initializeDateFormatting();
  final desktop = Desktop(core);
  addTearDown(desktop.dispose);
  await desktop.load();
  followScale(desktop);
  void rescale() => tester.view.devicePixelRatio = interfaceScale;
  desktop.addListener(rescale);
  rescale();
  await tester.pumpWidget(
    RepaintBoundary(
      key: _screen,
      child: ColoredBox(
        color: const Color(0xFFE8E8EC),
        child: OffhandApp(desktop: desktop),
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 1));
  if (page != AppPage.home) await openPage(tester, page);
  return desktop;
}

/// Stands in for one of the native channels: `offhand/window`,
/// `offhand/files` or `offhand/player`.
void answer(
  WidgetTester tester,
  String channel,
  Object? Function(MethodCall call) reply,
) => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
  MethodChannel(channel),
  (call) async => reply(call),
);

/// What the native window tells the app: a chosen page, a color, the Fn key.
Future<void> fromWindow(WidgetTester tester, String method, Object? value) =>
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'offhand/window',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, value)),
      null,
    );

/// Lets what a click started finish. A menu acts only once it has closed.
Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

/// Clicks [finder], after scrolling to it if it is out of sight.
Future<void> tap(WidgetTester tester, Finder finder) async {
  if (finder.hitTestable().evaluate().isEmpty) {
    // The middle, clear of the title bar.
    await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
    await settle(tester);
  }
  await tester.tap(finder);
  await settle(tester);
}

Future<void> pressKey(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await settle(tester);
}

Future<void> pressEscape(WidgetTester tester) =>
    pressKey(tester, LogicalKeyboardKey.escape);

Future<void> type(WidgetTester tester, Finder field, String text) async {
  await tester.enterText(field, text);
  await settle(tester);
}

/// Types [text] into the field in use with an input method that has not
/// turned it into Chinese yet.
Future<void> compose(WidgetTester tester, String text) async {
  tester.testTextInput.updateEditingValue(
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
      composing: TextRange(start: 0, end: text.length),
    ),
  );
  await settle(tester);
}

/// Sends what the core tells every page.
Future<void> tell(
  WidgetTester tester,
  FakeCore core,
  String event, [
  Object? payload,
]) async {
  core.send(event, payload);
  await settle(tester);
}

/// Opens [page] the way a person does: its place in the sidebar, and then the
/// row that leads to it.
Future<void> openPage(WidgetTester tester, AppPage page) async {
  final desktop = Desktop.of(tester.element(find.byType(Sidebar)));
  final place = placeButton(desktop, page.place);
  if (desktop.page.value.place != page.place) {
    await tester.tap(place);
    await settle(tester);
  }
  if (desktop.page.value == page) return;
  // The place that is in front goes back to its first page. Settings keeps its
  // tab, which are all in sight.
  if (desktop.page.value.isPanel) {
    await tester.tap(place);
    await settle(tester);
  }
  if (desktop.page.value == page) return;
  await tap(tester, await reach(tester, wayTo(desktop, page)));
  expect(desktop.page.value, page);
}

/// What leads to [place] in the sidebar, which can be folded into icons.
Finder placeButton(Desktop desktop, AppPage place) => find.descendant(
  of: find.byType(Sidebar),
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is Semantics &&
        widget.properties.label == desktop.l(place.title),
  ),
);

/// What opens [page] from its place.
Finder wayTo(Desktop desktop, AppPage page) => page.isTab
    ? find.descendant(
        of: find.byType(SegmentedControl<AppPage>),
        matching: find.bySemanticsLabel(
          page == AppPage.general
              ? desktop.t('General', '通用')
              : desktop.l(page.title),
        ),
      )
    : find.text(
        page == AppPage.usage
            ? desktop.t('Last 7 days', '最近 7 天')
            : desktop.l(page.title),
      );

/// What of [finder] is in the panel in front.
Finder inPanel(Finder finder) =>
    find.descendant(of: find.byType(Panel).last, matching: finder);

/// Closes the panel in front with its own button.
Future<void> closePanel(WidgetTester tester) =>
    tap(tester, inPanel(find.byType(IconButton)).first);

/// The list of the page or panel in front.
Finder get list {
  final lists = find.byElementPredicate(
    (element) =>
        element.widget is Scrollable &&
        (element.widget as Scrollable).axisDirection == AxisDirection.down &&
        // Not a list or a field inside it.
        element.findAncestorWidgetOfExactType<Scrollable>() == null,
  );
  final panels = find.byType(Panel);
  return panels.evaluate().isEmpty
      ? lists.hitTestable().last
      : find.descendant(of: panels.last, matching: lists).first;
}

/// Scrolls until [finder] is built and in sight, and answers it.
Future<Finder> reach(WidgetTester tester, Finder finder) async {
  if (finder.hitTestable().evaluate().isEmpty) {
    // Not `scrollUntilVisible`, which may stop below the title of the page.
    final position = tester.state<ScrollableState>(list).position;
    for (var at = 0.0; ; at += 200) {
      position.jumpTo(math.min(at, position.maxScrollExtent));
      await settle(tester);
      if (finder.hitTestable().evaluate().isNotEmpty) break;
      if (at > position.maxScrollExtent) fail('Not on this page: $finder');
    }
  }
  return finder.hitTestable().last;
}

/// Scrolls through the list in front, so that all of it is laid out.
/// [check] looks at each part of it.
Future<void> look(
  WidgetTester tester,
  String name, [
  void Function()? check,
]) async {
  final position = tester.state<ScrollableState>(list).position;
  check?.call();
  await shoot(tester, name);
  for (var part = 1; position.extentAfter > 0; part++) {
    position.jumpTo(math.min(position.pixels + 400, position.maxScrollExtent));
    await settle(tester);
    check?.call();
    await shoot(tester, '$name-$part');
  }
  position.jumpTo(0);
  await settle(tester);
}

/// Saves what is on screen to `$OFFHAND_SHOTS`, for looking at it.
Future<void> shoot(WidgetTester tester, String name) async {
  final folder = Platform.environment['OFFHAND_SHOTS'];
  if (folder == null) return;
  final boundary =
      _screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2 * interfaceScale);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$folder/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}
