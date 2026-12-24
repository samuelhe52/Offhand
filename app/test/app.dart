import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:offhand/desktop.dart';
import 'package:offhand/main.dart';
import 'package:offhand/scale.dart';

import 'fake_core.dart';

final _screen = GlobalKey();

/// Tests run as if on Android unless told otherwise.
void testApp(
  String name,
  WidgetTesterCallback body, {
  TargetPlatform platform = TargetPlatform.macOS,
}) => testWidgets(name, body, variant: TargetPlatformVariant.only(platform));

/// Opens the app on [core] in a window of [size], and answers what the native
/// window would.
Future<Desktop> openApp(
  WidgetTester tester,
  FakeCore core, {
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
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

/// Clicks [finder], after scrolling to it if it is out of sight.
Future<void> tap(WidgetTester tester, Finder finder) async {
  if (finder.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(finder);
    await settle(tester);
  }
  await tester.tap(finder);
  await settle(tester);
}

/// Opens a page from the sidebar.
Future<void> openPage(WidgetTester tester, String title) async {
  await tester.tap(find.text(title).first);
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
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
