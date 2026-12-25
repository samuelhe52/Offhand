import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/app_page.dart';
import 'package:offhand/backup/dav_browse.dart';
import 'package:offhand/backup/dav_settings.dart';
import 'package:offhand/backup/review.dart';
import 'package:offhand/backup/rows.dart';
import 'package:offhand/core.dart';
import 'package:offhand/desktop.dart';
import 'package:offhand/editor.dart';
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

const Json _login = {
  'url': _url,
  'username': 'alice@example.org',
  'password': '',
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
final _everything = _backup({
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

/// Scrolls to [text] and clicks it, also where nothing answers.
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
  await tap(tester, find.text(desktop.l('backup.import')).first);
}

void main() {
  testLayout('everything fits', (tester, layout) async {
    final core = FakeCore(
      inChinese: layout.inChinese,
      prefs: {..._dav, ..._own, ...layout.prefs},
    );
    final desktop = await openApp(
      tester,
      core,
      page: AppPage.data,
      size: layout.size,
    );
    final l = desktop.l;
    await look(tester, 'backup-$layout');

    answer(tester, 'offhand/files', (_) => '/tmp/config.json');
    await tap(tester, await reach(tester, find.text(l('backup.export')).first));
    await look(tester, 'export-$layout');
    await tap(tester, find.text(l('configTransfer.selectedConfig')));
    await look(tester, 'choose-$layout');
    await tap(tester, find.text(l('configTransfer.export')).last);

    core.replies['backup_inspect'] = (_) => _everything;
    await _read(tester, desktop);
    await look(tester, 'review-$layout');
    core.replies['backup_apply'] = (_) => {
      'folder': 'Clips-20261224',
      'path': '/Users/Me/Library/Application Support/Offhand/Clips-20261224',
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
    await shoot(tester, 'recovery-$layout');
    await _press(tester, desktop.t('Done', '完成'));

    core.replies['webdav_list'] = (_) => [
      {'name': _name, 'size': 123456789},
      {'name': _name.replaceFirst('24T', '23T'), 'size': null},
    ];
    await _press(tester, l('webdav.restore'));
    await look(tester, 'browse-$layout');
    await closePanel(tester);
    await _settings(tester, desktop);
    await look(tester, 'dav-$layout');
  });

  testApp('exporting chosen items', (tester) async {
    final core = FakeCore(prefs: _own);
    final desktop = await openApp(tester, core, page: AppPage.data);
    final l = desktop.l;
    final saving = Completer<String?>();
    final names = <Object?>[];
    answer(tester, 'offhand/files', (call) {
      names.add((call.arguments as Map)['name']);
      return saving.future;
    });
    await tap(tester, find.text(l('backup.export')).first);
    await _press(tester, l('configTransfer.selectedConfig'));
    await _press(tester, '医学术语');
    await _press(tester, 'Letters');
    await _press(tester, l('configTransfer.export'));
    // Nothing else starts before this is done.
    await _press(tester, l('backup.export'));
    await _press(tester, l('backup.import'));
    expect(names.single, matches(r'^offhand-config-\d{4}(-\d\d){5}\.json$'));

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
  });

  testApp('a backup that is not imported is let go', (tester) async {
    final core = FakeCore()..replies['backup_inspect'] = (_) => _backup();
    final desktop = await openApp(tester, core, page: AppPage.data);
    await _read(tester, desktop);
    expect(find.text('41, replacing yours'), findsOneWidget);
    expect(find.text('3, replacing yours'), findsOneWidget);
    expect(find.text('Cleared'), findsOneWidget);
    // A click beside it is not an answer.
    await tester.tapAt(const Offset(400, 400));
    await settle(tester);
    expect(find.byType(ReviewSheet), findsOneWidget);
    await pressEscape(tester);
    expect(core.argsOf('backup_cancel').single, {'token': 'ticket'});
    expect(core.argsOf('backup_apply'), isEmpty);
  });

  testApp('importing waits for the agreement and runs once', (tester) async {
    final core = FakeCore()..replies['backup_inspect'] = (_) => _everything;
    final applied = Completer<Json>();
    core.replies['backup_apply'] = (_) => applied.future;
    final desktop = await openApp(tester, core, page: AppPage.data);
    await _read(tester, desktop);
    final button = find.widgetWithText(
      FilledButton,
      desktop.l('configTransfer.overwriteImport'),
    );
    bool ready() => tester.widget<FilledButton>(button).onPressed != null;
    expect(ready(), isFalse);
    await _press(tester, 'Delete recordings older than 30 days');
    expect(ready(), isTrue);
    await tell(tester, core, 'session', {'busy': true, 'turn': 1});
    expect(ready(), isFalse, reason: 'a recording is running');
    await tell(tester, core, 'session', {'busy': false, 'turn': 1});

    await tester.tap(button);
    await tester.tap(button);
    await settle(tester);
    // It cannot be closed half way.
    await pressEscape(tester);
    expect(find.byType(ReviewSheet), findsOneWidget);
    expect(core.argsOf('backup_apply').single, {
      'token': 'ticket',
      'mic': 'usb',
    });

    applied.complete({'folder': 'f1', 'path': '/Users/me/Recordings'});
    await settle(tester);
    expect(find.byType(ReviewSheet), findsNothing);
    expect(find.text('Recordings without a dictation'), findsOneWidget);
    core.failures['backup_open_folder'] = 'Folder unavailable';
    await tap(tester, find.text('Open folder'));
    expect(find.text('Folder unavailable'), findsOneWidget);
    await tap(tester, find.text('Open folder'));
    expect(find.text('Folder unavailable'), findsNothing);
    expect(core.argsOf('backup_open_folder').last, {'folder': 'f1'});
    await tap(tester, find.text('Done'));
    expect(find.byType(AlertDialog), findsNothing);
    expect(core.argsOf('backup_cancel'), isEmpty);
  });

  testApp('an import that failed is not tried again', (tester) async {
    final core = FakeCore()..replies['backup_inspect'] = (_) => _backup();
    core.failures['backup_apply'] = 'The microphone changed.';
    final desktop = await openApp(tester, core, page: AppPage.data);
    final button = desktop.l('configTransfer.overwriteImport');
    await _read(tester, desktop);
    await _press(tester, button);
    expect(find.textContaining('The microphone changed.'), findsOneWidget);
    expect(find.text(button), findsNothing);
    await closePanel(tester);
    expect(core.argsOf('backup_cancel'), isEmpty);
  });

  testApp('the saved password is never written back', (tester) async {
    final core = FakeCore(prefs: _dav);
    final desktop = await openApp(tester, core, page: AppPage.data);
    final l = desktop.l;
    const saved = {
      'login': _login,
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
    await _press(tester, l('webdav.autoLabel'));
    expect(sent().last, {...saved, 'enabled': false});
    await _settings(tester, desktop);
    await _press(tester, l('common.save'));
    expect(sent().last, saved);

    // Another account starts without the password and the permission.
    await _settings(tester, desktop);
    await type(tester, find.byType(TextField).at(1), 'bob');
    await _press(tester, l('common.save'));
    expect(sent(), hasLength(2), reason: 'needs a password');
    await type(tester, find.byType(TextField).at(2), 'secret');
    core.failures['webdav_configure'] = 'unauthorized';
    await _press(tester, l('common.save'));
    expect(sent().last, {
      ...saved,
      'login': {'url': _url, 'username': 'bob', 'password': 'secret'},
      'confirmed': null,
      'enabled': false,
    });
    expect(inPanel(find.text(l('webdav.error.unauthorized'))), findsOneWidget);
  });

  testApp('forgetting the server asks first', (tester) async {
    final core = FakeCore(prefs: _dav);
    final desktop = await openApp(tester, core, page: AppPage.data);
    await _settings(tester, desktop);
    await _press(tester, 'Forget server');
    await _press(tester, desktop.l('common.cancel'));
    expect(core.argsOf('webdav_configure'), isEmpty);
    await _press(tester, 'Forget server');
    await _press(tester, 'Confirm disconnect');
    expect(core.argsOf('webdav_configure').single, {'settings': null});
    expect(find.byType(DavSettingsSheet), findsNothing);
  });

  testApp('restoring from the server asks as an import does', (tester) async {
    final core = FakeCore(prefs: _dav);
    core.replies['webdav_list'] = (_) => [
      {'name': _name, 'size': 2048},
    ];
    core.failures['webdav_restore'] = 'downloadSize';
    final desktop = await openApp(tester, core, page: AppPage.data);
    await _press(tester, desktop.l('webdav.restore'));
    final file = find.descendant(
      of: find.byType(BrowseSheet),
      matching: find.byType(ActionRow),
    );
    await tap(tester, file);
    expect(find.textContaining('download was incomplete'), findsOneWidget);

    final download = Completer<Json>();
    core.replies['webdav_restore'] = (_) => download.future;
    await tester.tap(file);
    await tester.tap(file);
    await settle(tester);
    // It stays open while it loads.
    await pressEscape(tester);
    expect(find.byType(EditorPanel), findsOneWidget);
    expect(core.argsOf('webdav_restore'), hasLength(2));
    expect(core.argsOf('webdav_restore').last, {
      'login': _login,
      'name': _name,
      'size': 2048,
    });

    download.complete(_backup({'remote': true, 'kind': 'archive'}));
    await settle(tester);
    expect(find.byType(BrowseSheet), findsNothing);
    expect(find.byType(ReviewSheet), findsOneWidget);
    expect(core.argsOf('backup_apply'), isEmpty);
  });
}
