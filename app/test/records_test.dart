import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/app_page.dart';
import 'package:offhand/core.dart';
import 'package:offhand/records/statistics.dart';
import 'package:offhand/desktop.dart';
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
    replies['query_history'] = (args) => search(entries, args);
    replies['statistics'] = (_) => usage(90);
  }

  List<Json> entries;
}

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

  testLayout('everything fits', (tester, layout) async {
    final core = _History(
      _kinds,
      inChinese: layout.inChinese,
      prefs: {...layout.prefs, 'historyEnabled': layout.theme == 'light'},
    );
    player(tester);
    final desktop = await openApp(
      tester,
      core,
      page: AppPage.history,
      size: layout.size,
    );
    await shoot(tester, 'history-$layout');
    for (final (index, row) in [
      'Could you move',
      desktop.l('recorder.recognitionFailedTitle'),
    ].indexed) {
      await _open(tester, row, desktop);
      final play = find.text(desktop.l('record.play'));
      await _reach(tester, play);
      await tap(tester, play.hitTestable().first);
      await shoot(tester, 'history-$layout-open-$index');
    }
    for (var part = 0; part < 3; part++) {
      await tester.drag(_list, const Offset(0, -500));
      await settle(tester);
    }
    await shoot(tester, 'history-$layout-down');
    await openPage(tester, AppPage.usage);
    await look(tester, 'usage-$layout');
  });

  /// Opens History with this many plain dictations, all from today.
  Future<(_History, Desktop)> history(
    WidgetTester tester, {
    int count = 60,
    Json prefs = const {},
  }) async {
    final core = _History([
      for (var number = count; number > 0; number--) _entry(number),
    ], prefs: prefs);
    final desktop = await openApp(tester, core, page: AppPage.history);
    return (core, desktop);
  }

  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text)).dy;

  Future<void> scroll(WidgetTester tester, double down) async {
    await tester.drag(_list, Offset(0, -down));
    await settle(tester);
  }

  testApp('a new dictation does not move what is read', (tester) async {
    final (core, desktop) = await history(tester);
    await scroll(tester, 600);
    await _open(tester, 'Dictation 45.', desktop);
    final before = top(tester, 'Dictation 45.');

    core.entries.insert(0, _entry(61, more: {'status': 'processing'}));
    await tell(tester, core, 'history-changed');
    core.entries[0] = _entry(61, more: {'llmText': _long});
    core.entries.insert(0, _entry(62));
    await tell(tester, core, 'history-changed');

    expect(top(tester, 'Dictation 45.'), before);
    expect(find.textContaining('Heard:'), findsOneWidget);

    await scroll(tester, -5000);
    expect(find.textContaining('Today'), findsOneWidget);
    expect(
      top(tester, 'Dictation 62.'),
      lessThan(top(tester, 'Dictation 60.')),
    );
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

  testApp('pinyin is not searched for before it is Chinese', (tester) async {
    final (core, _) = await history(tester);
    await tester.showKeyboard(find.byType(TextField).hitTestable());
    core.calls.clear();
    await compose(tester, 'hui yi');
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

  testApp('a restore stops the recording', (tester) async {
    final asked = player(tester);
    final (core, desktop) = await history(tester);
    await _open(tester, 'Dictation 60.', desktop);
    await tap(tester, find.text('Play'));
    core.entries[0] = _entry(60, more: {'llmText': 'Restored'});
    await tell(tester, core, 'history-changed');
    // An edit changes the text as well. The recording is still the same one.
    expect(asked, isNot(contains('stop')));
    await tell(tester, core, 'history-changed', {'replaced': true});
    expect(asked, contains('stop'));
    expect(find.text('Pause'), findsNothing);
    expect(find.textContaining('Restored'), findsOneWidget);
  });

  group('editing', () {
    Future<(_History, Desktop)> begin(WidgetTester tester) async {
      final (core, desktop) = await history(tester);
      await _open(tester, 'Dictation 60.', desktop);
      await tap(tester, find.text('Edit'));
      await tester.enterText(find.byType(TextField).last, 'Better words');
      return (core, desktop);
    }

    testApp('keeps what was typed until it is saved', (tester) async {
      final (core, _) = await begin(tester);
      core.failures['edit_record'] = 'Wait for the current operation';
      await tap(tester, find.text('Save'));
      expect(find.text('Wait for the current operation'), findsOneWidget);
      expect(find.text('Better words'), findsOneWidget);
      await tap(tester, find.text('Save'));
      expect(core.argsOf('edit_record').last, {
        'id': 'r60',
        'patch': {'llmText': 'Better words'},
      });
      expect(find.text('Save'), findsNothing);
    });

    testApp('does not write over a restored entry', (tester) async {
      final (core, _) = await begin(tester);
      core.entries[0] = _entry(60, more: {'llmText': 'Restored'});
      await tell(tester, core, 'history-changed', {'replaced': true});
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
      await compose(tester, 'ni hao');
      await pressEscape(tester);
      expect(find.text('Discard'), findsNothing);
      expect(find.text('Save'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, '你好');
      await pressEscape(tester);
      // What was typed is not dropped without asking.
      await tap(tester, find.text('Discard'));
      expect(find.text('Save'), findsNothing);
      expect(core.argsOf('edit_record'), isEmpty);
    });
  });

  testApp('deleting asks first and then takes the row away', (tester) async {
    final (core, desktop) = await history(tester);
    core.replies['remove_record'] = (args) {
      core.entries.removeWhere((entry) => entry['id'] == args['id']);
      core.send('history-changed', null);
      return null;
    };
    await _open(tester, 'Dictation 60.', desktop);
    await tap(tester, find.text('Delete'));
    await tap(tester, find.text('Cancel'));
    expect(core.argsOf('remove_record'), isEmpty);
    await tap(tester, find.text('Delete'));
    await tap(tester, find.text('Delete').last);
    expect(core.argsOf('remove_record').single, {'id': 'r60'});
    expect(find.text('Dictation 60.'), findsNothing);
    expect(find.text('Dictation 59.'), findsOneWidget);
  });

  testApp('recognizing again asks when it matters', (tester) async {
    final (core, desktop) = await history(tester);
    final again = find.text('Transcribe again');
    core.entries[1]['manualEditedAt'] = 5;
    await tell(tester, core, 'history-changed');
    await _open(tester, 'Dictation 60.', desktop);
    await tap(tester, again);
    expect(core.argsOf('retry_record').single, {'id': 'r60'});
    await tap(tester, _tool('Dictation 60.', 'Hide details'));

    await _open(tester, 'Dictation 59.', desktop);
    await tap(tester, again);
    expect(find.text('Your edits are replaced.'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    await tap(tester, _tool('Dictation 59.', 'Hide details'));
    expect(core.argsOf('retry_record'), hasLength(1));

    core.prefs['workMode'] = 'cloud_api';
    await tell(tester, core, 'preferences-changed');
    await _open(tester, 'Dictation 60.', desktop);
    await tap(tester, again);
    expect(find.textContaining('goes to your cloud service'), findsOneWidget);
    await tap(tester, again.last);
    expect(core.argsOf('retry_record'), hasLength(2));
  });

  testApp('export writes what the filter shows', (tester) async {
    final (core, _) = await history(tester);
    const path = '/tmp/history.csv';
    answer(tester, 'offhand/files', (_) => path);
    await tap(tester, find.byTooltip('Starred'));
    await tester.enterText(find.byType(TextField).hitTestable(), 'notes');
    // At once: what was typed counts, although the search waits a moment.
    await tap(tester, find.byTooltip('Export'));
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
    expect(find.text('Saved history.csv'), findsOneWidget);
    await tap(tester, find.text('Show'));
    expect(core.argsOf('reveal_file_in_folder').single, {'filePath': path});
  });

  testApp('time saved leaves out talking and waiting', (tester) async {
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
