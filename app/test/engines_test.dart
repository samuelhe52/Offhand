import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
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
    replies['configure'] = (args) {
      final patch = _keep(args['patch']! as Json);
      return {...this.prefs..addAll(patch)};
    };
    replies['weights'] = (_) => models;
    replies['accelerators'] = (_) => ['Apple M3 Max'];
    replies['model_folder'] = (_) => {
      'current': '/Volumes/A disk with a long name/Speech models/Offhand',
      'default': '/Users/me/Library/Application Support/Offhand/models',
    };
    replies['search_options'] = (_) => {
      'model': 'deepseek-flash',
      'builtin': false,
      'reuseKey': false,
    };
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

Json _asr(String id, {Json more = const {}}) => {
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

Json _ai(String id, {Json more = const {}}) => {
  'id': id,
  'provider': 'deepseek',
  'model': 'deepseek-flash',
  'apiUrl': 'https://api.deepseek.com',
  'apiKey': 'sk-$id',
  ...more,
};

Json _speechPrefs() => {
  'workMode': 'cloud_api',
  'cloudAsr.activeProfileId': 'b',
  'cloudAsr.language': 'pt',
  'cloudAsr.profiles': [
    _asr('a'),
    _asr(
      'b',
      more: {
        'name': 'The account that the whole team shares for meetings',
        'provider': 'qwen',
        'model': 'qwen-audio-3.1-asr-flash-streaming',
      },
    ),
    _asr(
      'c',
      more: {'provider': 'openai_compat', 'model': 'w', 'apiUrl': _long},
    ),
    _asr('d', more: {'apiKey': '', 'problem': 'asrProvider.missingKey'}),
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
    _ai('b', more: {'model': 'deepseek/a-much-longer-model-name-v4.1-flash'}),
    _ai('c', more: {'provider': 'openai_compat', 'apiUrl': _long}),
  ],
  'serviceChecks': {
    'a': {'ok': true, 'at': 1, 'latencyMs': 420},
    'b': {
      'ok': true,
      'at': DateTime.now().millisecondsSinceEpoch,
      'latencyMs': 2600,
    },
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
Future<void> _pick(WidgetTester tester, String label) async {
  final item = find.textContaining(label, skipOffstage: false).last;
  await _click(tester, item);
}

Future<void> _scroll(WidgetTester tester, String name) async {
  await shoot(tester, name);
  for (var part = 1; part < 9; part++) {
    final position = tester.state<ScrollableState>(list).position;
    if (position.extentAfter == 0) return;
    position.jumpTo(math.min(position.pixels + 400, position.maxScrollExtent));
    await settle(tester);
    await shoot(tester, '$name-$part');
  }
}

void main() {
  // Text that does not fit fails a test by itself.
  for (final chinese in [false, true]) {
    for (final (theme, size, scale) in [
      ('light', const Size(1120, 768), 1.0),
      // The least room there can be.
      ('dark', const Size(800, 600), 1.4),
    ]) {
      final name = '${chinese ? 'zh' : 'en'}-$theme-${size.width.toInt()}';
      Future<(_Core, Desktop)> open(
        WidgetTester tester,
        Json prefs,
        AppPage page,
      ) async {
        final core = _Core(
          inChinese: chinese,
          prefs: {'theme': theme, 'interfaceScale': scale, ...prefs},
          health: {'loaded': _sensevoice},
        );
        core.model(_sensevoice)['installed'] = true;
        core.model(_qwen)['partial'] = 400 << 20;
        final desktop = await openApp(tester, core, size: size);
        await openPage(tester, page);
        return (core, desktop);
      }

      testApp('local speech fits: $name', (tester) async {
        final (core, desktop) = await open(tester, {
          'localAsr.unloadIdleSeconds': 5445,
        }, AppPage.speech);
        final funasr = desktop.models.firstWhere(
          (row) => row['id'] == 'funasr-nano-2512-gguf',
        );
        core.send('download', {
          'id': funasr['id'],
          'bytes': 123 << 20,
          'total': funasr['bytes'],
        });
        await settle(tester);
        await tap(
          tester,
          await reach(tester, find.text(desktop.l('voiceEngine.advanced'))),
        );
        await tap(
          tester,
          await reach(tester, find.text(desktop.l('local.unloadTitle'))),
        );
        await shoot(tester, '$name-memory');
        // The time that is set, which is not one of ours.
        await _pick(tester, desktop.t('1 h 30 min 45 s', '1 小时 30 分钟 45 秒'));
        tester.state<ScrollableState>(list).position.jumpTo(0);
        await settle(tester);
        await _scroll(tester, '$name-local');
      });

      testApp('cloud speech fits: $name', (tester) async {
        final (core, desktop) = await open(tester, {
          ..._speechPrefs(),
          'cloudAsr.activeProfileId': 'a',
        }, AppPage.speech);
        core.failures['test_service'] = _failure;
        core.replies['test_service'] = (_) => _reply;
        await _scroll(tester, '$name-cloud');
        await tap(tester, find.byTooltip(desktop.l('asr.testAll')));
        await shoot(tester, '$name-cloud-tested');
        await tap(tester, find.byTooltip(desktop.l('asr.add')));
        await _scroll(tester, '$name-doubao');
        await _click(tester, find.text(desktop.l('asr.consoleVersion')));
        await shoot(tester, '$name-menu');
        await _pick(tester, desktop.l('asr.console.legacy'));
        await _scroll(tester, '$name-legacy');
        for (final id in ['qwen', 'openai_compat']) {
          await _click(tester, find.text(desktop.l('asr.provider')));
          final label = desktop.l(
            'asrProvider.${id == 'qwen' ? 'qwenPlatform' : 'openaiCompat'}',
          );
          await _pick(tester, label);
          if (id == 'qwen') {
            await _click(tester, find.text(desktop.l('asr.model')));
            await _pick(tester, 'qwen3.5-omni-flash');
          }
          await _scroll(tester, '$name-$id');
        }
      });

      testApp('AI services fit: $name', (tester) async {
        final (core, desktop) = await open(tester, _aiPrefs(), AppPage.ai);
        await _scroll(tester, '$name-ai');
        core.failures['test_service'] = _failure;
        core.replies['test_service'] = (_) => _reply;
        await _click(tester, find.byTooltip(desktop.l('ai.testAll')));
        await _scroll(tester, '$name-ai-tested');
        await _click(tester, find.byTooltip(desktop.l('ai.add')));
        await _scroll(tester, '$name-ai-editor');
      });

      testApp('voice actions fit: $name', (tester) async {
        final (_, _) = await open(tester, _aiPrefs(), AppPage.translate);
        await _scroll(tester, '$name-translate');
        await openPage(tester, AppPage.ask);
        await _scroll(tester, '$name-ask');
      });
    }
  }

  // Keys.

  testApp('an edit leaves a hidden key alone, replaces it or clears it', (
    tester,
  ) async {
    final core = _Core(prefs: _aiPrefs());
    core.replies['test_service'] = (_) => _reply;
    await openApp(tester, core);
    await openPage(tester, AppPage.ai);

    await _edit(tester, 'deepseek-flash');
    await _click(tester, find.text('Save'));
    expect(_sent(core)['cloudAi.profiles'], hasLength(3));
    expect(core.saved('cloudAi.profiles').first['key'], 'sk-a');
    expect(core.prefs['serviceChecks'], contains('a'));

    await _edit(tester, 'deepseek-flash');
    await tester.enterText(_field('Key saved. Type to replace'), ' sk-new ');
    await _click(tester, find.text('Save'));
    expect(core.saved('cloudAi.profiles').first['key'], 'sk-new');
    // It is tested again, and what the old key did is forgotten.
    final checks = core.prefs['serviceChecks']! as Json;
    expect((checks['a']! as Json)['latencyMs'], 321);

    await _edit(tester, 'deepseek-flash');
    await _click(tester, find.byTooltip('Clear saved key'));
    expect(find.text('Key saved. Type to replace'), findsNothing);
    await _click(tester, find.text('Save'));
    expect(core.saved('cloudAi.profiles').first['key'], isNull);
    expect(core.saved('cloudAi.profiles').last['key'], 'sk-c');
  });

  testApp('choosing what is already chosen changes nothing', (tester) async {
    final relay = _ai(
      'a',
      more: {'model': 'my-model', 'apiUrl': 'https://relay.example.com'},
    );
    final core = _Core(
      prefs: {
        ..._aiPrefs(),
        ..._speechPrefs(),
        'cloudAi.profiles': [relay, _ai('b')],
      },
    );
    await openApp(tester, core);
    await openPage(tester, AppPage.ai);
    await _edit(tester, 'my-model');
    await _click(tester, find.text('Provider'));
    await _pick(tester, 'DeepSeek');
    await _click(tester, find.text('Save'));
    final ai = core.saved('cloudAi.profiles').first;
    expect(ai['apiUrl'], 'https://relay.example.com');
    expect(ai['model'], 'my-model');
    expect(ai['key'], 'sk-a');

    await openPage(tester, AppPage.speech);
    await _edit(tester, 'The account that the whole team shares for meetings');
    await _click(tester, find.text('Provider'));
    await _pick(tester, 'Qwen');
    await _click(tester, find.text('Save'));
    final speech = core.saved('cloudAsr.profiles')[1];
    expect(
      speech['name'],
      'The account that the whole team shares for meetings',
    );
    expect(speech['model'], 'qwen-audio-3.1-asr-flash-streaming');
    expect(speech['key'], 'secret-b');
  });

  testApp('only speech services ask for a Qwen workspace', (tester) async {
    final core = _Core(
      prefs: {
        ..._aiPrefs(),
        'cloudAi.profiles': [
          _ai('a', more: {'provider': 'qwen', 'model': 'qwen-flash'}),
        ],
      },
    );
    await openApp(tester, core);
    await openPage(tester, AppPage.ai);
    await _edit(tester, 'qwen-flash');
    expect(find.text('Save'), findsOneWidget);
    expect(find.text('Workspace ID', skipOffstage: false), findsNothing);
  });

  testApp('a key never follows a service to another address', (tester) async {
    final core = _Core(prefs: _aiPrefs());
    await openApp(tester, core);
    await openPage(tester, AppPage.ai);
    await _edit(tester, 'deepseek-flash');
    const changed = 'Enter the key for this address.';
    final address = _field('https://api.deepseek.com');

    await tester.enterText(address, 'https://api.deepseek.com/v1');
    await tester.pump();
    expect(find.text(changed), findsNothing);
    await tester.enterText(address, 'https://elsewhere.example.com');
    await tester.pump();
    expect(find.text(changed), findsOneWidget);
    expect(find.text('Key saved. Type to replace'), findsNothing);

    await tester.enterText(find.byType(SecretField), 'sk-typed');
    await tester.enterText(address, 'https://third.example.com');
    await tester.pump();
    expect(find.text('sk-typed'), findsNothing);

    await _click(tester, find.text('Save'));
    final saved = core.saved('cloudAi.profiles').first;
    expect(saved['apiUrl'], 'https://third.example.com');
    expect(saved['key'], isNull);
  });

  testApp('both consoles of Doubao keep their own key', (tester) async {
    final core = _Core(
      prefs: {
        ..._speechPrefs(),
        'cloudAsr.profiles': [
          _asr('a', more: {'otherKey': 'secret-token', 'appId': '42'}),
        ],
      },
    );
    await openApp(tester, core);
    await openPage(tester, AppPage.speech);
    await _edit(tester, 'Doubao ASR');
    await _click(tester, find.text('Console version'));
    await _pick(tester, 'Legacy console');
    await _click(tester, find.text('Save'));
    final row = (core.prefs['cloudAsr.profiles']! as List).single as Json;
    expect(row['console'], 'legacy');
    expect(core.keys[row['apiKeyRef']], 'secret-token');
    expect(core.keys[row['otherKeyRef']], 'secret-a');
  });

  testApp('a service has one model, typed or from the menu', (tester) async {
    final core = _Core(prefs: _aiPrefs());
    final desktop = await openApp(tester, core);
    await openPage(tester, AppPage.ai);
    await tap(tester, find.byTooltip('Add an AI service'));
    final model = find.descendant(
      of: find.widgetWithText(FieldRow, 'Model'),
      matching: find.byType(TextField),
    );
    expect(model, findsOneWidget);
    await tester.enterText(model, 'deepseek-other');
    await tester.pump();
    await _click(tester, find.text('Save'));
    var added = core.saved('cloudAi.profiles').skip(3).toList();
    expect(added.single['model'], 'deepseek-other');
    expect(added.single['key'], 'sk-b');
    expect(desktop.aiService!['id'], added.single['id']);
    // What was just added shows at once whether it works.
    expect(core.argsOf('test_service').single['profileId'], added.single['id']);

    await tap(tester, find.byTooltip('Add an AI service'));
    await tester.enterText(model, 'deepseek-other');
    await tap(tester, find.byTooltip('Suggested models'));
    await _pick(tester, 'deepseek-flash');
    await _click(tester, find.text('Save'));
    added = core.saved('cloudAi.profiles').skip(4).toList();
    expect(added.single['model'], 'deepseek-flash');
  });

  testApp('an address changed back is no change', (tester) async {
    await openApp(tester, _Core(prefs: _aiPrefs()));
    await openPage(tester, AppPage.ai);
    await _edit(tester, 'deepseek-flash');
    final address = _field('https://api.deepseek.com');
    for (final text in ['https://a.b', 'https://api.deepseek.com']) {
      await tester.enterText(address, text);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.text('Save'), findsNothing);
  });

  testApp('a speech server is not offered models that only chat', (
    tester,
  ) async {
    await openApp(
      tester,
      _Core(
        prefs: {
          ..._speechPrefs(),
          'cloudAsr.profiles': [
            _asr('a', more: {'provider': 'openai_compat', 'name': 'Mine'}),
          ],
        },
      ),
    );
    await openPage(tester, AppPage.speech);
    await _edit(tester, 'Mine');
    expect(find.widgetWithText(FieldRow, 'Model'), findsOneWidget);
    expect(find.byTooltip('Suggested models'), findsNothing);
  });

  testApp('closing a service asks before it drops what was typed', (
    tester,
  ) async {
    final core = _Core(prefs: _aiPrefs());
    await openApp(tester, core);
    await openPage(tester, AppPage.ai);
    await _edit(tester, 'deepseek-flash');
    await _click(tester, find.byTooltip('Close').last);
    expect(find.text('Save'), findsNothing);

    await _edit(tester, 'deepseek-flash');
    await tester.enterText(_field('https://api.deepseek.com'), 'https://a.b');
    await _click(tester, find.byTooltip('Close').last);
    await _click(tester, find.text('Cancel').last);
    expect(find.text('https://a.b'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    await _click(tester, find.text('Discard'));
    expect(find.text('Save'), findsNothing);
    expect(core.argsOf('configure'), isEmpty);
  });

  testApp('a refused service stays open with what was typed', (tester) async {
    final core = _Core(prefs: _aiPrefs());
    await openApp(tester, core);
    await openPage(tester, AppPage.ai);
    await _edit(tester, 'deepseek-flash');
    final address = _field('https://api.deepseek.com');
    await tester.enterText(address, 'elsewhere.example.com');
    await _click(tester, find.text('Save'));
    expect(core.argsOf('configure'), isEmpty);

    await tester.enterText(address, 'https://elsewhere.example.com');
    final done = Completer<void>();
    core.replies['configure'] = (_) => done.future;
    await _click(tester, find.text('Save'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    done.completeError(const CoreError('Service changed'));
    await settle(tester);
    expect(find.text('Service changed'), findsOneWidget);
    expect(find.text('https://elsewhere.example.com'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  // Service tests.

  testApp('a service that changes during its test is tested again', (
    tester,
  ) async {
    final core = _Core(prefs: _aiPrefs());
    final reply = Completer<Object?>();
    core.replies['test_service'] = (args) =>
        args['profileId'] == 'a' ? reply.future : _reply;
    await openApp(tester, core);
    await openPage(tester, AppPage.ai);
    await tap(tester, find.byTooltip('Test all'));
    expect(find.byType(ActivityIndicator), findsOneWidget);
    // Another key, saved from somewhere else.
    final rows = core.prefs['cloudAi.profiles']! as List;
    final changed = {...rows.first as Json, 'apiKeyRef': 'ref-other'};
    core.prefs['cloudAi.profiles'] = [changed, ...rows.skip(1)];
    core.send('preferences-changed', null);
    await settle(tester);
    reply.complete(_reply);
    await settle(tester);
    final checks = core.prefs['serviceChecks']! as Json;
    expect((checks['a']! as Json)['latencyMs'], 321);
    expect((checks['c']! as Json)['latencyMs'], 321);
    expect(
      core.argsOf('test_service').where((args) => args['profileId'] == 'a'),
      hasLength(2),
    );
    expect(find.byType(ActivityIndicator), findsNothing);
  });

  testApp('two kinds of test that end together both keep their result', (
    tester,
  ) async {
    final core = _Core(prefs: {..._speechPrefs(), ..._aiPrefs()});
    core.prefs['serviceChecks'] = <String, Object?>{};
    final replies = <String, Completer<Object?>>{};
    core.replies['test_service'] = (args) =>
        (replies['${args['kind']}'] = Completer()).future;
    final save = core.replies['configure']!;
    core.replies['configure'] = (args) =>
        Future.delayed(const Duration(milliseconds: 100), () => save(args));
    final desktop = await openApp(tester, core);
    await openPage(tester, AppPage.ai);
    await tap(tester, _check('deepseek-flash', 'Test'));
    await openPage(tester, AppPage.speech);
    await tap(tester, _check('OpenAI-compatible service', 'Test'));
    // The page can move on, and the result is still kept.
    await _click(tester, find.text('On this Mac'));
    replies['ai']!.complete(_reply);
    replies['asr']!.complete(_reply);
    await settle(tester);
    expect((desktop.prefs.json['serviceChecks']! as Json).keys, ['a', 'c']);
  });

  testApp('deleting the service in use asks first and moves on to the next', (
    tester,
  ) async {
    final core = _Core(prefs: _aiPrefs());
    final desktop = await openApp(tester, core);
    await openPage(tester, AppPage.ai);
    await _edit(tester, 'deepseek-flash');
    await _click(tester, find.text('Delete'));
    await _click(tester, find.text('Cancel'));
    expect(core.argsOf('configure'), isEmpty);
    await _click(tester, find.text('Delete'));
    await _click(tester, find.text('Delete').last);
    expect(find.byType(EditorPanel), findsNothing);
    expect(desktop.aiService!['id'], 'b');
    expect(core.prefs['serviceChecks'], isNot(contains('a')));
    expect(core.saved('cloudAi.profiles').map((row) => row['key']), [
      'sk-b',
      'sk-c',
    ]);
  });

  // Local models.

  testApp('a download goes on while another page is open', (tester) async {
    final core = _Core(prefs: {'localAsr.modelId': _qwen});
    final done = Completer<void>();
    core.replies['model'] = (args) =>
        args['action'] == 'download' ? done.future : null;
    await openApp(tester, core);
    await openPage(tester, AppPage.speech);
    await _click(tester, _download);
    await openPage(tester, AppPage.help);
    core.send('download', {'id': _qwen, 'bytes': 50 << 20, 'total': 100 << 20});
    await tester.pump(const Duration(seconds: 5));
    await openPage(tester, AppPage.speech);
    expect(find.text('50 MB of 100 MB'), findsOneWidget);

    // Pausing ends the request with an error that is not one.
    await tap(tester, find.byTooltip('Pause'));
    core.model(_qwen)['partial'] = 50 << 20;
    done.completeError(const CoreError('download_paused'));
    await settle(tester);
    expect(find.text('Paused at 50 MB'), findsOneWidget);
    expect(find.text('download_paused'), findsNothing);
    expect(core.argsOf('model').map((args) => args['action']), [
      'download',
      'pause',
    ]);
  });

  testApp('a failed download can go on from the other source', (tester) async {
    final core = _Core(prefs: {'localAsr.modelId': _qwen});
    await openApp(tester, core);
    await openPage(tester, AppPage.speech);
    core.failures['model'] = 'The connection was lost';
    await _click(tester, _download);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    // The row says why, and nothing else repeats it.
    expect(find.text('The connection was lost'), findsOneWidget);
    await _click(tester, find.textContaining('Mirror'));
    expect(core.prefs['localAsr.downloadSource'], 'HuggingFace Mirror');
    expect(core.argsOf('model'), hasLength(2));
    expect(find.text('The connection was lost'), findsNothing);
  });

  testApp('choosing a model loads it, unless models never stay in memory', (
    tester,
  ) async {
    for (final (idle, loads) in [(null, 1), (0, 0)]) {
      final core = _Core(
        prefs: {
          'localAsr.modelId': _qwen,
          'localAsr.language': 'ja',
          'localAsr.unloadIdleSeconds': idle,
        },
      );
      core.model(_sensevoice)['installed'] = true;
      await openApp(tester, core);
      await openPage(tester, AppPage.speech);
      await _click(tester, find.text('SenseVoice Small'));
      expect(_sent(core), {
        'localAsr.modelId': _sensevoice,
        'localAsr.language': 'auto',
      });
      expect(core.argsOf('model'), hasLength(loads));
      await tester.pumpWidget(const SizedBox());
    }
  });

  testApp('deleting a model asks first', (tester) async {
    final core = _Core();
    core.model(_sensevoice)['installed'] = true;
    await openApp(tester, core);
    await openPage(tester, AppPage.speech);
    await _click(tester, find.byTooltip('Delete (241 MB)'));
    await _click(tester, find.text('Cancel'));
    expect(core.argsOf('model'), isEmpty);
    await _click(tester, find.byTooltip('Delete (241 MB)'));
    await _click(tester, find.text('Delete'));
    expect(core.argsOf('model').single, {
      'action': 'delete',
      'id': _sensevoice,
    });
  });

  testApp('moving the models asks first and holds everything else', (
    tester,
  ) async {
    final core = _Core();
    core.model(_sensevoice)['installed'] = true;
    await openApp(tester, core);
    await openPage(tester, AppPage.speech);
    await _click(tester, find.text('Advanced'));
    answer(tester, 'offhand/files', (_) => null);
    await _click(tester, find.text('Move'));
    expect(find.text('Confirm'), findsNothing);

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
    expect(core.argsOf('configure'), isEmpty);
    done.complete({'current': '/Volumes/Models', 'default': '/models'});
    await settle(tester);
    expect(find.text('/Volumes/Models'), findsOneWidget);
    await _click(tester, find.text('In the cloud'));
    expect(core.prefs['workMode'], 'cloud_api');
  });

  // Voice translate and Ask anything.

  testApp('the search key is saved on leaving it, and never shown again', (
    tester,
  ) async {
    final core = _Core(prefs: _aiPrefs());
    final desktop = await openApp(tester, core);
    await openPage(tester, AppPage.ask);
    final key = find.byType(EditableText).hitTestable().first;
    await tester.enterText(key, 'sk-search ');
    // Closing the panel also leaves the field.
    await closePanel(tester);
    expect(_sent(core), {'ask.searchApiKey': 'sk-search'});
    expect(desktop.prefs.json.containsKey('ask.searchApiKey'), isFalse);

    await openPage(tester, AppPage.ask);
    expect(find.text('Key saved. Type to replace'), findsOneWidget);
    await _click(tester, find.byTooltip('Clear saved key'));
    expect(_sent(core), {'ask.searchApiKey': ''});
    expect(find.text('Key saved. Type to replace'), findsNothing);
  });

  testApp('a search test says nothing once the key has changed', (
    tester,
  ) async {
    final core = _Core(prefs: _aiPrefs());
    await openApp(tester, core);
    await openPage(tester, AppPage.ask);
    final done = Completer<Object?>();
    core.replies['test_search'] = (_) => done.future;
    await _click(tester, inPanel(find.text('Test')));
    final key = inPanel(find.byType(EditableText)).first;
    await tester.enterText(key, 'sk-other');
    done.complete(250);
    await settle(tester);
    expect(find.textContaining('Search works'), findsNothing);
    core.replies['test_search'] = (_) => 250;
    await _click(tester, inPanel(find.text('Test')));
    expect(_sent(core), {'ask.searchApiKey': 'sk-other'});
    expect(find.text('Search works · 250 ms'), findsOneWidget);
  });

  testApp('a prompt is changed in place and saves by itself', (tester) async {
    final core = _Core(prefs: _aiPrefs());
    final desktop = await openApp(tester, core);
    await openPage(tester, AppPage.ask);
    final prompt = find.descendant(
      of: find.byType(PromptField),
      matching: find.byType(TextField),
    );
    await tap(tester, await reach(tester, prompt));
    core.failures['configure'] = 'The disk is full';
    await tester.enterText(prompt, 'Answer in one line.');
    await settle(tester);
    // It says so, and what was typed stays.
    expect(find.text('Answer in one line.'), findsOneWidget);
    expect(find.text('The disk is full'), findsOneWidget);

    await tester.enterText(prompt, 'Answer in one word.');
    await settle(tester);
    expect(_sent(core), {'ask.prompt': 'Answer in one word.'});

    // Closing the panel right after typing loses nothing.
    await tester.enterText(prompt, 'Answer in two words.');
    await closePanel(tester);
    expect(desktop.prefs.text('ask.prompt'), 'Answer in two words.');

    // Ours is saved as nothing, so that it follows our updates.
    await openPage(tester, AppPage.ask);
    await tap(tester, await reach(tester, find.byType(RestoreButton)));
    expect(desktop.prefs.text('ask.prompt'), '');
  });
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

/// The last change that was saved.
Json _sent(_Core core) => core.argsOf('configure').last['patch']! as Json;

/// The field with this hint.
Finder _field(String hint) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.hintText == hint,
);

/// What downloads the last model that is not here.
final _download = find
    .byWidgetPredicate(
      (widget) =>
          widget is IconButton && '${widget.tooltip}'.startsWith('Download ('),
    )
    .last;

/// Opens the panel of a service.
Future<void> _edit(WidgetTester tester, String title) =>
    tap(tester, find.byTooltip('Edit $title').first);

/// What stands beside a service, and tests it when clicked.
Finder _check(String title, String says) => find.descendant(
  of: find
      .ancestor(of: find.text(title), matching: find.byType(DecorationListItem))
      .first,
  matching: find.text(says),
);
