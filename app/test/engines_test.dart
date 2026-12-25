import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/app_page.dart';
import 'package:offhand/core.dart';
import 'package:offhand/customize/prompt_field.dart';
import 'package:offhand/desktop.dart';
import 'package:offhand/editor.dart';
import 'package:offhand/engines/service_draft.dart';
import 'package:offhand/engines/services.dart';
import 'package:offhand/forms.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app.dart';
import 'fake_core.dart';

const _qwen = 'qwen3-asr-1.7b-gguf';
const _sensevoice = 'sensevoice-small-gguf';

/// Mutable weights for tests that finish a download or move a model.
class _Local extends FakeCore {
  _Local({super.prefs}) {
    replies['weights'] = (_) => models;
    replies['accelerators'] = (_) => ['Apple M3 Max'];
    replies['model_folder'] = (_) => {
      'current': '/Users/me/Library/Application Support/Offhand/models',
      'default': '/Users/me/Library/Application Support/Offhand/models',
    };
  }

  final models = [
    for (final row in FakeCore.samples['weights']! as List) {...row as Json},
  ];

  Json model(String id) => models.singleWhere((row) => row['id'] == id);
}

const _savedKey = 'Key saved. Type to replace';
final _address = find.byWidgetPredicate(
  (widget) =>
      widget is TextField &&
      widget.decoration?.hintText == 'https://api.deepseek.com',
);

/// What downloads the last model that is not here.
final _download = find
    .byWidgetPredicate(
      (widget) =>
          widget is IconButton && '${widget.tooltip}'.startsWith('Download ('),
    )
    .last;

