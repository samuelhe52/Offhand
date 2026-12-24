import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/core.dart';
import 'package:offhand/desktop.dart';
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

/// The page, or the form over it.
Finder get _list => find
    .descendant(
      of: find.byType(ListView).hitTestable().last,
      matching: find.byType(Scrollable),
    )
    .first;

Future<void> _scroll(WidgetTester tester, String name) async {
  await shoot(tester, name);
  for (var part = 1; part < 9; part++) {
    final position = tester.state<ScrollableState>(_list).position;
    if (position.extentAfter == 0) return;
    await tester.drag(_list, const Offset(0, -400), warnIfMissed: false);
    await settle(tester);
    await shoot(tester, '$name-$part');
  }
}

void main() {
  // Text that does not fit fails a test by itself.
  for (final chinese in [false, true]) {
    for (final (theme, size) in [
      ('light', const Size(1120, 768)),
      ('dark', const Size(800, 600)),
    ]) {
      final name = '${chinese ? 'zh' : 'en'}-$theme-${size.width.toInt()}';
      Future<(_Core, Desktop)> open(
        WidgetTester tester,
        Json prefs,
        String page,
      ) async {
        final core = _Core(
          inChinese: chinese,
          prefs: {'theme': theme, ...prefs},
          health: {'loaded': _sensevoice},
        );
        core.model(_sensevoice)['installed'] = true;
        core.model(_qwen)['partial'] = 400 << 20;
        final desktop = await openApp(tester, core, size: size);
        await openPage(tester, desktop.l(page));
        return (core, desktop);
      }

      testApp('local speech fits: $name', (tester) async {
        final (core, desktop) = await open(tester, {
          'localAsr.unloadIdleSeconds': 5445,
        }, 'nav.voiceEngine');
        final funasr = desktop.models.firstWhere(
          (row) => row['id'] == 'funasr-nano-2512-gguf',
        );
        core.send('download', {
          'id': funasr['id'],
          'bytes': 123 << 20,
          'total': funasr['bytes'],
        });
        await settle(tester);
        await _click(tester, find.text(desktop.l('voiceEngine.advanced')));
        await _click(tester, find.text(desktop.l('local.unloadTitle')));
        await _pick(tester, desktop.t('Custom…', '自定义…'));
        await tester.drag(_list, const Offset(0, 5000));
        await settle(tester);
        await _scroll(tester, '$name-local');
        await _click(tester, find.text(desktop.l('local.slowDownloadHint')));
        await _scroll(tester, '$name-guide');
      });

      testApp('cloud speech fits: $name', (tester) async {
        final (core, desktop) = await open(tester, {
          ..._speechPrefs(),
          'cloudAsr.activeProfileId': 'a',
        }, 'nav.voiceEngine');
        core.failures['test_service'] = _failure;
        await _scroll(tester, '$name-cloud');
        await _click(tester, find.text(desktop.l('asrTest.start')));
        await shoot(tester, '$name-test-failed');
        core.replies['test_service'] = (_) => {
          ..._reply,
          'text': '${_reply['text']} ' * 20,
        };
        await _click(tester, find.text(desktop.l('common.retry')));
        await shoot(tester, '$name-test');
        await _click(tester, find.text(desktop.l('common.new')));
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
        final (core, desktop) = await open(tester, _aiPrefs(), 'nav.aiService');
        await _scroll(tester, '$name-ai');
        core.failures['test_service'] = _failure;
        core.replies['test_service'] = (_) => _reply;
        await _click(tester, find.text(desktop.l('ai.testAll')));
        await _scroll(tester, '$name-ai-tested');
        await _click(tester, find.text(desktop.l('common.new')));
        await _scroll(tester, '$name-ai-editor');
      });

      testApp('voice actions fit: $name', (tester) async {
        final (_, desktop) = await open(
          tester,
          _aiPrefs(),
          'settingsNav.general',
        );
        final more = find.text(desktop.l('voiceActions.details'));
        await tester.scrollUntilVisible(more.first, 200, scrollable: _list);
        await tester.pump();
        await shoot(tester, '$name-actions');
        await _click(tester, more);
        await _scroll(tester, '$name-translate');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);
        await _click(tester, more.last);
        await _scroll(tester, '$name-ask');
      });
    }
  }

  // Keys.

  testApp('an edit leaves a hidden key alone, replaces it or clears it', (
    tester,
  ) async {
    final core = _Core(prefs: _aiPrefs());
    await openApp(tester, core);
    await openPage(tester, 'AI providers');

    await _menu(tester, 'DeepSeek', 'Edit');
    await _click(tester, find.text('Save'));
    expect(_sent(core)['cloudAi.profiles'], hasLength(3));
    expect(core.saved('cloudAi.profiles').first['key'], 'sk-a');
    expect(core.prefs['serviceChecks'], contains('a'));

    await _menu(tester, 'DeepSeek', 'Edit');
    await tester.enterText(_field('Key saved. Type to replace'), ' sk-new ');
    await _click(tester, find.text('Save'));
    expect(core.saved('cloudAi.profiles').first['key'], 'sk-new');
    expect(core.prefs['serviceChecks'], isNot(contains('a')));

    await _menu(tester, 'DeepSeek', 'Edit');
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
    await openPage(tester, 'AI providers');
    await _menu(tester, 'my-model', 'Edit');
    await _click(tester, find.text('Provider'));
    await _pick(tester, 'DeepSeek');
    await _click(tester, find.text('Save'));
    final ai = core.saved('cloudAi.profiles').first;
    expect(ai['apiUrl'], 'https://relay.example.com');
    expect(ai['model'], 'my-model');
    expect(ai['key'], 'sk-a');

    await openPage(tester, 'Voice engine');
    await _menu(
      tester,
      'The account that the whole team shares for meetings',
      'Edit',
    );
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
    await openPage(tester, 'AI providers');
    await _menu(tester, 'qwen-flash', 'Edit');
    expect(find.text('Save'), findsOneWidget);
    expect(find.text('Workspace ID', skipOffstage: false), findsNothing);
  });

  testApp('a key never follows a service to another address', (tester) async {
    final core = _Core(prefs: _aiPrefs());
    await openApp(tester, core);
    await openPage(tester, 'AI providers');
    await _menu(tester, 'DeepSeek', 'Edit');
    const changed = 'The destination changed. Enter a key for this address.';
    final address = _field('https://api.deepseek.com');

    await tester.enterText(address, 'https://api.deepseek.com/v1');
    await tester.pump();
    expect(find.text(changed), findsNothing);
    await tester.enterText(address, 'https://elsewhere.example.com');
    await tester.pump();
    expect(find.text(changed), findsOneWidget);
    expect(find.text('Key saved. Type to replace'), findsNothing);

    await tester.enterText(_field('Paste your API key'), 'sk-typed');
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
    await openPage(tester, 'Voice engine');
    await _menu(tester, 'Doubao ASR', 'Edit');
    await _click(tester, find.text('Console version'));
    await _pick(tester, 'Legacy console');
    await _click(tester, find.text('Save'));
    final row = (core.prefs['cloudAsr.profiles']! as List).single as Json;
    expect(row['console'], 'legacy');
    expect(core.keys[row['apiKeyRef']], 'secret-token');
    expect(core.keys[row['otherKeyRef']], 'secret-a');
  });

  testApp('several models make several services, the first of them in use', (
    tester,
  ) async {
    final core = _Core(prefs: _aiPrefs());
    final desktop = await openApp(tester, core);
    await openPage(tester, 'AI providers');
    await _click(tester, find.text('New'));
    await tester.enterText(_field('model name'), 'deepseek-other');
    await tester.pump();
    await _click(tester, find.text('Add another'));
    await _click(tester, find.text('Save'));
    final added = core.saved('cloudAi.profiles').skip(3).toList();
    expect(added.map((row) => row['model']), [
      'deepseek-flash',
      'deepseek-other',
    ]);
    expect(added.map((row) => row['key']), ['sk-b', 'sk-b']);
    expect(desktop.aiService!['id'], added.first['id']);
    expect(find.text('Saved 2 configs.'), findsOneWidget);
  });

  testApp('closing a service asks before it drops what was typed', (
    tester,
  ) async {
    final core = _Core(prefs: _aiPrefs());
    await openApp(tester, core);
    await openPage(tester, 'AI providers');
    await _menu(tester, 'DeepSeek', 'Edit');
    await _click(tester, find.byTooltip('Close').last);
    expect(find.text('Save'), findsNothing);

    await _menu(tester, 'DeepSeek', 'Edit');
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
    await openPage(tester, 'AI providers');
    await _menu(tester, 'DeepSeek', 'Edit');
    final address = _field('https://api.deepseek.com');
    await tester.enterText(address, 'elsewhere.example.com');
    // The first click only takes the focus from the field.
    for (var i = 0; i < 2; i++) {
      await tester.tapAt(const Offset(300, 700));
      await settle(tester);
    }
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

  testApp('a result says nothing about a service that changed meanwhile', (
    tester,
  ) async {
    final core = _Core(prefs: _aiPrefs());
    final reply = Completer<Object?>();
    core.replies['test_service'] = (args) =>
        args['profileId'] == 'a' ? reply.future : _reply;
    await openApp(tester, core);
    await openPage(tester, 'AI providers');
    await _click(tester, find.text('Test all'));
    expect(find.text('Testing (2/3)'), findsOneWidget);
    // Another key, saved from somewhere else.
    final rows = core.prefs['cloudAi.profiles']! as List;
    final changed = {...rows.first as Json, 'apiKeyRef': 'ref-other'};
    core.prefs['cloudAi.profiles'] = [changed, ...rows.skip(1)];
    core.send('preferences-changed', null);
    await settle(tester);
    reply.complete(_reply);
    await settle(tester);
    final checks = core.prefs['serviceChecks']! as Json;
    expect((checks['a']! as Json)['latencyMs'], 420);
    expect((checks['c']! as Json)['latencyMs'], 321);
    expect(find.textContaining('2 working'), findsOneWidget);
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
    await openPage(tester, 'AI providers');
    await _menu(tester, 'DeepSeek', 'Test');
    await openPage(tester, 'Voice engine');
    await _menu(tester, 'OpenAI-compatible service', 'Test');
    // The page can move on, and the result is still kept.
    await _click(tester, find.text('Local mode'));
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
    await openPage(tester, 'AI providers');
    await _menu(tester, 'DeepSeek', 'Delete');
    await _click(tester, find.text('Cancel'));
    expect(core.argsOf('configure'), isEmpty);
    await _menu(tester, 'DeepSeek', 'Delete');
    await _click(tester, find.text('Delete'));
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
    await openPage(tester, 'Voice engine');
    await _click(tester, find.text('Download').last);
    await openPage(tester, 'About');
    core.send('download', {'id': _qwen, 'bytes': 50 << 20, 'total': 100 << 20});
    await tester.pump(const Duration(seconds: 5));
    await openPage(tester, 'Voice engine');
    expect(find.text('Downloading… (50 MB / 100 MB)'), findsOneWidget);

    // Pausing ends the request with an error that is not one.
    await _click(tester, find.text('Pause'));
    core.model(_qwen)['partial'] = 50 << 20;
    done.completeError(const CoreError('download_paused'));
    await settle(tester);
    expect(find.text('Paused (50 MB)'), findsOneWidget);
    expect(find.text('download_paused'), findsNothing);
    expect(core.argsOf('model').map((args) => args['action']), [
      'download',
      'pause',
    ]);
  });

  testApp('a failed download can go on from the other source', (tester) async {
    final core = _Core(prefs: {'localAsr.modelId': _qwen});
    await openApp(tester, core);
    await openPage(tester, 'Voice engine');
    core.failures['model'] = 'The connection was lost';
    await _click(tester, find.text('Download').last);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    // The banner is gone, and the row still says why.
    expect(find.text('The connection was lost'), findsOneWidget);
    await _click(tester, find.textContaining('Retry using'));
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
      await openPage(tester, 'Voice engine');
      await _click(tester, find.text('Select'));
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
    await openPage(tester, 'Voice engine');
    await _click(tester, find.byTooltip('Delete'));
    await _click(tester, find.text('Cancel'));
    expect(core.argsOf('model'), isEmpty);
    await _click(tester, find.byTooltip('Delete'));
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
    await openPage(tester, 'Voice engine');
    await _click(tester, find.text('Advanced'));
    answer(tester, 'offhand/files', (_) => null);
    await _click(tester, find.text('Change location'));
    expect(find.text('Confirm'), findsNothing);

    answer(tester, 'offhand/files', (_) => ['/Volumes/Models']);
    await _click(tester, find.text('Change location'));
    final done = Completer<Object?>();
    core.replies['model_folder'] = (_) => done.future;
    await _click(tester, find.text('Confirm'));
    expect(core.argsOf('model_folder').last, {
      'action': 'move',
      'path': '/Volumes/Models',
    });
    await _click(tester, find.text('Cloud API mode'));
    await _click(tester, find.text('Run test'));
    expect(core.argsOf('configure'), isEmpty);
    expect(core.argsOf('test_service'), isEmpty);
    done.complete({'current': '/Volumes/Models', 'default': '/models'});
    await settle(tester);
    expect(find.text('/Volumes/Models'), findsOneWidget);
    await _click(tester, find.text('Cloud API mode'));
    expect(core.prefs['workMode'], 'cloud_api');
  });

  testApp('the state of memory is only watched while it is on screen', (
    tester,
  ) async {
    final core = _Core(
      prefs: {'localAsr.unloadIdleSeconds': 600},
      health: {'loaded': _sensevoice},
    );
    await openApp(tester, core);
    await openPage(tester, 'Voice engine');
    int asked() => core.argsOf('health').length;
    var before = asked();
    await tester.pump(const Duration(seconds: 10));
    expect(asked(), greaterThan(before));
    await openPage(tester, 'About');
    before = asked();
    await tester.pump(const Duration(seconds: 10));
    expect(asked(), before);
  });

  testApp('a time of one\'s own has to be a second to a day long', (
    tester,
  ) async {
    final core = _Core();
    await openApp(tester, core);
    await openPage(tester, 'Voice engine');
    await _click(tester, find.text('Advanced'));
    await _click(tester, find.text('Free memory when idle'));
    await _pick(tester, 'Custom…');
    final fields = find.byType(EditableText).hitTestable();
    await tester.enterText(fields.at(0), '24');
    await tester.enterText(fields.at(1), '1');
    await tester.pump();
    await _click(tester, find.text('Save'));
    expect(core.argsOf('configure'), isEmpty);
    await tester.enterText(fields.at(0), '1');
    await tester.pump();
    await _click(tester, find.text('Save'));
    expect(_sent(core), {'localAsr.unloadIdleSeconds': 3660});
    expect(find.text('Save'), findsNothing);
  });

  // The speech test.

  testApp('the speech test drops a result for a service that has changed', (
    tester,
  ) async {
    final core = _Core(prefs: {..._speechPrefs()});
    var reply = Completer<Object?>();
    core.replies['test_service'] = (_) => reply.future;
    await openApp(tester, core);
    await openPage(tester, 'Voice engine');
    await _click(tester, find.text('Run test'));
    expect(core.argsOf('test_service').single, {
      'kind': 'asr',
      'profileId': 'b',
      'language': 'en',
    });
    core.prefs['cloudAsr.activeProfileId'] = 'a';
    core.send('preferences-changed', null);
    await settle(tester);
    reply.complete(_reply);
    await settle(tester);
    expect(find.text('Hello there'), findsNothing);

    reply = Completer()..complete(_reply);
    await _click(tester, find.text('Run test'));
    expect(find.text('Hello there'), findsOneWidget);
    await _click(tester, find.text('Test clip'));
    await _pick(tester, 'Chinese');
    expect(find.text('Hello there'), findsNothing);
  });

  testApp('the clip stops when the page is left', (tester) async {
    final calls = <String>[];
    answer(tester, 'offhand/player', (call) {
      calls.add([call.method, ?call.arguments].join(' '));
      return switch (call.method) {
        'load' => 10.8,
        'play' => true,
        _ => null,
      };
    });
    await openApp(tester, _Core());
    await openPage(tester, 'Voice engine');
    await _click(tester, find.text('Play'));
    expect(find.text('Pause'), findsOneWidget);
    await openPage(tester, 'About');
    expect(calls, ['load clip-en', 'play', 'stop']);
  });

  // Voice translate and Ask anything.

  testApp('the search key is saved on leaving it, and never shown again', (
    tester,
  ) async {
    final core = _Core(prefs: _aiPrefs());
    final desktop = await openApp(tester, core);
    await _openAsk(tester);
    final key = find.byType(EditableText).hitTestable().first;
    await tester.ensureVisible(key);
    await tester.enterText(key, 'sk-search ');
    // Closing the form also leaves the field.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(_sent(core), {'ask.searchApiKey': 'sk-search'});
    expect(desktop.prefs.json.containsKey('ask.searchApiKey'), isFalse);

    await _click(tester, find.text('More settings').last);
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
    await _openAsk(tester);
    final done = Completer<Object?>();
    core.replies['test_search'] = (_) => done.future;
    await _click(tester, find.text('Test'));
    final key = find.byType(EditableText).first;
    await tester.enterText(key, 'sk-other');
    done.complete(250);
    await settle(tester);
    expect(find.textContaining('Search works'), findsNothing);
    core.replies['test_search'] = (_) => 250;
    await _click(tester, find.text('Test'));
    expect(_sent(core), {'ask.searchApiKey': 'sk-other'});
    expect(find.text('Search works · 250 ms'), findsOneWidget);
  });

  testApp('a prompt that could not be saved stays in its field', (
    tester,
  ) async {
    final core = _Core(prefs: _aiPrefs());
    await openApp(tester, core);
    await _openAsk(tester);
    final field = find.byWidgetPredicate(
      (widget) => widget is TextField && (widget.maxLines ?? 1) > 1,
    );
    await tester.ensureVisible(field);
    await tester.pump(const Duration(seconds: 1));
    core.failures['configure'] = 'The disk is full';
    await tester.enterText(field, 'Answer in one line.');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Answer in one line.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  testApp('a built-in prompt is saved as nothing', (tester) async {
    final core = _Core(prefs: _aiPrefs());
    final desktop = await openApp(tester, core);
    await _openAsk(tester);
    final field = find.byType(EditableText).last;
    final builtin = tester.widget<EditableText>(field).controller.text;
    Future<void> write(String text) async {
      await tester.ensureVisible(field);
      await tester.enterText(field, text);
      FocusManager.instance.primaryFocus!.unfocus();
      await settle(tester);
    }

    await write('Answer in one line.');
    expect(_sent(core), {'ask.prompt': 'Answer in one line.'});
    await write('  ');
    expect(desktop.prefs.text('ask.prompt'), '');
    expect(find.text(builtin), findsOneWidget);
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

/// Opens the menu of the first service below [title], and clicks [item].
Future<void> _menu(WidgetTester tester, String title, String item) async {
  final row = find.ancestor(
    of: find.text(title).hitTestable(),
    matching: find.byType(DecorationListItem),
  );
  await _click(
    tester,
    find.descendant(of: row.first, matching: find.byTooltip('More actions')),
  );
  await _pick(tester, item);
}

Future<void> _openAsk(WidgetTester tester) async {
  await openPage(tester, 'Settings');
  await tester.scrollUntilVisible(
    find.text('Ask anything'),
    200,
    scrollable: _list,
  );
  await _click(tester, find.text('More settings').last);
}
