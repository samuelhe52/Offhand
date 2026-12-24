import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../editor.dart';
import '../forms.dart';
import '../rows.dart';
import 'service_draft.dart';
import 'services.dart';
import '../shell/panel.dart';

/// Saves the service, which may replace a saved one. Answers false when it was
/// refused.
typedef Submit = Future<bool> Function(Json service);

Future<void> editService(
  BuildContext context, {
  required ServiceKind kind,
  Json? initial,
  required Submit submit,
  Future<bool> Function()? delete,
}) => showPanel<void>(
  context,
  _ServiceEditor(
    desktop: Desktop.of(context),
    kind: kind,
    initial: initial,
    submit: submit,
    delete: delete,
  ),
);

class _ServiceEditor extends StatefulWidget {
  const _ServiceEditor({
    required this.desktop,
    required this.kind,
    required this.initial,
    required this.submit,
    required this.delete,
  });

  final Desktop desktop;
  final ServiceKind kind;

  /// Null for a new service.
  final Json? initial;
  final Submit submit;

  /// Asks and then deletes it. Null for a new service.
  final Future<bool> Function()? delete;

  @override
  State<_ServiceEditor> createState() => _ServiceEditorState();
}

class _ServiceEditorState extends State<_ServiceEditor> {
  late final _draft = ServiceDraft(widget.desktop, widget.kind, widget.initial);
  bool _saving = false;
  String _error = '';

  Desktop get _desktop => widget.desktop;

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  /// Another address may well have solved the problem.
  void _changedAddress(VoidCallback change) => setState(() {
    change();
    _error = '';
  });

  Future<void> _save() async {
    if (_saving) return;
    final problem = _draft.addressProblem;
    if (problem.isNotEmpty) return setState(() => _error = problem);
    setState(() {
      _error = '';
      _saving = true;
    });
    final saved = await widget.submit(_draft.row);
    if (!mounted) return;
    if (saved) return Navigator.of(context).pop();
    setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final Desktop(:l) = Desktop.of(context);
    return EditorPanel(
      title: l(
        '${widget.kind.name}.${widget.initial == null ? 'add' : 'editorEdit'}',
      ),
      busy: _saving,
      dirty: _draft.changed,
      status: _error,
      failed: true,
      side: widget.delete == null
          ? null
          : DeleteButton(
              label: l('common.delete'),
              onPressed: () async {
                if (await widget.delete!() && context.mounted) {
                  Navigator.of(context).pop();
                }
              },
            ),
      save: l('common.save'),
      onSave: _save,
      children: switch (_draft) {
        final AiDraft draft => _ai(draft),
        final SpeechDraft draft => _speech(draft),
      },
    );
  }

  // Rows that come and go have a key, so that they do it with motion.

  List<Widget> _ai(AiDraft draft) => [
    SettingSection(
      rows: [
        _provider((id) => _desktop.providerName(draft.kind, id)),
        _model(offered: draft.models),
      ],
    ),
    SettingSection(
      rows: [
        _address(optional: draft.optionalAddress, example: draft.usualAddress),
        if (!draft.keyless) _key('API Key', platform: draft.providerName),
      ],
    ),
  ];

  List<Widget> _speech(SpeechDraft draft) {
    final l = _desktop.l;
    final models = draft.models;
    final model = draft.model;
    return [
      SettingSection(
        rows: [
          // A provider with a single model is named together with it.
          _provider((id) {
            final models = draft.modelsOf(id);
            final label = _desktop.providerName(draft.kind, id);
            return models.length == 1 && id != 'openai_compat'
                ? '$label · ${models.single['id']}'
                : label;
          }),
          if (draft.compatible)
            _model(hint: model['id'] as String? ?? '')
          else if (models.length > 1)
            ChoiceRow(
              key: const ValueKey('model'),
              label: l('asr.model'),
              note: const {'openrouter', 'groq'}.contains(draft.provider)
                  ? ''
                  : _desktop.blurb(model),
              options: [
                for (final row in models)
                  (row['id']! as String, row['id']! as String),
              ],
              value: model['id']! as String,
              onChanged: (id) => _changedAddress(() => draft.changeModel(id)),
            ),
          FieldRow(
            key: const ValueKey('name'),
            label: l('asr.cardName'),
            field: _field('name', hint: draft.providerName),
          ),
        ],
      ),
      SettingSection(rows: _speechAccess(draft)),
      if (model['integrated'] == true)
        SettingSection(rows: _instructions(draft)),
    ];
  }

