import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/app_page.dart';
import 'package:offhand/customize/prompts.dart';
import 'package:offhand/look.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app.dart';
import 'fake_core.dart';

void main() {
  // Text that does not fit fails a test by itself.
  for (final chinese in [false, true]) {
    for (final (theme, size, scale) in [
      ('light', const Size(1120, 768), 0.9),
      ('dark', const Size(800, 600), 0.9),
      ('light', const Size(800, 600), 1.4),
      ('dark', const Size(1120, 768), 0.8),
    ]) {
      final name =
          '${chinese ? 'zh' : 'en'}-$theme-${size.width.toInt()}-$scale';
      testApp('every page fits: $name', (tester) async {
        await openApp(
          tester,
          filled(
            inChinese: chinese,
            prefs: {
              'theme': theme,
              'overlayWaveTheme': 'custom',
              'interfaceScale': scale,
            },
          ),
          size: size,
        );
        for (final page in AppPage.values) {
          await openPage(tester, page);
          await shoot(tester, '$name-${page.name}');
          final position = tester.state<ScrollableState>(list).position;
          for (
            var part = 1;
            position.pixels < position.maxScrollExtent;
            part++
          ) {
            position.jumpTo(
              math.min(position.pixels + 500, position.maxScrollExtent),
            );
            await settle(tester);
            await shoot(tester, '$name-${page.name}-$part');
          }
        }
      });
    }
  }

  testApp('a click anywhere on a row changes the setting', (tester) async {
    final core = FakeCore();
    await openApp(tester, core);
    await openPage(tester, AppPage.general);
    await tap(
      tester,
      await reach(tester, find.text('Start in the background')),
    );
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

  testApp('the button on Home starts and stops a dictation', (tester) async {
    final core = filled();
    await openApp(tester, core);
    void phase(String phase, {required bool busy}) =>
        core.send('session', {'phase': phase, 'turn': 1, 'busy': busy});
    List<Object?> asked() => [
      for (final args in core.argsOf('command')) args['action'],
    ];
    expect(find.text('Ready'), findsOneWidget);
    await tap(tester, find.bySemanticsLabel('Start a dictation'));
    expect(asked(), ['toggle']);
    phase('recording', busy: true);
    await settle(tester);
    expect(find.text('Listening'), findsOneWidget);
    await shoot(tester, 'home-listening');
    await tap(tester, find.bySemanticsLabel('Stop'));
    // Also ends one that a held key began.
    expect(asked(), ['toggle', 'stop']);
    phase('processing', busy: true);
    await settle(tester);
    expect(find.text('Writing'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Stop'), warnIfMissed: false);
    expect(asked(), hasLength(2));
    phase('idle', busy: false);
    await settle(tester);
    expect(find.text('Ready'), findsOneWidget);
  });

  testApp('Home leads to what is not set up', (tester) async {
    final core = FakeCore(prefs: {'workMode': 'cloud_api'});
    final desktop = await openApp(tester, core);
    expect(find.text('Not ready yet'), findsOneWidget);
    await tap(tester, find.bySemanticsLabel('Start a dictation'));
    expect(core.argsOf('command'), isEmpty);
    expect(desktop.page.value, AppPage.speech);
  });

  testApp('a dictation can be stopped whatever is set up meanwhile', (
    tester,
  ) async {
    final core = FakeCore(prefs: {'workMode': 'cloud_api'});
    final desktop = await openApp(tester, core);
    core.send('session', {'phase': 'recording', 'turn': 1, 'busy': true});
    await settle(tester);
    await tap(tester, find.bySemanticsLabel('Stop'));
    expect(core.argsOf('command').single['action'], 'stop');
    expect(desktop.page.value, AppPage.home);
  });

  testApp('services of one provider have different names on Home', (
    tester,
  ) async {
    Map<String, Object?> service(String id, String model) => {
      'id': id,
      'name': '',
      'provider': 'qwen',
      'model': model,
      'apiUrl': '',
      'apiKey': '',
      'apiKeyRef': 'saved',
    };
    await openApp(
      tester,
      filled(
        prefs: {
          'workMode': 'cloud_api',
          'cloudAsr.activeProfileId': 'a',
          'cloudAsr.profiles': [
            service('a', 'qwen3-asr-flash'),
            service('b', 'qwen3.8-omni-flash'),
          ],
        },
      ),
    );
    await tap(tester, find.textContaining('qwen3-asr-flash'));
    expect(find.textContaining('qwen3.8-omni-flash'), findsOneWidget);
  });

  testApp('a style chosen on Home also turns cleanup on', (tester) async {
    final desktop = await openApp(tester, filled(prefs: {'aiEnabled': false}));
    await tap(tester, find.text('Off'));
    await tap(tester, find.text(desktop.styles[1].name));
    expect(desktop.prefs.flag('aiEnabled'), isTrue);
    expect(desktop.prefs.text('activePresetId'), desktop.styles[1].id);
  });

  testApp('Home names the app that answers the same shortcut', (tester) async {
    await openApp(tester, FakeCore(health: {'previousApp': 'SayIt Local'}));
    expect(find.textContaining('Quit SayIt Local.'), findsOneWidget);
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
    await openPage(tester, AppPage.general);
    core.failures['configure'] = 'macOS did not change the login item';
    await tester.tap(await reach(tester, find.text('Open at login')));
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
    final desktop = await openApp(tester, core);
    expect(find.text('Offhand needs your permission'), findsOneWidget);
    await shoot(tester, 'blocked');
    core.health.addAll({'permission': true, 'microphone': 'authorized'});
    await tap(tester, find.text(desktop.l('permissions.allowMicrophone')));
    expect(core.argsOf('grant').single, {'kind': 'microphone'});
    expect(find.text('Offhand needs your permission'), findsNothing);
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
      await openPage(tester, AppPage.general);
      await tester.tap(await reach(tester, find.text(shown)));
      await tester.pump(const Duration(milliseconds: 100));
      expect(core.argsOf('shortcut_edit').single, {'paused': true});
      return core;
    }

    testApp('keeps the side of each modifier', (tester) async {
      final core = await begin(tester, 'Right ⌘');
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
      final core = await begin(tester, 'Right ⌘');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(core.argsOf('configure'), isEmpty);
      expect(core.argsOf('shortcut_edit').last, {'paused': false});
    });

    testApp('refuses what every app needs, and says why', (tester) async {
      final core = await begin(tester, 'Right ⌘');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyC);
      await tester.pump(const Duration(milliseconds: 500));
      expect(core.argsOf('configure'), isEmpty);
      expect(find.textContaining('second modifier'), findsOneWidget);
      // It keeps listening for a better one.
      await tester.sendKeyEvent(LogicalKeyboardKey.f6);
      await tester.pump();
      expect(core.argsOf('configure').single, {
        'patch': {'shortcutHandsFree': 'F6'},
      });
    });

    testApp('one that something else has is taken over only when asked to', (
      tester,
    ) async {
      final core = await begin(tester, 'Right ⌘');
      core.prefs['shortcutToggleAi'] = 'F7';
      core.send('preferences-changed', null);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.sendKeyEvent(LogicalKeyboardKey.f7);
      await settle(tester);
      expect(
        find.textContaining('is already used by Switch AI cleanup.'),
        findsOneWidget,
      );
      expect(core.argsOf('configure'), isEmpty);
      expect(core.argsOf('shortcut_edit').last, {'paused': false});
      await shoot(tester, 'taken');
      await tap(tester, find.text('Use it here'));
      expect(core.argsOf('configure').single, {
        'patch': {'shortcutHandsFree': 'F7', 'shortcutToggleAi': ''},
      });
    });

    testApp('a click on the one that listens ends it', (tester) async {
      final core = await begin(tester, 'Right ⌘');
      await tap(tester, find.text('Press keys'));
      expect(find.text('Press keys'), findsNothing);
      expect(core.argsOf('shortcut_edit'), [
        {'paused': true},
        {'paused': false},
      ]);
    });

    testApp('it says so while a dictation is going on', (tester) async {
      final core = FakeCore();
      await openApp(tester, core);
      await openPage(tester, AppPage.general);
      core.send('session', {'phase': 'recording', 'busy': true, 'turn': 1});
      await tester.pump();
      await tap(tester, await reach(tester, find.text('Right ⌘')));
      expect(find.text('Finish the dictation first.'), findsOneWidget);
      expect(core.argsOf('shortcut_edit'), isEmpty);
    });

    testApp('a click on another shortcut records that one instead', (
      tester,
    ) async {
      final core = await begin(tester, 'Right ⌘');
      await tester.tap(find.text('Fn 🌐'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.sendKeyEvent(LogicalKeyboardKey.altRight);
      await tester.pump();
      expect(core.argsOf('configure').single, {
        'patch': {'shortcutPTT': 'AltRight'},
      });
    });

    testApp('leaving the page gives the shortcuts back', (tester) async {
      final core = await begin(tester, 'Right ⌘');
      await openPage(tester, AppPage.home);
      expect(core.argsOf('shortcut_edit').last, {'paused': false});
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pump();
      expect(core.argsOf('configure'), isEmpty);
    });

    testApp('a menu that changes the page ends it too', (tester) async {
      final core = await begin(tester, 'Right ⌘');
      await fromWindow(tester, 'page', 'help');
      await tester.pump(const Duration(seconds: 1));
      expect(core.argsOf('shortcut_edit').last, {'paused': false});
    });

    testApp('Fn that is only there to reach F5 is left out', (tester) async {
      final core = await begin(tester, 'Right ⌘');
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
      final core = await begin(tester, 'Right ⌘');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await fromWindow(tester, 'focus', false);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(core.argsOf('configure'), isEmpty);
      expect(core.argsOf('shortcut_edit').last, {'paused': false});
    });

    testApp('leaving the window gives the shortcuts back', (tester) async {
      final core = await begin(tester, 'Right ⌘');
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
    await tap(tester, find.byTooltip('Close'));
    expect(find.text('Could not save this recording'), findsNothing);
  });

  testApp('leaving the old warm theme keeps its color', (tester) async {
    // The core sends this color with the old theme.
    final core = FakeCore(prefs: {'theme': 'claude', 'accentColor': Look.warm});
    await openApp(tester, core);
    await openPage(tester, AppPage.appearance);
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
    await openPage(tester, AppPage.appearance);
    await tester.tap(await reach(tester, find.byTooltip('Choose a color')));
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
    await openPage(tester, AppPage.home);
    expect(asked, ['#112233', null]);
  });

  testApp('one side of a gradient changes without the other', (tester) async {
    final core = FakeCore(prefs: {'overlayWaveTheme': 'custom'});
    await openApp(tester, core);
    await openPage(tester, AppPage.appearance);
    final field = find.widgetWithText(TextField, '#f472b6');
    await reach(tester, field);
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
