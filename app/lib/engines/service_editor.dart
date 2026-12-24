import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../customize/lists.dart';
import '../desktop.dart';
import '../glyphs.dart';
import '../rows.dart';
import 'forms.dart';
import 'services.dart';

/// Saves the services, the first of which may replace a saved one, and tests
/// them if asked to. Answers false when they were refused.
typedef Submit = Future<bool> Function(List<Json> services, {bool test});

Future<void> editService(
  BuildContext context, {
  required ServiceKind kind,
  Json? initial,
  required Submit submit,
}) => showFormSheet(
  context: context,
  builder: (context) => _ServiceEditor(
    desktop: Desktop.of(context),
    kind: kind,
    initial: initial,
    submit: submit,
  ),
);

const _faithful =
    '你是一个语音转文字助手。请将用户的语音内容准确转写为文字，保持原意，'
    '适当添加标点符号，不要添加任何额外的解释或评论。';
const _polish = '''
你是语音文本精炼助手。输入是 ASR 语音识别的原始转写，你的任务是清洗为可直接使用的干净文本。
核心原则：保留用户全部有效信息，只清除语音噪声和识别错误。
处理规则：
1. 移除口语填充词（嗯、啊、那个、就是说、然后呢）和无意义的重复、犹豫。
2. 识别自我修正——"不对"、"不是"、"应该是"、"改到"后以最终表达为准，删除前序错误。
3. 修正明显的语音识别错误：同音字、音近字、专有名词、英文大小写、数字和时间。
4. 添加标点符号，必要时分段。中英文混合保留合理空格。
5. 检测到"第一/第二/首先/然后"等结构化表达时，输出为有序列表。
约束：不添加原文没有的内容，不改变用户核心语义；不回答、解释、总结或续写文本中提到的问题。
只输出精炼后的文本。''';

class _ServiceEditor extends StatefulWidget {
  const _ServiceEditor({
    required this.desktop,
    required this.kind,
    required this.initial,
    required this.submit,
  });

  final Desktop desktop;
  final ServiceKind kind;

  /// Null for a new service.
  final Json? initial;
  final Submit submit;

  @override
  State<_ServiceEditor> createState() => _ServiceEditorState();
}

class _ServiceEditorState extends State<_ServiceEditor> {
  /// The service as it will be saved, except for what [_text] holds.
  Json _draft = const {};
  final _text = {
    for (final name in const [
      'name',
      'model',
      'apiUrl',
      'appId',
      'apiKey',
      'workspaceId',
      'omniPrompt',
    ])
      name: TextEditingController(),
  };

  /// The models of an AI service, each of which becomes a service, and the one
  /// being typed.
  List<String> _models = [];
  final _newModel = TextEditingController();

  /// The key came from another service, which the person has not chosen.
  bool _reused = false;
  bool _saving = false;
  String _error = '';

  /// All that can be changed here, when the form opened.
  late final String _before;
  String get _state => jsonEncode([
    _draft,
    _models,
    _newModel.text,
    for (final field in _text.values) field.text,
  ]);

  /// The address before the last change to it.
  String _lastAddress = '';

  Desktop get _desktop => widget.desktop;
  ServiceKind get _kind => widget.kind;
  bool get _asr => _kind == ServiceKind.asr;

  String get _provider => _draft['provider']! as String;
  bool get _compatible => _asr && _provider == 'openai_compat';
  bool get _legacy =>
      _asr && _provider == 'doubao' && _draft['console'] == 'legacy';

  /// The models of this speech provider, and the chosen one.
  List<Json> get _choices => _modelsOf(_provider);
  Json get _model =>
      _choices.where((row) => row['id'] == _text['model']!.text).firstOrNull ??
      _choices.firstOrNull ??
      const {};

  /// What is on offer from this AI provider.
  Json get _offer =>
      _desktop
          .offers(ServiceKind.ai)
          .where((row) => row['id'] == _provider)
          .firstOrNull ??
      const {};
  bool get _keyless => !_asr && _offer['keyless'] == true;

