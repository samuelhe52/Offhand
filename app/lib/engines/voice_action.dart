import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../fields.dart';
import '../glyphs.dart';
import '../rows.dart';
import 'forms.dart';
import 'languages.dart';
import 'services.dart';

String _serviceLabel(Desktop desktop, Json service) {
  final offer = desktop
      .offers(ServiceKind.ai)
      .where((row) => row['id'] == service['provider'])
      .firstOrNull;
  return '${offer?['name'] ?? service['provider']} · ${service['model']}';
}

/// The service chosen for `translate` or `ask`, if it still exists.
Json? _chosen(Desktop desktop, String action) => desktop
    .services(ServiceKind.ai)
    .where((row) => row['id'] == desktop.prefs.json['$action.aiProfileId'])
    .firstOrNull;

String _usualService(Desktop desktop, String action) => desktop.l(
  action == 'ask'
      ? 'voiceActions.model.askAuto'
      : 'voiceActions.model.followCurrent',
);

String _target(Desktop desktop) =>
    desktop.prefs.text('translate.targetLanguage', 'en');

/// What Voice translate and Ask anything do, in a line under their shortcut.
class VoiceActionRow extends StatelessWidget {
  const VoiceActionRow(this.action, {super.key});

  /// `translate` or `ask`.
  final String action;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final service = _chosen(desktop, action);
    return SettingRow(
      glyph: AppGlyphs.sliders,
      title: desktop.l('voiceActions.details'),
      subtitle: [
        if (action == 'translate') languageName(desktop, _target(desktop)),
        service == null
            ? _usualService(desktop, action)
            : _serviceLabel(desktop, service),
      ].join(' · '),
      trailing: const GlyphIcon(Glyphs.chevronForward),
      onTap: () => showFormSheet<void>(
        context: context,
        builder: (_) => _VoiceAction(action),
      ),
    );
  }
}

class _VoiceAction extends StatelessWidget {
  const _VoiceAction(this.action);

  final String action;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :prefs) = desktop;
    final ask = action == 'ask';
    final name = '$action.aiProfileId';
    final service = _chosen(desktop, action);
    return FormFrame(
      title: l('voiceActions.$action.title'),
      children: [
        SettingSection(
          rows: [
            if (!ask)
              ChoiceRow(
                label: l('voiceActions.translate.target'),
                hint: l('voiceActions.translate.targetDesc'),
                options: [
                  for (final code in translationLanguages)
                    (code, languageLabel(desktop, code)),
                ],
                value: _target(desktop),
                onChanged: (code) =>
                    desktop.save({'translate.targetLanguage': code}),
              ),
            ChoiceRow(
              label: l('voiceActions.model.label'),
              hint: l('voiceActions.model.${ask ? 'askDesc' : 'desc'}'),
              options: [
                ('', _usualService(desktop, action)),
                for (final row in desktop.services(ServiceKind.ai))
                  (row['id']! as String, _serviceLabel(desktop, row)),
              ],
              value: service?['id'] as String? ?? '',
              onChanged: (id) => desktop.save({name: id}),
            ),
            if (service == null && prefs.text(name).isNotEmpty)
              WarningRow(
                l('voiceActions.model.missing'),
                onDismiss: () => desktop.save({name: ''}),
              ),
            if (ask)
              PrefToggle(
                'ask.useSelection',
                title: l('voiceActions.ask.useSelection'),
                subtitle: l('voiceActions.ask.useSelectionDesc'),
              ),
          ],
        ),
        if (ask) const _WebSearch(),
        _Prompt(action),
      ],
    );
  }
}

/// The instructions for the AI. The built-in ones are saved as nothing, so
/// that they follow the app.
class _Prompt extends StatelessWidget {
  const _Prompt(this.action);

  final String action;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :prefs, :library) = desktop;
    final name = '$action.prompt';
    final language = prefs.text('ai.builtinPromptLanguage') == 'en'
        ? 'en'
        : 'zh-CN';
    final builtin = (library[action]! as Json)[language]! as String;
    final saved = prefs.text(name);
    return SettingSection(
      title: l('voiceActions.prompt.label'),
      footer: l('voiceActions.$action.promptHint', {
        'placeholder': '{{language}}',
      }),
      rows: [
        DecorationListItem(
          title: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: SavedField(
              value: saved.isEmpty ? builtin : saved,
              lines: 10,
              onSave: (text) {
                final usual =
                    text.trim().isEmpty || text.trim() == builtin.trim();
                return desktop.save({name: usual ? '' : text});
              },
            ),
          ),
        ),
        if (saved.isNotEmpty)
          SettingRow(
            glyph: AppGlyphs.backupRestore,
            title: l('promptPreset.restoreDefault'),
            onTap: () => desktop.save({name: ''}),
          ),
      ],
    );
  }
}

/// Whether Ask anything searches the web, and with which key.
class _WebSearch extends StatefulWidget {
  const _WebSearch();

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
      _desktop.prefs.json['cloudAi.activeProfileId'],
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

  Future<Object?> _ask({required String key, required bool preview}) =>
      _desktop.core.call('test_search', {
        'key': key,
        'profileId': _service,
        'preview': preview,
      });

  Future<void> _look(List<Object?> basis) async {
    _preview = null;
    try {
      final preview = await _ask(key: '', preview: true) as Json?;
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
      final ms = await _ask(key: _key.text.trim(), preview: false);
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
    final mode = prefs.text('ask.searchMode', 'auto');
    final saved = prefs.flag('ask.hasSearchApiKey');
    final preview = Prefs(_preview ?? const {});
    final hasKey =
        saved || preview.flag('reuseKey') || _key.text.trim().isNotEmpty;
    final outcome = switch (mode) {
      'off' => 'Off',
      'external' => hasKey ? 'External' : 'NeedKey',
      _ when preview.flag('builtin') => 'Builtin',
      _ => hasKey ? 'AutoExternal' : 'None',
    };
    final text = l('voiceActions.search.preview$outcome', {
      'model': preview.text('model'),
    });
    return SettingSection(
      footer: l('voiceActions.search.help'),
      rows: [
        ChoiceRow<String>(
          label: l('voiceActions.search.label'),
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
        if (_preview != null)
          const {'None', 'NeedKey'}.contains(outcome)
              ? WarningRow(text)
              : ExplanationRow(text),
        if (mode != 'off') ...[
          FieldRow(
            label: l('voiceActions.search.keyLabel'),
            hint: l('voiceActions.search.keyHint'),
            links: [
              LinkButton(
                l('voiceActions.search.keyLink'),
                'https://platform.deepseek.com/api_keys',
              ),
            ],
            field: SecretField(
              controller: _key,
              focusNode: _focus,
              hint: l('voiceActions.search.keyPlaceholder'),
              onClear: saved ? () => _save('') : null,
              onChanged: (_) => setState(_forget),
            ),
          ),
          SettingRow(
            glyph: AppGlyphs.sync,
            title: l(
              _testing
                  ? 'voiceActions.search.testing'
                  : 'voiceActions.search.test',
            ),
            onTap: _testing ? null : _test,
          ),
          if (_result.isNotEmpty)
            _failed ? WarningRow(_result) : ExplanationRow(_result),
        ],
      ],
    );
  }
}
