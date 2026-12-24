import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../core.dart';
import '../customize/prompt_row.dart';
import '../customize/prompts.dart';
import '../desktop.dart';
import '../forms.dart';
import '../rows.dart';
import '../shell/page.dart';
import '../shortcut_row.dart';
import 'languages.dart';
import 'service_row.dart';
import 'services.dart';

/// What Voice translate or Ask anything does, and with which keys.
class VoiceActionPage extends StatelessWidget {
  const VoiceActionPage(this.page, {super.key});

  /// [AppPage.translate] or [AppPage.ask].
  final AppPage page;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :prefs, :library) = desktop;
    final ask = page == AppPage.ask;
    final action = page.name;
    return AppPageView(
      page,
      sections: [
        SettingSection(
          rows: [
            ShortcutRow(
              name: ask ? 'shortcutAsk' : 'shortcutTranslate',
              title: l('settings.shortcuts.one'),
            ),
            if (!ask)
              OptionsRow(
                title: l('voiceActions.translate.target'),
                options: [
                  for (final code in translationLanguages)
                    (code, languageLabel(desktop, code)),
                ],
                value: prefs.text('translate.targetLanguage'),
                onChanged: (code) =>
                    desktop.save({'translate.targetLanguage': code}),
              ),
            if (ask)
              PrefToggle(
                'ask.useSelection',
                title: l('voiceActions.ask.useSelection'),
              ),
            ServiceRow(
              '$action.aiProfileId',
              title: l('voiceActions.model.label'),
              usual: ask ? l('voiceActions.model.askAuto') : null,
            ),
            PromptRow(
              name: '$action.prompt',
              title: l('voiceActions.prompt.label'),
              ours:
                  (library[action]! as Json)[promptLanguage(prefs)]! as String,
              note: ask
                  ? null
                  : l('voiceActions.translate.promptHint', {
                      'placeholder': '{{language}}',
                    }),
            ),
          ],
        ),
        if (ask) const _WebSearch(key: ValueKey('search')),
      ],
    );
  }
}

/// Whether Ask anything searches the web, and with which key.
class _WebSearch extends StatefulWidget {
  const _WebSearch({super.key});

  @override
  State<_WebSearch> createState() => _WebSearchState();
}

class _WebSearchState extends State<_WebSearch> {
  late Desktop _desktop;
  final _key = TextEditingController();
  final _focus = FocusNode();

  /// What decides how searching works, and what Rust says about it.
  List<Object?>? _basis;
  Json? _preview;

  /// Grows with every change, after which a running test says nothing.
  int _revision = 0;
  bool _testing = false;
  String _result = '';
  bool _failed = false;

  String get _service => _desktop.prefs.text('ask.aiProfileId');

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      final key = _key.text.trim();
      if (!_focus.hasFocus && key.isNotEmpty) _save(key);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _desktop = Desktop.of(context);
    final basis = [
      _service,
      _desktop.prefs.text('cloudAi.activeProfileId'),
      for (final row in _desktop.services(ServiceKind.ai)) ...row.values,
    ];
    if (listEquals(basis, _basis)) return;
    _basis = basis;
    _forget();
    unawaited(_look(basis));
  }

  @override
  void dispose() {
    _focus.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _look(List<Object?> basis) async {
    _preview = null;
    try {
      final preview = await _desktop.core.call('search_options', {
        'profileId': _service,
      }) as Json?;
      if (mounted && basis == _basis) setState(() => _preview = preview);
    } catch (failure) {
      if (mounted && basis == _basis) _desktop.error(failure);
    }
  }

  void _forget() {
    _revision++;
    _result = '';
  }

  Future<void> _save(String key) async {
    final typed = _key.text;
    setState(_forget);
    final saved = await _desktop.save({'ask.searchApiKey': key});
    // More may have been typed in the meantime.
    if (saved && mounted && _key.text == typed) _key.clear();
  }

  Future<void> _test() async {
    setState(() {
      _forget();
      _testing = true;
    });
    final revision = _revision;
    var result = '';
    var failed = false;
    try {
      final ms = await _desktop.core.call('test_search', {
        'key': _key.text.trim(),
        'profileId': _service,
      });
      result = _desktop.t('Search works · $ms ms', '搜索正常 · $ms 毫秒');
    } catch (failure) {
      result = '$failure';
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _testing = false;
      if (revision != _revision) return;
      _result = result;
      _failed = failed;
    });
  }

  @override
  Widget build(BuildContext context) {
    final Desktop(:l, :prefs) = _desktop;
    final mode = prefs.text('ask.searchMode');
    final saved = prefs.flag('ask.hasSearchApiKey');
    final preview = Fields(_preview ?? const {});
    final hasKey =
        saved || preview.flag('reuseKey') || _key.text.trim().isNotEmpty;
    final outcome = switch (mode) {
      'off' => 'Off',
      'external' => hasKey ? 'External' : 'NeedKey',
      _ when preview.flag('builtin') => 'Builtin',
      _ => hasKey ? 'AutoExternal' : 'None',
    };
    final needsKey = const {'None', 'NeedKey'}.contains(outcome);
    return SettingSection(
      title: l('voiceActions.search.label'),
      rows: [
        OptionsRow<String>(
          title: l('voiceActions.search.how'),
          problem: needsKey,
          subtitle: _preview == null || outcome == 'Off'
              ? null
              : l('voiceActions.search.preview$outcome', {
                  'model': preview.text('model'),
                }),
          options: [
            for (final id in const ['auto', 'external', 'off'])
              (id, l('voiceActions.search.$id')),
          ],
          value: mode,
          onChanged: (id) {
            setState(_forget);
            _desktop.save({'ask.searchMode': id});
          },
        ),
        if (_preview != null && !const {'Off', 'Builtin'}.contains(outcome))
          FieldRow(
            key: const ValueKey('key'),
            label: l('voiceActions.search.keyLabel'),
            note: _failed ? '' : _result,
            warnings: [if (_failed) _result],
            links: [
              if (!hasKey)
                LinkButton(
                  l('voiceActions.search.keyLink'),
                  'https://platform.deepseek.com/api_keys',
                ),
            ],
            field: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: SecretField(
                    controller: _key,
                    focusNode: _focus,
                    hint: preview.flag('reuseKey') && !saved
                        ? l('voiceActions.search.keyReused')
                        : 'sk-…',
                    onClear: saved ? () => _save('') : null,
                    onChanged: (_) => setState(_forget),
                  ),
                ),
                TextButton(
                  // A new button when it turns off, because a press may not
                  // turn off its own.
                  key: ValueKey(_testing || !hasKey),
                  onPressed: _testing || !hasKey ? null : _test,
                  child: _testing
                      ? const ActivityIndicator(size: 16)
                      : Text(l('common.test')),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
