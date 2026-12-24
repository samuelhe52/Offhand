import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app.dart';
import 'fake_core.dart';

const _new = {'onboardingComplete': false};

Future<void> _press(WidgetTester tester, String button) async {
  await tester.tap(find.text(button));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  for (final chinese in [false, true]) {
    for (final (theme, size) in [
      ('light', const Size(1120, 768)),
      ('dark', const Size(800, 600)),
    ]) {
      testApp('every step fits: $theme${chinese ? ', Chinese' : ''}', (
        tester,
      ) async {
        await openApp(
          tester,
          FakeCore(
            inChinese: chinese,
            prefs: {..._new, 'theme': theme},
            health: {'permission': false, 'microphone': 'not_determined'},
          ),
          size: size,
        );
        for (var step = 0; step < 6; step++) {
          await shoot(tester, 'welcome-$theme-${chinese ? 'zh' : 'en'}-$step');
          if (step < 5) await _press(tester, chinese ? '下一步' : 'Next');
        }
        expect(
          find.text(chinese ? '开始使用 Offhand' : 'Start using Offhand'),
          findsOneWidget,
        );
      });
    }
  }

  testApp('skipping opens the app and is remembered', (tester) async {
    final core = FakeCore(prefs: _new);
    await openApp(tester, core);
    expect(find.text('Settings'), findsNothing);
    await _press(tester, 'Skip');
    expect(core.prefs['onboardingComplete'], isTrue);
    expect(find.text('Settings'), findsOneWidget);
  });

  group('the key check', () {
    Future<FakeCore> open(WidgetTester tester) async {
      final core = FakeCore(prefs: _new);
      await openApp(tester, core);
      for (var i = 0; i < 3; i++) {
        await _press(tester, 'Next');
      }
      expect(core.argsOf('shortcut_edit').last, {'paused': true});
      return core;
    }

    testApp('confirms the shortcut without saving it again', (tester) async {
      final core = await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.metaRight);
      await tester.pump();
      expect(find.text('That key works. You can go on.'), findsOneWidget);
      expect(core.argsOf('configure'), isEmpty);
      await _press(tester, 'Next');
      expect(core.argsOf('shortcut_edit').last, {'paused': false});
    });

    testApp('takes another key, but not a plain letter', (tester) async {
      final core = await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await tester.pump();
      expect(core.argsOf('configure'), isEmpty);
      expect(find.textContaining('are needed for typing'), findsOneWidget);
      // Space would press a focused button if the check did not take it first.
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(core.argsOf('configure').single, {
        'patch': {'shortcutHandsFree': 'Space'},
      });
      expect(find.text('Choose your key'), findsOneWidget);
    });

    testApp('gives the shortcuts back while another app is in front', (
      tester,
    ) async {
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
