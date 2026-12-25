import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/app_page.dart';
import 'package:offhand/core.dart';
import 'package:offhand/shell/panel.dart';
import 'package:offhand/shortcut_row.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app.dart';
import 'fake_core.dart';

final _question = find.text('Discard your changes?');

void main() {
  testApp('the menu never drops what was typed', (tester) async {
    final desktop = await openApp(tester, FakeCore(), page: AppPage.ai);
    await tap(tester, await reach(tester, find.byTooltip('New style')));
    await type(tester, inPanel(find.byType(TextField)).last, 'A long prompt');
    await fromWindow(tester, 'page', 'help');
    await settle(tester);
    expect(desktop.page.value, AppPage.help);
    await tap(tester, placeButton(desktop, AppPage.ai));
    expect(find.text('A long prompt'), findsOneWidget);
    expect(_question, findsNothing);
  });

  test('a failed download is reported outside the speech page', () async {
    final core = FakeCore(prefs: {'workMode': 'local'});
    final desktop = await loadDesktop(core);
    final id = desktop.models.first['id']! as String;
    const failure = 'Connection lost';
    core.failures['model'] = failure;
    final errors = <String>[];
    final subscription = desktop.notices.listen(
      (event) => errors.add(event.text),
    );
    addTearDown(subscription.cancel);
    await desktop.model('download', id);
    expect(errors, [failure]);
    expect(desktop.failedDownload, (id: id, problem: failure));
    await desktop.model('download', id);
    expect(desktop.failedDownload, isNull);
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
    final core = FakeCore(prefs: {'translate.prompt': 'My old prompt'});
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
    final core = FakeCore(
      prefs: {
        'shortcutHandsFree': 'Fn+F5',
        'shortcutPTT': '',
        'shortcutToggleAi': 'Fn+F6',
        ...largeText,
      },
    );
    final desktop = await openApp(
      tester,
      core,
      page: AppPage.general,
      size: smallWindow,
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
    final core = FakeCore(prefs: {'onboardingComplete': false, ...largeText});
    final desktop = await openApp(tester, core, size: smallWindow);
    for (var step = 0; step < 3; step++) {
      await tap(tester, find.text('Next'));
    }
    expect(find.text('Start using Offhand'), findsOneWidget);
    await shoot(tester, 'welcome-en-dark-3');
    await tap(tester, find.text(desktop.l('mode.cloudApi')));
    await tap(tester, find.text(desktop.l('asr.add')).last);
    await type(tester, inPanel(find.byType(TextField)).last, 'typed');
    await closePanel(tester);
    expect(_question, findsOneWidget);
    await tap(tester, find.text('Discard'));
    expect(find.byType(Panel), findsNothing);
  });
}