  /// Where recordings go, and the key that lets them in.
  List<Widget> _speechAccess(SpeechDraft draft) {
    final Desktop(:l, :t) = _desktop;
    final model = draft.model;
    final realtime = model['route'] == 'qwen_realtime';
    return [
      if (model['customUrl'] == true)
        _address(
          optional: !draft.compatible,
          example: 'http://127.0.0.1:8000/v1',
        ),
      if (draft.compatible)
        ChoiceRow(
          key: const ValueKey('protocol'),
          label: l('asr.protocol'),
          options: [
            for (final id in const [
              'auto',
              'transcriptions',
              'chat',
              'chat_standard',
            ])
              (id, l('asr.protocol.$id')),
          ],
          value: draft.protocol,
          onChanged: (id) => setState(() => draft.protocol = id),
        ),
      if (draft.provider == 'doubao')
        ChoiceRow(
          key: const ValueKey('console'),
          label: l('asr.consoleVersion'),
          options: [
            for (final id in const ['new', 'legacy'])
              (id, l('asr.console.$id')),
          ],
          value: draft.legacy ? 'legacy' : 'new',
          onChanged: (id) => setState(() => draft.changeConsole(id)),
        ),
      if (draft.legacy)
        FieldRow(
          key: const ValueKey('app'),
          label: 'App ID',
          warnings: [
            if (draft.value('appId').contains(RegExp(r'\D')))
              l('asr.hint.appId'),
          ],
          field: _field('appId'),
        ),
      _key(
        draft.legacy ? 'Access Token' : 'API Key',
        platform: _desktop.platformName(draft.provider),
      ),
      if (model['workspace'] == true)
        FieldRow(
          key: const ValueKey('workspace'),
          label: l('asr.workspaceId'),
          note: realtime ? l('asr.workspaceHint') : '',
          field: SecretField(
            controller: draft.text('workspaceId'),
            hint: realtime ? 'ws-…' : t('Optional', '选填'),
            onChanged: (_) => setState(() {}),
          ),
        ),
    ];
  }

  /// For a speech model that follows a prompt.
  List<Widget> _instructions(SpeechDraft draft) {
    final l = _desktop.l;
    final prompt = draft.text('omniPrompt');
    return [
      ChoiceRow(
        label: l('asr.systemPromptPreset'),
        options: [
          (faithfulPrompt, l('asr.omniPreset.faithful')),
          (polishPrompt, l('asr.omniPreset.polish')),
          if (!const {faithfulPrompt, polishPrompt}.contains(prompt.text))
            (prompt.text, l('asr.omniPreset.own')),
        ],
        value: prompt.text,
        onChanged: (text) => setState(() => prompt.text = text),
      ),
      FieldRow(
        label: l('voiceActions.prompt.label'),
        field: TextField(
          controller: prompt,
          decoration: inRow(),
          minLines: 3,
          maxLines: 10,
          onChanged: (_) => setState(() {}),
        ),
      ),
    ];
  }

  Widget _provider(String Function(String id) name) => ChoiceRow(
    label: _desktop.l('${widget.kind.name}.provider'),
    options: [
      for (final id in {..._draft.providers, _draft.provider}) (id, name(id)),
    ],
    value: _draft.provider,
    onChanged: (id) => _changedAddress(() => _draft.changeProvider(id)),
  );

  Widget _model({String hint = '', List<String> offered = const []}) =>
      FieldRow(
        key: const ValueKey('model name'),
        label: _desktop.l('asr.model'),
        field: _field('model', hint: hint, offered: offered),
      );

  Widget _address({required bool optional, required String example}) =>
      FieldRow(
        key: const ValueKey('address'),
        label: _desktop.l('ai.apiUrl'),
        field: _field(
          'apiUrl',
          hint: optional
              ? _desktop.t('Leave empty for the usual one', '留空使用默认地址')
              : example,
          onChanged: () => _changedAddress(_draft.changedAddress),
        ),
      );

  /// The key, and where to get one from the [platform].
  Widget _key(String label, {required String platform}) {
    final t = _desktop.t;
    final saved = _draft.savedKey != null;
    return FieldRow(
      key: const ValueKey('key'),
      label: label,
      warnings: [
        if (_draft.needsKey) t('Enter the key for this address.', '请输入此地址的密钥。'),
        _draft.keyWarning,
      ],
      links: [
        if (consoleUrl(widget.kind, _draft.provider) case final url?)
          if (!saved && !_draft.typedKey)
            LinkButton(t('Get one from $platform', '在$platform获取'), url),
      ],
      field: SecretField(
        // Another key starts hidden.
        key: ValueKey((_draft.provider, label)),
        controller: _draft.text('apiKey'),
        onClear: saved ? () => setState(_draft.forgetKey) : null,
        onChanged: (_) => setState(() {}),
      ),
    );
  }

  /// With models [offered], a menu fills one of them in.
  Widget _field(
    String name, {
    String hint = '',
    List<String> offered = const [],
    VoidCallback? onChanged,
  }) {
    final text = _draft.text(name);
    return TextField(
      controller: text,
      autocorrect: false,
      onChanged: (_) => onChanged == null ? setState(() {}) : onChanged(),
      decoration: inRow(
        hint: hint,
        suffix: offered.isEmpty
            ? null
            : PopupAnchor(
                targetBuilder: (open) => IconButton(
                  tooltip: _desktop.t('Suggested models', '推荐的模型'),
                  onPressed: open,
                  icon: const GlyphIcon(Glyphs.picker),
                ),
                popupBuilder: (_) => optionsMenu(
                  [for (final model in offered) (model, model)],
                  text.text.trim(),
                  (model) => setState(() => text.text = model),
                ),
              ),
      ),
    );
  }
}
