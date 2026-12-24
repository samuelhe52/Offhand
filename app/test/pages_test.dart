import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/look.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app.dart';
import 'fake_core.dart';

void main() {
  // Text that does not fit fails a test by itself.
  for (final (chinese, titles) in [
    (false, ['Home', 'Settings', 'Appearance', 'About']),
    (true, ['首页', '设置', '外观', '关于']),
  ]) {
    for (final (theme, size) in [
      ('light', const Size(1120, 768)),
      ('dark', const Size(800, 600)),
    ]) {
      final name = '${chinese ? 'zh' : 'en'}-$theme-${size.width.toInt()}';
      testApp('every page fits: $name', (tester) async {
        await openApp(
          tester,
          FakeCore(
            inChinese: chinese,
            prefs: {'theme': theme, 'overlayWaveTheme': 'custom'},
          ),
          size: size,
        );
        for (final (index, title) in titles.indexed) {
          await openPage(tester, title);
          await shoot(tester, '$name-$index');
          final list = find.byType(Scrollable).hitTestable().last;
          for (var part = 1; part < 5; part++) {
            await tester.drag(list, const Offset(0, -500));
            await tester.pump(const Duration(seconds: 1));
            await shoot(tester, '$name-$index-$part');
          }
        }
      });
    }
  }

  testApp('a click anywhere on a row changes the setting', (tester) async {
    final core = FakeCore();
    await openApp(tester, core);
    await openPage(tester, 'Settings');
    await tester.tap(find.text('Start in the background'));
    await tester.pump(const Duration(seconds: 1));
    expect(core.argsOf('configure').single, {
      'patch': {'startHidden': true},
    });
  });

  testApp('Home leaves out what the person cleared', (tester) async {
    final core = FakeCore();
    core.replies['query_history'] = (_) => [
      {'id': 'a', 'timestamp': 0, 'asrText': 'Cleared', 'isEmpty': true},
      {'id': 'b', 'timestamp': 0, 'asrText': 'Kept', 'llmText': ''},
    ];
    await openApp(tester, core);
    expect(find.text('Kept'), findsOneWidget);
    expect(find.text('Cleared'), findsNothing);
  });

  testApp('Home names the app that answers the same shortcut', (tester) async {
    await openApp(tester, FakeCore(health: {'previousApp': 'SayIt Local'}));
    expect(find.textContaining('SayIt Local is still open'), findsOneWidget);
  });

  testApp('settings that do not load leave a reason and another try', (
    tester,
  ) async {
    final core = FakeCore()..failures['preferences'] = 'The disk is full';
    await openApp(tester, core);
    expect(find.text('The disk is full'), findsOneWidget);
    await tap(tester, find.text('Try again'));
    expect(find.text('The disk is full'), findsNothing);
    expect(find.text('Home'), findsWidgets);
  });

  testApp('a page that breaks is noted once, without what it said', (
    tester,
  ) async {
    final core = FakeCore();
    final desktop = await openApp(tester, core);
    desktop.broke();
    desktop.broke();
    expect(core.argsOf('interface_error').single, isEmpty);
  });

  testApp('a refused setting keeps its old value and says why', (tester) async {
    final core = FakeCore();
    final desktop = await openApp(tester, core);
    await openPage(tester, 'Settings');
    core.failures['configure'] = 'macOS did not change the login item';
    await tester.tap(find.text('Open at login'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('macOS did not change the login item'), findsOneWidget);
    expect(desktop.prefs.flag('launchAtLogin'), isFalse);
    await tester.pump(const Duration(seconds: 10));
  });

  testApp('missing permissions come first, with a button for each', (
    tester,
  ) async {
    final core = FakeCore(
      health: {'permission': false, 'microphone': 'not_determined'},
    );
    await openApp(tester, core);
    expect(find.text('Offhand needs your permission first'), findsOneWidget);
    await shoot(tester, 'blocked');
    core.health.addAll({'permission': true, 'microphone': 'authorized'});
    await tester.tap(find.text('Allow microphone'));
    await tester.pump(const Duration(seconds: 1));
    expect(core.argsOf('grant').single, {'kind': 'microphone'});
    expect(find.text('Offhand needs your permission first'), findsNothing);
  });

  testApp('coming back shows what changed in System Settings', (tester) async {
    final core = FakeCore();
    final desktop = await openApp(tester, core);
    core.prefs['launchAtLogin'] = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 1));
    expect(desktop.prefs.flag('launchAtLogin'), isTrue);
  });

  testApp('the core changes the language of every page', (tester) async {
    final core = FakeCore();
    await openApp(tester, core);
    core
      ..inChinese = true
      ..prefs['ui.language'] = 'zh-CN'
      ..send('preferences-changed', null);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('首页'), findsWidgets);
  });

  group('recording a shortcut', () {
    Future<FakeCore> begin(WidgetTester tester, String shown) async {
      final core = FakeCore();
      await openApp(tester, core);
      await openPage(tester, 'Settings');
      await tester.scrollUntilVisible(
        find.text(shown),
        200,
        scrollable: find.byType(Scrollable).hitTestable().last,
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text(shown));
      await tester.pump(const Duration(milliseconds: 100));
      expect(core.argsOf('shortcut_edit').single, {'paused': true});
      return core;
    }

    testApp('keeps the side of each modifier', (tester) async {
      final core = await begin(tester, 'Right ⌘ Command');
      for (final key in [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.altRight,
        LogicalKeyboardKey.keyD,
      ]) {
        await tester.sendKeyDownEvent(key);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyD);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(core.argsOf('configure').single, {
        'patch': {'shortcutHandsFree': 'ControlLeft+AltRight+KeyD'},
      });
      expect(core.argsOf('shortcut_edit').last, {'paused': false});
    });

    testApp('Escape leaves the old one', (tester) async {
      final core = await begin(tester, 'Right ⌘ Command');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(core.argsOf('configure'), isEmpty);
      expect(core.argsOf('shortcut_edit').last, {'paused': false});
    });

    testApp('refuses what every app needs, and says why', (tester) async {
      final core = await begin(tester, 'Right ⌘ Command');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyC);
      await tester.pump(const Duration(milliseconds: 500));
      expect(core.argsOf('configure'), isEmpty);
      expect(find.textContaining('Add a second modifier'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });

    testApp('a click on another shortcut records that one instead', (
      tester,
    ) async {
      final core = await begin(tester, 'Right ⌘ Command');
      await tester.tap(find.text('Fn 🌐'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.sendKeyEvent(LogicalKeyboardKey.altRight);
      await tester.pump();
      expect(core.argsOf('configure').single, {
        'patch': {'shortcutPTT': 'AltRight'},
      });
    });

    testApp('leaving the page gives the shortcuts back', (tester) async {
      final core = await begin(tester, 'Right ⌘ Command');
      await openPage(tester, 'Home');
      expect(core.argsOf('shortcut_edit').last, {'paused': false});
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pump();
      expect(core.argsOf('configure'), isEmpty);
    });

    testApp('a menu that changes the page ends it too', (tester) async {
      final core = await begin(tester, 'Right ⌘ Command');
      await fromWindow(tester, 'page', 'about');
      await tester.pump(const Duration(seconds: 1));
      expect(core.argsOf('shortcut_edit').last, {'paused': false});
    });

    testApp('Fn that is only there to reach F5 is left out', (tester) async {
      final core = await begin(tester, 'Right ⌘ Command');
      Future<void> fn(bool down) => fromWindow(tester, 'fn', down);
      await fn(true);
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await fn(false);
      await tester.pump();
      expect(core.argsOf('configure').single, {
        'patch': {'shortcutHandsFree': 'F5'},
      });
    });

    testApp('a launcher that takes the keyboard changes nothing', (
      tester,
    ) async {
      final core = await begin(tester, 'Right ⌘ Command');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await fromWindow(tester, 'focus', false);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(core.argsOf('configure'), isEmpty);
      expect(core.argsOf('shortcut_edit').last, {'paused': false});
    });

    testApp('leaving the window gives the shortcuts back', (tester) async {
      final core = await begin(tester, 'Right ⌘ Command');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(core.argsOf('shortcut_edit').last, {'paused': false});
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
  });

  testApp('a dictation that was not saved stays on Home until it is read', (
    tester,
  ) async {
    final core = FakeCore();
    await openApp(tester, core);
    core.send('storage-error', 'Could not save this recording');
    // The banner about it is gone by then.
    await tester.pump(const Duration(minutes: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Could not save this recording'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    expect(find.text('Could not save this recording'), findsNothing);
  });

  testApp('leaving the old warm theme keeps its color', (tester) async {
    // The core sends this color with the old theme.
    final core = FakeCore(prefs: {'theme': 'claude', 'accentColor': Look.warm});
    await openApp(tester, core);
    await openPage(tester, 'Appearance');
    await tester.tap(find.text('Dark'));
    await tester.pump();
    expect(core.argsOf('configure').single, {
      'patch': {'theme': 'dark', 'accentColor': Look.warm},
    });
  });

  testApp('the color panel changes the color while it is open', (tester) async {
    final core = FakeCore(
      prefs: {
        'overlayWaveTheme': 'custom',
        'overlayWaveCustom': {
          'mode': 'solid',
          'from': '#112233',
          'to': '#445566',
        },
      },
    );
    await openApp(tester, core);
    final asked = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('offhand/window'),
      (call) async {
        if (call.method == 'color') asked.add(call.arguments);
        return null;
      },
    );
    await openPage(tester, 'Appearance');
    await tester.scrollUntilVisible(
      find.byTooltip('Choose a color'),
      200,
      scrollable: find.byType(Scrollable).hitTestable().last,
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('Choose a color'));
    expect(asked, ['#112233']);
    // The field beside it must not save its old text again on losing focus.
    await tester.tap(find.widgetWithText(TextField, '#112233'));
    await tester.pump(const Duration(seconds: 1));
    Future<void> choose(String color) => fromWindow(tester, 'color', color);
    await choose('#aa0000');
    await choose('#bb0000');
    await choose('#cc0000');
    await tester.pump(const Duration(seconds: 1));
    final last = core.argsOf('configure').last['patch']! as Map;
    expect((last['overlayWaveCustom'] as Map)['from'], '#cc0000');
    expect(find.widgetWithText(TextField, '#cc0000'), findsOneWidget);
    final saves = core.argsOf('configure').length;
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump(const Duration(seconds: 1));
    expect(core.argsOf('configure'), hasLength(saves));
    await openPage(tester, 'Home');
    expect(asked, ['#112233', null]);
  });

  testApp('one side of a gradient changes without the other', (tester) async {
    final core = FakeCore(prefs: {'overlayWaveTheme': 'custom'});
    await openApp(tester, core);
    await openPage(tester, 'Appearance');
    final field = find.widgetWithText(TextField, '#f472b6');
    await tester.scrollUntilVisible(
      field,
      200,
      scrollable: find.byType(Scrollable).hitTestable().last,
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(field, '22D3EE');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(seconds: 1));
    expect(core.argsOf('configure').single, {
      'patch': {
        'overlayWaveCustom': {
          'mode': 'gradient',
          'from': '#a78bfa',
          'to': '#22d3ee',
        },
      },
    });
  });
}
