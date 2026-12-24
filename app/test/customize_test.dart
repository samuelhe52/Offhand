import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/core.dart';
import 'package:offhand/customize/context.dart';
import 'package:offhand/customize/editor.dart';
import 'package:offhand/customize/lists.dart';
import 'package:offhand/customize/prompts.dart';
import 'package:offhand/customize/rules.dart';
import 'package:offhand/customize/styles.dart';
import 'package:offhand/customize/text.dart';
import 'package:offhand/customize/word_editor.dart';
import 'package:offhand/customize/words.dart';
import 'package:offhand/pages/hotwords.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app.dart';
import 'fake_core.dart';

const _second = Duration(seconds: 1);

/// A profile in which everything is in use and long.
Json _full({required bool chinese}) => {
  'workMode': 'cloud_api',
  'contextAwareWritingEnabled': true,
  'contextSelectionAiProfileId': 'gone',
  'injectHotwordsToPrompt': true,
  'aiMinDurationSec': 12.5,
  'shortcutToggleAi': 'ControlLeft+AltLeft+KeyA',
  'ai.builtinPromptLanguage': chinese ? 'zh-CN' : 'en',
  'activePresetId': 'mail',
  'presetShortcuts': {
    'mail': 'ControlLeft+AltLeft+ShiftLeft+Digit1',
    'light': 'F13',
  },
  'promptPresets': [
    {
      'id': 'clean',
      'name': 'Clean',
      'systemPrompt': 'Mine',
      'builtin': true,
      'builtinPromptLanguage': chinese ? 'zh-CN' : 'en',
      'builtinPromptBaseHash': 'old',
    },
    {
      'id': 'mail',
      'name': 'Letters to customers, suppliers and everyone else we work with',
      'systemPrompt': 'Write a polite letter. ' * 60,
    },
    {
      'id': 'notes',
      'name': '会议记录整理成要点并保留所有数字和人名',
      'systemPrompt': '写成要点。' * 80,
    },
  ],
  'appPromptRules': [
    {
      'id': 'own',
      'appId': 'own',
      'name': 'The editor I write my long reports and articles in every day',
      'enabled': true,
      'matcher': {
        'processNames': [
          'com.example.a-very-long-bundle-identifier.editor',
          'com.example.another-long-bundle-identifier.editor.beta',
        ],
      },
      'presetId': 'mail',
      'promptAppend': 'Keep every heading.',
    },
  ],
  'textReplacements': [
    {'from': 'offhand', 'to': 'Offhand', 'enabled': true},
    {'from': 'um', 'to': '', 'enabled': false},
    {
      'from': 'the address of our office in the city',
      'to': '1200 Example Street, Building 4, Floor 21, Example City 94000',
    },
  ],
  'customHotwordThemes': [
    {
      'id': 'team',
      'name': 'People and projects at work, including former colleagues',
      'words': [for (var i = 0; i < 260; i++) 'Colleague $i'],
    },
    {'id': 'empty', 'name': '医学', 'words': <String>[]},
  ],
  'customThemeActive': {'team': true},
};

Future<void> _tap(WidgetTester tester, Finder finder) async {
  if (finder.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(finder);
    await tester.pump();
  }
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(_second);
  // A menu answers once it has closed.
  await tester.pump(_second);
}

/// The button with this label for screen readers.
Finder _button(String tooltip) => find.byWidgetPredicate(
  (widget) => widget is IconButton && widget.tooltip == tooltip,
);

/// Scrolls the page down to something.
Future<void> _show(WidgetTester tester, Finder finder) async {
  for (
    var step = 0;
    step < 40 && finder.hitTestable().evaluate().isEmpty;
    step++
  ) {
    await tester.dragFrom(const Offset(700, 600), const Offset(0, -150));
    await tester.pump(_second);
  }
}

/// The text fields of the open editor.
final _fields = find.descendant(
  of: find.byType(EditorCard),
  matching: find.byType(TextField),
);

