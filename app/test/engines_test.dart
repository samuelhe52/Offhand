import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/app_page.dart';
import 'package:offhand/core.dart';
import 'package:offhand/customize/prompt_field.dart';
import 'package:offhand/desktop.dart';
import 'package:offhand/editor.dart';
import 'package:offhand/forms.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app.dart';
import 'fake_core.dart';

const _qwen = 'qwen3-asr-1.7b-gguf';
const _sensevoice = 'sensevoice-small-gguf';
const _long = 'https://a-rather-long-host-name.internal.example.com:8443/v1';

/// Hides keys and hands out references to them, as
/// `crates/app/src/credentials.rs` does.
class _Core extends FakeCore {
  _Core({super.inChinese, Json prefs = const {}, super.health}) {
    this.prefs.addAll(_keep(prefs));
    replies.addAll({
      'configure': (args) => {
        ...this.prefs..addAll(_keep(args['patch']! as Json)),
      },
      'weights': (_) => models,
      'accelerators': (_) => ['Apple M3 Max'],
      'model_folder': (_) => {
        'current': '/Volumes/A disk with a long name/Speech models/Offhand',
        'default': '/Users/me/Library/Application Support/Offhand/models',
      },
      'search_options': (_) => {
        'model': 'deepseek-flash',
        'builtin': false,
        'reuseKey': false,
      },
      'test_service': (_) => _reply,
    });
  }

  /// The saved keys, by reference.
  final keys = <String, String>{};
  int _revision = 0;

  final List<Json> models = [
    for (final row in FakeCore.samples['weights']! as List) {...row as Json},
  ];

  Json model(String id) => models.singleWhere((row) => row['id'] == id);

  Json _keep(Json patch) => {
    ...patch,
    for (final list in ['cloudAi.profiles', 'cloudAsr.profiles'])
      if (patch[list] case final List<Object?> rows)
        list: [for (final row in rows) _hide(row! as Json)],
    if (patch['ask.searchApiKey'] case final String key)
      'ask.hasSearchApiKey': key.isNotEmpty,
  }..remove('ask.searchApiKey');

  Json _hide(Json row) {
    final hidden = {...row, 'problem': row['problem']};
    for (final field in ['apiKey', 'otherKey']) {
      final typed = row[field] as String? ?? '';
      final ref = row['${field}Ref'];
      if (ref != null && (typed.isNotEmpty || !keys.containsKey(ref))) {
        throw CoreError('Service changed');
      }
      final key = ref == null ? typed : keys[ref]!;
      hidden[field] = '';
      hidden.remove('${field}Ref');
      if (key.isNotEmpty) {
        keys[hidden['${field}Ref'] = 'ref-${_revision++}'] = key;
      }
    }
    return hidden;
  }

  /// The services of the last save, each with the key it now has.
  List<Json> saved(String list) => [
    for (final row in prefs[list]! as List)
      {...row as Json, 'key': keys[row['apiKeyRef']]},
  ];
}

const _reply = {
  'elapsedMs': 321,
  'text': 'Hello there',
  'model': 'whisper-1',
  'route': 'openai_transcribe',
};

const _failure =
    'The service answered 401: this key may have expired or belong to another '
    'account. Check it in the console and try again.';

Json _asr(String id, [Json more = const {}]) => {
  'id': id,
  'name': '',
  'provider': 'doubao',
  'model': 'Doubao-Seed-ASR-2.0',
  'apiUrl': '',
  'apiKey': 'secret-$id',
  'console': 'new',
  'otherKey': '',
  'appId': '',
  'workspaceId': '',
  'protocol': 'auto',
  'omniPrompt': '',
  ...more,
};

Json _ai(String id, [Json more = const {}]) => {
  'id': id,
  'provider': 'deepseek',
  'model': 'deepseek-flash',
  'apiUrl': 'https://api.deepseek.com',
  'apiKey': 'sk-$id',
  ...more,
};

