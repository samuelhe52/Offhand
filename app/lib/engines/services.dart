import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../core.dart';
import '../desktop.dart';

/// The two kinds of service. Their names also start the names of their texts.
enum ServiceKind {
  ai('cloudAi'),
  asr('cloudAsr');

  const ServiceKind(this._group);

  final String _group;

  /// The settings that hold the services and the one in use.
  String get list => '$_group.profiles';
  String get active => '$_group.activeProfileId';
}

/// Seconds of speech in the built-in recordings of `fixtures`.
const clipSeconds = {'zh': 3.05, 'en': 10.84};

/// The scheme, host and port of a web address, or nothing if it is not one.
String origin(String address) {
  final url = Uri.tryParse(address.trim());
  final valid =
      url != null &&
      (url.isScheme('https') || url.isScheme('http')) &&
      url.host.isNotEmpty &&
      url.userInfo.isEmpty;
  return valid ? url.origin : '';
}

String latency(int ms) =>
    ms < 1000 ? '${ms}ms' : '${(ms / 1000).toStringAsFixed(1)}s';

enum Tone { plain, good, slow, bad }

const _consoles = {
  'deepseek': 'https://platform.deepseek.com/api_keys',
  'qwen': 'https://bailian.console.aliyun.com',
  'doubao': 'https://console.volcengine.com/speech/app',
  'mimo': 'https://xiaoai.mi.com',
  'zhipu': 'https://open.bigmodel.cn/usercenter/proj-mgmt/apikeys',
  'groq': 'https://console.groq.com/keys',
  'openrouter': 'https://openrouter.ai/keys',
  'openai': 'https://platform.openai.com/api-keys',
  'google': 'https://aistudio.google.com/apikey',
  'xai': 'https://console.x.ai/team/default/api-keys',
  'openai_compat': 'https://platform.openai.com/docs/api-reference/audio/createTranscription',
};

/// Where the provider hands out keys.
String? consoleUrl(ServiceKind kind, String provider) =>
    switch ((kind, provider)) {
      (ServiceKind.ai, 'doubao') => 'https://console.volcengine.com/ark',
      (ServiceKind.ai, 'openrouter') => 'https://openrouter.ai/settings/keys',
      (ServiceKind.ai, 'openai_compat' || 'mimo') => null,
      _ => _consoles[provider],
    };

const _providerKeys = {
  'qwen': 'qwenPlatform',
  'google': 'gemini',
  'openai_compat': 'openaiCompat',
};

const _blurbs = {
  'qwen-audio-3.1-asr-flash-streaming': 'qwenAudio31Stream',
  'qwen-audio-3.0-asr-flash-streaming': 'qwenAudioStream',
  'qwen3-asr-flash-realtime': 'qwenRealtime',
  'qwen3.8-omni-flash': 'omni38',
  'qwen3.8-omni-flash-realtime': 'omni38Realtime',
  'qwen3.5-omni-plus': 'omniPlus',
  'qwen3.5-omni-flash': 'omniFlash',
  'qwen3-asr-flash': 'qwen',
};

final _turns = Expando<Future<void>>();

extension Services on Desktop {
  List<Json> services(ServiceKind kind) => prefs.list(kind.list);

  /// The speech models or AI providers on offer.
  List<Json> offers(ServiceKind kind) =>
      (catalog[kind.name] as List?)?.cast<Json>() ?? const [];

  /// How the last test of each service went, by its id.
  Json get checks => prefs.json['serviceChecks'] as Json? ?? const {};

  /// Saves what [patch] answers after every change asked for before it, so
  /// that two of them never undo each other. Both kinds share [checks].
  Future<bool> change(Json Function() patch) {
    final before = _turns[this];
    Future<bool> run() async {
      await before;
      return save(patch());
    }

    return _turns[this] = run();
  }

  String providerName(ServiceKind kind, String id) => switch (kind) {
    ServiceKind.asr => l('asrProvider.${_providerKeys[id] ?? id}'),
    ServiceKind.ai when id == 'groq' => 'Groq',
    ServiceKind.ai => l(
      'aiProvider.${id == 'openai_compat' ? 'openaiCompat' : id}',
    ),
  };

