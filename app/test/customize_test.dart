import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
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
import 'package:offhand/shell/panel.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app.dart';
import 'fake_core.dart';

const _second = Duration(seconds: 1);

/// A profile in which everything is in use and long.
Json _full({bool chinese = false}) => {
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
  testLayout('every card fits', (tester, layout) async {
    final chinese = layout.inChinese;
    final core = FakeCore(
      inChinese: chinese,
      prefs: {
        ..._full(chinese: chinese),
        ...layout.prefs,
      },
    );
    core.replies['active_model'] = (_) =>
        ((FakeCore.samples['catalog']! as Json)['asr']! as List)[1];
    final desktop = await openApp(tester, core, size: layout.size);
    for (final page in [AppPage.ai, AppPage.rules, AppPage.words]) {
      await openPage(tester, page);
      await look(tester, 'full-$layout-${page.name}');
    }
    final page = tester.element(list);
    final replacements = identified(
      desktop.prefs.list('textReplacements'),
      'replace',
    );
    for (final (index, editor) in [
      StyleEditor(style: desktop.styles[1]),
      StyleEditor(style: desktop.styles[4]),
      const StyleEditor(),
      const EveryStyleEditor(),
      RuleEditor(rule: desktop.appRules[0]),
      RuleEditor(rule: desktop.appRules[1]),
      ReplacementEditor(rule: replacements.last),
      const BulkEditor(),
      const NewGroup(),
    ].indexed) {
      unawaited(showPanel<void>(page, editor));
      await settle(tester);
      await shoot(tester, 'card-$layout-$index');
      await closePanel(tester);
      expect(find.byType(EditorPanel), findsNothing);
    }

    core.replies['read_words'] = (_) => 'Fern\nMoss';
    answer(tester, 'offhand/files', (_) => ['/tmp/Plants.txt']);
    final importButton = _button(desktop.t('Import words', '导入词语'));
    await tap(tester, await reach(tester, importButton));
    await shoot(tester, 'words-$layout-import');
    await tap(tester, find.text(desktop.l('common.cancel')));
    await tap(tester, _button(desktop.t('Export words', '导出词语')));
    await shoot(tester, 'words-$layout-export');
  });

  test('a prompt has the same fingerprint as in earlier versions', () {
    expect(fingerprint(''), 'ztntfp');
    expect(fingerprint('Clean up the text.'), 'uz9wxz');
    expect(fingerprint('整理这段文字。'), '1xkccpf');
    expect(fingerprint('👋 你好'), '1gydqt0');
  });

  group('cleanup styles', () {
    testApp('a changed prompt belongs to one language', (tester) async {
      final core = FakeCore();
      final desktop = await openApp(tester, core);
      Style clean() =>
          desktop.styles.firstWhere((style) => style.id == 'clean');
      await openPage(tester, AppPage.ai);
      final chinese = clean().prompt;
      await tap(tester, await reach(tester, _button('Edit Clean')));
      await type(tester, _fields.last, 'My own prompt');
      await tap(tester, find.text('Save'));
      expect(find.text('Edit “Clean”'), findsNothing);
      expect(core.patches.single, {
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

    testApp('closing an editor asks about a prompt', (tester) async {
      final core = FakeCore();
      await openApp(tester, core, page: AppPage.ai);
      await tap(tester, await reach(tester, _button('New style')));
      await tester.enterText(_fields.first, 'Notes');
      await type(tester, _fields.last, 'A long prompt');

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

    testApp('deleting a style asks, and frees what used it', (tester) async {
      final core = FakeCore(prefs: _full());
      final desktop = await openApp(tester, core);
      final mail = desktop.styles.firstWhere((style) => style.id == 'mail');
      await openPage(tester, AppPage.ai);
      await tap(tester, await reach(tester, _button('Edit ${mail.name}')));
      await tap(tester, find.text('Delete'));
      expect(core.patches, isEmpty);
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
    testApp('two changes in a row are both saved', (tester) async {
      final core = FakeCore();
      final desktop = await openApp(tester, core, page: AppPage.rules);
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
      await openApp(tester, core, page: AppPage.words);
      await tap(
        tester,
        await reach(tester, _button('Reorder').hitTestable().last),
      );
      Future<void> drag(double step) async {
        final gesture = await tester.startGesture(
          tester.getCenter(_replacement('one')),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(_second);
        for (var i = 0; i < 10; i++) {
          await gesture.moveBy(Offset(0, step));
          await tester.pump(const Duration(milliseconds: 50));
        }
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
      await drag(16);
      expect(y('three'), lessThan(y('one')));
      expect(y('two'), lessThan(y('three')));
      gate.complete();
      await settle(tester);
      expect(replaced(core), ['two', 'three', 'one']);
      expect(y('three'), lessThan(y('one')));

      // A refused order goes back.
      core.replies.remove('configure');
      core.failures['configure'] = 'The disk is full';
      await drag(-16);
      await settle(tester);
      expect(core.patches, hasLength(2));
      expect(y('three'), lessThan(y('one')));
      await tester.pump(const Duration(seconds: 10));
    });
  });

  group('text replacement', () {
    testApp('many lines change old rules and add new ones', (tester) async {
      final core = FakeCore(prefs: _full());
      await openApp(tester, core, page: AppPage.words);
      await tap(tester, await reach(tester, _button('Add several')));
      await type(
        tester,
        _fields,
        'offhand => Offhand, the app\r\num\nnew，old\nnew\tnewer\n\n, nothing',
      );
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
    testApp('Return adds words that are not composed', (tester) async {
      final core = FakeCore();
      final desktop = await openApp(tester, core, page: AppPage.words);
      await tap(tester, _button('New group'));
      await type(tester, _fields.first, 'Work');
      await tap(tester, find.text('Save'));
      expect(desktop.ownGroups.single.active, isFalse);

      final field = find.byType(TextField).first;
      await tester.showKeyboard(field);
      await compose(tester, 'nihao');
      await pressKey(tester, LogicalKeyboardKey.enter);
      expect(desktop.ownGroups.single.words, isEmpty);

      await tester.enterText(field, '你好，Offhand, Offhand\nFlutter');
      await pressKey(tester, LogicalKeyboardKey.enter);
      expect(desktop.ownGroups.single.words, ['你好', 'Offhand', 'Flutter']);
      expect(desktop.ownGroups.single.active, isTrue);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    });

    testApp('leaving adds a word that is not composed', (tester) async {
      final desktop = await openApp(tester, FakeCore(), page: AppPage.words);
      List<String> words() => desktop.builtInGroups.single.words;
      final field = find.byType(TextField).first;
      await tester.enterText(field, 'Offhand');
      await pressKey(tester, LogicalKeyboardKey.tab);
      expect(words(), contains('Offhand'));

      await tester.showKeyboard(field);
      await compose(tester, 'ni hao');
      await tap(tester, find.text('Words'));
      expect(words(), isNot(contains('ni hao')));
      expect(tester.widget<TextField>(field).controller!.text, 'ni hao');

      await tester.enterText(field, 'Fern');
      await tester.pump();
      await openPage(tester, AppPage.home);
      expect(words(), contains('Fern'));
    });

    testApp('words go in and out through files', (tester) async {
      final core = FakeCore(prefs: _full());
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
      await tap(tester, find.widgetWithText(TextButton, 'Import'));
      expect(desktop.ownGroups.first.name, 'Tools');
      expect(desktop.ownGroups.first.words, ['Flutter', 'Dart', 'Colleague 1']);
      expect(desktop.ownGroups.first.active, isTrue);

      await tap(tester, _button('Import words'));
      // The file is named like the group it went into before.
      await tap(tester, find.text('Tools (3)').last);
      await tap(tester, find.textContaining('former colleagues (260)').last);
      await tap(tester, find.widgetWithText(TextButton, 'Import'));
      expect(desktop.ownGroups[1].words, hasLength(262));
      expect(desktop.ownGroups[1].active, isTrue);

      await tap(tester, _button('Export words'));
      await tap(tester, find.text('All active words'));
      expect(core.argsOf('write_words').single, {
        'path': '/Users/someone/Desktop/words.txt',
        'text': '${desktop.activeWords.join('\n')}\n',
      });

      // A group that is not in use can go out by itself.
      final builtIn = desktop.builtInGroups.single;
      expect(builtIn.active, isFalse);
      await tap(tester, _button('Export words'));
      await tap(tester, find.text(builtIn.name).last);
      expect(
        core.argsOf('write_words').last['text'],
        '${builtIn.words.join('\n')}\n',
      );
      await tester.pump(const Duration(seconds: 10));
    });
  });
}
