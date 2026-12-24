import '../core.dart';
import '../desktop.dart';

enum Status { ok, off, unknown, bad }

/// One part that dictation needs, and the page that sets it up.
typedef Part = ({String name, Status status, String detail, String page});

const _day = 86400000;

/// [devices] and [memory] are null until the core has answered.
List<Part> partsOf(
  Desktop desktop, {
  required List<String>? devices,
  required int? memory,
  required bool checking,
}) {
  final Desktop(:l, :t, :prefs, :health) = desktop;
  final local = prefs.text('workMode') == 'local';
  final speech = desktop.speechService;
  final model = desktop.localModel;
  final loaded = health.json['loaded'] as String? ?? '';
  Part part(String name, Status status, String detail, [String? page]) => (
    name: l('diagnostics.health.$name'),
    status: status,
    detail: detail,
    page: page ?? 'speech',
  );
  return [
    part(
      'workMode',
      Status.ok,
      l('diagnostics.mode.${local ? 'local' : 'cloud'}'),
    ),
    if (local) ...[
      if (model?['installed'] == true)
        part('asr', Status.ok, '${model!['id']}')
      else
        part(
          'asr',
          Status.bad,
          l(
            model == null
                ? 'diagnostics.noModel'
                : 'modeStatus.modelNotDownloaded',
          ),
        ),
      part(
        'localEngine',
        Status.ok,
        [
          loaded.isEmpty ? l('diagnostics.modelUnloaded') : loaded,
          if (memory != null) '${t('Process memory', '进程内存')} $memory MB',
        ].join(' · '),
      ),
      part(
        'compute',
        devices == null ? Status.unknown : Status.ok,
        devices == null
            ? l(checking ? 'diagnostics.checking' : 'diagnostics.noCompute')
            : ['CPU', ...devices].join(l('diagnostics.deviceSeparator')),
      ),
    ] else
      _service(desktop, speech, ai: false, shownAs: 'asr', page: 'speech'),
    if (!prefs.flag('aiEnabled'))
      part('ai', Status.off, l('diagnostics.aiDisabled'), 'cleanup')
    else if (!local &&
        speech != null &&
        _speechModel(desktop, speech)?['integrated'] == true)
      // This service also cleans up what it hears.
      _service(desktop, speech, ai: false, shownAs: 'ai', page: 'speech')
    else
      _service(
        desktop,
        desktop.aiService,
        ai: true,
        shownAs: 'ai',
        page: 'providers',
      ),
  ];
}

Part _service(
  Desktop desktop,
  Json? profile, {
  required bool ai,
  required String shownAs,
  required String page,
}) {
  final Desktop(:l, :prefs) = desktop;
  Part part(Status status, String detail) => (
    name: l('diagnostics.health.$shownAs'),
    status: status,
    detail: detail,
    page: page,
  );
  if (profile == null) {
    return part(
      Status.bad,
      l('diagnostics.${ai ? 'incomplete' : 'notConfiguredProvider'}'),
    );
  }
  final model = ai ? null : _speechModel(desktop, profile);
  final chosen = '${profile['model'] ?? ''}';
  final name = l('diagnostics.providerModel', {
    'provider': _provider(
      desktop,
      '${model?['provider'] ?? profile['provider']}',
      ai: ai,
    ),
    'model': chosen.isNotEmpty ? chosen : model?['id'] ?? profile['provider']!,
  });
  if (profile['problem'] case final String problem) {
    return part(
      Status.bad,
      ai
          ? l('diagnostics.incomplete')
          : problem == 'asrProvider.missingKey'
          ? l('diagnostics.missingKey', {'provider': name})
          : '$name — ${l(problem)}',
    );
  }
  final check = (prefs.json['serviceChecks'] as Json?)?[profile['id']] as Json?;
  final recent =
      check != null &&
      DateTime.now().millisecondsSinceEpoch - (check['at']! as num) < _day;
  if (recent && check['ok'] == true) return part(Status.ok, name);
  final result = l(
    '${ai ? 'ai' : 'asr'}.status.${recent ? 'unavailable' : 'untested'}',
  );
  return part(recent ? Status.bad : Status.unknown, '$name — $result');
}

String _provider(Desktop desktop, String id, {required bool ai}) {
  if (ai && id == 'groq') return 'Groq';
  final key = switch (id) {
    'openai_compat' => 'openaiCompat',
    'qwen' when !ai => 'qwenPlatform',
    'google' when !ai => 'gemini',
    _ => id,
  };
  return desktop.l('${ai ? 'aiProvider' : 'asrProvider'}.$key');
}

/// The catalog's entry for a cloud speech service. Old profiles name a route
/// instead of a provider.
Json? _speechModel(Desktop desktop, Json profile) {
  final models = (desktop.catalog['asr']! as List).cast<Json>();
  final first = models
      .where(
        (model) =>
            model['provider'] == profile['provider'] ||
            model['route'] == profile['provider'],
      )
      .firstOrNull;
  if (first == null) return null;
  return models
          .where(
            (model) =>
                model['provider'] == first['provider'] &&
                (model['id'] == profile['model'] ||
                    model['apiModel'] == profile['model']),
          )
          .firstOrNull ??
      first;
}
