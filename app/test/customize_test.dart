import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/app_page.dart';
import 'package:offhand/core.dart';
import 'package:offhand/customize/lists.dart';
import 'package:offhand/customize/prompts.dart';
import 'package:offhand/customize/rules.dart';
import 'package:offhand/customize/styles.dart';
import 'package:offhand/customize/text.dart';
import 'package:offhand/customize/word_editor.dart';
import 'package:offhand/customize/words.dart';
import 'package:offhand/editor.dart';
import 'package:offhand/rows.dart';
import 'package:offhand/shell/panel.dart';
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
  'aiPromptAppend':
      'Use British spelling.\n\nKeep product names in English. ' * 6,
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

/// The button with this label for screen readers.
/// The row that replaces [text].
Finder _replacement(String text) => find.textContaining('$text  →  ');

Finder _button(String tooltip) => find.byWidgetPredicate(
  (widget) => widget is IconButton && widget.tooltip == tooltip,
);

/// The text fields of the open editor.
final _fields = find.descendant(
  of: find.byType(EditorPanel),
  matching: find.byType(TextField),
);

void main() {
  for (final chinese in [false, true]) {
    for (final (theme, size, scale) in [
      ('light', const Size(1120, 768), 1.0),
      // The least room there can be.
      ('dark', const Size(800, 600), 1.4),
    ]) {
      final name = '${chinese ? 'zh' : 'en'}-$theme';
      testApp('every card fits: $name', (tester) async {
        final core = FakeCore(
          inChinese: chinese,
          prefs: {
            ..._full(chinese: chinese),
            'theme': theme,
            'interfaceScale': scale,
          },
        );
        core.replies['active_model'] = (_) =>
            ((FakeCore.samples['catalog']! as Json)['asr']! as List)[1];
        final desktop = await openApp(tester, core, size: size);
        for (final page in [AppPage.ai, AppPage.rules, AppPage.words]) {
          await openPage(tester, page);
          final position = tester.state<ScrollableState>(list).position;
          for (var part = 0; ; part++) {
            await shoot(tester, 'full-$name-${page.name}-$part');
            if (position.extentAfter == 0) break;
            position.jumpTo(
              math.min(position.pixels + 450, position.maxScrollExtent),
            );
            await settle(tester);
          }
        }
        final page = tester.element(list);
        final [custom, ...] = desktop.appRules;
        final replacements = identified(
          desktop.prefs.list('textReplacements'),
          'replace',
        );
        for (final (index, editor) in [
          StyleEditor(style: desktop.styles[1]),
          StyleEditor(style: desktop.styles[4]),
          const StyleEditor(),
          const EveryStyleEditor(),
          RuleEditor(rule: custom),
          RuleEditor(rule: desktop.appRules[1]),
          ReplacementEditor(rule: replacements.last),
          const BulkEditor(),
          const NewGroup(),
        ].indexed) {
          unawaited(showPanel<void>(page, editor));
          await settle(tester);
          await shoot(tester, 'card-$name-$index');
          await closePanel(tester);
          expect(find.byType(EditorPanel), findsNothing);
        }

        core.replies['read_words'] = (_) => 'Fern\nMoss';
        answer(tester, 'offhand/files', (_) => ['/tmp/Plants.txt']);
        final importButton = _button(desktop.t('Import words', '导入词语'));
        await tap(tester, await reach(tester, importButton));
        await shoot(tester, 'words-$name-import');
        await tap(tester, find.text(desktop.l('common.cancel')));
        await tap(tester, _button(desktop.t('Export words', '导出词语')));
        await shoot(tester, 'words-$name-export');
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
      await openPage(tester, AppPage.ai);
      final chinese = clean().prompt;
      await tap(tester, await reach(tester, _button('Edit Clean')));
      await tester.enterText(_fields.last, 'My own prompt');
      await tester.pump();
      await shoot(tester, 'editor-builtin');
      await tap(tester, find.text('Save'));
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

      Future<void> language(String from, String to) async {
        await tap(tester, await reach(tester, find.text(from)));
        await tap(tester, find.text(to).last);
      }

      await language('Chinese', 'English');
      expect(find.text('Modified'), findsNothing);
      expect(clean().prompt, isNot(anyOf('My own prompt', chinese)));

      // Our own prompt is not saved, so that it follows our updates.
      await language('English', 'Chinese');
      await tap(tester, await reach(tester, _button('Edit Clean')));
      await tap(tester, find.byType(RestoreButton));
      await tap(tester, find.text('Save'));
      expect(core.prefs['promptPresets'], isEmpty);
      expect(clean().prompt, chinese);
    });

    testApp('instructions for every style can be written and cleared', (
      tester,
    ) async {
      final core = FakeCore();
      await openApp(tester, core);
      await openPage(tester, AppPage.ai);
      final edit = _button('Edit For every style');
      await tap(tester, await reach(tester, edit));
      await tester.enterText(_fields, ' British spelling.\nNo emoji. ');
      await tester.pump();
      await tap(tester, find.text('Save'));
      expect(find.byType(EditorPanel), findsNothing);
      expect(core.prefs['aiPromptAppend'], 'British spelling.\nNo emoji.');
      expect(find.text('British spelling. No emoji.'), findsOneWidget);

      await tap(tester, edit);
      await tester.enterText(_fields, '');
      await tester.pump();
      await tap(tester, find.text('Save'));
      expect(core.prefs['aiPromptAppend'], '');
      expect(find.text('British spelling. No emoji.'), findsNothing);
    });

    testApp('saving a prompt again settles an update of ours', (tester) async {
      final core = FakeCore(prefs: _full(chinese: false));
      final desktop = await openApp(tester, core);
      await openPage(tester, AppPage.ai);
      await reach(tester, _button('Edit Clean'));
      expect(find.text('Update available'), findsOneWidget);
      await tap(tester, _button('Edit Clean'));
      await tap(tester, find.text('Save'));
      expect(find.text('Update available'), findsNothing);
      expect(find.text('Modified'), findsOneWidget);
      expect(desktop.styles[1].prompt, 'Mine');
    });

    testApp('closing an editor never loses a prompt without asking', (
      tester,
    ) async {
      final core = FakeCore();
      await openApp(tester, core);
      await openPage(tester, AppPage.ai);
      await tap(tester, await reach(tester, _button('New style')));
      await tester.enterText(_fields.first, 'Notes');
      await tester.enterText(_fields.last, 'A long prompt');
      await tester.pump();

      final question = find.text('Discard your changes?');
      for (final close in <Future<void> Function()>[
        () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
        () => tester.tapAt(const Offset(400, 400)),
        () => tester.tap(_button('Close')),
      ]) {
        await close();
        await tester.pump(_second);
        expect(question, findsOneWidget);
        await tap(tester, find.text('Cancel').last);
        expect(question, findsNothing);
        expect(find.text('A long prompt'), findsOneWidget);
      }

      // The core refuses, and the text is still there to save again.
      core.failures['configure'] = 'The disk is full';
      await tap(tester, find.text('Save'));
      await shoot(tester, 'editor-refused');
      expect(find.text('The disk is full'), findsOneWidget);
      expect(find.text('A long prompt'), findsOneWidget);
      await tap(tester, find.text('Save'));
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
      await openPage(tester, AppPage.ai);
      await tap(tester, await reach(tester, _button('New style')));
      Future<void> copy(String name) async {
        await tap(tester, find.text('Copy from'));
        await tap(tester, find.text(name).last);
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
      await tap(tester, find.text('Cancel').last);
      expect(prompt(), 'Edited');
    });

    testApp('a shortcut chooses one style, and Escape only ends recording it', (
      tester,
    ) async {
      final core = FakeCore(
        prefs: {..._full(chinese: false), 'shortcutHandsFree': 'AltRight'},
      );
      await openApp(tester, core);
      await openPage(tester, AppPage.ai);
      await tap(tester, await reach(tester, _button('Edit Clean')));
      await tap(tester, find.text('Not set').last);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(_second);
      expect(find.text('Edit “Clean”'), findsOneWidget);
      await tap(tester, find.text('Not set').last);
      await tester.sendKeyEvent(LogicalKeyboardKey.altRight);
      await tester.pump(_second);
      expect(
        find.textContaining('is already used by Start and stop.'),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.f13);
      await tester.pump(_second);
      expect(find.text('No longer for Light.'), findsOneWidget);
      expect(core.argsOf('configure'), isEmpty);
      await tap(tester, find.text('Save'));
      expect(core.prefs['presetShortcuts'], {
        'mail': 'ControlLeft+AltLeft+ShiftLeft+Digit1',
        'clean': 'F13',
      });
    });

    testApp('deleting a style asks, and frees what used it', (tester) async {
      final core = FakeCore(prefs: _full(chinese: false));
      final desktop = await openApp(tester, core);
      final mail = desktop.styles.firstWhere((style) => style.id == 'mail');
      await openPage(tester, AppPage.ai);
      await tap(tester, await reach(tester, _button('Edit ${mail.name}')));
      await tap(tester, find.text('Delete'));
      expect(core.argsOf('configure'), isEmpty);
      await tap(tester, find.text('Delete').last);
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
      await openPage(tester, AppPage.rules);
      await reach(tester, find.text('Outlook'));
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
      await openPage(tester, AppPage.rules);
      await tap(tester, await reach(tester, _button('New rule')));
      await tester.enterText(_fields.first, 'Reader');

      Future<void> detect(Json app) async {
        core.replies['active_app'] = (_) => app;
        await tap(tester, find.text('Detect the app I switch to'));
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
      expect(find.text('com.example.reader'), findsOneWidget);
      await shoot(tester, 'editor-rule');
      await tap(tester, find.text('Save'));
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
      await tap(tester, _button('New rule'));
      await tap(tester, find.text('Detect the app I switch to'));
      await closePanel(tester);
      await tester.pump(const Duration(seconds: 10));
      expect(core.argsOf('active_app'), isEmpty);
    });

    testApp('a built-in rule can use the normal style', (tester) async {
      final core = FakeCore();
      final desktop = await openApp(tester, core);
      await openPage(tester, AppPage.rules);
      await tap(tester, await reach(tester, find.text('Teams')));
      await tap(tester, find.text('Clean').last);
      await tap(tester, find.text('My usual style').last);
      await tap(tester, find.text('Save'));
      expect(desktop.appRules.first['id'], 'teams');
      expect(desktop.appRules.first, isNot(contains('presetId')));
      await tap(tester, find.text('Teams'));
      expect(find.text('My usual style'), findsOneWidget);
      await tap(tester, find.byType(RestoreButton));
      await tap(tester, find.text('Save'));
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
      await openPage(tester, AppPage.words);
      await tap(
        tester,
        await reach(tester, _button('Reorder').hitTestable().last),
      );
      await shoot(tester, 'sorting');

      Future<void> drag() async {
        final gesture = await tester.startGesture(
          tester.getCenter(_replacement('one')),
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

      double y(String text) => tester.getCenter(_replacement(text)).dy;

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
        tester.getCenter(_replacement('one')),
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
      await openPage(tester, AppPage.words);
      await tap(
        tester,
        await reach(tester, _button('Reorder').hitTestable().last),
      );
      final handle = find.descendant(
        of: find.ancestor(
          of: _replacement('one'),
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
      await openPage(tester, AppPage.words);
      await tap(tester, await reach(tester, _button('Add')));
      await tester.enterText(_fields.first, ' offhand ');
      await tester.pump(_second);
      expect(find.text('Already in the list'), findsOneWidget);
      await shoot(tester, 'editor-replacement');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(_second);
      expect(core.argsOf('configure'), isEmpty);
    });

    testApp('many lines change old rules and add new ones', (tester) async {
      final core = FakeCore(prefs: _full(chinese: false));
      await openApp(tester, core);
      await openPage(tester, AppPage.words);
      await tap(tester, await reach(tester, _button('Add several')));
      await shoot(tester, 'editor-bulk');
      await tester.enterText(
        _fields,
        'offhand => Offhand, the app\r\num\nnew，old\nnew\tnewer\n\n, nothing',
      );
      await tester.pump();
      await tap(tester, find.widgetWithText(FilledButton, 'Add'));
      expect(find.text('1 added, 1 changed'), findsOneWidget);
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

  group('hotwords', () {
    testApp('Return adds words, but not while one is being composed', (
      tester,
    ) async {
      final core = FakeCore();
      final desktop = await openApp(tester, core);
      await openPage(tester, AppPage.words);
      await tap(tester, _button('New group'));
      await tester.enterText(_fields.first, 'Work');
      await tester.pump();
      await tap(tester, find.text('Save'));
      expect(desktop.ownGroups.single.active, isFalse);

      final field = find.byType(TextField).first;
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
      expect(desktop.ownGroups.single.active, isTrue);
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
      await openPage(tester, AppPage.words);
      final [gone, ...rest] = before.words;
      final field = find.byType(TextField).first;
      await tester.enterText(field, 'Offhand');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(_second);
      // The newest comes first. A click on a word itself does nothing.
      await tap(tester, find.text('Offhand'));
      expect(desktop.activeWords, contains('Offhand'));
      await tap(tester, find.text('Show all ${before.words.length + 1}'));
      await tap(
        tester,
        await reach(tester, find.bySemanticsLabel('Delete $gone')),
      );
      await tester.pump(_second);
      expect(core.prefs['builtinSetWords'], {
        'ai': [...rest, 'Offhand'],
      });
      expect(core.prefs['builtinSetExtraWords'], {
        'ai': ['Offhand'],
      });
      expect(desktop.activeWords, {...rest, 'Offhand'});

      await tap(tester, await reach(tester, _button('Restore original')));
      expect(desktop.builtInGroups.single.modified, isTrue);
      await tap(tester, find.text('Restore'));
      expect(desktop.builtInGroups.single.words, before.words);
      expect(desktop.builtInGroups.single.active, isTrue);
    });

    testApp('a long group shows its first rows until asked for more', (
      tester,
    ) async {
      await openApp(tester, FakeCore(prefs: _full(chinese: false)));
      await openPage(tester, AppPage.words);
      Set<double> rows() => {
        for (final word in find.textContaining('Colleague ').evaluate())
          tester.getTopLeft(find.byWidget(word.widget)).dy,
      };
      expect(rows(), hasLength(3));
      final more = find.text('Show all 260');
      // The button stands at the end of the last row.
      expect(tester.getCenter(more).dy, closeTo(rows().reduce(math.max), 12));
      await tap(tester, more);
      expect(rows().length, greaterThan(20));
      await tap(tester, await reach(tester, find.text('Collapse')));
      expect(rows(), hasLength(3));
    });

    testApp('what is typed is added when the person clicks elsewhere', (
      tester,
    ) async {
      final desktop = await openApp(tester, FakeCore());
      await openPage(tester, AppPage.words);
      await tester.enterText(find.byType(TextField).first, 'Offhand');
      await tester.pump();
      await openPage(tester, AppPage.home);
      expect(desktop.builtInGroups.single.words, contains('Offhand'));
    });

    testApp('a click elsewhere leaves a word that is being composed', (
      tester,
    ) async {
      final desktop = await openApp(tester, FakeCore());
      await openPage(tester, AppPage.words);
      final before = desktop.builtInGroups.single.words;
      final field = find.byType(TextField).first;
      await tester.showKeyboard(field);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'ni hao',
          selection: TextSelection.collapsed(offset: 6),
          composing: TextRange(start: 0, end: 6),
        ),
      );
      await tester.pump();
      await tap(tester, find.text('Words'));
      expect(desktop.builtInGroups.single.words, before);
      expect(tester.widget<TextField>(field).controller!.text, 'ni hao');
    });

    testApp('Tab adds what is typed', (tester) async {
      final desktop = await openApp(tester, FakeCore());
      await openPage(tester, AppPage.words);
      await tester.enterText(find.byType(TextField).first, 'Offhand');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await settle(tester);
      expect(desktop.builtInGroups.single.words, contains('Offhand'));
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
      await openPage(tester, AppPage.words);
      await tap(tester, await reach(tester, _button('Import words')));
      expect(core.argsOf('read_words').single, {
        'path': '/Users/someone/Desktop/Tools.TXT',
      });
      expect(find.text('Tools'), findsOneWidget);
      await shoot(tester, 'editor-import');
      await tap(tester, find.widgetWithText(TextButton, 'Import'));
      expect(desktop.ownGroups.first.name, 'Tools');
      expect(desktop.ownGroups.first.words, ['Flutter', 'Dart', 'Colleague 1']);
      expect(desktop.ownGroups.first.active, isTrue);

      await tap(tester, _button('Import words'));
      // The file is named like the group it went into before.
      await tap(tester, find.text('Tools (3)').last);
      await tap(tester, find.textContaining('former colleagues (260)').last);
      await shoot(tester, 'words-import-existing');
      await tap(tester, find.widgetWithText(TextButton, 'Import'));
      expect(desktop.ownGroups[1].words, hasLength(262));
      expect(desktop.ownGroups[1].active, isTrue);

      await tap(tester, _button('Export words'));
      await tap(tester, find.text('All active words'));
      expect(core.argsOf('write_words').single, {
        'path': '/Users/someone/Desktop/words.txt',
        'text': '${desktop.activeWords.join('\n')}\n',
      });
      await tester.pump(const Duration(seconds: 10));
    });

    testApp('a new group needs a distinct name and survives a failed import', (
      tester,
    ) async {
      final core = FakeCore(
        prefs: {
          'customHotwordThemes': [
            {
              'id': 'garden',
              'name': 'Garden',
              'words': ['Fern'],
            },
          ],
        },
      )..replies['read_words'] = (_) => 'Moss';
      final desktop = await openApp(tester, core);
      await openPage(tester, AppPage.words);
      answer(tester, 'offhand/files', (_) => ['/tmp/Plants.txt']);
      await tap(tester, _button('Import words'));
      final name = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      final submit = find.widgetWithText(TextButton, 'Import');
      await tester.enterText(name, '   ');
      await tester.pump();
      expect(tester.widget<TextButton>(submit).onPressed, isNull);
      await tester.enterText(name, ' garden ');
      await settle(tester);
      expect(
        find.text('There is a group with this name already'),
        findsOneWidget,
      );
      await shoot(tester, 'words-import-duplicate');
      expect(tester.widget<TextButton>(submit).onPressed, isNull);
      await tester.enterText(name, 'Woods');
      await settle(tester);
      await tap(tester, find.text('Cancel'));
      expect(find.text('Discard your changes?'), findsOneWidget);
      await tap(tester, find.text('Cancel').last);
      expect(find.text('Woods'), findsOneWidget);
      core.failures['configure'] = 'Not saved';
      await tap(tester, submit);
      expect(find.text('Not saved'), findsOneWidget);
      expect(find.text('Woods'), findsOneWidget);
      expect(desktop.hasGroupNamed('Woods'), isFalse);
      await tap(tester, submit);
      expect(desktop.ownGroups.first.name, 'Woods');
      expect(desktop.ownGroups.first.words, ['Moss']);
      expect(core.argsOf('read_words'), hasLength(1));
    });

    testApp('an inactive built-in group can be exported on its own', (
      tester,
    ) async {
      final core = FakeCore(
        prefs: {
          'customHotwordThemes': [
            {'id': 'empty', 'name': 'Empty', 'words': <String>[]},
          ],
        },
      );
      final desktop = await openApp(tester, core);
      final builtIn = desktop.builtInGroups.single;
      await openPage(tester, AppPage.words);
      String? path;
      answer(tester, 'offhand/files', (_) => path);
      final menu = find.byType(PopupMenu);
      Finder item(String label) =>
          find.descendant(of: menu, matching: find.text(label));
      await tap(tester, _button('Export words'));
      expect(item('Empty'), findsNothing);
      await tap(tester, item('All active words'));
      expect(menu, findsOneWidget);
      await tap(tester, item(builtIn.name));
      expect(core.argsOf('write_words'), isEmpty);
      path = '/tmp/Words.txt';
      await tap(tester, _button('Export words'));
      await tap(tester, item(builtIn.name));
      expect(core.argsOf('write_words').single, {
        'path': path,
        'text': '${builtIn.words.join('\n')}\n',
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
      await openPage(tester, AppPage.words);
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
      expect(find.byType(WarningRow), findsNothing);
    });
  });
}