void main() {
  for (final (chinese, cleanup, hotwords) in [
    (false, 'AI cleanup', 'Hotwords'),
    (true, 'AI 整理', '热词'),
  ]) {
    for (final (theme, size) in [
      ('light', const Size(1120, 768)),
      ('dark', const Size(800, 600)),
      ('dark', const Size(1120, 768)),
      ('light', const Size(800, 600)),
    ]) {
      final name = '${chinese ? 'zh' : 'en'}-$theme-${size.width.toInt()}';
      testApp('both pages fit: $name', (tester) async {
        final core = FakeCore(
          inChinese: chinese,
          prefs: {
            ..._full(chinese: chinese),
            'theme': theme,
          },
        );
        core.replies['active_model'] = (_) =>
            ((FakeCore.samples['catalog']! as Json)['asr']! as List)[1];
        final desktop = await openApp(tester, core, size: size);
        final titles = [
          desktop.l('nav.aiInstructions'),
          desktop.l('nav.hotwords'),
        ];
        expect(titles, [cleanup, hotwords]);
        for (final (index, title) in titles.indexed) {
          await openPage(tester, title);
          await shoot(tester, '$name-$index-0');
          final list = find.byType(Scrollable).hitTestable().last;
          for (var part = 1; part < 7; part++) {
            await tester.drag(list, const Offset(0, -450));
            await tester.pump(_second);
            await shoot(tester, '$name-$index-$part');
          }
        }
        final page = tester.element(find.byType(HotwordsPage));
        final [custom, ...] = desktop.appRules;
        final [team, ...] = desktop.ownGroups;
        final [ours] = desktop.builtInGroups;
        final replacements = identified(
          desktop.prefs.list('textReplacements'),
          'replace',
        );
        for (final (index, editor) in [
          StyleEditor(style: desktop.styles[1]),
          StyleEditor(style: desktop.styles[4]),
          const StyleEditor(),
          RuleEditor(rule: custom),
          RuleEditor(rule: desktop.appRules[1]),
          const SelectionPromptEditor(),
          ReplacementEditor(rule: replacements.last),
          const BulkEditor(),
          WordEditor(id: team.key),
          WordEditor(id: ours.key),
          const NewGroup(),
          TransferEditor(name: team.name, words: team.words),
          const TransferEditor(),
        ].indexed) {
          unawaited(showEditor(page, editor));
          await tester.pump();
          await tester.pump(_second);
          await shoot(tester, '$name-editor-$index');
          await _tap(tester, _button(desktop.l('common.close')));
          expect(find.byType(EditorCard), findsNothing);
        }
      });
    }
  }

  test('a prompt has the same fingerprint as in earlier versions', () {
    expect(fingerprint(''), 'ztntfp');
    expect(fingerprint('Clean up the text.'), 'uz9wxz');
    expect(fingerprint('整理这段文字。'), '1xkccpf');
    expect(fingerprint('👋 你好'), '1gydqt0');
  });

  group('cleanup styles', () {
    testApp('a changed built-in prompt belongs to one language', (
      tester,
    ) async {
      final core = FakeCore();
      final desktop = await openApp(tester, core);
      Style clean() =>
          desktop.styles.firstWhere((style) => style.id == 'clean');
      await openPage(tester, 'AI cleanup');
      final chinese = clean().prompt;
      await _show(tester, _button('Edit Clean'));
      await _tap(tester, _button('Edit Clean'));
      await tester.enterText(_fields.last, 'My own prompt');
      await tester.pump();
      await shoot(tester, 'editor-builtin');
      await _tap(tester, find.text('Save'));
      expect(find.text('Edit “Clean”'), findsNothing);
      expect(core.argsOf('configure').single['patch'], {
        'promptPresets': [
          {
            'id': 'clean',
            'name': 'Clean',
            'systemPrompt': 'My own prompt',
            'builtin': true,
            'builtinPromptLanguage': 'zh-CN',
            'builtinPromptBaseHash': fingerprint(chinese),
          },
        ],
      });
      expect(find.text('Modified'), findsOneWidget);

      await _tap(tester, find.text('English'));
      expect(find.text('Modified'), findsNothing);
      expect(clean().prompt, isNot(anyOf('My own prompt', chinese)));

      // Our own prompt is not saved, so that it follows our updates.
      await _tap(tester, find.text('Chinese'));
      await _tap(tester, _button('Edit Clean'));
      await _tap(tester, find.text('Restore default'));
      await _tap(tester, find.text('Save'));
      expect(core.prefs['promptPresets'], isEmpty);
      expect(clean().prompt, chinese);
    });

    testApp('saving a prompt again settles an update of ours', (tester) async {
      final core = FakeCore(prefs: _full(chinese: false));
      final desktop = await openApp(tester, core);
      await openPage(tester, 'AI cleanup');
      await _show(tester, _button('Edit Clean'));
      expect(find.text('Built-in update available'), findsOneWidget);
      await _tap(tester, _button('Edit Clean'));
      await _tap(tester, find.text('Save'));
      expect(find.text('Built-in update available'), findsNothing);
      expect(find.text('Modified'), findsOneWidget);
      expect(desktop.styles[1].prompt, 'Mine');
    });

    testApp('closing an editor never loses a prompt without asking', (
      tester,
    ) async {
      final core = FakeCore();
      await openApp(tester, core);
      await openPage(tester, 'AI cleanup');
      await _show(tester, _button('New style'));
      await _tap(tester, _button('New style'));
      await tester.enterText(_fields.first, 'Notes');
      await tester.enterText(_fields.last, 'A long prompt');
      await tester.pump();

      final question = find.text('Discard your changes?');
      for (final close in <Future<void> Function()>[
        () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
        () => tester.tapAt(const Offset(5, 400)),
        () => tester.tap(_button('Close')),
      ]) {
        await close();
        await tester.pump(_second);
        expect(question, findsOneWidget);
        await _tap(tester, find.text('Cancel').last);
        expect(question, findsNothing);
        expect(find.text('A long prompt'), findsOneWidget);
      }

      // The core refuses, and the text is still there to save again.
      core.failures['configure'] = 'The disk is full';
      await _tap(tester, find.text('Save'));
      await shoot(tester, 'editor-refused');
      expect(find.text('The disk is full'), findsOneWidget);
      expect(find.text('A long prompt'), findsOneWidget);
      await _tap(tester, find.text('Save'));
      expect(find.text('New style'), findsNothing);
      final saved = (core.prefs['promptPresets']! as List).single as Json;
      expect(saved..remove('id'), {
        'name': 'Notes',
        'systemPrompt': 'A long prompt',
      });
      await tester.pump(const Duration(seconds: 10));
    });

    testApp('a template replaces only what it filled in itself', (
      tester,
    ) async {
      final core = FakeCore(prefs: _full(chinese: false));
      final desktop = await openApp(tester, core);
      final [light, clean, ...] = desktop.styles;
      await openPage(tester, 'AI cleanup');
      await _show(tester, _button('New style'));
      await _tap(tester, _button('New style'));
      Future<void> copy(String name) async {
        await _tap(tester, find.text('Copy from (optional)'));
        await _tap(tester, find.text(name).last);
      }

      String prompt() =>
          tester.widget<TextField>(_fields.last).controller!.text;
      await copy('Light (built in)');
      expect(prompt(), light.prompt);
      await copy('Clean (built in)');
      expect(prompt(), clean.prompt);
      await tester.enterText(_fields.last, 'Edited');
      await copy('Light (built in)');
      expect(find.text('Replace what you wrote?'), findsOneWidget);
      await _tap(tester, find.text('Cancel').last);
      expect(prompt(), 'Edited');
    });

    testApp('a shortcut chooses one style, and Escape only ends recording it', (
      tester,
    ) async {
      final core = FakeCore(prefs: _full(chinese: false));
      await openApp(tester, core);
      await openPage(tester, 'AI cleanup');
      await _show(tester, _button('Edit Clean'));
      await _tap(tester, _button('Edit Clean'));
      await _tap(tester, find.text('Not set').last);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(_second);
      expect(find.text('Edit “Clean”'), findsOneWidget);
      await _tap(tester, find.text('Not set').last);
      await tester.sendKeyEvent(LogicalKeyboardKey.f13);
      await tester.pump(_second);
      expect(core.argsOf('configure'), isEmpty);
      await _tap(tester, find.text('Save'));
      expect(core.prefs['presetShortcuts'], {
        'mail': 'ControlLeft+AltLeft+ShiftLeft+Digit1',
        'clean': 'F13',
      });
    });

    testApp('deleting a style asks, and frees what used it', (tester) async {
      final core = FakeCore(prefs: _full(chinese: false));
      final desktop = await openApp(tester, core);
      final mail = desktop.styles.firstWhere((style) => style.id == 'mail');
      await openPage(tester, 'AI cleanup');
      await _show(tester, _button('Edit ${mail.name}'));
      await _tap(tester, _button('Edit ${mail.name}'));
      await _tap(tester, find.text('Delete'));
      expect(core.argsOf('configure'), isEmpty);
      await _tap(tester, find.text('Delete').last);
      expect(core.prefs['activePresetId'], 'clean');
      expect(core.prefs['presetShortcuts'], {'light': 'F13'});
      expect(desktop.styles.map((style) => style.id), isNot(contains('mail')));
      // A backup cannot be restored when this is there but empty.
      expect(desktop.appRules.first, isNot(contains('presetId')));
      expect(find.text(mail.name), findsNothing);
    });
  });

  group('app rules', () {
    testApp('two changes in a row are both saved, the last one on top', (
      tester,
    ) async {
      final core = FakeCore();
      final desktop = await openApp(tester, core);
      await openPage(tester, 'AI cleanup');
      await _show(tester, find.text('Outlook'));
      await tester.pump(_second);
      // The core takes a while to answer the first.
      final gate = Completer<void>();
      core.replies['configure'] = (args) async {
        final patch = args['patch']! as Json;
        await gate.future;
        return {...core.prefs..addAll(patch)};
      };
      Finder toggle(String name) => find.byWidgetPredicate(
        (widget) => widget is Switch && widget.semanticLabel == name,
      );
      await tester.tap(toggle('Teams'));
      await tester.pump();
      await tester.tap(toggle('Outlook'));
      await tester.pump();
      gate.complete();
      await tester.pump(_second);
      expect(
        [
          for (final rule in desktop.appRules)
            if (rule['enabled'] == true) rule['id'],
        ],
        ['outlook', 'teams'],
      );
      expect(desktop.appRules.first['id'], 'outlook');
    });

    testApp('the active app is asked for after the countdown', (tester) async {
      final core = FakeCore();
      final desktop = await openApp(tester, core);
      await openPage(tester, 'AI cleanup');
      await _show(tester, _button('New rule'));
      await _tap(tester, _button('New rule'));
      await tester.enterText(_fields.first, 'Reader');

      Future<void> detect(Json app) async {
        core.replies['active_app'] = (_) => app;
        await _tap(tester, find.text('Detect active app'));
        for (var second = 0; second < 5; second++) {
          await tester.pump(_second);
        }
      }

      await detect({'bundleId': 'io.github.samuelhe52.offhand'});
      expect(find.textContaining('Offhand was still in front'), findsOneWidget);
      await detect({
        'bundleId': 'com.example.reader',
        'processName': 'Reader',
        'windowTitle': 'A book',
      });
      expect(find.text('Found: com.example.reader (A book)'), findsOneWidget);
      await shoot(tester, 'editor-rule');
      await _tap(tester, find.text('Add'));
      expect(desktop.appRules.first, {
        'id': startsWith('custom_'),
        'appId': startsWith('custom_'),
        'builtin': false,
        'enabled': true,
        'name': 'Reader',
        'matcher': {
          'processNames': ['com.example.reader'],
        },
        'promptAppend': '',
      });

      // Closing the editor stops the countdown.
      core.calls.clear();
      await _tap(tester, _button('New rule'));
      await _tap(tester, find.text('Detect active app'));
      await _tap(tester, _button('Close'));
      await tester.pump(const Duration(seconds: 10));
      expect(core.argsOf('active_app'), isEmpty);
    });

    testApp('a built-in rule can use the normal style', (tester) async {
      final core = FakeCore();
      final desktop = await openApp(tester, core);
      await openPage(tester, 'AI cleanup');
      await _show(tester, find.text('Teams'));
      await _tap(tester, find.text('Teams'));
      await _tap(tester, find.text('Clean').last);
      await _tap(tester, find.text('The style I normally use').last);
      await _tap(tester, find.text('Save rule'));
      expect(desktop.appRules.first['id'], 'teams');
      expect(desktop.appRules.first, isNot(contains('presetId')));
      await _tap(tester, find.text('Teams'));
      expect(find.text('The style I normally use'), findsOneWidget);
      await _tap(tester, find.text('Restore default'));
      await _tap(tester, find.text('Save rule'));
      expect(desktop.appRules.first['presetId'], 'clean');
    });
  });

  group('order', () {
    List<String> replaced(FakeCore core) => [
      for (final rule in core.prefs['textReplacements']! as List)
        '${(rule as Json)['from']}',
    ];
    const rules = {
      'textReplacements': [
        {'from': 'one', 'to': '1'},
        {'id': 'same', 'from': 'two', 'to': '2'},
        {'id': 'same', 'from': 'three', 'to': '3'},
      ],
    };

    testApp('a dragged row stays where it was dropped', (tester) async {
      final core = FakeCore(prefs: rules);
      await openApp(tester, core);
      await openPage(tester, 'AI cleanup');
      await _show(tester, find.text('three'));
      await tester.drag(
        find.byType(Scrollable).hitTestable().last,
        const Offset(0, -400),
      );
      await tester.pump(_second);
      await _tap(tester, _button('Reorder').hitTestable().last);
      await shoot(tester, 'sorting');

      Future<void> drag() async {
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('one')),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(_second);
        for (var step = 0; step < 10; step++) {
          await gesture.moveBy(const Offset(0, 16));
          await tester.pump(const Duration(milliseconds: 50));
        }
        await shoot(tester, 'dragging');
        await gesture.up();
        await tester.pump();
        await tester.pump(_second);
      }

      double y(String text) => tester.getCenter(find.text(text)).dy;

      final gate = Completer<void>();
      core.replies['configure'] = (args) async {
        await gate.future;
        return {...core.prefs..addAll(args['patch']! as Json)};
      };
      await drag();
      expect(y('three'), lessThan(y('one')));
      expect(y('two'), lessThan(y('three')));
      gate.complete();
      await tester.pump(_second);
      expect(replaced(core), ['two', 'three', 'one']);
      expect(y('three'), lessThan(y('one')));

      // A refused order goes back.
      core.replies.remove('configure');
      core.failures['configure'] = 'The disk is full';
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('one')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(_second);
      for (var step = 0; step < 10; step++) {
        await gesture.moveBy(const Offset(0, -16));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await gesture.up();
      await tester.pump(_second);
      await tester.pump(_second);
      expect(replaced(core), ['two', 'three', 'one']);
      expect(y('three'), lessThan(y('one')));
      await tester.pump(const Duration(seconds: 10));
    });

    testApp('the arrow keys keep moving the same row', (tester) async {
      final core = FakeCore(prefs: rules);
      await openApp(tester, core);
      await openPage(tester, 'AI cleanup');
      await _show(tester, find.text('three'));
      await _tap(tester, _button('Reorder').hitTestable().last);
      final handle = find.descendant(
        of: find.ancestor(
          of: find.text('one'),
          matching: find.byType(DecorationListItem),
        ),
        matching: find.byType(SortHandle),
      );
      Focus.of(
        tester.element(
          find.descendant(of: handle, matching: find.byType(GlyphIcon)),
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump(_second);
      for (var step = 0; step < 2; step++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(_second);
      }
      expect(replaced(core), ['two', 'three', 'one']);
    });
  });

  group('text replacement', () {
    testApp('the same text cannot be replaced twice', (tester) async {
      final core = FakeCore(prefs: _full(chinese: false));
      await openApp(tester, core);
      await openPage(tester, 'AI cleanup');
      await _show(tester, _button('Add'));
      await _tap(tester, _button('Add'));
      await tester.enterText(_fields.first, ' offhand ');
      await tester.pump(_second);
      expect(
        find.textContaining('This text already has a replacement'),
        findsOneWidget,
      );
      await shoot(tester, 'editor-replacement');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(_second);
      expect(core.argsOf('configure'), isEmpty);
    });

    testApp('many lines change old rules and add new ones', (tester) async {
      final core = FakeCore(prefs: _full(chinese: false));
      await openApp(tester, core);
      await openPage(tester, 'AI cleanup');
      await _show(tester, _button('Bulk'));
      await _tap(tester, _button('Bulk'));
      await shoot(tester, 'editor-bulk');
      await tester.enterText(
        _fields,
        'offhand => Offhand, the app\r\num\nnew，old\nnew\tnewer\n\n, nothing',
      );
      await tester.pump();
      await _tap(tester, find.text('Import'));
      expect(find.text('1 rules added, 1 updated'), findsOneWidget);
      expect(
        [
          for (final rule in core.prefs['textReplacements']! as List)
            ((rule as Json)['from'], rule['to'], rule['enabled']),
        ],
        [
          ('offhand', 'Offhand, the app', true),
          ('um', '', false),
          (
            'the address of our office in the city',
            '1200 Example Street, Building 4, Floor 21, Example City 94000',
            null,
          ),
          ('new', 'newer', true),
        ],
      );
      await tester.pump(const Duration(seconds: 10));
    });
  });

  testApp('the shortest speech is a whole number from 0 to 300', (
    tester,
  ) async {
    final core = FakeCore();
    await openApp(tester, core);
    await openPage(tester, 'AI cleanup');
    final field = find.byType(TextField);
    Future<void> type(String text) async {
      await tester.enterText(field, text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(_second);
    }

    await type('7.6');
    expect(core.prefs['aiMinDurationSec'], 8);
    await type('900');
    expect(core.prefs['aiMinDurationSec'], 300);
    await type('many');
    expect(find.text('300'), findsOneWidget);
    await type('');
    expect(core.prefs['aiMinDurationSec'], 0);
    expect(find.text('0'), findsOneWidget);
  });

  group('hotwords', () {
    testApp('Return adds words, but not while one is being composed', (
      tester,
    ) async {
      final core = FakeCore();
      final desktop = await openApp(tester, core);
      await openPage(tester, 'Hotwords');
      await _tap(tester, _button('New category'));
      await tester.enterText(_fields.last, 'Work');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(_second);
      await tester.pump(_second);

      final field = _fields.last;
      await tester.showKeyboard(field);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'nihao',
          selection: TextSelection.collapsed(offset: 5),
          composing: TextRange(start: 0, end: 5),
        ),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(_second);
      expect(desktop.ownGroups.single.words, isEmpty);

      await tester.enterText(field, '你好，Offhand, Offhand\nFlutter');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(_second);
      expect(desktop.ownGroups.single.words, ['你好', 'Offhand', 'Flutter']);
      expect(desktop.ownGroups.single.active, isFalse);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    });

    testApp('built-in words remember what was added and taken away', (
      tester,
    ) async {
      final core = FakeCore(
        prefs: {
          'builtinSetActive': {'ai': true},
        },
      );
      final desktop = await openApp(tester, core);
      final before = desktop.builtInGroups.single;
      expect(before.modified, isFalse);
      await openPage(tester, 'Hotwords');
      await _tap(tester, find.text('AI terms'));
      await tester.enterText(_fields.last, 'Offhand');
      await _tap(tester, find.text('Add'));
      final [gone, ...rest] = before.words;
      await tester.tap(
        find
            .descendant(
              of: find.widgetWithText(Chip, gone),
              matching: find.byType(GlyphIcon),
            )
            .first,
      );
      await tester.pump(_second);
      expect(core.prefs['builtinSetWords'], {
        'ai': [...rest, 'Offhand'],
      });
      expect(core.prefs['builtinSetExtraWords'], {
        'ai': ['Offhand'],
      });
      expect(desktop.activeWords, {...rest, 'Offhand'});

      await _tap(tester, find.text('Restore default'));
      expect(desktop.builtInGroups.single.modified, isTrue);
      await _tap(tester, find.text('Confirm reset'));
      expect(desktop.builtInGroups.single.words, before.words);
      expect(desktop.builtInGroups.single.active, isTrue);
    });

    testApp('words go in and out through files', (tester) async {
      final core = FakeCore(prefs: _full(chinese: false));
      final desktop = await openApp(tester, core);
      core.replies['read_words'] = (_) =>
          'Flutter\r\nDart，Flutter\nColleague 1';
      answer(
        tester,
        'offhand/files',
        (call) => call.method == 'open'
            ? ['/Users/someone/Desktop/Tools.TXT']
            : '/Users/someone/Desktop/words.txt',
      );
      await openPage(tester, 'Hotwords');
      await _show(tester, _button('Import hotwords'));
      await _tap(tester, _button('Import hotwords'));
      expect(core.argsOf('read_words').single, {
        'path': '/Users/someone/Desktop/Tools.TXT',
      });
      expect(find.text('Tools'), findsOneWidget);
      await shoot(tester, 'editor-import');
      await _tap(tester, find.widgetWithText(FilledButton, 'Import hotwords'));
      expect(desktop.ownGroups.first.name, 'Tools');
      expect(desktop.ownGroups.first.words, ['Flutter', 'Dart', 'Colleague 1']);
      expect(desktop.ownGroups.first.active, isFalse);

      await _tap(tester, _button('Import hotwords'));
      expect(
        find.text('A category with this name already exists.'),
        findsOneWidget,
      );
      await _tap(tester, find.text('Category'));
      await shoot(tester, 'menu');
      await _tap(tester, find.textContaining('former colleagues (260)').last);
      await _tap(tester, find.widgetWithText(FilledButton, 'Import hotwords'));
      expect(desktop.ownGroups[1].words, hasLength(262));
      expect(desktop.ownGroups[1].active, isTrue);

      await _tap(tester, _button('Export hotwords'));
      await _tap(tester, find.widgetWithText(FilledButton, 'Export hotwords'));
      expect(core.argsOf('write_words').single, {
        'path': '/Users/someone/Desktop/words.txt',
        'text': '${desktop.ownGroups[1].words.join('\n')}\n',
      });
      await tester.pump(const Duration(seconds: 10));
    });

    testApp('an old answer about the voice engine is not shown', (
      tester,
    ) async {
      final models = [
        for (final model
            in (FakeCore.samples['catalog']! as Json)['asr']! as List)
          model as Json,
      ];
      final core = FakeCore(prefs: {'workMode': 'cloud_api'});
      final answers = [Completer<Object?>(), Completer<Object?>()];
      var asked = 0;
      core.replies['active_model'] = (_) => answers[asked++].future;
      final desktop = await openApp(tester, core);
      await openPage(tester, 'Hotwords');
      // The recording that just ended may have changed the connection.
      core.send('history-changed', null);
      await tester.pump(_second);
      expect(asked, 2, reason: '${desktop.historyVersion}');
      answers[1].complete(
        models.firstWhere((model) => model['id'] == 'qwen3-asr-flash'),
      );
      await tester.pump(_second);
      answers[0].complete(
        models.firstWhere((model) => model['id'] == 'whisper-1'),
      );
      await tester.pump(_second);
      expect(
        find.textContaining('receives your hotwords with every recording'),
        findsOneWidget,
      );
      await _tap(tester, find.text('Compare how services treat hotwords'));
      await shoot(tester, 'table');
    });
  });
}