Json _speechPrefs() => {
  'workMode': 'cloud_api',
  'cloudAsr.activeProfileId': 'a',
  'cloudAsr.language': 'pt',
  'cloudAsr.profiles': [
    _asr('a'),
    _asr('b', {
      'name': 'The account that the whole team shares for meetings',
      'provider': 'qwen',
      'model': 'qwen-audio-3.1-asr-flash-streaming',
    }),
    _asr('c', {'provider': 'openai_compat', 'model': 'w', 'apiUrl': _long}),
    _asr('d', {'apiKey': '', 'problem': 'asrProvider.missingKey'}),
  ],
  'serviceChecks': {
    'a': {
      'ok': true,
      'at': DateTime.now().millisecondsSinceEpoch,
      'latencyMs': 1840,
      'audioSec': 10.84,
      'tested': 'bigmodel · doubao_v2',
    },
    'b': {'ok': false, 'at': 1, 'reason': 'The key was refused'},
  },
};

Json _aiPrefs() => {
  'shortcutAsk': 'ControlLeft+AltLeft+KeyA',
  'cloudAi.activeProfileId': 'a',
  'cloudAi.profiles': [
    _ai('a'),
    _ai('b', {'model': 'deepseek/a-much-longer-model-name-v4.1-flash'}),
    _ai('c', {'provider': 'openai_compat', 'apiUrl': _long}),
  ],
  'serviceChecks': {
    'a': {'ok': true, 'at': 1, 'latencyMs': 420},
  },
};

/// Scrolls to [finder] and clicks it.
Future<void> _click(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) await reach(tester, finder);
  // The middle, clear of the title bar.
  await Scrollable.ensureVisible(tester.element(finder.first), alignment: 0.5);
  await settle(tester);
  // Held for as long as a hand does, so that the button shows it.
  final press = await tester.press(finder.first);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 150));
  await press.up();
  await settle(tester);
}

/// Clicks a choice in the menu that is open, which may have to scroll to it.
Future<void> _pick(WidgetTester tester, String label) =>
    _click(tester, find.textContaining(label, skipOffstage: false).last);

/// Opens the panel of a service.
Future<void> _edit(WidgetTester tester, String title) =>
    tap(tester, find.byTooltip('Edit $title').first);

/// The field with this hint.
Finder _field(String hint) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.hintText == hint,
);

const _savedKey = 'Key saved. Type to replace';
final _address = _field('https://api.deepseek.com');

/// What downloads the last model that is not here.
final _download = find
    .byWidgetPredicate(
      (widget) =>
          widget is IconButton && '${widget.tooltip}'.startsWith('Download ('),
    )
    .last;

