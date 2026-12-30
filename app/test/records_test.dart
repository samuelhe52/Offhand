import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:offhand/app_page.dart';
import 'package:offhand/core.dart';
import 'package:offhand/records/bars.dart';
import 'package:offhand/records/statistics.dart';
import 'package:offhand/desktop.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app.dart';
import 'fake_core.dart';

final _today = DateTime.now();

Json _entry(int number, {Json more = const {}}) => {
  'id': 'r$number',
  'timestamp': _today.millisecondsSinceEpoch,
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

/// The same instant and date before and after the system clock changes zone.
class _Clock extends Fake implements DateTime {
  @override
  final year = 2024;
  @override
  int month = 2;
  @override
  int day = 29;
  @override
  final timeZoneName = 'Local';
  @override
  Duration timeZoneOffset = const Duration(hours: -8);
  @override
  int get hour => 17 + timeZoneOffset.inHours;
}

/// A core with these dictations, the latest first.
class _History extends FakeCore {
  _History() {
    replies['query_history'] = (args) => [
      for (final entry in entries)
        if ((args['canceledOnly'] == true) == (entry['status'] == 'canceled') &&
            (args['favoriteOnly'] != true || entry['favorite'] == true) &&
            '${entry['llmText']}'.toLowerCase().contains(
              '${args['keyword'] ?? ''}'.toLowerCase(),
            ))
          {...entry},
    ];
  }

  final entries = [_entry(2), _entry(1)];
}

Finder _tool(String row, String tooltip) => find.descendant(
  of: find.ancestor(
    of: find.textContaining(row, findRichText: true),
    matching: find.byType(DecorationListItem),
  ),
  matching: find.byTooltip(tooltip),
);

Future<void> _open(WidgetTester tester, String row, Desktop desktop) =>
    tap(tester, _tool(row, desktop.l('record.expand')));

void main() {
  Future<(_History, Desktop)> history(WidgetTester tester) async {
    final core = _History();
    final desktop = await openApp(tester, core, page: AppPage.history);
    return (core, desktop);
  }

  testApp('canceled recordings play, recover and delete separately', (
    tester,
  ) async {
    final core = _History();
    for (final id in [3, 4]) {
      core.entries.add({
        'id': 'r$id',
        'timestamp': _today.millisecondsSinceEpoch,
        'status': 'canceled',
        'hasAudio': true,
        'durationSec': id.toDouble(),
        'workMode': 'local',
      });
    }
    core.replies['retry_record'] = (args) {
      final row = core.entries.singleWhere((e) => e['id'] == args['id']);
      row.addAll({'status': 'done', 'asrText': 'Recovered words'});
      core.send('history-changed', null);
      return null;
    };
    core.replies['remove_record'] = (args) {
      core.entries.removeWhere((entry) => entry['id'] == args['id']);
      core.send('history-changed', null);
      return null;
    };
    Object? playing;
    answer(tester, 'offhand/player', (call) {
      if (call.method == 'load') playing = call.arguments;
      if (call.method == 'stop') playing = null;
      return switch (call.method) {
        'load' => 3.0,
        'play' => true,
        'position' => 0.2,
        _ => null,
      };
    });
    final desktop = await openApp(
      tester,
      core,
      page: AppPage.history,
      size: smallWindow,
    );
    expect(find.textContaining('3.0 s of speech'), findsNothing);
    await shoot(tester, 'history-toolbar');
    await tap(tester, find.byTooltip('Canceled recordings'));
    await _open(tester, '3.0 s of speech', desktop);
    await tap(tester, find.text('Play'));
    expect(playing, 'r3');
    await shoot(tester, 'canceled-recordings');
    core.failures['retry_record'] = 'Offline';
    await tap(tester, find.text('Transcribe and recover'));
    expect(find.textContaining('Offline'), findsOneWidget);
    await tap(tester, find.text('Transcribe and recover'));
    expect(playing, isNull);
    expect(find.textContaining('3.0 s of speech'), findsNothing);
    await _open(tester, '4.0 s of speech', desktop);
    await tap(tester, find.text('Delete'));
    await tap(tester, find.text('Delete').last);
    expect(find.text(desktop.l('history.emptyCanceled')), findsOneWidget);
    await tap(tester, find.byTooltip(desktop.l('common.close')));
    expect(find.text('Recovered words', findRichText: true), findsOneWidget);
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
    final asked = <String>[];
    answer(tester, 'offhand/player', (call) {
      asked.add(call.method);
      return switch (call.method) {
        'load' => 65.0,
        'play' => true,
        'position' => 0.2,
        _ => null,
      };
    });
    final (core, desktop) = await history(tester);
    await _open(tester, 'Dictation 2.', desktop);
    await tap(tester, find.text('Play'));
    core.entries[0] = _entry(2, more: {'llmText': 'Restored'});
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
      await _open(tester, 'Dictation 2.', desktop);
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
        'id': 'r2',
        'patch': {'llmText': 'Better words'},
      });
      expect(find.text('Save'), findsNothing);
    });

    testApp('does not write over a restored entry', (tester) async {
      final (core, _) = await begin(tester);
      core.entries[0] = _entry(2, more: {'llmText': 'Restored'});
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
    await _open(tester, 'Dictation 2.', desktop);
    await tap(tester, find.text('Delete'));
    await tap(tester, find.text('Cancel'));
    expect(core.argsOf('remove_record'), isEmpty);
    await tap(tester, find.text('Delete'));
    await tap(tester, find.text('Delete').last);
    expect(core.argsOf('remove_record').single, {'id': 'r2'});
    expect(find.text('Dictation 2.'), findsNothing);
    expect(find.text('Dictation 1.'), findsOneWidget);
  });

  testApp('punctuation stays in History with a reason for skipping cleanup', (
    tester,
  ) async {
    final core = _History();
    for (final entry in core.entries) {
      entry.addAll({
        'asrText': '……',
        'llmText': '',
        'aiStatus': 'skipped',
        'aiReason': 'punctuation_only',
      });
    }
    core.entries.last.addAll({'isEmpty': true, 'hasAudio': false});
    final desktop = await openApp(tester, core, page: AppPage.history);
    expect(find.text('……', findRichText: true), findsOneWidget);
    await _open(tester, 'No text to insert', desktop);
    expect(find.textContaining('only punctuation, no cleanup'), findsOneWidget);
    await tap(tester, find.text('Edit'));
    final field = find.byType(TextField).last;
    expect(tester.widget<TextField>(field).controller!.text, '……');
    await tester.enterText(field, 'Recovered words');
    await tap(tester, find.text('Save'));
    expect(core.argsOf('edit_record').single, {
      'id': 'r1',
      'patch': {'llmText': 'Recovered words'},
    });
  });

  testApp('recognizing again asks when it matters', (tester) async {
    final (core, desktop) = await history(tester);
    final again = find.text('Transcribe again');
    core.entries[1]['manualEditedAt'] = 5;
    await tell(tester, core, 'history-changed');
    await _open(tester, 'Dictation 2.', desktop);
    await tap(tester, again);
    expect(core.argsOf('retry_record').single, {'id': 'r2'});
    await tap(tester, _tool('Dictation 2.', 'Hide details'));

    await _open(tester, 'Dictation 1.', desktop);
    await tap(tester, again);
    expect(find.text('Your edits are replaced.'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    await tap(tester, _tool('Dictation 1.', 'Hide details'));
    expect(core.argsOf('retry_record'), hasLength(1));

    core.prefs['workMode'] = 'cloud_api';
    await tell(tester, core, 'preferences-changed');
    await _open(tester, 'Dictation 2.', desktop);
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

  testApp('Home follows Usage after a range change and a reload', (
    tester,
  ) async {
    final core = FakeCore();
    final days = <String, Json>{};
    for (final (back, words) in [(0, 11), (6, 20), (29, 40), (800, 80)]) {
      final date = DateTime(_today.year, _today.month, _today.day - back);
      days['$date'.substring(0, 10)] = {
        'words': words,
        'count': 1,
        'typed': words,
        'talking': 1,
        'waiting': 0,
      };
    }
    core.replies['statistics'] = (_) => <String, Object?>{
      'today': '$_today'.substring(0, 10),
      'days': days,
      'apps': {
        'today': [
          ['Mail', 1],
        ],
        '30d': [
          ['Mail', 2],
        ],
      },
      'hours': List.filled(24, 0)..[9] = 11,
    };
    await openApp(tester, core);
    expect(find.text('31'), findsOneWidget);
    for (final (range, words, bars) in [
      ('Today', '11', 24),
      ('30 days', '71', 30),
      ('All time', '151', 0),
    ]) {
      await openPage(tester, AppPage.usage);
      await tap(tester, inPanel(find.bySemanticsLabel(range)));
      expect(inPanel(find.text(words)), findsOneWidget);
      if (range == 'Today') expect(inPanel(find.text('100%')), findsOneWidget);
      if (range == '30 days') {
        expect(inPanel(find.text('67%')), findsOneWidget);
        await tester.pumpAndSettle();
        await shoot(tester, 'usage-shares');
      }
      if (bars == 0) {
        expect(inPanel(find.text('${_today.year - 2}')), findsOneWidget);
      }
      await closePanel(tester);
      expect(find.text(words), findsOneWidget);
      if (bars > 0) {
        final chart = tester.widget<BarChart>(find.byType(BarChart));
        expect(chart.bars, hasLength(bars));
        if (bars == 24) expect(chart.bars[9].value, 11);
      }
    }
    expect((await loadDesktop(core)).prefs.text('usageRange'), 'all');
    expect(find.text('Past year'), findsOneWidget);
    days.clear();
    await tell(tester, core, 'history-changed');
    expect(find.text('0'), findsOneWidget);
  });

  testApp('empty Usage exposes dates through today, not tomorrow', (
    tester,
  ) async {
    final core = FakeCore(prefs: {'usageRange': 'all'});
    final desktop = await openApp(tester, core, page: AppPage.usage);
    final today = desktop.today;
    final format = DateFormat.yMMMEd('en');
    Iterable<Object> labels(int add) {
      final date = DateTime(today.year, today.month, today.day + add);
      final label = '${format.format(date)} · 0 words';
      return find.semantics
          .byPredicate((node) => node.label == label)
          .evaluate();
    }

    expect(labels(0), hasLength(1));
    expect(labels(1), isEmpty);
    await shoot(tester, 'usage-empty');
  });

  testApp('only lifetime totals include History ahead of the clock', (
    tester,
  ) async {
    final core = FakeCore(prefs: {'usageRange': 'all'});
    core.replies['statistics'] = (_) => <String, Object?>{
      'today': '$_today'.substring(0, 10),
      'future': {
        'words': 93,
        'count': 2,
        'typed': 91,
        'talking': 4,
        'waiting': 3,
      },
    };
    final desktop = await openApp(tester, core);
    expect(find.text('93'), findsOneWidget);
    expect(desktop.totals.peak, 0);
    expect(desktop.totals.first, isNull);
    await openPage(tester, AppPage.usage);
    expect(inPanel(find.text('2 dictations')), findsOneWidget);
    expect(inPanel(find.text('${_today.year}')), findsOneWidget);
    await tap(tester, inPanel(find.bySemanticsLabel('30 days')));
    expect(inPanel(find.text('0 dictations')), findsOneWidget);
  });

  testApp(
    'changing zones can move a dictation into this week without an offset change',
    (tester) async {
      final core = FakeCore();
      var back = 7;
      core.replies['statistics'] = (_) {
        final date = DateTime.utc(_today.year, _today.month, _today.day - back);
        return <String, Object?>{
          'today': '$_today'.substring(0, 10),
          'days': {
            '$date'.substring(0, 10): {
              'words': 45,
              'count': 1,
              'typed': 45,
              'talking': 10,
              'waiting': 1,
            },
          },
        };
      };
      await openApp(tester, core);
      expect(find.text('0'), findsOneWidget);
      // The clock tick and a History edit both arrive while the native
      // worker can still return the old zone's dates.
      await tester.pump(const Duration(milliseconds: 900));
      await fromWindow(tester, 'timeChanged', null);
      await tester.pump(const Duration(milliseconds: 200));
      core.send('history-changed', null);
      await tester.pump(const Duration(milliseconds: 800));
      back = 6;
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      expect(find.text('45'), findsOneWidget);
    },
  );

  testApp('Usage catches up after a transient failure reading a restore', (
    tester,
  ) async {
    final core = filled();
    await openApp(tester, core, page: AppPage.usage);
    core.replies.remove('statistics');
    core.failures['statistics'] = 'History is busy';
    await tell(tester, core, 'history-changed', {'replaced': true});
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(inPanel(find.text('0 dictations')), findsOneWidget);
    await closePanel(tester);
    expect(find.text('0'), findsOneWidget);
  });

  testApp('Usage updates even if Recent cannot be read', (tester) async {
    final core = filled();
    await openApp(tester, core, page: AppPage.usage);
    core.replies.remove('statistics');
    core.replies['query_history'] = (_) => throw CoreError('History is busy');
    await tell(tester, core, 'history-changed');
    expect(inPanel(find.text('0 dictations')), findsOneWidget);
    expect(inPanel(find.text('Retry')), findsNothing);
  });

  testApp('Recent updates while Usage offers a retry', (tester) async {
    final core = filled();
    final desktop = await openApp(tester, core, page: AppPage.usage);
    core.replies['query_history'] = (_) => [_entry(13)];
    core.replies['statistics'] = (_) => throw CoreError('History is busy');
    await tell(tester, core, 'history-changed');
    await tester.pump(const Duration(seconds: 6));
    expect(desktop.recent.single['id'], 'r13');
    expect(inPanel(find.text('History is busy')), findsOneWidget);
    core.replies.remove('statistics');
    await tap(tester, inPanel(find.text('Retry')));
    expect(inPanel(find.text('0 dictations')), findsOneWidget);
    expect(find.text('History is busy'), findsNothing);
  });

  testApp(
    'midnight refreshes resume after failed reads without polling History',
    (tester) async {
      final clock = _Clock();
      final core = FakeCore();
      core.replies['statistics'] = (_) => <String, Object?>{
        'today': '2024-02-29',
      };
      final desktop = Desktop(core, now: () => clock);
      addTearDown(desktop.dispose);
      await desktop.load();
      core.replies['statistics'] = (_) => throw CoreError('History is busy');
      await tell(tester, core, 'history-changed');
      await tester.pump(const Duration(seconds: 6));
      clock
        ..month = 3
        ..day = 1;
      await tester.pump(const Duration(seconds: 6));
      core.replies['statistics'] = (_) => <String, Object?>{
        'today': '2024-03-01',
      };
      await tester.pump(const Duration(seconds: 6));
      expect(desktop.today, DateTime.utc(2024, 2, 29));
      clock.day = 2;
      core.replies['statistics'] = (_) => <String, Object?>{
        'today': '2024-03-02',
      };
      await tester.pump(const Duration(seconds: 2));
      expect(desktop.today, DateTime.utc(2024, 3, 2));
    },
  );

  testApp('a same-day offset change moves the words to the new hour', (
    tester,
  ) async {
    final core = FakeCore();
    final clock = _Clock();
    core.replies['statistics'] = (_) => <String, Object?>{
      'today': '2024-02-29',
      'hours': List.filled(24, 0)..[clock.hour] = 16,
    };
    final desktop = Desktop(core, now: () => clock);
    addTearDown(desktop.dispose);
    await desktop.load();
    expect(desktop.totals.hours[9], 16);
    clock.timeZoneOffset = const Duration(hours: -5);
    await tester.pump(const Duration(seconds: 4));
    expect(desktop.totals.hours[9], 0);
    expect(desktop.totals.hours[12], 16);
  });

  test('time saved leaves out talking and waiting', () {
    const tally = Tally(words: 700, typed: 600, talking: 220, waiting: 20);
    expect(tally.savedAt(50), 8 * 60);
    expect(tally.savedAt(100), 2 * 60);
    expect(tally.savedAt(300), 0);
  });
}