  /// The provider's own address is used when none is given.
  bool get _optionalAddress => _asr ? !_compatible : _provider == 'openrouter';
  String get _usualAddress =>
      !_asr && _optionalAddress ? _offer['url']! as String : '';
  String get _address => _value('apiUrl', or: _usualAddress);

  String _value(String name, {String or = ''}) {
    final text = _text[name]!.text.trim();
    return text.isEmpty ? or : text;
  }

  /// The saved service that the hidden keys belong to.
  Json? get _source {
    final refs = {_draft['apiKeyRef'], _draft['otherKeyRef']}
      ..removeAll([null, '']);
    return _desktop
        .services(_kind)
        .where(
          (row) =>
              refs.contains(row['apiKeyRef']) ||
              refs.contains(row['otherKeyRef']),
        )
        .firstOrNull;
  }

  /// Whether the saved keys may go to where this service now sends them. Rust
  /// has the last word, and also compares the path of an AI address.
  bool get _sameDestination {
    final source = _source;
    if (source == null || source['provider'] != _provider) return false;
    final row = Fields(source);
    if (!_asr) {
      return origin(row.text('apiUrl', _usualAddress)) == origin(_address);
    }
    final space = _desktop.recognitionModel(source)?['workspace'] == true
        ? row.text('workspaceId').trim()
        : '';
    return row.text('apiUrl').trim() == _address &&
        space == (_model['workspace'] == true ? _value('workspaceId') : '');
  }

  String? get _savedKey =>
      _sameDestination ? _draft['apiKeyRef'] as String? : null;

