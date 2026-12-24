import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../core.dart';
import '../customize/lists.dart';
import '../desktop.dart';
import 'services.dart';

/// Instructions for a speech model that also writes the text.
const faithfulPrompt =
    '你是一个语音转文字助手。请将用户的语音内容准确转写为文字，保持原意，'
    '适当添加标点符号，不要添加任何额外的解释或评论。';
const polishPrompt = '''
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

/// A service while it is being edited: what was typed and chosen, where its
/// keys may go, and what of it is saved.
sealed class ServiceDraft {
  ServiceDraft._(this.desktop);

  /// A draft of [saved], or of a new service.
  factory ServiceDraft(Desktop desktop, ServiceKind kind, Json? saved) {
    final draft = switch (kind) {
      ServiceKind.ai => AiDraft._(desktop),
      ServiceKind.asr => SpeechDraft._(desktop),
    };
    draft._fill(
      saved == null
          ? draft._defaults(draft._firstProvider, newId())
          : draft._opened(saved),
    );
    return draft.._before = draft._state;
  }

  final Desktop desktop;
  ServiceKind get kind;

  /// The service as it will be saved, except for what [_text] holds.
  Json _chosen = const {};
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

  /// The address before the last change to it.
  String _lastAddress = '';

  /// All that can be changed, when the form opened.
  late final String _before;
  String get _state =>
      jsonEncode([_chosen, for (final field in _text.values) field.text]);
  bool get changed => _state != _before;

  void dispose() {
    for (final field in _text.values) {
      field.dispose();
    }
  }

  TextEditingController text(String name) => _text[name]!;

  String value(String name, {String or = ''}) {
    final text = _text[name]!.text.trim();
    return text.isEmpty ? or : text;
  }

  String get provider => _chosen['provider']! as String;
  String get providerName => desktop.providerName(kind, provider);
  List<String> get providers;

  /// Which provider a new service starts with.
  String get _firstProvider => providers.first;

  String get _address => value('apiUrl');

  bool get typedKey => _text['apiKey']!.text.isNotEmpty;

  /// A key was saved, but for another address.
  bool get needsKey =>
      _chosen['apiKeyRef'] != null && savedKey == null && !typedKey;

  String? get savedKey =>
      _sameDestination ? _chosen['apiKeyRef'] as String? : null;
  void forgetKey() => _chosen['apiKeyRef'] = null;

  /// The saved service that the hidden keys belong to.
  Json? get _source {
    final refs = {_chosen['apiKeyRef'], _chosen['otherKeyRef']}
      ..removeAll([null, '']);
    return desktop
        .services(kind)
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
    return source != null &&
        source['provider'] == provider &&
        _reaches(Fields(source));
  }

  /// Whether [source], of the same provider, sends its keys to the same place.
  bool _reaches(Fields source);

  /// What is wrong with the typed key, or nothing.
  String get keyWarning {
    final key = value('apiKey');
    if (key.isEmpty) return '';
    final spaced = key.contains(RegExp(r'\s'));
    return spaced ? _keyHasSpace : _keyLooksWrong(key);
  }

  String get _keyHasSpace;
  String _keyLooksWrong(String key);

  /// Why it cannot be saved with this address, or nothing.
  String get addressProblem {
    final address = _address;
    if (address.isEmpty) return _addressMissing;
    if (origin(address).isNotEmpty && !address.contains('#')) return '';
    return desktop.l(
      address.contains(RegExp('^https?://', caseSensitive: false))
          ? 'aiProvider.urlInvalid'
          : 'aiProvider.urlNeedsScheme',
    );
  }

  String get _addressMissing;

  /// [saved] as this form shows it.
  Json _opened(Json saved);

  /// A fresh service, with the address and keys of the last one like it.
  Json _defaults(String provider, String id);

  /// The last saved service of [provider] whose address and keys fit another.
  Json? _lastLike(String provider, String id) => desktop
      .services(kind)
      .where(
        (row) => row['provider'] == provider && row['id'] != id && _lends(row),
      )
      .lastOrNull;
  bool _lends(Json row) => true;

  void _fill(Json service) {
    _chosen = {...service};
    for (final MapEntry(:key, value: field) in _text.entries) {
      field.text = service[key] as String? ?? '';
    }
    _lastAddress = _address;
  }

  void changeProvider(String provider) =>
      _fill(_defaults(provider, _chosen['id']! as String));

  /// A key typed for one address must not go to another.
  void changedAddress() {
    if (origin(_lastAddress) != origin(_address)) {
      _text['apiKey']!.clear();
      if (_chosen['otherKey'] != null) _chosen['otherKey'] = '';
    }
    _lastAddress = _address;
  }

  /// What to save. A hidden key goes along as a reference, and never together
  /// with a typed one.
  Json get row;
}

class AiDraft extends ServiceDraft {
  AiDraft._(super.desktop) : super._();

  @override
  ServiceKind get kind => ServiceKind.ai;

  Json _offerOf(String provider) =>
      desktop.offers(kind).where((row) => row['id'] == provider).firstOrNull ??
      const {};

  /// What is on offer from the provider.
  Json get _offer => _offerOf(provider);
  List<String> get models =>
      (_offer['models'] as List? ?? const []).cast<String>();
  bool get keyless => _offer['keyless'] == true;

  /// The provider's own address is used when none is given.
  bool get optionalAddress => provider == 'openrouter';
  String get usualAddress => _offer['url'] as String? ?? '';

  @override
  List<String> get providers => {
    desktop.t('openrouter', 'deepseek'),
    for (final row in desktop.offers(kind)) row['id']! as String,
  }.toList();

  /// Another model of the provider in use is common.
  @override
  String get _firstProvider {
    final used = desktop
        .services(kind)
        .where((row) => row['id'] == desktop.prefs.text(kind.active))
        .firstOrNull;
    return used?['provider'] as String? ?? super._firstProvider;
  }

  @override
  String get _address => value('apiUrl', or: _default);
  String get _default => optionalAddress ? usualAddress : '';

  @override
  bool _reaches(Fields source) =>
      origin(source.text('apiUrl', _default)) == origin(_address);

  @override
  String get _keyHasSpace => desktop.l('aiProvider.keyHasSpace');

  @override
  String _keyLooksWrong(String key) =>
      !key.startsWith('sk-') && const {'deepseek', 'qwen'}.contains(provider)
      ? desktop.l('aiProvider.keyPrefix', {'provider': providerName})
      : '';

  @override
  String get _addressMissing =>
      desktop.l(keyless ? 'ai.err.ollamaUrlEmpty' : 'ai.err.apiUrlEmpty');

  @override
  Json _opened(Json saved) => {
    ..._defaults(saved['provider']! as String, saved['id']! as String),
    ...saved,
    'apiKeyRef': saved['apiKeyRef'],
  };

  @override
  Json _defaults(String provider, String id) {
    final last = _lastLike(provider, id);
    final offer = _offerOf(provider);
    return {
      'id': id,
      'provider': provider,
      'model': (offer['models'] as List?)?.firstOrNull ?? '',
      'apiUrl': last?['apiUrl'] ?? offer['url'] ?? '',
      'apiKeyRef': last?['apiKeyRef'],
    };
  }

  @override
  Json get row {
    final key = value('apiKey');
    return {
      'id': _chosen['id'],
      'model': value('model'),
      'provider': provider,
      'apiUrl': _address,
      'apiKey': keyless ? '' : key,
      if (!keyless && key.isEmpty) 'apiKeyRef': ?savedKey,
    };
  }
}

class SpeechDraft extends ServiceDraft {
  SpeechDraft._(super.desktop) : super._();

  @override
  ServiceKind get kind => ServiceKind.asr;

  /// Any server that speaks OpenAI's protocol. The person names its model.
  bool get compatible => provider == 'openai_compat';
  bool get legacy => provider == 'doubao' && _chosen['console'] == 'legacy';
  String get protocol => _chosen['protocol'] as String? ?? 'auto';
  set protocol(String id) => _chosen['protocol'] = id;

  List<Json> modelsOf(String provider) => [
    for (final row in desktop.offers(kind))
      if (row['provider'] == provider) row,
  ];
  List<Json> get models => modelsOf(provider);

  /// The chosen model.
  Json get model =>
      models.where((row) => row['id'] == _text['model']!.text).firstOrNull ??
      models.firstOrNull ??
      const {};

  @override
  List<String> get providers =>
      {for (final row in desktop.offers(kind)) row['provider']! as String}
          .toList();

  @override
  bool _reaches(Fields source) {
    final space = desktop.recognitionModel(source.json)?['workspace'] == true
        ? source.text('workspaceId').trim()
        : '';
    return source.text('apiUrl').trim() == _address &&
        space == (model['workspace'] == true ? value('workspaceId') : '');
  }

  @override
  String get _keyHasSpace => desktop.l('asr.hint.key');

  @override
  String _keyLooksWrong(String key) => switch (provider) {
    'qwen' when !key.startsWith('sk-') => desktop.l('asr.hint.bailianKey'),
    'deepseek' when !key.startsWith('sk-') => desktop.l('asr.hint.deepseekKey'),
    'xai' when !key.startsWith('xai-') => desktop.l('asr.hint.xaiKey'),
    _ => '',
  };

  /// Every speech provider has an address of its own.
  @override
  String get _addressMissing => '';

  /// Older settings name the provider and model by their route.
  @override
  Json _opened(Json saved) {
    final model = desktop.recognitionModel(saved);
    return {
      ...saved,
      'provider': model?['provider'] ?? saved['provider'],
      if (model != null && model['provider'] != 'openai_compat')
        'model': model['id'],
    };
  }

  @override
  bool _lends(Json row) =>
      row['provider'] != 'openai_compat' && Fields(row).text('apiUrl').isEmpty;

  @override
  Json _defaults(String provider, String id) {
    final last = _lastLike(provider, id);
    return {
      'id': id,
      'provider': provider,
      'name': '',
      'model': modelsOf(provider).firstOrNull?['id'] ?? '',
      'apiUrl': last?['apiUrl'] ?? '',
      'apiKey': '',
      'apiKeyRef': last?['apiKeyRef'],
      'console': last?['console'] ?? 'new',
      'otherKey': '',
      'otherKeyRef': last?['otherKeyRef'],
      'appId': last?['appId'] ?? '',
      'workspaceId': last?['workspaceId'] ?? '',
      'protocol': 'auto',
      'omniPrompt': faithfulPrompt,
    };
  }

  void changeModel(String id) {
    _text['model']!.text = id;
    if (model['customUrl'] != true) _text['apiUrl']!.clear();
    changedAddress();
  }

  /// Each console has a key of its own, and the other one is kept.
  void changeConsole(String console) {
    if (console == _chosen['console']) return;
    final key = _text['apiKey']!.text;
    _text['apiKey']!.text = _chosen['otherKey'] as String? ?? '';
    _chosen = {
      ..._chosen,
      'console': console,
      'otherKey': key,
      'apiKeyRef': _chosen['otherKeyRef'],
      'otherKeyRef': _chosen['apiKeyRef'],
    };
  }

  @override
  Json get row {
    final key = value('apiKey');
    final otherKey = (_chosen['otherKey'] as String? ?? '').trim();
    return {
      for (final MapEntry(:key, :value) in _chosen.entries)
        if (!key.endsWith('Ref')) key: value,
      'name': value('name'),
      'model': value('model', or: model['id'] as String? ?? ''),
      'apiUrl': model['customUrl'] == true ? _address : '',
      'appId': value('appId'),
      'workspaceId': value('workspaceId'),
      'omniPrompt': _text['omniPrompt']!.text,
      'apiKey': key,
      if (key.isEmpty) 'apiKeyRef': ?savedKey,
      'otherKey': otherKey,
      if (otherKey.isEmpty && _sameDestination)
        'otherKeyRef': ?_chosen['otherKeyRef'],
    };
  }
}
