import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/app_page.dart';

import 'app.dart';
import 'fake_core.dart';

void _onWindows(String name, WidgetTesterCallback body) =>
    testApp(name, body, platform: TargetPlatform.windows);

FakeCore _windows({Map<String, Object?> prefs = const {}}) =>
    FakeCore(prefs: prefs, health: {'os': 'windows', 'controlSettings': ''});

void main() {
  _onWindows('the core hears whether a text field here has the keyboard', (
    tester,
  ) async {
    final core = _windows(prefs: {'overlayWaveTheme': 'custom'});
    await openApp(tester, core);
    await openPage(tester, AppPage.appearance);
    expect(core.argsOf('own_field'), isEmpty);
    await tap(tester, await reach(tester, find.text('#a78bfa')));
    expect(core.argsOf('own_field').single, {'focused': true});
    FocusManager.instance.primaryFocus!.unfocus();
    await settle(tester);
    expect(core.argsOf('own_field').last, {'focused': false});
    expect(core.argsOf('own_field'), hasLength(2));
  });

  _onWindows('colors are typed, for want of a system color panel', (
    tester,
  ) async {
    await openApp(tester, _windows(prefs: {'overlayWaveTheme': 'custom'}));
    await openPage(tester, AppPage.appearance);
    await reach(tester, find.text('#a78bfa'));
    await shoot(tester, 'windows-appearance');
    expect(find.text('#a78bfa'), findsOneWidget);
    expect(find.bySemanticsLabel('Choose a color'), findsNothing);
  });

  testApp('a Mac has a color button', (tester) async {
    final core = FakeCore(prefs: {'overlayWaveTheme': 'custom'});
    await openApp(tester, core);
    await openPage(tester, AppPage.appearance);
    await reach(tester, find.text('#a78bfa'));
    expect(find.bySemanticsLabel('Choose a color'), findsWidgets);
    await tap(tester, await reach(tester, find.text('#a78bfa')));
    expect(core.argsOf('own_field'), isEmpty);
  });
}
