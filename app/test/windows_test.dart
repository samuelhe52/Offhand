import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/core.dart';

import 'app.dart';
import 'fake_core.dart';

const _least = Size(800, 600);

void _onWindows(String name, WidgetTesterCallback body) =>
    testApp(name, body, platform: TargetPlatform.windows);

FakeCore _windows({bool chinese = false, Json prefs = const {}}) => FakeCore(
  inChinese: chinese,
  prefs: prefs,
  health: {'os': 'windows', 'controlSettings': ''},
);

/// What the core sends for one moment of a dictation.
Json _view(String phase, [Json more = const {}]) => {
  'phase': phase,
  'turn': 7,
  'detail': '',
  'text': '',
  'sources': <String>[],
  ...more,
};

final _long = 'Could you move our call to Thursday, and send the notes? ' * 30;
final _longChinese = '能不能把我们的电话改到周四，之前先把笔记发给我？' * 40;

/// Every card, at its largest.
List<(String, Json)> _cards(String text) => [
  ('paste', _view('paste', {'text': text, 'detail': 'other'})),
  (
    'untranslated',
    _view('translation_error', {'text': text, 'detail': 'translate_no_ai'}),
  ),
  (
    'answer',
    _view('answer', {
      'text': text,
      'detail': text,
      'sources': [
        for (var i = 0; i < 6; i++) 'https://example.com/${'page/' * 40}$i',
      ],
    }),
  ),
];

Future<void> _send(WidgetTester tester, FakeCore core, Json view) async {
  core.send('session', view);
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  for (final chinese in [false, true]) {
    for (final theme in ['light', 'dark']) {
      final name = 'windows-${chinese ? 'zh' : 'en'}-$theme';
      _onWindows('cards fit the smallest window: $name', (tester) async {
        final core = _windows(chinese: chinese, prefs: {'theme': theme});
        await openApp(tester, core, size: _least);
        for (final (state, view) in _cards(chinese ? _longChinese : _long)) {
          await _send(tester, core, view);
          expect(
            find.byTooltip(chinese ? '关闭' : 'Close').hitTestable(),
            findsOneWidget,
          );
          await shoot(tester, '$name-$state');
        }
      });
    }
  }

  _onWindows('a card copies its text, and says when it could not', (
    tester,
  ) async {
    final core = _windows();
    await openApp(tester, core);
    await _send(tester, core, _view('paste', {'text': 'Hello there'}));
    expect(find.text('Hello there'), findsOneWidget);
    core.failures['copy_result'] = 'refused';
    await tester.tap(find.byTooltip('Copy text'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('did not accept the text'), findsOneWidget);
    await tester.tap(find.byTooltip('Copy text'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byTooltip('Copied'), findsOneWidget);
    expect(find.textContaining('did not accept the text'), findsNothing);
    await tester.tap(find.byTooltip('Close'));
    expect(core.argsOf('copy_result'), [
      {'turn': 7},
      {'turn': 7},
    ]);
    expect(core.argsOf('command').single, {'action': 'dismiss', 'turn': 7});
    await _send(tester, core, _view('idle'));
    expect(find.text('Hello there'), findsNothing);
  });

  _onWindows('only secure sources of an answer open', (tester) async {
    final core = _windows();
    await openApp(tester, core);
    await _send(
      tester,
      core,
      _view('answer', {
        'text': 'Yes.',
        'sources': ['https://example.com/a', 'http://example.com/b'],
      }),
    );
    await tester.tap(find.text('1. https://example.com/a'));
    await tester.tap(find.text('2. http://example.com/b'));
    expect(core.argsOf('open_link').single, {'url': 'https://example.com/a'});
  });

  _onWindows('colors are typed, for want of a system color panel', (
    tester,
  ) async {
    await openApp(tester, _windows(prefs: {'overlayWaveTheme': 'custom'}));
    await openPage(tester, 'Appearance');
    await shoot(tester, 'windows-appearance');
    expect(find.text('#a78bfa'), findsOneWidget);
    expect(find.bySemanticsLabel('Choose a color'), findsNothing);
  });

  testApp('a Mac shows no card, and keeps its color button', (tester) async {
    final core = FakeCore(prefs: {'overlayWaveTheme': 'custom'});
    await openApp(tester, core);
    for (final (_, view) in _cards(_long)) {
      await _send(tester, core, view);
      expect(find.byTooltip('Close'), findsNothing);
      expect(find.textContaining('Could you move our call to'), findsOneWidget);
    }
    await openPage(tester, 'Appearance');
    expect(find.bySemanticsLabel('Choose a color'), findsWidgets);
  });
}
