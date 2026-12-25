import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/app_page.dart';
import 'package:offhand/backup/dav_browse.dart';
import 'package:offhand/backup/dav_settings.dart';
import 'package:offhand/backup/review.dart';
import 'package:offhand/backup/rows.dart';
import 'package:offhand/core.dart';
import 'package:offhand/desktop.dart';
import 'package:offhand/editor.dart';
import 'package:offhand/rows.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app.dart';
import 'fake_core.dart';

const _url = 'https://dav.example.org/remote.php/dav/files/alice/Documents';
const _name =
    'offhand-20261224T093000123Z-0123456789ab4cde8f0123456789abcd.zip';

/// A server the person has allowed Offhand to back up to.
const Json _dav = {
  'webdav.url': _url,
  'webdav.username': 'alice@example.org',
  'webdav.hasPassword': true,
  'webdav.confirmedFolder': '$_url/Offhand/',
  'webdav.confirmedUser': 'alice@example.org',
  'webdav.enabled': true,
  'webdav.includeHistory': true,
  'webdav.includeAudio': true,
  'webdav.intervalHours': 72,
  'webdav.keepCount': 10,
  'webdav.lastResult': {
    'ok': false,
    'at': 1798104600000,
    'bytes': 0,
    'error': 'unauthorized',
  },
};

const Json _own = {
  'textReplacements': [
    {'from': 'offhand', 'to': 'Offhand', 'enabled': true},
  ],
  'customHotwordThemes': [
    {
      'id': 'g1',
      'name': 'Colleagues and the many products they talk about all day long',
      'words': ['Kubernetes', 'Offhand'],
    },
    {
      'id': 'g2',
      'name': '医学术语',
      'words': ['心电图'],
    },
  ],
  'promptPresets': [
    {'id': 'clean', 'name': 'Clean', 'systemPrompt': '…', 'builtin': true},
    {'id': 'p1', 'name': 'Letters', 'systemPrompt': '…'},
  ],
};

Json _backup([Json changes = const {}]) => {
  'token': 'ticket',
  'kind': 'settings',
  'file': 'offhand-config-2026-12-24-09-30-00.json',
  'remote': false,
  'exportedAt': '2026-12-24T09:30:00.123456789+00:00',
  'sections': [
    {'kind': 'appSettings', 'total': 41, 'cleared': 0},
    {'kind': 'hotwordGroups', 'total': 3},
    {'kind': 'textReplacements', 'total': 0},
  ],
  'mic': null,
  'linked': 0,
  'unlinked': 0,
  'hotwords': 12,
  'providers': false,
  'shortcuts': <Object?>[],
  'shorterRetention': null,
  ...changes,
};

/// A backup that every warning applies to.
Json _everything() => _backup({
  'kind': 'archive',
  'file': 'offhand-backup-before-moving-to-the-new-computer-2026-12-24.zip',
  'sections': [
    {'kind': 'appSettings', 'total': 41, 'cleared': 2},
    {'kind': 'textReplacements', 'total': 8},
    {'kind': 'history', 'total': 12483},
  ],
  'mic': 'usb',
  'linked': 9211,
  'unlinked': 14,
  'hotwords': 1204,
  'providers': true,
  'shortcuts': [
    {
      'action': 'toggle',
      'attempted': 'ControlLeft+AltLeft+KeyT',
      'kept': 'MetaRight',
      'preset': null,
    },
    {
      'action': 'preset:p1',
      'attempted': 'F13',
      'kept': '',
      'preset': 'Letters',
    },
  ],
  'shorterRetention': 30,
});

/// Scrolls through the list on top, so that all of it is laid out.
Future<void> _scroll(WidgetTester tester, String name) async {
  await shoot(tester, name);
  final position = tester.state<ScrollableState>(list).position;
  for (var part = 1; position.extentAfter > 0; part++) {
    position.jumpTo(math.min(position.pixels + 400, position.maxScrollExtent));
    await settle(tester);
    await shoot(tester, '$name-$part');
  }
  position.jumpTo(0);
  await settle(tester);
}

Future<void> _press(WidgetTester tester, String text) async {
  final found = find.text(text);
  if (found.evaluate().isEmpty) {
    await tester.scrollUntilVisible(found, 100, scrollable: list);
  }
  await tester.ensureVisible(found.last);
  await settle(tester);
  await tester.tap(found.last, warnIfMissed: false);
  await settle(tester);
}

