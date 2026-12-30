import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/app_page.dart';
import 'package:offhand/core.dart';
import 'package:offhand/customize/prompts.dart';
import 'package:offhand/customize/word_editor.dart';
import 'package:offhand/customize/words.dart';
import 'package:offhand/editor.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app.dart';
import 'fake_core.dart';

Finder _button(String tooltip) => find.byWidgetPredicate(
  (widget) => widget is IconButton && widget.tooltip == tooltip,
);

/// The text fields of the open editor.
final _fields = find.descendant(
  of: find.byType(EditorPanel),
  matching: find.byType(TextField),
);

void main() {
  test('a prompt has the same fingerprint as in earlier versions', () {
    expect(fingerprint(''), 'ztntfp');
    expect(fingerprint('Clean up the text.'), 'uz9wxz');
    expect(fingerprint('整理这段文字。'), '1xkccpf');
    expect(fingerprint('👋 你好'), '1gydqt0');
  });

  test('a changed prompt belongs to one language', () async {
    final desktop = await loadDesktop(FakeCore());
    Style clean() => desktop.styles.firstWhere((style) => style.id == 'clean');
    final original = clean();
    Future<bool> save(Style style) =>
        desktop.saveStyle(style, language: 'zh-CN', shortcut: '');
    await save(
      Style(
        id: original.id,
        name: original.name,
        original: original.prompt,
        prompt: 'My own prompt',
      ),
    );
    expect(clean().prompt, 'My own prompt');
    expect(
      desktop.prefs.list('promptPresets').single['builtinPromptBaseHash'],
      fingerprint(original.prompt),
    );
    await desktop.save({'ai.builtinPromptLanguage': 'en'});
    expect(clean().prompt, isNot(anyOf('My own prompt', original.prompt)));
    await desktop.save({'ai.builtinPromptLanguage': 'zh-CN'});
    expect(clean().prompt, 'My own prompt');
    await save(original);
    expect(desktop.prefs.list('promptPresets'), isEmpty);
    expect(clean().prompt, original.prompt);
  });

  testApp('closing an editor asks about a prompt', (tester) async {
    final core = FakeCore();
    await openApp(tester, core, page: AppPage.ai);
    await tap(tester, await reach(tester, _button('New style')));
    await tester.enterText(_fields.first, 'Notes');
    await type(tester, _fields.last, 'A long prompt');

    await pressEscape(tester);
    expect(find.text('Discard your changes?'), findsOneWidget);
    await tap(tester, find.text('Cancel').last);
    expect(find.text('A long prompt'), findsOneWidget);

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
    final core = FakeCore(
      prefs: {
        'activePresetId': 'mail',
        'presetShortcuts': {'mail': 'F12', 'light': 'F13'},
        'promptPresets': [
          {'id': 'mail', 'name': 'Letters', 'systemPrompt': 'Dear…'},
        ],
        'appPromptRules': [
          {'id': 'own', 'name': 'Editor', 'presetId': 'mail'},
        ],
      },
    );
    final desktop = await openApp(tester, core, page: AppPage.ai);
    await tap(tester, await reach(tester, _button('Edit Letters')));
    await tap(tester, find.text('Delete'));
    expect(core.patches, isEmpty);
    await tap(tester, find.text('Delete').last);
    expect(core.prefs['activePresetId'], 'clean');
    expect(core.prefs['presetShortcuts'], {'light': 'F13'});
    expect(desktop.styles.map((style) => style.id), isNot(contains('mail')));
    // A backup cannot be restored when this is there but empty.
    expect(desktop.appRules.first, isNot(contains('presetId')));
  });

  test('two edits made before the first save finishes both survive', () async {
    final desktop = await loadDesktop(FakeCore());
    await Future.wait([
      desktop.enableRule('teams', true),
      desktop.enableRule('outlook', true),
    ]);
    expect(
      [
        for (final rule in desktop.appRules)
          if (rule['enabled'] == true) rule['id'],
      ],
      ['outlook', 'teams'],
    );
  });

  test('reordering keeps groups with missing or duplicate IDs', () async {
    final core = FakeCore(
      prefs: {
        'customHotwordThemes': [
          {
            'name': 'One',
            'words': ['a'],
          },
          {
            'id': 'same',
            'name': 'Two',
            'words': ['b'],
          },
          {
            'id': 'same',
            'name': 'Three',
            'words': ['c'],
          },
        ],
      },
    );
    final desktop = await loadDesktop(core);
    final ids = desktop.ownGroups.map((group) => group.id).toList();
    await desktop.sortGroups([ids[1], ids[2], ids[0]]);
    core.failures['configure'] = 'Disk full';
    expect(await desktop.sortGroups(ids), isFalse);
    await desktop.readPrefs();
    expect(desktop.ownGroups.map((group) => group.words.single), [
      'b',
      'c',
      'a',
    ]);
  });

  testApp('many lines change old rules and add new ones', (tester) async {
    final core = FakeCore(
      prefs: {
        'textReplacements': [
          {'from': 'offhand', 'to': 'Offhand', 'enabled': true},
          {'from': 'um', 'to': '', 'enabled': false},
        ],
      },
    );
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
        ('new', 'newer', true),
      ],
    );
    await tester.pump(const Duration(seconds: 10));
  });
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

  testApp(
    'combined exports fit back into word files without splitting a name',
    (tester) async {
      final core = FakeCore();
      final desktop = await openApp(tester, core, page: AppPage.words);
      desktop.library = {...desktop.library, 'wordFileBytes': 9};
      answer(
        tester,
        'offhand/files',
        (call) => '/tmp/${call.arguments['name']}',
      );
      const words = ['AI', '听写', 'ABC', '测试'];
      await exportWords(desktop, words);
      final files = core.argsOf('write_words');
      final parts = files.map((f) => f['text'] as String);
      expect(
        parts.map((s) => utf8.encode(s).length),
        everyElement(lessThanOrEqualTo(9)),
      );
      expect(files.map((f) => f['path']).toSet(), hasLength(files.length));
      final saved = {for (final f in files) f['path'] as String: f['text']};
      core.replies['read_words'] = (args) => saved[args['path']];
      answer(
        tester,
        'offhand/files',
        (_) => saved.keys.toList().reversed.toList(),
      );
      await tap(tester, await reach(tester, _button('Import words')));
      await tap(tester, find.widgetWithText(TextButton, 'Import'));
      expect(desktop.ownGroups.single.words, orderedEquals(words));
      await tester.pump(const Duration(seconds: 10));
    },
  );

  testApp('import and export preserve distinct words', (tester) async {
    final core = FakeCore();
    final desktop = await openApp(tester, core, page: AppPage.words);
    core.replies['read_words'] = (_) => 'Flutter\r\nDart，Flutter';
    answer(
      tester,
      'offhand/files',
      (call) => call.method == 'open' ? ['/tmp/Tools.TXT'] : '/tmp/words.txt',
    );
    await tap(tester, await reach(tester, _button('Import words')));
    expect(core.argsOf('read_words').single['path'], '/tmp/Tools.TXT');
    await tap(tester, find.widgetWithText(TextButton, 'Import'));
    expect(desktop.ownGroups.single.name, 'Tools');
    expect(desktop.ownGroups.single.active, isTrue);
    await tap(tester, _button('Export words'));
    await tap(tester, find.text('All active words'));
    expect(core.argsOf('write_words').single, {
      'path': '/tmp/words.txt',
      'text': 'Flutter\nDart\n',
    });
    await tester.pump(const Duration(seconds: 10));
  });
}
