import '../app_page.dart';
import '../core.dart';
import '../desktop.dart';
import '../engines/local_models.dart';
import '../engines/services.dart';

enum Status { ok, off, unknown, bad }

/// One part that dictation needs, and the page that sets it up.
typedef Part = ({String name, Status status, String detail, AppPage page});

const _day = 86400000;

List<Part> partsOf(Desktop desktop) {
  final Desktop(:l, :prefs, :localModel) = desktop;
  final local = prefs.text('workMode') == 'local';
  final speech = desktop.speechService;
  final installed = localModel != null && localModel['installed'] == true;
  return [
    if (local)
      (
        name: l('nav.speech'),
        status: installed ? Status.ok : Status.bad,
        detail: installed
            ? modelName(desktop, localModel)
            : l('modeStatus.modelNotDownloaded'),
        page: AppPage.speech,
      )
    else
      _service(desktop, speech, ai: false, page: AppPage.speech),
    if (!prefs.flag('aiEnabled'))
      (
        name: l('titleBar.aiCleanup'),
        status: Status.off,
        detail: l('diagnostics.aiDisabled'),
        page: AppPage.ai,
      )
    else if (desktop.speechCleansUp)
      _service(
        desktop,
        speech,
        ai: false,
        title: l('titleBar.aiCleanup'),
        page: AppPage.speech,
      )
    else
      _service(desktop, desktop.aiService, ai: true, page: AppPage.ai),
  ];
}

Part _service(
  Desktop desktop,
  Json? profile, {
  required bool ai,
  String? title,
  required AppPage page,
}) {
  final Desktop(:l, :prefs) = desktop;
  Part part(Status status, String detail) => (
    name: title ?? l(ai ? 'titleBar.aiCleanup' : 'nav.speech'),
    status: status,
    detail: detail,
    page: page,
  );
  if (profile == null) {
    return part(
      Status.bad,
      l(ai ? 'diagnostics.noAiService' : 'modeStatus.noAsrService'),
    );
  }
  final model = ai ? null : desktop.recognitionModel(profile);
  final chosen = '${profile['model'] ?? ''}';
  final name = l('diagnostics.providerModel', {
    'provider': desktop.providerName(
      ai ? ServiceKind.ai : ServiceKind.asr,
      '${model?['provider'] ?? profile['provider']}',
    ),
    'model': chosen.isNotEmpty ? chosen : model?['id'] ?? profile['provider']!,
  });
  if (desktop.missing(profile) case final missing when missing.isNotEmpty) {
    return part(Status.bad, '$name · $missing');
  }
  final check = desktop.checks[profile['id']] as Json?;
  final recent =
      check != null &&
      DateTime.now().millisecondsSinceEpoch - (check['at']! as num) < _day;
  if (recent && check['ok'] == true) return part(Status.ok, name);
  final result = l('asr.status.${recent ? 'unavailable' : 'untested'}');
  return part(recent ? Status.bad : Status.unknown, '$name · $result');
}
