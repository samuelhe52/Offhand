import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app.dart';
import 'fake_core.dart';

const _new = {'onboardingComplete': false};

void main() {
  testLayout('every step fits', (tester, layout) async {
    final core = FakeCore(
      inChinese: layout.inChinese,
      prefs: {..._new, ...layout.prefs},
      health: {'permission': false, 'microphone': 'not_determined'},
    );
    final desktop = await openApp(tester, core, size: layout.size);
    for (var step = 0; step < 4; step++) {
      await shoot(tester, 'welcome-$layout-$step');
      if (step < 3) await tap(tester, find.text(desktop.t('Next', '下一步')));
    }
    expect(
      find.text(desktop.t('Start using Offhand', '开始使用 Offhand')),
      findsOneWidget,
    );
  });

  testApp('skipping opens the app and is remembered', (tester) async {
    final core = FakeCore(prefs: _new);
    await openApp(tester, core);
    expect(find.text('Settings'), findsNothing);
    await tap(tester, find.text('Skip'));
    expect(core.prefs['onboardingComplete'], isTrue);
    expect(find.text('Settings'), findsOneWidget);
  });

  group('the key check', () {
    Future<FakeCore> open(WidgetTester tester) async {
      final core = FakeCore(prefs: _new);
      await openApp(tester, core);
      for (var i = 0; i < 2; i++) {
        await tap(tester, find.text('Next'));
      }
      expect(core.argsOf('shortcut_edit').last, {'paused': true});
      return core;
    }

    testApp('takes another key, but not a plain letter', (tester) async {
      final core = await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await tester.pump();
      expect(core.patches, isEmpty);
      expect(find.textContaining('is needed for typing'), findsOneWidget);
      // Space would press a focused button if the check did not take it first.
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(core.patches.single, {'shortcutHandsFree': 'Space'});
      expect(find.text('Choose your key'), findsOneWidget);
    });

    testApp('pauses only while the app is in front', (tester) async {
      final core = await open(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      core.send('preferences-changed', null);
      await tester.pump(const Duration(seconds: 1));
      expect(core.argsOf('shortcut_edit').last, {'paused': false});
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 1));
      expect(core.argsOf('shortcut_edit').last, {'paused': true});
    });
  });
}
