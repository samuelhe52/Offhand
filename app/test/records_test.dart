import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/app_page.dart';
import 'package:offhand/core.dart';
import 'package:offhand/records/statistics.dart';
import 'package:offhand/desktop.dart';
import 'package:offhand/records/dictation.dart';
import 'package:offhand/records/dictation_row.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app.dart';
import 'fake_core.dart';

final _today = DateTime.now();

Json _entry(int number, {DateTime? time, Json more = const {}}) => {
  'id': 'r$number',
  'timestamp': (time ?? _today).millisecondsSinceEpoch,
  'asrText': 'raw words $number',
  'llmText': 'Dictation $number.',
  'durationSec': 8.4,
  'charCount': 20,
  'workMode': 'local',
  'asrModel': 'SenseVoice Small',
  'asrMs': 412,
  'llmMs': 0,
  'speechMs': 7100,
  'favorite': false,
  'status': 'done',
  'hasAudio': true,
  ...more,
};

/// A core with these dictations, the latest first.
class _History extends FakeCore {
  _History(this.entries, {super.inChinese, super.prefs}) {
    replies['query_history'] = (args) {
      final keyword = '${args['keyword'] ?? ''}'.toLowerCase();
      return [
        for (final entry in entries)
          if ('${entry['llmText']}'.toLowerCase().contains(keyword) &&
              (args['favoriteOnly'] != true || entry['favorite'] == true))
            {...entry},
      ].take(args['limit']! as int).toList();
    };
    replies['statistics'] = (_) => _figures;
  }

  List<Json> entries;

  /// What a finished dictation or a change does.
  void changed({bool replaced = false}) =>
      send('history-changed', replaced ? {'replaced': true} : null);
}

final _figures = usage(90);

const _long =
    'Could you move our call to Thursday and send me the notes before then? '
    'I would like to read them on the train.\n\nAlso, 把周四的会议改到下午三点，'
    '然后把上次的记录发给大家看看，谢谢。这样大家都有时间准备。'
    'https://example.com/a/very/long/address/without/any/space/in/it/at/all';

/// Every kind of row.
List<Json> get _kinds => [
  _entry(1, more: {'status': 'processing', 'asrText': '', 'llmText': ''}),
  _entry(
    2,
    more: {
      'asrText': 'um could you move $_long',
      'llmText': _long,
      'favorite': true,
      'manualEditedAt': 5,
      'workMode': 'cloud_api',
      'asrProvider': 'volcengine',
      'asrModel': 'bigmodel',
      'aiProvider': 'deepseek',
      'aiModel': 'deepseek-chat',
      'aiStatus': 'failed',
      'aiReason': 'failed',
      'failReasonCode': 'provider_forbidden',
      'llmMs': 2210,
    },
  ),
  _entry(
    3,
    more: {'status': 'failed', 'asrText': '', 'llmText': '', 'error': _long},
  ),
  _entry(4, more: {'status': 'no_text', 'asrText': '', 'llmText': ''}),
  for (var number = 5; number < 200; number++)
    _entry(
      number,
      time: _today.subtract(Duration(hours: 6 * (number - 3))),
      more: {if (number % 7 == 0) 'llmText': '$number: $_long'},
    ),
];

Finder _tool(String row, String tooltip) => find.descendant(
  of: find.ancestor(
    of: find.textContaining(row, findRichText: true),
    matching: find.byType(DecorationListItem),
  ),
  matching: find.byTooltip(tooltip),
);

final _list = find.byType(CustomScrollView).hitTestable();

/// Scrolls down until this can be clicked.
Future<void> _reach(WidgetTester tester, Finder what) async {
  for (var turn = 0; what.hitTestable().evaluate().isEmpty; turn++) {
    if (turn == 100) fail('Not in this list: $what');
    await tester.drag(_list, const Offset(0, -100));
    await settle(tester);
  }
}

Future<void> _open(WidgetTester tester, String row, Desktop desktop) async {
  final arrow = _tool(row, desktop.l('record.expand'));
  await _reach(tester, arrow);
  await tap(tester, arrow.hitTestable().first);
}

