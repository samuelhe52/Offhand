import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/permission_rows.dart';
import 'package:offhand/shortcut_row.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app.dart';
import 'fake_core.dart';

const _new = {'onboardingComplete': false};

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
        for (var step = 0; step < 4; step++) {
          await shoot(tester, 'welcome-$theme-${chinese ? 'zh' : 'en'}-$step');
          if (step < 3) await tap(tester, find.text(chinese ? '下一步' : 'Next'));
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

    testApp('confirms the shortcut without saving it again', (tester) async {
      final core = await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.metaRight);
      await tester.pump();
      expect(find.text('That key works. You can go on.'), findsOneWidget);
      expect(core.argsOf('configure'), isEmpty);
      await tap(tester, find.text('Next'));
      expect(core.argsOf('shortcut_edit').last, {'paused': false});
    });

    testApp('takes another key, but not a plain letter', (tester) async {
      final core = await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await tester.pump();
      expect(core.argsOf('configure'), isEmpty);
      expect(find.textContaining('is needed for typing'), findsOneWidget);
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

  for (final (missing, change) in <(String, void Function(FakeCore))>[
    ('shortcut', (core) => core.prefs['shortcutHandsFree'] = ''),
    ('microphone', (core) => core.health['microphone'] = 'denied'),
    ('permission', (core) => core.health['keys'] = false),
  ]) {
    testApp('the last step offers a missing $missing', (tester) async {
      final core = filled(prefs: {'onboardingComplete': false});
      final desktop = await openApp(tester, core);
      change(core);
      core.send('preferences-changed', null);
      await desktop.refreshHealth();
      while (find.text('Next').evaluate().isNotEmpty) {
        await tap(tester, find.text('Next'));
      }
      expect(find.text(desktop.l('welcome.tryTitle')), findsOneWidget);
      await shoot(tester, 'welcome-missing-$missing');
      expect(find.byType(TextField), findsNothing);
      expect(
        missing == 'shortcut'
            ? find.byType(ShortcutRow)
            : find.byType(PermissionSection),
        findsOneWidget,
      );
    });
  }
}
