import 'dart:ui' show CheckedState, Tristate;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/app_page.dart';
import 'package:offhand/shell/page.dart';
import 'package:offhand/window.dart';

import 'app.dart';
import 'fake_core.dart';

void main() {
  testLayout('every page fits and names its switches', (tester, layout) async {
    final handle = tester.ensureSemantics();
    final prefs = {...layout.prefs, 'overlayWaveTheme': 'custom'};
    final core = filled(inChinese: layout.inChinese, prefs: prefs);
    await openApp(tester, core, size: layout.size);
    for (final page in AppPage.values) {
      await openPage(tester, page);
      await look(tester, '$layout-${page.name}', () {
        for (final node in find.semantics.byPredicate((_) => true).evaluate()) {
          if (node.isInvisible || node.isMergedIntoParent) continue;
          final flags = node.flagsCollection;
          if (flags.isToggled != Tristate.none ||
              flags.isChecked != CheckedState.none) {
            expect(node.label, isNotEmpty, reason: '${page.name} ${node.rect}');
          }
        }
      });
    }
    handle.dispose();
  });

  testApp('Reduce Motion shows the destination on the first frame', (
    tester,
  ) async {
    addTearDown(() => AppWindow.still.value = false);
    final desktop = await openApp(tester, FakeCore());
    await fromWindow(tester, 'still', true);
    await tester.pump();
    await tester.tap(placeButton(desktop, AppPage.words));
    await tester.pump();
    final page = find.byWidgetPredicate(
      (widget) => widget is PageFrame && widget.page == AppPage.words,
    );
    expect(tester.getTopLeft(page).dy, 0);
    tester.element(page).visitAncestorElements((element) {
      if (element.widget case FadeTransition(:final opacity)) {
        expect(opacity.value, 1);
      }
      return true;
    });
  });

  testApp('the button on Home starts and stops a dictation', (tester) async {
    final core = filled();
    await openApp(tester, core);
    Future<void> phase(String phase, {required bool busy}) => tell(
      tester,
      core,
      'session',
      {'phase': phase, 'turn': 1, 'busy': busy},
    );
    List<Object?> asked() => [
      for (final args in core.argsOf('command')) args['action'],
    ];
    expect(find.text('Ready'), findsOneWidget);
    await tap(tester, find.bySemanticsLabel('Start a dictation'));
    await phase('recording', busy: true);
    expect(find.text('Listening'), findsOneWidget);
    await tap(tester, find.bySemanticsLabel('Stop'));
    // Also ends one that a held key began.
    expect(asked(), ['toggle', 'stop']);
    await phase('processing', busy: true);
    expect(find.text('Writing'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Stop'), warnIfMissed: false);
    expect(asked(), hasLength(2));
    await phase('idle', busy: false);
    expect(find.text('Ready'), findsOneWidget);
  });

  testApp('Home leads to what is not set up', (tester) async {
    final core = FakeCore(prefs: {'workMode': 'cloud_api'});
    final desktop = await openApp(tester, core);
    expect(find.text('Not ready yet'), findsOneWidget);
    await tap(tester, find.bySemanticsLabel('Start a dictation'));
    expect(core.argsOf('command'), isEmpty);
    expect(desktop.page.value, AppPage.speech);
    // One that runs already can still be stopped.
    await openPage(tester, AppPage.home);
    await tell(tester, core, 'session', {'phase': 'recording', 'busy': true});
    await tap(tester, find.bySemanticsLabel('Stop'));
    expect(core.argsOf('command').single['action'], 'stop');
    expect(desktop.page.value, AppPage.home);
  });

  testApp('settings that do not load can be tried again', (tester) async {
    final core = FakeCore()..failures['preferences'] = 'The disk is full';
    await openApp(tester, core);
    expect(find.text('The disk is full'), findsOneWidget);
    await tap(tester, find.text('Try again'));
    expect(find.text('The disk is full'), findsNothing);
    expect(find.text('Home'), findsWidgets);
  });

  testApp('a refused setting keeps its old value and says why', (tester) async {
    final core = FakeCore();
    final desktop = await openApp(tester, core, page: AppPage.general);
    core.failures['configure'] = 'macOS did not change the login item';
    await tester.tap(await reach(tester, find.text('Open at login')));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('macOS did not change the login item'), findsOneWidget);
    expect(desktop.prefs.flag('launchAtLogin'), isFalse);
    await tester.pump(const Duration(seconds: 10));
  });

  testApp('missing permissions come first', (tester) async {
    final core = FakeCore(
      health: {'permission': false, 'microphone': 'not_determined'},
    );
    final desktop = await openApp(tester, core);
    expect(find.text('Offhand needs your permission'), findsOneWidget);
    core.health.addAll({'permission': true, 'microphone': 'authorized'});
    await tap(tester, find.text(desktop.l('permissions.allowMicrophone')));
    expect(core.argsOf('grant').single, {'kind': 'microphone'});
    expect(find.text('Offhand needs your permission'), findsNothing);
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
    Future<FakeCore> begin(WidgetTester tester) async {
      final core = FakeCore();
      await openApp(tester, core, page: AppPage.general);
      await tester.tap(await reach(tester, find.text('Right ⌘')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(core.argsOf('shortcut_edit').single, {'paused': true});
      return core;
    }

    testApp('keeps the side of each modifier', (tester) async {
      final core = await begin(tester);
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
      expect(core.patches.single, {
        'shortcutHandsFree': 'ControlLeft+AltRight+KeyD',
      });
      expect(core.argsOf('shortcut_edit').last, {'paused': false});
    });

    testApp('refuses what every app needs, and says why', (tester) async {
      final core = await begin(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyC);
      await tester.pump(const Duration(milliseconds: 500));
      expect(core.patches, isEmpty);
      expect(find.textContaining('second modifier'), findsOneWidget);
      // It keeps listening for a better one.
      await tester.sendKeyEvent(LogicalKeyboardKey.f6);
      await tester.pump();
      expect(core.patches.single, {'shortcutHandsFree': 'F6'});
    });

    for (final (what, end) in <(String, Future<void> Function(WidgetTester))>[
      (
        'Escape',
        (tester) async {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        },
      ),
      ('another page', (tester) => openPage(tester, AppPage.home)),
      (
        'another app',
        (tester) async => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        ),
      ),
    ]) {
      testApp('$what ends it and changes nothing', (tester) async {
        final core = await begin(tester);
        await end(tester);
        await settle(tester);
        expect(core.argsOf('shortcut_edit').last, {'paused': false});
        await pressKey(tester, LogicalKeyboardKey.f5);
        expect(core.patches, isEmpty);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      });
    }
  });

  testApp('a dictation that was not saved is told on Home', (tester) async {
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
}
