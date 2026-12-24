import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/core.dart';
import 'package:offhand/wave_preview.dart';
import 'package:prism_ui/prism_ui.dart';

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
  'action': 'dictate',
  'elapsedMs': 4200,
  'level': 0.4,
  'cleanup': true,
  'detail': '',
  'text': '',
  'caption': '',
  'showTime': true,
  'remaining': 0,
  'sources': <String>[],
  'palette': {
    'bars': List.filled(24, '#60a5fa'),
    'timer': '#fef08a',
    'progress': '#60a5fa',
  },
  ...more,
};

final _long = 'Could you move our call to Thursday, and send the notes? ' * 30;
final _longChinese = '能不能把我们的电话改到周四，之前先把笔记发给我？' * 40;

/// Every state that the bar and the card can show, at its widest.
List<(String, Json)> _views(String text) => [
  ('preparing', _view('preparing')),
  ('recording', _view('recording', {'caption': text})),
  (
    'translating',
    _view('recording', {
      'action': 'translate',
      'detail': 'ja',
      'elapsedMs': 250000,
      'caption': text,
    }),
  ),
  ('processing', _view('processing', {'detail': 'ai'})),
  ('grace', _view('grace', {'action': 'ask', 'remaining': 25})),
  ('muted', _view('muted')),
  ('empty', _view('empty')),
  ('interrupted', _view('interrupted')),
  ('error', _view('error', {'detail': text})),
  ('timeout', _view('timeout')),
  ('paste', _view('paste', {'text': text, 'detail': 'other'})),
  (
    'untranslated',
    _view('translation_error', {'text': text, 'detail': 'translate_no_ai'}),
  ),
  (
    'answer',
    _view('answer', {
      'action': 'ask',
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

Future<void> _scroll(WidgetTester tester) async {
  final list = find.byType(Scrollable).hitTestable().last;
  await tester.drag(list, const Offset(0, -500));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  for (final chinese in [false, true]) {
    for (final theme in ['light', 'dark']) {
      final name = '${chinese ? 'zh' : 'en'}-$theme';
      _onWindows('the smallest window fits every state: $name', (tester) async {
        final core = _windows(chinese: chinese, prefs: {'theme': theme});
        await openApp(tester, core, size: _least);
        await shoot(tester, 'windows-$name');
        for (final (state, view) in _views(chinese ? _longChinese : _long)) {
          await _send(tester, core, view);
          await shoot(tester, 'windows-$name-$state');
        }
      });
    }
  }

  _onWindows('the bar is on every page, and on the welcome', (tester) async {
    for (final welcomed in [true, false]) {
      final core = _windows(prefs: {'onboardingComplete': welcomed});
      await openApp(tester, core, size: _least);
      await _send(tester, core, _view('recording'));
      expect(find.text('Listening…'), findsOneWidget);
      await shoot(tester, 'windows-bar-$welcomed');
      if (!welcomed) return;
      for (final page in ['History', 'Hotwords', 'Settings', 'About']) {
        await openPage(tester, page);
        expect(find.text('Listening…').hitTestable(), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  _onWindows('the buttons act on the dictation they were pressed for', (
    tester,
  ) async {
    final core = _windows();
    await openApp(tester, core);
    await _send(tester, core, _view('recording'));
    await tester.tap(find.text('Stop'));
    await tester.tap(find.text('Cancel'));
    await _send(tester, core, _view('processing'));
    expect(find.text('Stop'), findsNothing);
    await _send(tester, core, _view('empty'));
    await tester.tap(find.byTooltip('Close'));
    expect(core.argsOf('command'), [
      {'action': 'stop', 'turn': 7},
      {'action': 'cancel', 'turn': 7},
      {'action': 'dismiss', 'turn': 7},
    ]);
    await _send(tester, core, _view('idle'));
    expect(find.byTooltip('Close'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
  });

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
    expect(core.argsOf('copy_result'), [
      {'turn': 7},
      {'turn': 7},
    ]);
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
    expect(find.bySemanticsLabel('Choose a color'), findsNothing);
    expect(find.text('#a78bfa'), findsOneWidget);
    await _scroll(tester);
    expect(find.text('Recording bar'), findsOneWidget);
  });

  testApp('a Mac shows none of this', (tester) async {
    final core = FakeCore(prefs: {'overlayWaveTheme': 'custom'});
    await openApp(tester, core);
    for (final (_, view) in _views(_long)) {
      await _send(tester, core, view);
      expect(find.byType(WavePill), findsNothing);
      for (final text in ['Listening…', 'Cancel', 'Stop', 'Transcript']) {
        expect(find.text(text), findsNothing);
      }
      expect(find.byTooltip('Close'), findsNothing);
      expect(find.byType(ActivityIndicator), findsNothing);
    }
    await openPage(tester, 'Appearance');
    expect(find.bySemanticsLabel('Choose a color'), findsWidgets);
    await _scroll(tester);
    expect(find.text('Recording panel'), findsOneWidget);
  });
}