void main() {
  test('saving a service keeps, replaces or clears its key', () async {
    final desktop = await loadDesktop(filled());
    final saved = desktop.aiService!;
    final draft = ServiceDraft(desktop, ServiceKind.ai, saved);
    addTearDown(draft.dispose);
    expect(draft.row['apiKey'], '');
    expect(draft.row['apiKeyRef'], saved['apiKeyRef']);
    draft.text('apiKey').text = ' sk-new ';
    expect(draft.row['apiKey'], 'sk-new');
    expect(draft.row, isNot(contains('apiKeyRef')));
    draft.text('apiKey').clear();
    draft.forgetKey();
    expect(draft.row['apiKey'], '');
    expect(draft.row, isNot(contains('apiKeyRef')));
  });

  testApp('a key never follows a service to another address', (tester) async {
    final core = filled();
    core.replies['test_service'] = (_) => {'elapsedMs': 321};
    await openApp(tester, core, page: AppPage.ai);
    await tap(tester, find.byTooltip('Edit deepseek-flash'));
    const changed = 'Enter the key for this address.';

    await type(tester, _address, 'https://api.deepseek.com/v1');
    expect(find.text(changed), findsNothing);
    await type(tester, _address, 'https://elsewhere.example.com');
    expect(find.text(changed), findsOneWidget);
    expect(find.text(_savedKey), findsNothing);

    await tester.enterText(find.byType(SecretField), 'sk-typed');
    await type(tester, _address, 'https://third.example.com');
    expect(find.text('sk-typed'), findsNothing);

    await tap(tester, find.text('Save'));
    final profiles = (core.patches.first['cloudAi.profiles']! as List)
        .cast<Json>();
    expect(profiles.first['apiUrl'], 'https://third.example.com');
    expect(profiles.first['apiKey'], '');
    expect(profiles.first, isNot(contains('apiKeyRef')));
    expect(profiles.last['apiKeyRef'], 'ref-zhipu');
  });

  // Services.

  testApp('a refused service stays open with what was typed', (tester) async {
    final core = filled();
    await openApp(tester, core, page: AppPage.ai);
    await tap(tester, find.byTooltip('Edit deepseek-flash'));
    await tester.enterText(_address, 'elsewhere.example.com');
    await tap(tester, find.text('Save'));
    expect(core.patches, isEmpty, reason: 'not an address');

    await tester.enterText(_address, 'https://elsewhere.example.com');
    final done = Completer<void>();
    core.replies['configure'] = (_) => done.future;
    await tap(tester, find.text('Save'));
    await pressEscape(tester);
    done.completeError(const CoreError('Service changed'));
    await settle(tester);
    expect(find.text('Service changed'), findsOneWidget);
    expect(find.text('https://elsewhere.example.com'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  // Local models.

  testApp('a download goes on while another page is open', (tester) async {
    final core = _Local(prefs: {'localAsr.modelId': _qwen});
    final done = Completer<void>();
    core.replies['model'] = (args) =>
        args['action'] == 'download' ? done.future : null;
    await openApp(tester, core, page: AppPage.speech);
    await tap(tester, await reach(tester, _download));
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
    final core = _Local();
    core.model(_sensevoice)['installed'] = true;
    await openApp(tester, core, page: AppPage.speech);
    await tap(tester, await reach(tester, find.text('Advanced')));
    answer(tester, 'offhand/files', (_) => ['/Volumes/Models']);
    await tap(tester, await reach(tester, find.text('Move')));
    final done = Completer<Object?>();
    core.replies['model_folder'] = (_) => done.future;
    await tap(tester, find.text('Confirm'));
    expect(core.argsOf('model_folder').last, {
      'action': 'move',
      'path': '/Volumes/Models',
    });
    final cloud = find.text('In the cloud');
    await tester.ensureVisible(cloud);
    await settle(tester);
    expect(find.text('A model is loading.'), findsOneWidget);
    expect(cloud.hitTestable(), findsNothing);
    await tester.tapAt(tester.getCenter(cloud));
    await tester.pump();
    expect(core.patches, isEmpty);
    done.complete({'current': '/Volumes/Models', 'default': '/models'});
    await settle(tester);
    expect(find.text('/Volumes/Models'), findsOneWidget);
    await tap(tester, cloud);
    expect(core.prefs['workMode'], 'cloud_api');
  });

  // Voice translate and Ask anything.

  testApp('the search key is saved but never shown', (tester) async {
    final core = filled();
    core.replies['configure'] = (args) {
      final patch = args['patch']! as Json;
      return {
        ...core.prefs,
        'ask.hasSearchApiKey': patch['ask.searchApiKey'] != '',
      };
    };
    core.replies['search_options'] = (_) => {
      'model': 'deepseek-flash',
      'builtin': false,
      'reuseKey': false,
    };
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
    await tap(tester, inPanel(find.text('Test')));
    expect(find.text('Search works · 250 ms'), findsOneWidget);
    expect(core.argsOf('test_search').single['key'], '');
    await tap(tester, find.byTooltip('Clear saved key'));
    expect(core.patches.last, {'ask.searchApiKey': ''});
    expect(find.text(_savedKey), findsNothing);
  });

  testApp('a prompt is changed in place and saves by itself', (tester) async {
    final core = FakeCore();
    final desktop = await loadDesktop(core);
    await tester.pumpWidget(
      DesktopScope(
        desktop: desktop,
        child: PrismApp(
          home: const PromptField(
            name: 'ask.prompt',
            title: 'Prompt',
            ours: 'Answer.',
          ),
        ),
      ),
    );
    await tester.pump();
    String saved() => desktop.prefs.text('ask.prompt');
    final prompt = find.byType(TextField);
    final errors = <String>[];
    final subscription = desktop.notices.listen(
      (notice) => errors.add(notice.text),
    );
    addTearDown(subscription.cancel);
    core.failures['configure'] = 'The disk is full';
    await type(tester, prompt, 'Answer in one line.');
    // It says so, and what was typed stays.
    expect(find.text('Answer in one line.'), findsOneWidget);
    expect(errors, ['The disk is full']);
    await type(tester, prompt, 'Answer in one word.');
    expect(saved(), 'Answer in one word.');

    await tap(tester, find.byType(RestoreButton));
    expect(saved(), '');

    // Closing the field right after typing loses nothing.
    await tester.enterText(prompt, 'Answer in two words.');
    await tester.pumpWidget(const SizedBox.shrink());
    expect(saved(), 'Answer in two words.');
  });
}