void main() {
  for (final chinese in [false, true]) {
    for (final (theme, size, scale) in [
      ('light', const Size(1120, 768), 1.0),
      ('dark', const Size(1120, 768), 1.0),
      ('light', const Size(800, 600), 1.0),
      ('dark', const Size(800, 600), 1.4),
    ]) {
      final name = '${chinese ? 'zh' : 'en'}-$theme-${size.width.toInt()}';
      testApp('everything fits: $name', (tester) async {
        final core = _History(
          _kinds,
          inChinese: chinese,
          prefs: {
            'theme': theme,
            'historyEnabled': theme == 'light',
            'interfaceScale': scale,
          },
        );
        answer(
          tester,
          'offhand/player',
          (call) => switch (call.method) {
            'load' => 8.4,
            'play' => true,
            'position' => 3.2,
            _ => null,
          },
        );
        final desktop = await openApp(tester, core, size: size);
        await openPage(tester, AppPage.history);
        await settle(tester);
        await shoot(tester, 'history-$name');
        for (final (index, row) in [
          'Could you move',
          desktop.l('recorder.recognitionFailedTitle'),
        ].indexed) {
          await _open(tester, row, desktop);
          final play = find.text(desktop.l('record.play'));
          await _reach(tester, play);
          await tap(tester, play.hitTestable().first);
          await shoot(tester, 'history-$name-open-$index');
        }
        for (var part = 0; part < 3; part++) {
          await tester.drag(_list, const Offset(0, -500));
          await settle(tester);
        }
        await shoot(tester, 'history-$name-down');

        await openPage(tester, AppPage.usage);
        await shoot(tester, 'usage-$name');
        await tester.drag(list, const Offset(0, -900));
        await settle(tester);
        await shoot(tester, 'usage-$name-down');
      });
    }
  }

  /// Opens History with this many plain dictations, all from today.
  Future<(_History, Desktop)> history(
    WidgetTester tester, {
    int count = 60,
    Json prefs = const {},
  }) async {
    final core = _History([
      for (var number = count; number > 0; number--) _entry(number),
    ], prefs: prefs);
    final desktop = await openApp(tester, core);
    await openPage(tester, AppPage.history);
    return (core, desktop);
  }

  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text)).dy;

  Future<void> scroll(WidgetTester tester, double down) async {
    await tester.drag(_list, Offset(0, -down));
    await settle(tester);
  }

  testApp('a new dictation leaves what is being read in its place', (
    tester,
  ) async {
    final (core, desktop) = await history(tester);
    await scroll(tester, 600);
    await _open(tester, 'Dictation 45.', desktop);
    final before = top(tester, 'Dictation 45.');

    core.entries.insert(0, _entry(61, more: {'status': 'processing'}));
    core.changed();
    await settle(tester);
    core.entries[0] = _entry(61, more: {'llmText': _long});
    core.entries.insert(0, _entry(62));
    core.changed();
    await settle(tester);

    expect(top(tester, 'Dictation 45.'), before);
    expect(find.textContaining('Heard:'), findsOneWidget);

    await scroll(tester, -5000);
    expect(find.textContaining('Today'), findsOneWidget);
    expect(
      top(tester, 'Dictation 62.'),
      lessThan(top(tester, 'Dictation 60.')),
    );
  });

  testApp('at the top, a new dictation comes into view', (tester) async {
    final (core, _) = await history(tester);
    final before = top(tester, 'Dictation 60.');
    for (final number in [61, 62]) {
      core.entries.insert(0, _entry(number));
      core.changed();
      await settle(tester);
      expect(top(tester, 'Dictation $number.'), before);
    }
  });

  testApp('a row that came in above opens downwards and closes the gap when '
      'deleted', (tester) async {
    final (core, desktop) = await history(tester);
    await scroll(tester, 600);
    for (final number in [61, 62, 63]) {
      core.entries.insert(0, _entry(number));
    }
    core.changed();
    await settle(tester);
    await scroll(tester, -5000);
    await scroll(tester, 60);
    final before = top(tester, 'Dictation 62.');
    await _open(tester, 'Dictation 62.', desktop);
    expect(find.textContaining('Heard:'), findsOneWidget);
    expect(top(tester, 'Dictation 62.'), before);

    core.entries.removeWhere((entry) => entry['id'] == 'r62');
    core.changed();
    await settle(tester);
    expect(top(tester, 'Dictation 61.'), before);
  });

  testApp('the answer to an old search is dropped', (tester) async {
    final (core, _) = await history(tester);
    final answers = <String, Completer<List<Json>>>{};
    core.replies['query_history'] = (args) =>
        (answers['${args['keyword']}'] = Completer()).future;
    for (final typed in ['call', 'call me']) {
      await tester.enterText(find.byType(TextField).hitTestable(), typed);
      await tester.pump(const Duration(milliseconds: 400));
    }
    answers['call me']!.complete([
      _entry(1, more: {'llmText': 'Call me'}),
    ]);
    await settle(tester);
    answers['call']!.complete([
      _entry(2, more: {'llmText': 'Call off'}),
    ]);
    await settle(tester);
    expect(find.text('Call me', findRichText: true), findsOneWidget);
    expect(find.text('Call off', findRichText: true), findsNothing);
  });

  testApp('a failed search says why and can be tried again', (tester) async {
    final (core, _) = await history(tester);
    core.failures['query_history'] = 'The disk image is malformed';
    await tester.enterText(find.byType(TextField).hitTestable(), '7');
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester);
    await shoot(tester, 'failure');
    expect(find.text('The disk image is malformed'), findsOneWidget);
    expect(find.text('Nothing matches your search'), findsNothing);
    await tap(tester, find.text('Retry'));
    expect(find.text('The disk image is malformed'), findsNothing);
    expect(find.text('Dictation 57.', findRichText: true), findsOneWidget);
  });

  testApp('pinyin is not searched for before it is Chinese', (tester) async {
    final (core, _) = await history(tester);
    await tester.showKeyboard(find.byType(TextField).hitTestable());
    core.calls.clear();
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'hui yi',
        selection: TextSelection.collapsed(offset: 6),
        composing: TextRange(start: 0, end: 6),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(core.argsOf('query_history'), isEmpty);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '会议',
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(core.argsOf('query_history').single['keyword'], '会议');
  });

  testApp('more come in on request, and only rows in view are built', (
    tester,
  ) async {
    final (core, _) = await history(tester, count: 3000);
    expect(core.argsOf('query_history').last['limit'], 101);
    for (var limit = 201; limit <= 301; limit += 100) {
      await _reach(tester, find.text('Load more'));
      await tap(tester, find.text('Load more'));
      expect(core.argsOf('query_history').last['limit'], limit);
      expect(core.argsOf('query_history').last['offset'], 0);
    }
    expect(find.byType(DictationRow).evaluate().length, lessThan(40));
  });

  /// Answers for the player, and what it was asked.
  List<String> player(WidgetTester tester, {Object? Function()? load}) {
    final asked = <String>[];
    var seconds = 0.0;
    answer(tester, 'offhand/player', (call) {
      asked.add(call.method);
      return switch (call.method) {
        'load' => load == null ? 65.0 : load(),
        'play' => true,
        'position' => seconds += 0.2,
        _ => null,
      };
    });
    return asked;
  }

  testApp('playing redraws only the slider', (tester) async {
    final asked = player(tester);
    final (_, desktop) = await history(tester);
    await _open(tester, 'Dictation 60.', desktop);
    await tap(tester, find.text('Play'));
    expect(find.textContaining('/ 1:05'), findsOneWidget);

    final rebuilt = <Type>{};
    debugOnRebuildDirtyWidget = (element, _) =>
        rebuilt.add(element.widget.runtimeType);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    debugOnRebuildDirtyWidget = null;
    expect(rebuilt, contains(Slider));
    expect(rebuilt.intersection({DecorationListItem, TextButton}), isEmpty);

    await tap(tester, find.text('Pause'));
    asked.clear();
    await tester.pump(const Duration(seconds: 2));
    expect(asked, isEmpty);
  });

  testApp('leaving the page stops the recording, also one still loading', (
    tester,
  ) async {
    final loaded = Completer<double>();
    final asked = player(tester, load: () => loaded.future);
    final (_, desktop) = await history(tester);
    await _open(tester, 'Dictation 60.', desktop);
    await tester.tap(find.text('Play'));
    await tester.pump();
    await openPage(tester, AppPage.home);
    loaded.complete(65);
    await settle(tester);
    expect(asked, ['load', 'stop']);
  });

  testApp('a missing recording says so', (tester) async {
    player(tester, load: () => null);
    final (_, desktop) = await history(tester);
    await _open(tester, 'Dictation 60.', desktop);
    await tap(tester, find.text('Play'));
    expect(find.text('Playback failed: The recording is gone'), findsOneWidget);
  });

  testApp('a restore stops the recording and shows the restored text', (
    tester,
  ) async {
    final asked = player(tester);
    final (core, desktop) = await history(tester);
    await _open(tester, 'Dictation 60.', desktop);
    await tap(tester, find.text('Play'));
    core.entries[0] = _entry(60, more: {'llmText': 'Restored'});
    core.changed();
    await settle(tester);
    // An edit changes the text as well. The recording is still the same one.
    expect(asked, isNot(contains('stop')));
    core.changed(replaced: true);
    await settle(tester);
    expect(asked, contains('stop'));
    expect(find.text('Pause'), findsNothing);
    expect(find.textContaining('Restored'), findsOneWidget);
  });

  group('editing', () {
    Future<(_History, Desktop)> begin(WidgetTester tester) async {
      final (core, desktop) = await history(tester);
      await _open(tester, 'Dictation 60.', desktop);
      await tap(tester, find.text('Edit'));
      await shoot(tester, 'edit');
      await tester.enterText(find.byType(TextField).last, 'Better words');
      return (core, desktop);
    }

    testApp('saves what was typed', (tester) async {
      final (core, _) = await begin(tester);
      await tap(tester, find.text('Save'));
      expect(core.argsOf('edit_record').single, {
        'id': 'r60',
        'patch': {'llmText': 'Better words'},
      });
      expect(find.text('Save'), findsNothing);
    });

    testApp('keeps what was typed when saving fails', (tester) async {
      final (core, _) = await begin(tester);
      core.failures['edit_record'] = 'Wait for the current operation';
      await tap(tester, find.text('Save'));
      expect(find.text('Wait for the current operation'), findsOneWidget);
      expect(find.text('Better words'), findsOneWidget);
    });

    testApp('does not write over a restored entry', (tester) async {
      final (core, _) = await begin(tester);
      core.entries[0] = _entry(60, more: {'llmText': 'Restored'});
      core.changed(replaced: true);
      await settle(tester);
      await tap(tester, find.text('Save'));
      expect(core.argsOf('edit_record'), isEmpty);
      expect(
        find.textContaining('has changed in the meantime'),
        findsOneWidget,
      );
      expect(find.text('Better words'), findsOneWidget);
    });

    testApp('Escape closes it, but not while composing', (tester) async {
      final (core, _) = await begin(tester);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'ni hao',
          selection: TextSelection.collapsed(offset: 6),
          composing: TextRange(start: 0, end: 6),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.text('Save'), findsOneWidget);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '你好',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      // What was typed is not dropped without asking.
      await tap(tester, find.text('Cancel').last);
      expect(find.text('你好'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      await tap(tester, find.text('Discard'));
      expect(find.text('Save'), findsNothing);
      expect(core.argsOf('edit_record'), isEmpty);
    });
  });

  testApp('deleting asks first and then takes the row away', (tester) async {
    final (core, desktop) = await history(tester);
    core.replies['remove_record'] = (args) {
      core.entries.removeWhere((entry) => entry['id'] == args['id']);
      core.changed();
      return null;
    };
    await _open(tester, 'Dictation 60.', desktop);
    await tap(tester, find.text('Delete'));
    await shoot(tester, 'delete');
    await tap(tester, find.text('Cancel'));
    expect(core.argsOf('remove_record'), isEmpty);
    await tap(tester, find.text('Delete'));
    await tap(tester, find.text('Delete').last);
    expect(core.argsOf('remove_record').single, {'id': 'r60'});
    expect(find.text('Dictation 60.'), findsNothing);
    expect(find.text('Dictation 59.'), findsOneWidget);
  });

  testApp('a refused star opens the row and says why', (tester) async {
    final (core, _) = await history(tester);
    core.failures['edit_record'] = 'Please finish first';
    await tap(tester, _tool('Dictation 60.', 'Star'));
    expect(core.argsOf('edit_record').single, {
      'id': 'r60',
      'patch': {'favorite': true},
    });
    expect(find.text('Please finish first'), findsOneWidget);
  });

  testApp('a row says why its text was not cleaned up', (tester) async {
    final desktop = await openApp(tester, filled());
    String details(String reason) =>
        Entry(_entry(1, more: {'aiStatus': 'failed', 'aiReason': reason}))
            .details(desktop);
    expect(details('failed'), endsWith('cleanup failed'));
    expect(details('not_configured'), endsWith('no AI service for cleanup'));
    // The switch in the title bar says it already.
    expect(details('ai_off'), details(''));
  });

  testApp('a row says in words what the core saved as a code', (tester) async {
    final desktop = await openApp(tester, filled());
    String problem(String error) => Entry(
      _entry(1, more: {'status': 'failed', 'asrText': '', 'error': error}),
    ).problem(desktop);
    expect(problem('microphone_lost'), 'The microphone was disconnected.');
    expect(problem('model_missing:Tiny'), 'Download Tiny first, under Speech.');
    expect(problem('HTTP 500: overloaded'), 'HTTP 500: overloaded');
  });

  testApp('a failed attempt is told in the row, or anywhere once it is gone', (
    tester,
  ) async {
    final (core, desktop) = await history(tester);
    var attempt = Completer<void>();
    core.replies['retry_record'] = (_) => attempt.future;
    await _open(tester, 'Dictation 60.', desktop);
    await tap(tester, find.text('Transcribe again'));
    attempt.completeError(CoreError('No speech'));
    await settle(tester);
    expect(find.textContaining('No speech'), findsOneWidget);

    attempt = Completer();
    await tap(tester, find.text('Transcribe again'));
    await openPage(tester, AppPage.home);
    attempt.completeError(CoreError('No voice engine'));
    await settle(tester);
    expect(find.textContaining('No voice engine'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  testApp('recognizing again asks when something could be lost or sent', (
    tester,
  ) async {
    final (core, desktop) = await history(tester);
    core.entries[1]['manualEditedAt'] = 5;
    core.changed();
    await settle(tester);
    await _open(tester, 'Dictation 60.', desktop);
    await tap(tester, find.text('Transcribe again'));
    expect(core.argsOf('retry_record').single, {'id': 'r60'});
    await tap(tester, _tool('Dictation 60.', 'Hide details'));

    await _open(tester, 'Dictation 59.', desktop);
    await tap(tester, find.text('Transcribe again'));
    expect(find.text('Your edits are replaced.'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    expect(core.argsOf('retry_record').length, 1);

    core.prefs['workMode'] = 'cloud_api';
    core.send('preferences-changed', null);
    await settle(tester);
    await tap(tester, _tool('Dictation 59.', 'Hide details'));
    await _open(tester, 'Dictation 60.', desktop);
    await tap(tester, find.text('Transcribe again'));
    expect(
      find.text('The recording goes to your cloud service.'),
      findsOneWidget,
    );
    await tap(tester, find.text('Transcribe again').last);
    expect(core.argsOf('retry_record').length, 2);
  });

  testApp('export writes what the filter shows and can show the file', (
    tester,
  ) async {
    final (core, _) = await history(tester);
    String? path = '/tmp/history.csv';
    answer(tester, 'offhand/files', (_) => path);
    await tap(tester, find.byTooltip('Starred'));
    await tester.enterText(find.byType(TextField).hitTestable(), 'notes');
    // At once: what was typed counts, although the search waits a moment.
    await tap(tester, find.byTooltip('Export'));
    await shoot(tester, 'export');
    expect(find.text('Starred · notes'), findsOneWidget);
    await tap(tester, find.text('CSV'));
    // The menu closes first.
    await settle(tester);
    expect(core.argsOf('export_records').single, {
      'path': path,
      'format': 'csv',
      'keyword': 'notes',
      'favoriteOnly': true,
    });
    await shoot(tester, 'exported');
    expect(find.text('Saved history.csv'), findsOneWidget);
    await tap(tester, find.text('Show'));
    expect(core.argsOf('reveal_file_in_folder').single, {'filePath': path});

    path = null;
    await tap(tester, find.byTooltip('Export'));
    await tap(tester, find.text('JSON'));
    await settle(tester);
    expect(core.argsOf('export_records').length, 1);
  });

  testApp('History in the background waits until it is shown', (tester) async {
    final (core, _) = await history(tester);
    await openPage(tester, AppPage.home);
    core.calls.clear();
    core.entries.insert(0, _entry(61));
    core.changed();
    await settle(tester);
    expect(core.argsOf('query_history').single['limit'], 5);
    await openPage(tester, AppPage.history);
    expect(find.text('Dictation 61.'), findsOneWidget);
  });

  testApp('Usage counts whole days, and drops late answers', (tester) async {
    final core = _History([]);
    final desktop = await openApp(tester, core);
    desktop.page.value = AppPage.usage;
    await settle(tester);
    final answers = <int, Completer<Json>>{};
    core.replies['statistics'] = (args) =>
        (answers[args['since']! as int] = Completer()).future;
    Finder range(String name) => find.bySemanticsLabel(name);
    await tap(tester, range('30 days'));
    await tap(tester, range('Today'));
    final DateTime(:year, :month, :day) = DateTime.now();
    final [month30, today] = answers.keys.toList();
    expect(today, DateTime(year, month, day).millisecondsSinceEpoch);
    expect(month30, DateTime(year, month, day - 29).millisecondsSinceEpoch);
    Json words(int words) => {
      'days': {
        '${DateTime(year, month, day)}'.substring(0, 10): {
          'count': 1,
          'words': words,
          'typed': words,
          'talking': 1.0,
          'waiting': 0,
        },
      },
    };
    answers[today]!.complete(words(11));
    await settle(tester);
    answers[month30]!.complete(words(77));
    await settle(tester);
    expect(find.text('11'), findsOneWidget);
    expect(find.text('77'), findsNothing);
  });

  testApp('time saved leaves out talking and waiting, at the own speed', (
    tester,
  ) async {
    final core = _History([]);
    final today = '${lastDays(1).single}'.substring(0, 10);
    core.replies['statistics'] = (_) => {
      'days': {
        today: {
          'count': 3,
          'words': 700,
          'typed': 600.0,
          'talking': 220.0,
          'waiting': 20.0,
        },
      },
    };
    final desktop = await openApp(tester, core);
    // 600 words at 50 a minute are 12 minutes, less the 4 of dictating.
    expect(find.text('8 min saved'), findsOneWidget);
    await openPage(tester, AppPage.usage);
    expect(inPanel(find.text('8 min')), findsOneWidget);
    expect(inPanel(find.text('4 min')), findsOneWidget);
    expect(inPanel(find.text('12 min')), findsOneWidget);
    await tap(tester, find.text('50 words/min'));
    await tap(tester, find.text('100 words/min'));
    expect(desktop.prefs.number('typingSpeed'), 100);
    expect(inPanel(find.text('2 min')), findsOneWidget);
    // Someone who types faster than they speak saves nothing.
    await desktop.save({'typingSpeed': 300});
    await settle(tester);
    expect(inPanel(find.text('0s')), findsOneWidget);
  });
}