  List<String> get _targets => {
    ..._models,
    if (_newModel.text.trim() case final typed when typed.isNotEmpty) typed,
  }.toList();

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial == null) {
      // An AI service for another model of the provider in use is common.
      final provider = _asr
          ? null
          : _desktop
                .services(_kind)
                .where((row) => row['id'] == _desktop.prefs.text(_kind.active))
                .firstOrNull?['provider'];
      _fill(_defaults(provider as String? ?? _providers.first, newId()));
      _reused = _draft['apiKeyRef'] != null;
    } else if (_asr) {
      // Older settings name the provider and model by their route.
      final model = _desktop.recognitionModel(initial);
      _fill({
        ...initial,
        'provider': model?['provider'] ?? initial['provider'],
        if (model != null && model['provider'] != 'openai_compat')
          'model': model['id'],
      });
    } else {
      _fill({
        ..._defaults(initial['provider']! as String, initial['id']! as String),
        ...initial,
        'apiKeyRef': initial['apiKeyRef'],
      });
    }
    _before = _state;
  }

  @override
  void dispose() {
    for (final field in _text.values) {
      field.dispose();
    }
    _newModel.dispose();
    super.dispose();
  }

  List<Json> _modelsOf(String provider) => [
    for (final row in _desktop.offers(ServiceKind.asr))
      if (row['provider'] == provider) row,
  ];

  List<String> get _providers {
    if (_asr) {
      return {
        for (final row in _desktop.offers(_kind)) row['provider']! as String,
      }.toList();
    }
    return {
      _desktop.t('openrouter', 'deepseek'),
      for (final row in _desktop.offers(_kind)) row['id']! as String,
    }.toList();
  }

  /// A fresh service, with the address and keys of the last one like it.
  Json _defaults(String provider, String id) {
    final last = _desktop
        .services(_kind)
        .where(
          (row) =>
              row['provider'] == provider &&
              row['id'] != id &&
              (!_asr ||
                  provider != 'openai_compat' &&
                      Fields(row).text('apiUrl').isEmpty),
        )
        .lastOrNull;
    final offer = _asr
        ? null
        : _desktop
              .offers(_kind)
              .where((row) => row['id'] == provider)
              .firstOrNull;
    return {
      'id': id,
      'provider': provider,
      'name': '',
      'model':
          (offer?['models'] as List?)?.firstOrNull ??
          _modelsOf(provider).firstOrNull?['id'] ??
          '',
      'apiUrl': last?['apiUrl'] ?? offer?['url'] ?? '',
      'apiKey': '',
      'apiKeyRef': last?['apiKeyRef'],
      'console': last?['console'] ?? 'new',
      'otherKey': '',
      'otherKeyRef': last?['otherKeyRef'],
      'appId': last?['appId'] ?? '',
      'workspaceId': last?['workspaceId'] ?? '',
      'protocol': 'auto',
      'omniPrompt': _faithful,
    };
  }

  void _fill(Json draft) {
    _draft = {...draft};
    for (final MapEntry(:key, value: field) in _text.entries) {
      field.text = draft[key] as String? ?? '';
    }
    _lastAddress = _address;
    final model = _text['model']!.text;
    _models = [if (model.isNotEmpty) model];
    _newModel.clear();
    _error = '';
  }

  void _changeProvider(String provider) => setState(() {
    _fill(_defaults(provider, _draft['id']! as String));
    _reused = _draft['apiKeyRef'] != null;
  });

  /// A key typed for one address must not go to another.
  void _changedAddress() => setState(() {
    if (origin(_lastAddress) != origin(_address)) {
      _text['apiKey']!.clear();
      _draft['otherKey'] = '';
    }
    _lastAddress = _address;
    _error = '';
  });

  void _changeModel(String id) {
    _text['model']!.text = id;
    if (_model['customUrl'] != true) _text['apiUrl']!.clear();
    _changedAddress();
  }

  /// Each console has a key of its own, and the other one is kept.
  void _changeConsole(String console) {
    if (console == _draft['console']) return;
    setState(() {
      final key = _text['apiKey']!.text;
      _text['apiKey']!.text = _draft['otherKey'] as String? ?? '';
      _draft = {
        ..._draft,
        'console': console,
        'otherKey': key,
        'apiKeyRef': _draft['otherKeyRef'],
        'otherKeyRef': _draft['apiKeyRef'],
      };
      _reused = false;
    });
  }

  void _addModel() => setState(() {
    _models = _targets;
    _newModel.clear();
  });

  String get _keyWarning {
    final Desktop(:l) = _desktop;
    final key = _value('apiKey');
    if (key.isEmpty) return '';
    if (key.contains(RegExp(r'\s'))) {
      return l(_asr ? 'asr.hint.key' : 'aiProvider.keyHasSpace');
    }
    if (!key.startsWith('sk-') &&
        const {'deepseek', 'qwen'}.contains(_provider)) {
      return !_asr
          ? l('aiProvider.keyPrefix', {
              'provider': _desktop.providerName(_kind, _provider),
            })
          : l(
              _provider == 'qwen'
                  ? 'asr.hint.bailianKey'
                  : 'asr.hint.deepseekKey',
            );
    }
    return _asr && _provider == 'xai' && !key.startsWith('xai-')
        ? l('asr.hint.xaiKey')
        : '';
  }

  String get _addressProblem {
    final Desktop(:l) = _desktop;
    final address = _address;
    if (address.isEmpty) {
      return _asr
          ? ''
          : l(_keyless ? 'ai.err.ollamaUrlEmpty' : 'ai.err.apiUrlEmpty');
    }
    if (origin(address).isNotEmpty && !address.contains('#')) return '';
    return l(
      address.contains(RegExp('^https?://', caseSensitive: false))
          ? 'aiProvider.urlInvalid'
          : 'aiProvider.urlNeedsScheme',
    );
  }

  /// What to save. A hidden key goes along as a reference, and never together
  /// with a typed one.
  List<Json> get _rows {
    final key = _value('apiKey');
    final keyRef = key.isEmpty ? _savedKey : null;
    if (!_asr) {
      final targets = _targets;
      return [
        for (final (index, model) in (targets.isEmpty ? [''] : targets).indexed)
          {
            'id': index == 0 ? _draft['id'] : newId(),
            'model': model,
            'provider': _provider,
            'apiUrl': _address,
            'apiKey': _keyless ? '' : key,
            if (!_keyless) 'apiKeyRef': ?keyRef,
          },
      ];
    }
    final otherKey = (_draft['otherKey'] as String? ?? '').trim();
    return [
      {
        for (final MapEntry(:key, :value) in _draft.entries)
          if (!key.endsWith('Ref')) key: value,
        'name': _value('name'),
        'model': _value('model', or: _model['id'] as String? ?? ''),
        'apiUrl': _model['customUrl'] == true ? _address : '',
        'appId': _value('appId'),
        'workspaceId': _value('workspaceId'),
        'omniPrompt': _text['omniPrompt']!.text,
        'apiKey': key,
        'apiKeyRef': ?keyRef,
        'otherKey': otherKey,
        if (otherKey.isEmpty && _sameDestination)
          'otherKeyRef': ?_draft['otherKeyRef'],
      },
    ];
  }

  Future<void> _save({bool test = false}) async {
    final problem = _addressProblem;
    if (problem.isNotEmpty) return setState(() => _error = problem);
    setState(() {
      _error = '';
      _saving = true;
    });
    final saved = await widget.submit(_rows, test: test);
    if (!mounted) return;
    if (saved) return Navigator.of(context).pop();
    setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final Desktop(:l) = Desktop.of(context);
    final targets = _targets;
    final canTest =
        targets.isNotEmpty &&
        (_keyless || _savedKey != null || _value('apiKey').isNotEmpty);
    return FormFrame(
      title: l(
        '${_kind.name}.${widget.initial == null ? 'editorNew' : 'editorEdit'}',
      ),
      busy: _saving,
      isDirty: () => _state != _before,
      error: _error,
      actions: [
        if (!_asr)
          TextButton(
            onPressed: _saving ? null : _save,
            child: Text(l(_saving ? 'common.saving' : 'common.save')),
          ),
        if (!_asr)
          FilledButton(
            onPressed: _saving || !canTest ? null : () => _save(test: true),
            child: Text(
              targets.length > 1
                  ? l('ai.saveAndTestCount', {'count': targets.length})
                  : l('ai.saveAndTest'),
            ),
          ),
        if (_asr)
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(l(_saving ? 'common.saving' : 'common.save')),
          ),
      ],
      children: [
        SettingSection(rows: [..._serviceRows(), if (!_asr) _aiModels()]),
        SettingSection(rows: _accessRows()),
        if (_asr && _model['integrated'] == true)
          SettingSection(rows: _promptRows()),
      ],
    );
  }

  List<Widget> _serviceRows() {
    final Desktop(:l) = _desktop;
    final choices = _choices;
    return [
      ChoiceRow(
        label: l('${_kind.name}.provider'),
        hint: _asr ? _desktop.providerHint(_provider) : '',
        options: [
          for (final id in {..._providers, _provider}) (id, _menuLabel(id)),
        ],
        value: _provider,
        onChanged: _changeProvider,
      ),
      if (_compatible)
        FieldRow(
          label: l('asr.model'),
          hint: l('asr.modelFreeTextHint'),
          field: _field('model', hint: _model['id'] as String? ?? ''),
        )
      else if (choices.length > 1)
        ChoiceRow(
          label: l('asr.model'),
          hint: switch (_provider) {
            'openrouter' => l('asr.modelHintRouted'),
            'groq' => l('asr.modelHint'),
            _ => _desktop.blurb(_model),
          },
          options: [
            for (final (index, row) in choices.indexed)
              (
                row['id']! as String,
                index == 0
                    ? l('asr.modelDefaultOption', {'model': row['id']!})
                    : row['id']! as String,
              ),
          ],
          value: _model['id']! as String,
          onChanged: _changeModel,
        ),
      if (_asr)
        FieldRow(
          label: l('asr.cardName'),
          hint: l('asr.cardNameHint'),
          field: _field('name', hint: _desktop.providerName(_kind, _provider)),
        ),
    ];
  }

  /// Where requests go, and the key that lets them in.
  List<Widget> _accessRows() {
    final Desktop(:l, :t) = _desktop;
    final provider = _desktop.providerName(_kind, _provider);
    final platform = _asr ? _desktop.platformName(_provider) : provider;
    final typed = _text['apiKey']!.text.isNotEmpty;
    final keyLabel = _legacy ? 'Access Token' : 'API Key';
    final appId = _value('appId');
    return [
      if (!_asr || _model['customUrl'] == true)
        FieldRow(
          label: l(
            _optionalAddress
                ? '${_kind.name}.apiUrlOptional'
                : _keyless
                ? 'ai.ollamaUrl'
                : '${_kind.name}.apiUrl',
          ),
          hint: _optionalAddress
              ? l('${_kind.name}.apiUrlOptionalHint')
              : _asr
              ? l('asr.apiUrlHint')
              : '',
          field: _field(
            'apiUrl',
            hint: _compatible
                ? 'http://127.0.0.1:8000/v1'
                : _asr
                ? 'https://'
                : _offer['url'] as String? ?? '',
            onChanged: _changedAddress,
          ),
        ),
      if (_compatible)
        ChoiceRow(
          label: l('asr.protocol'),
          hint: l('asr.protocolHint'),
          options: [
            for (final id in const [
              'auto',
              'transcriptions',
              'chat',
              'chat_standard',
            ])
              (id, l('asr.protocol.$id')),
          ],
          value: _draft['protocol'] as String? ?? 'auto',
          onChanged: (id) => setState(() => _draft['protocol'] = id),
        ),
      if (_asr && _provider == 'doubao')
        ChoiceRow(
          label: l('asr.consoleVersion'),
          hint: l(_legacy ? 'asr.consoleLegacyHint' : 'asr.consoleNewHint'),
          options: [
            for (final id in const ['new', 'legacy'])
              (id, l('asr.console.$id')),
          ],
          value: _legacy ? 'legacy' : 'new',
          onChanged: _changeConsole,
        ),
      if (_legacy)
        FieldRow(
          label: 'App ID',
          warnings: [if (appId.contains(RegExp(r'\D'))) l('asr.hint.appId')],
          field: _field('appId', hint: l('asr.appIdPlaceholder')),
        ),
      if (!_keyless)
        FieldRow(
          label: keyLabel,
          warnings: [
            if (_draft['apiKeyRef'] != null && _savedKey == null && !typed)
              t(
                'The destination changed. Enter a key for this address.',
                '服务地址已更改，请输入此地址的密钥。',
              ),
            _keyWarning,
          ],
          hint: _reused && _savedKey != null && !typed
              ? l('${_kind.name}.keyReused', {'provider': provider})
              : '',
          links: [
            if (consoleUrl(_kind, _provider) case final url?)
              LinkButton(
                l('${_kind.name}.openConsole', {
                  'provider': provider,
                  'platform': platform,
                }),
                url,
              ),
            if (_asr && _provider == 'doubao' && _desktop.chinese)
              LinkButton(
                l('asr.howToGetKey'),
                'https://my.feishu.cn/wiki/V4vLw2UfDiWcATkK2dyckhvynzc',
              ),
          ],
          field: SecretField(
            // Another key starts hidden.
            key: ValueKey((_provider, _legacy)),
            controller: _text['apiKey']!,
            hint: _asr
                ? l('asr.keyPlaceholder', {
                    'platform': platform,
                    'keyLabel': keyLabel,
                  })
                : l('ai.keyPlaceholder'),
            onClear: _savedKey == null
                ? null
                : () => setState(() {
                    _draft['apiKeyRef'] = null;
                    _reused = false;
                  }),
            onChanged: (_) => setState(() {}),
          ),
        ),
      if (_asr && _model['workspace'] == true)
        FieldRow(
          label: l('asr.workspaceId'),
          hint: _model['route'] == 'qwen_realtime'
              ? l('asr.workspaceHint')
              : t(
                  'Optional. Leave blank to use the shared endpoint.',
                  '选填。留空则使用通用服务地址。',
                ),
          field: SecretField(
            controller: _text['workspaceId']!,
            hint: l('asr.workspacePlaceholder'),
            onChanged: (_) => setState(() {}),
          ),
        ),
    ];
  }

  List<Widget> _promptRows() {
    final Desktop(:l) = _desktop;
    final prompt = _text['omniPrompt']!;
    return [
      SettingRow(
        title: l('asr.systemPromptPreset'),
        subtitle: l('asr.omniNote'),
      ),
      for (final (id, text) in const [
        ('faithful', _faithful),
        ('polish', _polish),
      ])
        SettingRow(
          leading: SelectionCheck(visible: prompt.text == text),
          title: l('asr.omniPreset.$id'),
          onTap: () => setState(() => prompt.text = text),
        ),
      FieldRow(
        label: 'System Prompt',
        field: TextField(
          controller: prompt,
          minLines: 3,
          maxLines: 10,
          onChanged: (_) => setState(() {}),
        ),
      ),
    ];
  }

  Widget _aiModels() {
    final Desktop(:l) = _desktop;
    final offered = [
      for (final model in _offer['models'] as List? ?? const [])
        if (!_models.contains(model)) model as String,
    ];
    return FieldRow(
      label: l('ai.model'),
      hint: l('ai.multiModelHint'),
      links: [
        TextButton.icon(
          // A new button when it turns off, as in `FormFrame`.
          key: ValueKey(_newModel.text.trim().isEmpty),
          onPressed: _newModel.text.trim().isEmpty ? null : _addModel,
          icon: const GlyphIcon(AppGlyphs.add),
          label: Text(l('ai.addAnother')),
        ),
      ],
      field: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          if (_models.isNotEmpty)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final model in _models)
                  Semantics(
                    label: l('ai.removeModel', {'model': model}),
                    child: Chip(
                      label: model,
                      onDeleted: () => setState(
                        () => _models = [
                          for (final each in _models)
                            if (each != model) each,
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          TextField(
            controller: _newModel,
            autocorrect: false,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _addModel(),
            // Keeps the focus, for the next model.
            onEditingComplete: () {},
            decoration: InputDecoration(
              hintText: l('ai.modelPlaceholder'),
              suffixIcon: offered.isEmpty
                  ? null
                  : PopupAnchor(
                      targetBuilder: (open) => IconButton(
                        tooltip: l('ai.model'),
                        onPressed: open,
                        icon: const GlyphIcon(Glyphs.picker),
                      ),
                      popupBuilder: (_) => PopupMenu(
                        items: [
                          for (final model in offered)
                            PopupMenuItem(
                              label: model,
                              onPressed: () =>
                                  setState(() => _models = [..._models, model]),
                            ),
                        ],
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _field(String name, {String hint = '', VoidCallback? onChanged}) =>
      TextField(
        controller: _text[name],
        autocorrect: false,
        onChanged: (_) => onChanged == null ? setState(() {}) : onChanged(),
        decoration: InputDecoration(hintText: hint),
      );

  /// A provider with a single model is named together with it.
  String _menuLabel(String id) {
    final models = _modelsOf(id);
    final label = _desktop.providerName(_kind, id);
    return _asr && models.length == 1 && id != 'openai_compat'
        ? '$label · ${models.single['id']}'
        : label;
  }
}
