import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/app_page.dart';
import 'package:offhand/core.dart';
import 'package:offhand/desktop.dart';
import 'package:offhand/editor.dart';
import 'package:offhand/reports/pictures.dart';
import 'package:offhand/rows.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app.dart';
import 'fake_core.dart';

const _log =
    '[2026-12-24T17:30:12.120+08:00] [error] [webdav] Backup failed: '
    'the server did not accept this name and password, and it said so at '
    'some length\n'
    '[2026-12-24T17:29:58.007+08:00] [warn] [audio] The input stopped early\n'
    '[2026-12-24T17:29:31.450+08:00] [info] [session] Recording started\n'
    '[2026-12-24T17:29:02.001+08:00] [info] [app] Started 0.4.0';

const Json _cloud = {
  'workMode': 'cloud',
  'cloudAsr.activeProfileId': 'a1',
  'cloudAsr.profiles': [
    {
      'id': 'a1',
      'name': 'Work',
      'provider': 'qwen',
      'model': 'qwen3-asr-flash-realtime',
      'problem': 'asrProvider.missingKey',
    },
  ],
  'cloudAi.activeProfileId': 'c1',
  'cloudAi.profiles': [
    {
      'id': 'c1',
      'provider': 'openai_compat',
      'model': 'a-model/with-a-very-long-name-2026-12-24-instruct-preview',
      'problem': null,
    },
  ],
};

Json _summary(int events) => {
  'generatedAt': '2026-12-24T17:30:12+08:00',
  'systemInfo': {'platform': 'macos aarch64', 'appVersion': '0.4.0'},
  'filesScanned': 3,
  'totalTimelineEntries': events,
  'summary': {'errors': 2, 'warnings': 5},
  'rangeStart': '2026-12-24T00:00:04.120+08:00',
  'rangeEnd': null,
  'settings': {
    'workMode': 'cloud_api',
    'aiEnabled': true,
    'aiMinDurationSec': 1.5,
    'micNoiseSuppression': false,
    'pasteMethod': 'standard',
    'protectClipboard': true,
  },
};

FakeCore _core({bool chinese = false, Json prefs = const {}}) =>
    FakeCore(inChinese: chinese, prefs: prefs)
      ..replies.addAll({
        'diagnostic_log': (_) => {
          'events': <Object?>[],
          'text': _log,
          'memoryMb': 1480,
        },
        'diagnostic_preview': (_) => _summary(412),
        'accelerators': (_) => ['Apple M4 Max'],
      });

Future<void> _tapText(WidgetTester tester, String text) =>
    tap(tester, find.text(text).last);

/// Chooses files for the report. They are read and decoded in real time.
Future<void> _choose(
  WidgetTester tester,
  Desktop desktop,
  List<String> paths,
) async {
  answer(tester, 'offhand/files', (_) => paths);
  final upload = find.text(desktop.l('diagnosticsReport.upload'));
  await tester.ensureVisible(upload);
  await settle(tester);
  await tester.tap(upload);
  for (var i = 0; i < 50; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    if (!tester.widget<EditorPanel>(find.byType(EditorPanel)).busy) break;
  }
  await settle(tester);
}

Future<void> _report(WidgetTester tester, Desktop desktop) async => tap(
  tester,
  await reach(tester, find.text('${desktop.l('diagnosticsReport.title')}…')),
);

Future<void> _dismissWarning(WidgetTester tester, Desktop desktop) => tap(
  tester,
  find.descendant(
    of: inPanel(find.byType(WarningRow)),
    matching: find.byTooltip(desktop.l('common.close')),
  ),
);

/// Goes through what happens to a chosen picture without the page.
Future<Object> _add(
  Desktop desktop,
  List<Picture> current,
  List<String> paths,
) async {
  try {
    return await addPictures(desktop, current, paths);
  } on CoreError catch (failure) {
    return '$failure';
  }
}

