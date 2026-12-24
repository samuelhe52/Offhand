import 'package:flutter/foundation.dart';

import '../app_page.dart';
import '../core.dart';
import '../desktop.dart';

/// One dictation in History and what its row is doing. It outlives the row,
/// which exists only while it is in view.
class Dictation extends ChangeNotifier {
  Dictation(this.entry);

  /// Replaced when History changes. The page rebuilds its rows then.
  Entry entry;

  bool _open = false;
  String _busy = '';
  String _error = '';

  /// Whether the details show.
  bool get open => _open;
  set open(bool open) {
    _open = open;
    notifyListeners();
  }

  /// What is being done to it: `retry`, `remove`, `star` or `export`.
  String get busy => _busy;

  /// Why the last of these failed.
  String get error => _error;

  /// Whether the button for [name] is enabled. It stays enabled while it works,
  /// when [run] ignores it: prism_ui 0.2.0 fails an assertion when a click
  /// turns off its own button.
  bool may(String name) => _busy.isEmpty || _busy == name;

  /// Does one thing at a time to this dictation.
  Future<void> run(
    Desktop desktop,
    String name,
    Future<void> Function() work, {
    String Function(String reason)? explain,
  }) async {
    if (_busy.isNotEmpty) return;
    _busy = name;
    _error = '';
    notifyListeners();
    try {
      await work();
    } catch (failure) {
      _error = explain?.call('$failure') ?? '$failure';
      _open = true;
      // Nobody listens while the row is out of view.
      if (desktop.page.value != AppPage.history || !hasListeners) {
        desktop.error(_error);
      }
    }
    _busy = '';
    notifyListeners();
  }
}

const _failures = {
  'no_transcript': 'recorder.noTranscript',
  'no_text': 'recorder.noTranscript',
  'empty_after_processing': 'recorder.emptyAfterProcessing',
  'provider_timeout': 'err.provider.timeout',
  'provider_unreachable': 'err.provider.unreachable',
  'provider_bad_key': 'err.provider.badKey',
  'provider_forbidden': 'err.provider.forbidden',
  'provider_rate_limit': 'err.provider.rateLimit',
  'provider_no_model': 'err.provider.noModel',
  'provider_failed': 'record.providerFailed',
};

/// A History entry as the core stores it. Entries from old versions and
/// backups may lack any of the details.
extension type const Entry(Json json) {
  String text(String key) => switch (json[key]) {
    final String text => text,
    _ => '',
  };

  num? number(String key) => switch (json[key]) {
    final num number => number,
    _ => null,
  };

  String get id => text('id');
  DateTime get time =>
      DateTime.fromMillisecondsSinceEpoch(number('timestamp')?.toInt() ?? 0);
  bool get favorite => json['favorite'] == true;
  bool get hasAudio => json['hasAudio'] == true;
  bool get edited => number('manualEditedAt') != null;
  bool get pending => text('status') == 'processing';

  /// The words as the service heard them.
  String get heard => text('asrText');

  /// The words that were typed.
  String get words {
    if (json['isEmpty'] == true) return '';
    final cleaned = text('llmText');
    return cleaned.isNotEmpty ? cleaned : heard;
  }

  /// How long it took to say, in seconds.
  double get seconds => [
    for (final key in ['durationSec', 'asrDurationSec', 'audioDurationSec'])
      number(key)?.toDouble() ?? 0,
  ].firstWhere((seconds) => seconds > 0, orElse: () => 0);

  String get _code {
    final code = text('failReasonCode');
    return code.isNotEmpty ? code : text('status');
  }

  bool get timedOut =>
      _code == 'processing_timeout' || text('status') == 'processing_timeout';

  /// Whether something went wrong, other than nothing having been said.
  bool failed(Desktop desktop) =>
      problem(desktop).isNotEmpty &&
      text('status') != 'no_text' &&
      text('failReasonCode') != 'no_transcript';

  /// Why there is no text, or no cleaned text.
  String problem(Desktop desktop) {
    final Desktop(:l, :t) = desktop;
    final code = _code;
    if (code == 'processing_timeout') {
      return l(
        hasAudio
            ? 'recorder.processingTimeout'
            : 'recorder.processingTimeoutDetail',
      );
    }
    if (code == 'interrupted') {
      return t('Transcription was interrupted.', '识别被中断。');
    }
    if (_failures[code] case final known?) return l(known);
    for (final key in ['error', 'failReason']) {
      if (text(key).isNotEmpty) return text(key);
    }
    return code == 'failed' ? l('record.providerFailed') : '';
  }

  /// Where and how it was recognized, how long it is and how long that took.
  String details(Desktop desktop) {
    final Desktop(:l, :t) = desktop;
    final mode = text('workMode');
    final provider = text('asrProvider');
    final model = text('asrModel').isNotEmpty ? text('asrModel') : provider;
    final heard = number('asrMs');
    final cleaned = number('llmMs');
    final ai = text('aiProvider');
    return [
      if (mode.isNotEmpty) ...[
        l(switch (mode) {
          'server' => 'record.modeServer',
          'cloud_api' => 'record.modeCloudApi',
          _ => 'record.modeLocal',
        }),
        if (model.isNotEmpty)
          'ASR: $model'
              '${mode == 'cloud_api' && provider.isNotEmpty && provider != model ? ' ($provider)' : ''}',
        if (ai.isNotEmpty && ai != 'server' && (cleaned ?? 0) > 0)
          'AI: $ai${text('aiModel').isEmpty ? '' : ' (${text('aiModel')})'}',
      ],
      l('record.voiceLength', {'sec': seconds.toStringAsFixed(1)}),
      if (number('speechMs') case final speech?)
        '${t('Speech', '说话时长')} ${(speech / 1000).toStringAsFixed(1)}s',
      if (heard != null || cleaned != null)
        l('record.recognizeTime', {
          'total': (((heard ?? 0) + (cleaned ?? 0)) / 1000).toStringAsFixed(1),
          'asr': heard ?? 0,
          'llm': cleaned ?? 0,
        }),
    ].join(' · ');
  }
}