  /// Who runs the console of a speech provider.
  String platformName(String provider) => switch (provider) {
    'doubao' || 'qwen' || 'mimo' => l('asrPlatform.$provider'),
    'openai_compat' => l('asrPlatform.openaiCompat'),
    'openai' => 'OpenAI',
    'google' => 'Google Gemini',
    'xai' => 'xAI',
    'deepseek' => 'DeepSeek',
    _ => providerName(ServiceKind.asr, provider),
  };

  String providerHint(String id) {
    final text = l('asrProvider.${_providerKeys[id] ?? id}Blurb');
    final abroad = const {'groq', 'openai', 'google', 'xai', 'openrouter'};
    return abroad.contains(id)
        ? '$text ${l('asrProvider.regionGlobal')}'
        : text;
  }

  String blurb(Json model) {
    final provider = model['provider']! as String;
    final key = _blurbs[model['id']] ?? _providerKeys[provider] ?? provider;
    final suffix = const {'google', 'openai'}.contains(provider)
        ? model['live'] == true
              ? 'Live'
              : 'File'
        : '';
    return l('asrProvider.$key${suffix}Blurb');
  }

  /// The model a speech service runs. Older settings name the model by its
  /// route or by the provider's own name for it.
  Json? recognitionModel(Json service) {
    final models = offers(ServiceKind.asr);
    final first = models
        .where(
          (row) =>
              row['provider'] == service['provider'] ||
              row['route'] == service['provider'],
        )
        .firstOrNull;
    if (first == null) return null;
    return models
            .where(
              (row) =>
                  row['provider'] == first['provider'] &&
                  (row['id'] == service['model'] ||
                      row['apiModel'] == service['model']),
            )
            .firstOrNull ??
        first;
  }

  /// What the service still needs before it works.
  String missing(Json service) => switch (service['problem']) {
    final String key => l(key),
    _ => '',
  };

  String titleOf(ServiceKind kind, Json service) {
    final Prefs row = Prefs(service);
    if (kind == ServiceKind.ai) {
      return row.text('model', l('aiProvider.noModel'));
    }
    final provider = recognitionModel(service)?['provider'];
    return row.text(
      'name',
      providerName(kind, provider as String? ?? row.text('provider')),
    );
  }

  String subtitleOf(ServiceKind kind, Json service) {
    final row = Prefs(service);
    final String label;
    var address = origin(row.text('apiUrl'));
    if (kind == ServiceKind.asr) {
      final model = recognitionModel(service);
      label = row.text(
        'model',
        model?['id'] as String? ?? row.text('provider'),
      );
      if (model?['customUrl'] != true) address = '';
    } else {
      label = providerName(kind, row.text('provider'));
      final usual = offers(kind)
          .where((offer) => offer['id'] == service['provider'])
          .firstOrNull;
      if (address == origin(usual?['url'] as String? ?? '')) address = '';
    }
    return address.isEmpty ? label : '$label · ${address.split('://').last}';
  }

  /// How long a test took, judged against [audio] seconds of speech.
  ({String label, Tone tone}) grade(int ms, [num? audio]) {
    final limits = audio == null
        ? const [200, 500, 1000, 2000]
        : [
            for (final each in const [150, 300, 500, 800]) each * audio,
          ];
    final level = limits.indexWhere((limit) => ms < limit);
    const keys = ['instant', 'fast', 'normal', 'slow'];
    return (
      label: l('grade.${level < 0 ? 'tooSlow' : keys[level]}'),
      tone: switch (level) {
        < 0 => Tone.bad,
        3 => Tone.slow,
        _ => Tone.good,
      },
    );
  }

  String dateAndTime(int ms) =>
      DateFormat.yMd(chinese ? 'zh_CN' : 'en')
          .add_jms()
          .format(DateTime.fromMillisecondsSinceEpoch(ms));

  /// Whether [service] is still saved exactly as it was.
  bool unchanged(ServiceKind kind, Json service) =>
      services(kind).any((row) => mapEquals(row, service));
}