void main() {
  late Directory folder;
  final icon = File('assets/icon.png').readAsBytesSync();
  setUp(() => folder = Directory.systemTemp.createTempSync('offhand-test'));
  tearDown(() => folder.deleteSync(recursive: true));
  String file(String name, List<int> bytes) =>
      (File('${folder.path}/$name')..writeAsBytesSync(bytes)).path;

  testLayout('everything fits', (tester, layout) async {
    final core = _core(
      chinese: layout.inChinese,
      prefs: {..._cloud, ...layout.prefs},
    );
    final desktop = await openApp(
      tester,
      core,
      page: AppPage.help,
      size: layout.size,
    );
    final l = desktop.l;
    await _tapText(tester, '${l('diagnostics.all')} (4)');
    await shoot(tester, 'diagnostics-$layout');
    await _report(tester, desktop);
    await _tapText(tester, l('diagnosticsReport.issue.other'));
    await _choose(tester, desktop, [
      file('Screenshot 2026-12-24 at 17.30.12 of everything.png', icon),
      file('截图.png', icon),
    ]);
    await _choose(tester, desktop, [file('notes.png', utf8.encode('no'))]);
    await _tapText(tester, l('diagnosticsReport.contents'));
    await look(tester, 'report-$layout');
    await _dismissWarning(tester, desktop);
    await type(tester, find.byType(TextField).last, 'No text');
    answer(tester, 'offhand/files', (_) => '/tmp/report.zip');
    await _tapText(tester, l('diagnosticsReport.download'));
    for (final button in ['diagnosticsReport.openIssue', 'history.show']) {
      expect(find.text(l(button)).hitTestable(), findsOneWidget);
    }
    await shoot(tester, 'report-saved-$layout');
  });

  testApp('a report is one line of JSON and then the pictures', (tester) async {
    final core = _core();
    final desktop = await openApp(tester, core, page: AppPage.help);
    final l = desktop.l;
    await _report(tester, desktop);
    final save = find.widgetWithText(
      FilledButton,
      l('diagnosticsReport.download'),
    );
    bool ready() => tester.widget<FilledButton>(save).onPressed != null;
    expect(find.text('Choose what went wrong.'), findsOneWidget);
    expect(ready(), isFalse);
    await _tapText(tester, l('diagnosticsReport.issue.other'));
    expect(find.text('Describe what happened.'), findsOneWidget);
    expect(ready(), isFalse);
    await _tapText(tester, l('diagnosticsReport.today'));
    await _tapText(tester, l('diagnosticsReport.older'));
    await tester.enterText(find.byType(TextField).last, '  没有文字\n出现  ');
    await _choose(tester, desktop, [file('a.png', icon)]);
    expect(ready(), isTrue);

    // A picture that was not added has to be noticed first.
    await _choose(tester, desktop, [file('b.png', utf8.encode('text'))]);
    expect(ready(), isFalse);
    await _dismissWarning(tester, desktop);
    expect(ready(), isTrue);

    // Closing the dialog changes nothing.
    answer(tester, 'offhand/files', (_) => null);
    await tap(tester, save);
    expect(core.reports, isEmpty);

    answer(tester, 'offhand/files', (_) => '/tmp/report.zip');
    await tap(tester, save);
    final report = core.reports['/tmp/report.zip']!;
    final end = report.indexOf(10);
    expect(jsonDecode(utf8.decode(report.sublist(0, end))), {
      'issueType': 'other',
      'description': '没有文字\n出现',
      'occurrence': 'older',
      'images': [
        {'size': icon.length, 'mime': 'image/png'},
      ],
    });
    expect(report.sublist(end + 1), icon);
    expect(find.byType(EditorPanel), findsNothing);
    await tap(tester, find.text(l('diagnosticsReport.openIssue')));
    expect(core.argsOf('open_link').single, {
      'url': 'https://github.com/samuelhe52/Offhand/issues/new',
    });
    await tap(tester, find.text(l('history.show')));
    expect(core.argsOf('reveal_file_in_folder').single, {
      'filePath': '/tmp/report.zip',
    });
    await tap(tester, find.text('Done'));
    expect(find.byType(AlertDialog), findsNothing);
  });

  test('pictures are checked before they are added', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final desktop = Desktop(_core());
    addTearDown(desktop.dispose);
    await desktop.load();
    String text(String key, [Map<String, Object> values = const {}]) =>
        desktop.l('diagnosticsReport.$key', values);

    final small = file('small.png', icon);
    final one = await _add(desktop, const [], [small]) as List<Picture>;
    expect(one.single.preview.width, 160, reason: 'not enlarged');
    expect(
      await _add(desktop, one, [for (var i = 0; i < 5; i++) small]),
      text('maxImages', {'count': 5}),
    );

    final broken = file('broken.png', icon.sublist(0, 40));
    expect(
      await _add(desktop, one, [small, broken]),
      text('notImage', {'name': 'broken.png'}),
    );
    expect(one.single.preview.debugDisposed, isFalse);
    expect(
      await _add(desktop, one, [file('empty.png', const [])]),
      text('notImage', {'name': 'empty.png'}),
    );

    Uint8List padded(int size) => Uint8List(size)..setAll(0, icon);
    const mib = 1024 * 1024;
    expect(
      await _add(desktop, one, [file('big.png', padded(5 * mib + 1))]),
      text('imageTooLarge', {'name': 'big.png'}),
    );
    final large = file('large.png', padded(5 * mib));
    expect(
      await _add(desktop, one, [large, large, large, large]),
      text('maxTotalSize'),
    );

    Future<String> blank(int width, int height) async {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(const Color(0xFF0088FF), BlendMode.src);
      final image = await recorder.endRecording().toImage(width, height);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      return file('$width.png', png!.buffer.asUint8List());
    }

    final wide = await _add(desktop, const [], [
      await blank(1200, 400),
    ]) as List<Picture>;
    expect((wide.single.preview.width, wide.single.preview.height), (540, 180));
    expect(
      await _add(desktop, const [], [await blank(16385, 4)]),
      text('imageValidationFailed'),
    );
  });
}