void main() {
  Future<(_Core, Desktop)> open(
    WidgetTester tester,
    Layout layout,
    AppPage page,
    Json prefs,
  ) async {
    final core = _Core(
      inChinese: layout.inChinese,
      prefs: {...layout.prefs, ...prefs},
      health: {'loaded': _sensevoice},
    );
    core.model(_sensevoice)['installed'] = true;
    core.model(_qwen)['partial'] = 400 << 20;
    core.failures['test_service'] = _failure;
    return (core, await openApp(tester, core, page: page, size: layout.size));
  }

  testLayout('local speech fits', (tester, layout) async {
    final (core, desktop) = await open(tester, layout, AppPage.speech, {
      'localAsr.unloadIdleSeconds': 5445,
    });
    await tell(tester, core, 'download', {
      'id': 'funasr-nano-2512-gguf',
      'bytes': 123 << 20,
      'total': 900 << 20,
    });
    for (final row in ['voiceEngine.advanced', 'local.unloadTitle']) {
      await tap(tester, await reach(tester, find.text(desktop.l(row))));
    }
    await shoot(tester, '$layout-memory');
    // The time that is set, which is not one of ours.
    await _pick(tester, desktop.t('1 h 30 min 45 s', '1 小时 30 分钟 45 秒'));
    await look(tester, '$layout-local');
  });

  testLayout('cloud speech fits', (tester, layout) async {
    final (_, desktop) = await open(
      tester,
      layout,
      AppPage.speech,
      _speechPrefs(),
    );
    final l = desktop.l;
    await tap(tester, find.byTooltip(l('asr.testAll')));
    await look(tester, '$layout-cloud');
    await tap(tester, find.byTooltip(l('asr.add')));
    await look(tester, '$layout-doubao');
    for (final (field, choice) in [
      ('asr.consoleVersion', l('asr.console.legacy')),
      ('asr.provider', l('asrProvider.qwenPlatform')),
      ('asr.model', 'qwen3.5-omni-flash'),
      ('asr.provider', l('asrProvider.openaiCompat')),
    ]) {
      await _click(tester, find.text(l(field)));
      await _pick(tester, choice);
      await look(tester, '$layout-$choice');
    }
  });

  testLayout('AI services and voice actions fit', (tester, layout) async {
    final (_, desktop) = await open(tester, layout, AppPage.ai, _aiPrefs());
    await _click(tester, find.byTooltip(desktop.l('ai.testAll')));
    await look(tester, '$layout-ai');
    await _click(tester, find.byTooltip(desktop.l('ai.add')));
    await look(tester, '$layout-ai-editor');
    await closePanel(tester);
    for (final page in [AppPage.translate, AppPage.ask]) {
      await openPage(tester, page);
      await look(tester, '$layout-${page.name}');
    }
  });

  // Keys.

  testApp('a hidden key is kept, replaced or cleared', (tester) async {
    final core = _Core(prefs: _aiPrefs());
    await openApp(tester, core, page: AppPage.ai);
    Object? key() => core.saved('cloudAi.profiles').first['key'];

    await _edit(tester, 'deepseek-flash');
    await _click(tester, find.text('Save'));
    expect(core.patches.last['cloudAi.profiles'], hasLength(3));
    expect(key(), 'sk-a');
    expect(core.prefs['serviceChecks'], contains('a'));

    await _edit(tester, 'deepseek-flash');
    await tester.enterText(_field(_savedKey), ' sk-new ');
    await _click(tester, find.text('Save'));
    expect(key(), 'sk-new');
    // It is tested again, and what the old key did is forgotten.
    final checks = core.prefs['serviceChecks']! as Json;
    expect((checks['a']! as Json)['latencyMs'], 321);

    await _edit(tester, 'deepseek-flash');
    await _click(tester, find.byTooltip('Clear saved key'));
    expect(find.text(_savedKey), findsNothing);
    await _click(tester, find.text('Save'));
    expect(key(), isNull);
    expect(core.saved('cloudAi.profiles').last['key'], 'sk-c');
  });

  testApp('a key never follows a service to another address', (tester) async {
    final core = _Core(prefs: _aiPrefs());
    await openApp(tester, core, page: AppPage.ai);
    await _edit(tester, 'deepseek-flash');
    const changed = 'Enter the key for this address.';

    await type(tester, _address, 'https://api.deepseek.com/v1');
    expect(find.text(changed), findsNothing);
    await type(tester, _address, 'https://elsewhere.example.com');
    expect(find.text(changed), findsOneWidget);
    expect(find.text(_savedKey), findsNothing);

    await tester.enterText(find.byType(SecretField), 'sk-typed');
    await type(tester, _address, 'https://third.example.com');
    expect(find.text('sk-typed'), findsNothing);

    await _click(tester, find.text('Save'));
    final saved = core.saved('cloudAi.profiles').first;
    expect(saved['apiUrl'], 'https://third.example.com');
    expect(saved['key'], isNull);
  });

  // Services.

  testApp('a refused service stays open with what was typed', (tester) async {
    final core = _Core(prefs: _aiPrefs());
    await openApp(tester, core, page: AppPage.ai);
    await _edit(tester, 'deepseek-flash');
    await tester.enterText(_address, 'elsewhere.example.com');
    await _click(tester, find.text('Save'));
    expect(core.patches, isEmpty, reason: 'not an address');

    await tester.enterText(_address, 'https://elsewhere.example.com');
    final done = Completer<void>();
    core.replies['configure'] = (_) => done.future;
    await _click(tester, find.text('Save'));
    await pressEscape(tester);
    done.completeError(const CoreError('Service changed'));
    await settle(tester);
    expect(find.text('Service changed'), findsOneWidget);
    expect(find.text('https://elsewhere.example.com'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  // Local models.

  testApp('a download goes on while another page is open', (tester) async {
    final core = _Core(prefs: {'localAsr.modelId': _qwen});
    final done = Completer<void>();
    core.replies['model'] = (args) =>
        args['action'] == 'download' ? done.future : null;
    await openApp(tester, core, page: AppPage.speech);
    await _click(tester, _download);
    await openPage(tester, AppPage.help);
    core.send('download', {'id': _qwen, 'bytes': 50 << 20, 'total': 100 << 20});
    await openPage(tester, AppPage.speech);
    expect(find.text('50 MB of 100 MB'), findsOneWidget);

    // Pausing ends the request with an error that is not one.
    await tap(tester, find.byTooltip('Pause'));
    core.model(_qwen)['partial'] = 50 << 20;
    done.completeError(const CoreError('download_paused'));
    await settle(tester);
    expect(find.text('Paused at 50 MB'), findsOneWidget);
    expect(find.text('download_paused'), findsNothing);
    expect(core.argsOf('model').last['action'], 'pause');
  });

  testApp('moving the models asks and holds everything else', (tester) async {
    final core = _Core();
    core.model(_sensevoice)['installed'] = true;
    await openApp(tester, core, page: AppPage.speech);
    await _click(tester, find.text('Advanced'));
    answer(tester, 'offhand/files', (_) => ['/Volumes/Models']);
    await _click(tester, find.text('Move'));
    final done = Completer<Object?>();
    core.replies['model_folder'] = (_) => done.future;
    await _click(tester, find.text('Confirm'));
    expect(core.argsOf('model_folder').last, {
      'action': 'move',
      'path': '/Volumes/Models',
    });
    await _click(tester, find.text('In the cloud'));
    expect(core.patches, isEmpty);
    done.complete({'current': '/Volumes/Models', 'default': '/models'});
    await settle(tester);
    expect(find.text('/Volumes/Models'), findsOneWidget);
    await _click(tester, find.text('In the cloud'));
    expect(core.prefs['workMode'], 'cloud_api');
  });

  // Voice translate and Ask anything.

  testApp('the search key is saved but never shown', (tester) async {
    final core = _Core(prefs: _aiPrefs());
    core.replies['test_search'] = (_) => 250;
    final desktop = await openApp(tester, core, page: AppPage.ask);
    final key = inPanel(find.byType(EditableText)).first;
    await tester.enterText(key, 'sk-search ');
    // Closing the panel also leaves the field.
    await closePanel(tester);
    expect(core.patches.last, {'ask.searchApiKey': 'sk-search'});
    expect(desktop.prefs.json.containsKey('ask.searchApiKey'), isFalse);

    await openPage(tester, AppPage.ask);
    expect(find.text(_savedKey), findsOneWidget);
    await _click(tester, inPanel(find.text('Test')));
    expect(find.text('Search works · 250 ms'), findsOneWidget);
    await _click(tester, find.byTooltip('Clear saved key'));
    expect(core.patches.last, {'ask.searchApiKey': ''});
    expect(find.text(_savedKey), findsNothing);
  });

  testApp('a prompt is changed in place and saves by itself', (tester) async {
    final core = _Core(prefs: _aiPrefs());
    final desktop = await openApp(tester, core, page: AppPage.ask);
    String saved() => desktop.prefs.text('ask.prompt');
    final prompt = find.descendant(
      of: find.byType(PromptField),
      matching: find.byType(TextField),
    );
    await tap(tester, await reach(tester, prompt));
    core.failures['configure'] = 'The disk is full';
    await type(tester, prompt, 'Answer in one line.');
    // It says so, and what was typed stays.
    expect(find.text('Answer in one line.'), findsOneWidget);
    expect(find.text('The disk is full'), findsOneWidget);
    await type(tester, prompt, 'Answer in one word.');
    expect(saved(), 'Answer in one word.');

    // Closing the panel right after typing loses nothing.
    await tester.enterText(prompt, 'Answer in two words.');
    await closePanel(tester);
    expect(saved(), 'Answer in two words.');

    // Ours is saved as nothing, so that it follows our updates.
    await openPage(tester, AppPage.ask);
    await tap(tester, await reach(tester, find.byType(RestoreButton)));
    expect(saved(), '');
  });
}
