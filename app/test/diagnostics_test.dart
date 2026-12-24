import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/core.dart';
import 'package:offhand/desktop.dart';
import 'package:offhand/reports/pictures.dart';
import 'package:offhand/reports/status.dart';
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
    'showTranscriptOnFailure': true,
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

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _tap(WidgetTester tester, String text) async {
  final found = find.text(text).last;
  await tester.ensureVisible(found);
  await _settle(tester);
  await tester.tap(found);
  await _settle(tester);
}

/// Chooses files for the report. They are read and decoded in real time.
Future<void> _choose(
  WidgetTester tester,
  Desktop desktop,
  List<String> paths,
) async {
  answer(tester, 'offhand/files', (_) => paths);
  final upload = find.text(desktop.l('diagnosticsReport.upload'));
  await tester.ensureVisible(upload);
  await _settle(tester);
  await tester.tap(upload);
  for (var i = 0; i < 50; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    if (find.text(desktop.l('common.checking')).evaluate().isEmpty) break;
  }
  await _settle(tester);
}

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

  for (final chinese in [false, true]) {
    for (final (theme, size) in [
      ('light', const Size(1120, 768)),
      ('dark', const Size(800, 600)),
    ]) {
      final name = '${chinese ? 'zh' : 'en'}-$theme';
      testApp('everything fits: $name', (tester) async {
        final core = _core(
          chinese: chinese,
          prefs: {..._cloud, 'theme': theme},
        );
        final desktop = await openApp(tester, core, size: size);
        final l = desktop.l;
        await openPage(tester, l('diagnostics.title'));
        await _tap(tester, l('diagnostics.faq.insertQuestion'));
        await _tap(tester, '${l('diagnostics.all')} (4)');
        await _tap(tester, l('diagnosticsReport.issue.other'));
        await _choose(tester, desktop, [
          file('Screenshot 2026-12-24 at 17.30.12 of everything.png', icon),
          file('截图.png', icon),
        ]);
        await _choose(tester, desktop, [file('notes.png', utf8.encode('no'))]);
        await _tap(tester, l('diagnosticsReport.contents'));
        final list = tester
            .state<ScrollableState>(
              find
                  .descendant(
                    of: find.byType(SectionsView).hitTestable().last,
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
        list.jumpTo(0);
        await _settle(tester);
        await shoot(tester, 'diagnostics-$name');
        for (var part = 1; list.extentAfter > 0; part++) {
          list.jumpTo(math.min(list.pixels + 400, list.maxScrollExtent));
          await _settle(tester);
          await shoot(tester, 'diagnostics-$name-$part');
        }
        expect(list.pixels, greaterThan(400));
      });
    }
  }

  testApp('each part says how it is and leads to its page', (tester) async {
    final core = _core(prefs: _cloud);
    final desktop = await openApp(tester, core);
    List<(Status, String)> parts() => [
      for (final part in partsOf(
        desktop,
        devices: null,
        memory: null,
        checking: false,
      ))
        (part.status, part.page),
    ];
    expect(parts(), [
      (Status.ok, 'speech'),
      (Status.bad, 'speech'),
      (Status.unknown, 'providers'),
    ]);

    // A check counts for a day.
    final now = DateTime.now().millisecondsSinceEpoch;
    Json checks(int at, {required bool ok}) => {
      'serviceChecks': {
        'c1': {'ok': ok, 'at': at},
      },
    };
    await desktop.save(checks(now, ok: true));
    expect(parts().last, (Status.ok, 'providers'));
    await desktop.save(checks(now, ok: false));
    expect(parts().last, (Status.bad, 'providers'));
    await desktop.save(checks(now - 86400001, ok: true));
    expect(parts().last, (Status.unknown, 'providers'));

    // A speech service that also cleans up needs no AI service.
    await desktop.save({
      'cloudAsr.profiles': [
        {
          'id': 'a1',
          'provider': 'qwen',
          'model': 'qwen3.8-omni-flash',
          'problem': null,
        },
      ],
    });
    expect(parts().last, (Status.unknown, 'speech'));
    await desktop.save({'aiEnabled': false});
    expect(parts().last, (Status.off, 'cleanup'));

    await openPage(tester, desktop.l('diagnostics.title'));
    await _tap(tester, desktop.l('diagnostics.aiDisabled'));
    expect(desktop.page.value, 'cleanup');
  });

  testApp('opening the page again reads everything again', (tester) async {
    final core = _core(prefs: {'workMode': 'local'});
    final desktop = await openApp(tester, core);
    int count(String name) => core.argsOf(name).length;
    await openPage(tester, desktop.l('diagnostics.title'));
    expect(count('diagnostic_log'), 1);
    expect(count('accelerators'), 1);
    expect(count('diagnostic_preview'), 1);
    expect(find.text('CPU, Apple M4 Max'), findsOneWidget);
    expect(find.textContaining('1480 MB'), findsOneWidget);

    desktop.page.value = 'backup';
    await _settle(tester);
    core.failures['accelerators'] = 'no driver';
    core.failures['diagnostic_log'] = 'disk';
    desktop.page.value = 'diagnostics';
    await _settle(tester);
    expect(count('diagnostic_log'), 2);
    expect(count('diagnostic_preview'), 2);
    expect(find.text(desktop.l('diagnostics.noCompute')), findsOneWidget);
    expect(find.textContaining('disk'), findsOneWidget);
  });

  testApp('the log shows errors first', (tester) async {
    final desktop = await openApp(tester, _core());
    final l = desktop.l;
    await openPage(tester, l('diagnostics.title'));
    expect(find.textContaining('Backup failed'), findsOneWidget);
    expect(find.textContaining('stopped early'), findsNothing);
    await _tap(tester, '${l('diagnostics.warnings')} (2)');
    expect(find.textContaining('Backup failed'), findsOneWidget);
    expect(find.textContaining('stopped early'), findsOneWidget);
    expect(find.textContaining('Recording started'), findsNothing);
    await _tap(tester, '${l('diagnostics.all')} (4)');
    expect(find.textContaining('Recording started'), findsOneWidget);
  });

  testApp('a late summary does not replace a newer one', (tester) async {
    final core = _core();
    final waiting = <String, Completer<Json>>{};
    core.replies['diagnostic_preview'] = (args) =>
        (waiting['${args['occurrence']}'] = Completer()).future;
    final desktop = await openApp(tester, core);
    final l = desktop.l;
    await openPage(tester, l('diagnostics.title'));
    await _tap(tester, l('diagnosticsReport.today'));
    await _tap(tester, l('diagnosticsReport.older'));
    waiting['older']!.complete(_summary(9000));
    await _settle(tester);
    waiting['today']!.complete(_summary(7));
    await _settle(tester);
    expect(find.textContaining('9000'), findsOneWidget);
  });

  testApp('a report is one line of JSON and then the pictures', (tester) async {
    final core = _core();
    final desktop = await openApp(tester, core);
    final l = desktop.l;
    await openPage(tester, l('diagnostics.title'));
    Finder save() =>
        find.widgetWithText(FilledButton, l('diagnosticsReport.download'));
    bool ready() => tester.widget<FilledButton>(save()).onPressed != null;
    await tester.ensureVisible(save());
    expect(ready(), isFalse);

    await _tap(tester, l('diagnosticsReport.issue.other'));
    expect(ready(), isFalse, reason: 'needs a description');
    await tester.enterText(find.byType(TextField).last, '  没有文字\n出现  ');
    await _choose(tester, desktop, [file('a.png', icon)]);
    expect(find.byType(RawImage), findsWidgets);
    expect(ready(), isTrue);

    // A picture that was not added has to be noticed first.
    await _choose(tester, desktop, [file('b.png', utf8.encode('text'))]);
    expect(ready(), isFalse);
    await _tap(tester, l('common.close'));
    expect(ready(), isTrue);

    // Closing the dialog changes nothing.
    answer(tester, 'offhand/files', (_) => null);
    await _tap(tester, l('diagnosticsReport.download'));
    expect(core.reports, isEmpty);
    expect(ready(), isTrue);

    final chosen = Completer<String?>();
    var dialogs = 0;
    answer(tester, 'offhand/files', (_) {
      dialogs++;
      return chosen.future;
    });
    await tester.ensureVisible(save());
    await _settle(tester);
    await tester.tap(save());
    await tester.tap(save());
    await _settle(tester);
    chosen.complete('/tmp/report.zip');
    await _settle(tester);
    expect(dialogs, 1);

    final report = core.reports['/tmp/report.zip']!;
    final end = report.indexOf(10);
    expect(jsonDecode(utf8.decode(report.sublist(0, end))), {
      'issueType': 'other',
      'description': '没有文字\n出现',
      'occurrence': 'today',
      'images': [
        {'size': icon.length, 'mime': 'image/png'},
      ],
    });
    expect(report.sublist(end + 1), icon);
    expect(find.text(l('diagnosticsReport.saved')), findsOneWidget);
    expect(ready(), isFalse, reason: 'the form starts over');
  });

  testApp('a report that could not be saved stays in the form', (tester) async {
    final core = _FailingCore();
    core.replies['diagnostic_preview'] = (_) => _summary(1);
    final desktop = await openApp(tester, core);
    final l = desktop.l;
    await openPage(tester, l('diagnostics.title'));
    await _tap(tester, l('diagnosticsReport.issue.crash'));
    answer(tester, 'offhand/files', (_) => '/tmp/report');
    await _tap(tester, l('diagnosticsReport.download'));
    expect(find.text('Choose a file ending in .zip.'), findsOneWidget);
    expect(find.text(l('diagnosticsReport.saved')), findsNothing);
    final chip = tester.widget<Chip>(
      find.widgetWithText(Chip, l('diagnosticsReport.issue.crash')),
    );
    expect(chip.selected, isTrue);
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

class _FailingCore extends FakeCore {
  @override
  Future<void> saveReport(Uint8List report, String path) async =>
      throw const CoreError('ZIP extension required');
}
