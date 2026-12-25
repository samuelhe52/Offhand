import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/app_page.dart';
import 'package:offhand/core.dart';
import 'package:offhand/shell/panel.dart';
import 'package:offhand/shortcut_row.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app.dart';
import 'fake_core.dart';

const _beside = Offset(400, 400);

final _question = find.text('Discard your changes?');

void main() {
  group('panels', () {
    testApp('close by Escape, a button or a click beside', (tester) async {
      final desktop = await openApp(tester, filled());
      for (final close in <Future<void> Function()>[
        () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
        () => tester.tapAt(_beside),
        () => closePanel(tester),
      ]) {
        await openPage(tester, AppPage.rules);
        expect(find.byType(Panel), findsOneWidget);
        await close();
        await settle(tester);
        expect(find.byType(Panel), findsNothing);
        expect(desktop.page.value, AppPage.ai);
      }
    });

    testApp('the sidebar stays in use beside a panel', (tester) async {
      final desktop = await openApp(tester, filled(), page: AppPage.translate);
      for (final close in <Future<void> Function()>[
        () => tap(tester, placeButton(desktop, AppPage.ai)),
        () => pressEscape(tester),
      ]) {
        await openPage(tester, AppPage.translate);
        await tap(tester, placeButton(desktop, AppPage.words));
        expect(desktop.page.value, AppPage.words);
        expect(find.byType(Panel), findsNothing);
        // The place it belongs to is as it was left.
        await tap(tester, placeButton(desktop, AppPage.ai));
        expect(desktop.page.value, AppPage.translate);
        expect(find.byType(Panel), findsOneWidget);
        await close();
        expect(desktop.page.value, AppPage.ai);
        expect(find.byType(Panel), findsNothing);
      }
    });

    testApp('the menu never drops what was typed', (tester) async {
      final desktop = await openApp(tester, filled(), page: AppPage.ai);
      await tap(tester, await reach(tester, find.byTooltip('New style')));
      await type(tester, inPanel(find.byType(TextField)).last, 'A long prompt');
      await fromWindow(tester, 'page', 'help');
      await settle(tester);
      expect(desktop.page.value, AppPage.help);
      await tap(tester, placeButton(desktop, AppPage.ai));
      expect(find.text('A long prompt'), findsOneWidget);
      expect(_question, findsNothing);
    });

    testApp('selection editing needs cursor context', (tester) async {
      const prompt = {'contextSelectionEditPrompt': 'Preserve spelling'};
      final core = filled(
        prefs: {
          'aiEnabled': false,
          'contextAwareWritingEnabled': false,
          ...prompt,
        },
      );
      final desktop = await openApp(tester, core, page: AppPage.ai);
      final toggle = find.text(desktop.l('settings.contextAware.title'));
      final edit = wayTo(desktop, AppPage.selection);
      await reach(tester, toggle);
      expect(edit, findsNothing);
      await tap(tester, toggle);
      expect(desktop.prefs.flag('contextAwareWritingEnabled'), isTrue);
      expect(find.text('Waits for AI cleanup, which is off'), findsWidgets);
      await tap(tester, edit);
      expect(inPanel(find.text('Preserve spelling')), findsOneWidget);
      await closePanel(tester);
      await tap(tester, toggle);
      expect(edit, findsNothing);
      expect(
        desktop.prefs.json,
        containsPair(prompt.keys.single, 'Preserve spelling'),
      );
    });
  });

  testApp('a failed download is told wherever the person is', (tester) async {
    final core = filled(prefs: {'workMode': 'local'});
    var done = Completer<Object?>();
    core.replies['model'] = (_) => done.future;
    final desktop = await openApp(tester, core, page: AppPage.speech);
    final reason = find.textContaining('connection was lost');
    final cloud = find.text(desktop.l('mode.cloudApi'));
    final model = desktop.models.firstWhere((row) => row['installed'] != true);
    Future<void> download() async {
      done = Completer();
      unawaited(desktop.model('download', model['id']! as String));
      await settle(tester);
    }

    Future<void> fail() async {
      done.completeError(const CoreError('The connection was lost.'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(reason, findsOneWidget);
    }

    // In its row, also when the list was built anew since.
    await download();
    await tap(tester, cloud);
    await tap(tester, find.text(desktop.l('mode.localMac')).last);
    await fail();
    // Trying again takes it away. Out of sight, a message tells it.
    await download();
    expect(reason, findsNothing);
    await tap(tester, cloud);
    await fail();
    await tester.pump(const Duration(seconds: 10));
  });

  testApp('an export goes on without its page', (tester) async {
    final core = filled();
    final done = Completer<Object?>();
    core.replies['backup_export'] = (_) => done.future;
    final desktop = await openApp(tester, core, page: AppPage.data);
    answer(tester, 'offhand/files', (_) => '/tmp/offhand-backup.zip');
    final export = find.text(desktop.l('backup.export'));
    await tap(tester, export.last);
    await openPage(tester, AppPage.general);
    await openPage(tester, AppPage.data);
    await tell(tester, core, 'backup-export-progress', {
      'phase': 'packingAudio',
      'percent': 42,
      'processedFiles': 3,
      'totalFiles': 7,
      'processedBytes': 1048576,
      'totalBytes': 4194304,
    });
    expect(find.text('42%'), findsOneWidget);
    await tester.tap(export.last, warnIfMissed: false);
    await settle(tester);
    expect(core.argsOf('backup_export'), hasLength(1));
    await openPage(tester, AppPage.general);
    done.completeError(const CoreError('The disk is full.'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('disk is full'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  testApp('a prompt left open follows an import', (tester) async {
    final core = filled(prefs: {'translate.prompt': 'My old prompt'});
    final desktop = await openApp(tester, core, page: AppPage.translate);
    await tap(tester, placeButton(desktop, AppPage.general));
    void import(String prompt) {
      core.prefs['translate.prompt'] = prompt;
      core.send('preferences-changed', null);
    }

    import('An imported prompt');
    await settle(tester);
    await tap(tester, placeButton(desktop, AppPage.ai));
    expect(find.text('An imported prompt'), findsOneWidget);
    await closePanel(tester);
    expect(core.patches, isEmpty);

    // What was typed wins, because the person sees it.
    await openPage(tester, AppPage.translate);
    await tester.enterText(find.text('An imported prompt'), 'Typed');
    import('Another prompt');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Typed'), findsOneWidget);
    await settle(tester);
    expect(desktop.prefs.text('translate.prompt'), 'Typed');
  });

  testApp('a shortcut is taken from everything that has it', (tester) async {
    final core = filled(
      prefs: {
        'shortcutHandsFree': 'Fn+F5',
        'shortcutPTT': '',
        'shortcutToggleAi': 'Fn+F6',
        'interfaceScale': 1.4,
      },
    );
    final desktop = await openApp(
      tester,
      core,
      page: AppPage.general,
      size: const Size(800, 600),
    );
    final row = find.widgetWithText(
      ShortcutRow,
      desktop.l('settings.shortcuts.ptt'),
    );
    await reach(tester, row);
    await tap(
      tester,
      find.descendant(
        of: row,
        matching: find.text(desktop.l('shortcut.notSet')),
      ),
    );
    await fromWindow(tester, 'fn', true);
    await fromWindow(tester, 'fn', false);
    await settle(tester);
    expect(
      find.textContaining(
        'is already used by ${desktop.l('settings.shortcuts.handsFree')} and '
        '${desktop.l('settings.shortcuts.toggleAi')}.',
      ),
      findsOneWidget,
    );
    await tap(tester, find.text('Use it here'));
    expect(core.patches.single, {
      'shortcutPTT': 'Fn',
      'shortcutHandsFree': '',
      'shortcutToggleAi': '',
    });
  });

  testApp('a form in the guide for new profiles asks before it closes', (
    tester,
  ) async {
    final core = FakeCore(prefs: {'onboardingComplete': false});
    final desktop = await openApp(tester, core);
    while (find.text('Next').evaluate().isNotEmpty) {
      await tap(tester, find.text('Next'));
    }
    await tap(tester, find.text(desktop.l('mode.cloudApi')));
    await tap(tester, find.text(desktop.l('asr.add')).last);
    await type(tester, inPanel(find.byType(TextField)).last, 'typed');
    await closePanel(tester);
    expect(_question, findsOneWidget);
    await tap(tester, find.text('Discard'));
    expect(find.byType(Panel), findsNothing);
  });
}