Future<void> _settings(WidgetTester tester, Desktop desktop) =>
    tap(tester, find.byTooltip(desktop.l('webdav.settingsTitle')));

/// Chooses a file to import.
Future<void> _read(WidgetTester tester, Desktop desktop) async {
  answer(tester, 'offhand/files', (_) => ['/tmp/backup.zip']);
  await tester.tap(find.text(desktop.l('backup.import')).first);
  await settle(tester);
}

void main() {
  for (final chinese in [false, true]) {
    for (final (theme, size, scale) in [
      ('light', const Size(1120, 768), 1.0),
      // The least room there can be.
      ('dark', const Size(800, 600), 1.4),
    ]) {
      final name = '${chinese ? 'zh' : 'en'}-$theme';
      testApp('everything fits: $name', (tester) async {
        final core = FakeCore(
          inChinese: chinese,
          prefs: {..._dav, ..._own, 'theme': theme, 'interfaceScale': scale},
        );
        final desktop = await openApp(tester, core, size: size);
        final l = desktop.l;
        await openPage(tester, AppPage.data);
        await _scroll(tester, 'backup-$name');

        answer(
          tester,
          'offhand/files',
          (call) =>
              call.method == 'open' ? ['/tmp/backup.zip'] : '/tmp/config.json',
        );
        await tap(
          tester,
          await reach(tester, find.text(l('backup.export')).first),
        );
        await _scroll(tester, 'export-$name');
        await tester.tap(find.text(l('configTransfer.selectedConfig')));
        await settle(tester);
        await _scroll(tester, 'choose-$name');
        await tester.tap(find.text(l('configTransfer.export')).last);
        await settle(tester);

        core.replies['backup_inspect'] = (_) => _everything();
        await tester.tap(find.text(l('backup.import')).last);
        await settle(tester);
        await _scroll(tester, 'review-$name');
        core.replies['backup_apply'] = (_) => {
          'folder': 'Clips-20261224',
          'path':
              '/Users/Me/Library/Application Support/Offhand/Clips-20261224',
        };
        await _press(
          tester,
          desktop.t('Delete recordings older than 30 days', '删除超过 30 天的录音'),
        );
        await _press(tester, l('configTransfer.overwriteImport'));
        expect(
          find.text(desktop.t('Open folder', '打开文件夹')).hitTestable(),
          findsOneWidget,
        );
        await shoot(tester, 'recovery-$name');
        await _press(tester, desktop.t('Done', '完成'));

        core.replies['webdav_list'] = (_) => [
          {'name': _name, 'size': 123456789},
          {'name': _name.replaceFirst('24T', '23T'), 'size': null},
        ];
        await _press(tester, l('webdav.restore'));
        await _scroll(tester, 'browse-$name');
        await closePanel(tester);
        await _settings(tester, desktop);
        await _scroll(tester, 'dav-$name');
      });
    }
  }

  testApp('exporting chosen items', (tester) async {
    final core = FakeCore(prefs: _own);
    final desktop = await openApp(tester, core);
    final l = desktop.l;
    await openPage(tester, AppPage.data);
    final saving = Completer<String?>();
    final names = <Object?>[];
    answer(tester, 'offhand/files', (call) {
      names.add((call.arguments as Map)['name']);
      return saving.future;
    });
    await tester.tap(find.text(l('backup.export')).first);
    await settle(tester);
    await _press(tester, l('configTransfer.selectedConfig'));
    await _press(tester, '医学术语');
    await _press(tester, 'Letters');
    await _press(tester, l('configTransfer.export'));
    expect(names.single, matches(r'^offhand-config-\d{4}(-\d\d){5}\.json$'));

    // Nothing else starts before this is done.
    await tester.tap(find.text(l('backup.export')).last);
    await tester.tap(find.text(l('backup.import')).first);
    await settle(tester);
    expect(names, hasLength(1));

    saving.complete('/tmp/mine.json');
    await settle(tester);
    expect(core.argsOf('backup_export').single, {
      'path': '/tmp/mine.json',
      'selection': {
        'mode': 'selected',
        'groups': ['g1'],
        'presets': <Object?>[],
        'replacements': true,
      },
    });
    expect(find.textContaining('mine.json'), findsOneWidget);
    await tap(tester, find.text(l('history.show')));
    expect(core.argsOf('reveal_file_in_folder').single, {
      'filePath': '/tmp/mine.json',
    });

    answer(tester, 'offhand/files', (_) => null);
    await tester.tap(find.text(l('backup.export')).last);
    await settle(tester);
    expect(core.argsOf('backup_export'), hasLength(1));
  });

  testApp('exporting everything shows how far it is', (tester) async {
    final core = FakeCore();
    final done = Completer<void>();
    core.replies['backup_export'] = (_) => done.future;
    final desktop = await openApp(tester, core);
    final l = desktop.l;
    await openPage(tester, AppPage.data);
    answer(tester, 'offhand/files', (_) => '/tmp/all.zip');
    await tester.tap(find.text(l('backup.export')).last);
    await settle(tester);
    core.send('backup-export-progress', {
      'phase': 'packingAudio',
      'percent': 42,
      'processedFiles': 3,
      'totalFiles': 7,
      'processedBytes': 1048576,
      'totalBytes': 4194304,
    });
    await settle(tester);
    expect(find.text('42%'), findsOneWidget);
    expect(find.textContaining('all.zip'), findsNothing);
    done.completeError(const CoreError('disk'));
    await settle(tester);
    expect(find.text('42%'), findsNothing);
    expect(find.textContaining('all.zip'), findsNothing);
    expect(find.byType(WarningRow), findsOneWidget);
  });

  testApp('a backup that is not imported is let go', (tester) async {
    final core = FakeCore()..replies['backup_inspect'] = (_) => _backup();
    final desktop = await openApp(tester, core);
    await openPage(tester, AppPage.data);
    await _read(tester, desktop);
    expect(find.text('41, replacing yours'), findsOneWidget);
    expect(find.text('3, replacing yours'), findsOneWidget);
    expect(find.text('Cleared'), findsOneWidget);
    await closePanel(tester);
    expect(core.argsOf('backup_cancel'), [
      {'token': 'ticket'},
    ]);

    await _read(tester, desktop);
    await tester.tapAt(const Offset(400, 400));
    await settle(tester);
    expect(find.byType(ReviewSheet), findsOneWidget);
    await tester.tap(placeButton(desktop, AppPage.data.place));
    await settle(tester);
    expect(find.byType(ReviewSheet), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(core.argsOf('backup_cancel'), hasLength(2));
    expect(core.argsOf('backup_apply'), isEmpty);
  });

  testApp('an import with no recordings to recover leaves a message', (
    tester,
  ) async {
    final core = FakeCore()..replies['backup_inspect'] = (_) => _backup();
    core.replies['backup_apply'] = (_) => {'folder': null, 'path': null};
    final desktop = await openApp(tester, core);
    final l = desktop.l;
    await openPage(tester, AppPage.data);
    await _read(tester, desktop);
    core.health['keys'] = false;
    await _press(tester, l('configTransfer.overwriteImport'));
    expect(find.byType(ReviewSheet), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text(l('configTransfer.importDone')), findsOneWidget);
    expect(core.argsOf('backup_cancel'), isEmpty);
    expect(desktop.health.keys, isFalse);
    await settle(tester);
    expect(find.text(l('configTransfer.importDone')), findsNothing);
  });

  testApp('importing waits for the agreement and runs once', (tester) async {
    final core = FakeCore()..replies['backup_inspect'] = (_) => _everything();
    final applied = Completer<Json>();
    core.replies['backup_apply'] = (_) => applied.future;
    final desktop = await openApp(tester, core);
    final l = desktop.l;
    await openPage(tester, AppPage.data);
    await _read(tester, desktop);
    final button = find.widgetWithText(
      FilledButton,
      l('configTransfer.overwriteImport'),
    );
    bool ready() => tester.widget<FilledButton>(button).onPressed != null;
    expect(ready(), isFalse);
    await _press(tester, 'Delete recordings older than 30 days');
    expect(ready(), isTrue);

    core.send('session', {'busy': true, 'turn': 1});
    await settle(tester);
    expect(ready(), isFalse, reason: 'a recording is running');
    core.send('session', {'busy': false, 'turn': 1});
    await settle(tester);

    await tester.tap(button);
    await tester.tap(button);
    await settle(tester);
    expect(core.argsOf('backup_apply'), [
      {'token': 'ticket', 'mic': 'usb'},
    ]);
    // It cannot be closed half way.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byType(ReviewSheet), findsOneWidget);

    applied.complete({'folder': 'f1', 'path': '/Users/me/Recordings'});
    await settle(tester);
    expect(find.byType(ReviewSheet), findsNothing);
    expect(find.text(l('configTransfer.importDone')), findsOneWidget);
    expect(find.text('Recordings without a dictation'), findsOneWidget);
    await tester.tapAt(const Offset(20, 100));
    await settle(tester);
    expect(find.text('/Users/me/Recordings'), findsOneWidget);

    core.failures['backup_open_folder'] = 'Folder unavailable';
    await tap(tester, find.text('Open folder'));
    expect(find.text('Folder unavailable'), findsOneWidget);
    expect(find.text('/Users/me/Recordings'), findsOneWidget);
    final opened = Completer<void>();
    core.replies['backup_open_folder'] = (_) => opened.future;
    await tester.tap(find.text('Open folder'));
    await tester.tap(find.text('Open folder'));
    await settle(tester);
    opened.complete();
    await settle(tester);
    expect(find.text('Folder unavailable'), findsNothing);
    expect(core.argsOf('backup_open_folder'), [
      {'folder': 'f1'},
      {'folder': 'f1'},
    ]);
    expect(find.text('/Users/me/Recordings'), findsOneWidget);
    await tap(tester, find.text('Done'));
    expect(find.byType(AlertDialog), findsNothing);
    expect(core.argsOf('backup_apply'), hasLength(1));
    expect(core.argsOf('backup_cancel'), isEmpty);
  });

  testApp('an import that failed is not tried again', (tester) async {
    final core = FakeCore()..replies['backup_inspect'] = (_) => _backup();
    core.failures['backup_apply'] = 'The microphone changed.';
    final desktop = await openApp(tester, core);
    final l = desktop.l;
    await openPage(tester, AppPage.data);
    await _read(tester, desktop);
    await _press(tester, l('configTransfer.overwriteImport'));
    expect(find.text(l('configTransfer.importDone')), findsNothing);
    expect(find.text(l('configTransfer.overwriteImport')), findsNothing);
    await closePanel(tester);
    expect(core.argsOf('backup_apply'), hasLength(1));
    expect(core.argsOf('backup_cancel'), isEmpty);
  });

  testApp('a backup read after leaving the page is let go', (tester) async {
    final core = FakeCore(prefs: _dav);
    final reading = Completer<Json>();
    core.replies['backup_inspect'] = (_) => reading.future;
    final desktop = await openApp(tester, core);
    await openPage(tester, AppPage.data);
    await _read(tester, desktop);
    // The question about the file must not meet another card.
    await _press(tester, desktop.l('webdav.restore'));
    await tester.tap(
      find.byTooltip(desktop.l('webdav.settingsTitle')),
      warnIfMissed: false,
    );
    await settle(tester);
    expect(find.byType(EditorPanel), findsNothing);

    desktop.page.value = AppPage.home;
    await settle(tester);
    reading.complete(_backup());
    await settle(tester);
    expect(find.byType(ReviewSheet), findsNothing);
    expect(core.argsOf('backup_cancel').single, {'token': 'ticket'});
  });

  testApp('a click beside the server settings keeps what was typed', (
    tester,
  ) async {
    final core = FakeCore(prefs: _dav);
    final desktop = await openApp(tester, core);
    await openPage(tester, AppPage.data);
    await _settings(tester, desktop);
    await tester.enterText(find.byType(TextField).at(2), 'typed password');
    await settle(tester);
    await tester.tapAt(const Offset(400, 400));
    await settle(tester);
    expect(find.text('Discard your changes?'), findsOneWidget);
    await _press(tester, desktop.l('common.cancel'));
    expect(find.byType(DavSettingsSheet), findsOneWidget);
    expect(find.text('typed password'), findsOneWidget);
  });

  testApp('the saved password is never written back', (tester) async {
    final core = FakeCore(prefs: _dav);
    final desktop = await openApp(tester, core);
    final l = desktop.l;
    await openPage(tester, AppPage.data);
    await _press(tester, l('webdav.autoLabel'));
    const saved = {
      'login': {'url': _url, 'username': 'alice@example.org', 'password': ''},
      'confirmed': '$_url/Offhand/',
      'enabled': true,
      'history': true,
      'audio': true,
      'hours': 72,
      'keep': 10,
    };
    List<Object?> sent() => [
      for (final args in core.argsOf('webdav_configure')) args['settings'],
    ];
    expect(sent().last, {...saved, 'enabled': false});

    await _settings(tester, desktop);
    await _press(tester, l('common.save'));
    expect(sent().last, saved);
    expect(find.byType(DavSettingsSheet), findsNothing);

    // Another account starts without the password and the permission.
    await _settings(tester, desktop);
    await tester.enterText(find.byType(TextField).at(1), 'bob');
    await settle(tester);
    await _press(tester, l('common.save'));
    expect(sent(), hasLength(2), reason: 'needs a password');
    await tester.enterText(find.byType(TextField).at(2), 'secret');
    await settle(tester);
    core.failures['webdav_configure'] = 'unauthorized';
    await _press(tester, l('common.save'));
    expect(sent().last, {
      ...saved,
      'login': {'url': _url, 'username': 'bob', 'password': 'secret'},
      'confirmed': null,
      'enabled': false,
    });
    expect(find.byType(DavSettingsSheet), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(DavSettingsSheet),
        matching: find.text(l('webdav.error.unauthorized')),
      ),
      findsOneWidget,
    );
  });

  testApp('forgetting the server asks first', (tester) async {
    final core = FakeCore(prefs: _dav);
    final desktop = await openApp(tester, core);
    await openPage(tester, AppPage.data);
    await _settings(tester, desktop);
    await _press(tester, 'Forget server');
    await _press(tester, desktop.l('common.cancel'));
    expect(core.argsOf('webdav_configure'), isEmpty);
    await _press(tester, 'Forget server');
    await _press(tester, 'Confirm disconnect');
    expect(core.argsOf('webdav_configure'), [
      {'settings': null},
    ]);
    expect(find.byType(DavSettingsSheet), findsNothing);
  });

  testApp('a running backup is shown and not started again', (tester) async {
    final core = FakeCore(prefs: _dav);
    final asked = Completer<Json?>();
    core.replies['webdav_progress'] = (_) => asked.future;
    final desktop = await openApp(tester, core);
    final l = desktop.l;
    await openPage(tester, AppPage.data);
    core.send('webdav-backup-progress', {'phase': 'uploading', 'percent': 61});
    await settle(tester);
    // An answer from before the news.
    asked.complete({'phase': 'preparing', 'percent': 0});
    await settle(tester);
    expect(find.text('61%'), findsWidgets);
    await _press(tester, l('webdav.backingUp'));
    await _press(tester, l('webdav.autoLabel'));
    expect(core.argsOf('webdav_backup_now'), isEmpty);
    expect(core.argsOf('webdav_configure'), isEmpty);

    core.send('webdav-backup-progress', null);
    await settle(tester);
    expect(find.text('61%'), findsNothing);
    final running = Completer<void>();
    core.replies['webdav_backup_now'] = (_) => running.future;
    await tester.tap(find.text(l('webdav.backupNow')));
    await tester.tap(find.text(l('webdav.backupNow')));
    await settle(tester);
    expect(core.argsOf('webdav_backup_now'), hasLength(1));
    running.completeError(const CoreError('disk'));
    await settle(tester);
    expect(
      find.text('Could not write the temporary backup file.'),
      findsOneWidget,
    );
  });

  testApp('restoring from the server asks as an import does', (tester) async {
    final core = FakeCore(prefs: _dav);
    core.replies['webdav_list'] = (_) => [
      {'name': _name, 'size': 2048},
    ];
    core.failures['webdav_restore'] = 'downloadSize';
    final desktop = await openApp(tester, core);
    final l = desktop.l;
    await openPage(tester, AppPage.data);
    await _press(tester, l('webdav.restore'));
    final file = find.descendant(
      of: find.byType(BrowseSheet),
      matching: find.byType(ActionRow),
    );
    await tester.tap(file);
    await settle(tester);
    expect(find.textContaining('download was incomplete'), findsOneWidget);

    final download = Completer<Json>();
    core.replies['webdav_restore'] = (_) => download.future;
    await tester.tap(file);
    await tester.tap(file);
    await settle(tester);
    expect(core.argsOf('webdav_restore'), hasLength(2));
    expect(core.argsOf('webdav_restore').last, {
      'login': {'url': _url, 'username': 'alice@example.org', 'password': ''},
      'name': _name,
      'size': 2048,
    });
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byType(BrowseSheet), findsOneWidget);

    download.complete(_backup({'remote': true, 'kind': 'archive'}));
    await settle(tester);
    expect(find.byType(BrowseSheet), findsNothing);
    expect(find.byType(ReviewSheet), findsOneWidget);
    expect(core.argsOf('backup_apply'), isEmpty);
    await closePanel(tester);
    expect(core.argsOf('backup_cancel').single, {'token': 'ticket'});
  });
}
