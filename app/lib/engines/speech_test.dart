import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../glyphs.dart';
import '../player.dart';
import '../rows.dart';
import 'local_models.dart';
import 'services.dart';

/// Recognizes a built-in recording with the engine in use.
class SpeechTest extends StatefulWidget {
  const SpeechTest({
    super.key,
    required this.local,
    required this.locked,
    required this.hold,
  });

  final bool local;

  /// Something else is going on, or the engine is not set up.
  final bool locked;
  final Hold hold;

  @override
  State<SpeechTest> createState() => _SpeechTestState();
}

class _SpeechTestState extends State<SpeechTest> {
  late Desktop _desktop;
  StreamSubscription<void>? _ended;

  /// The recording the person chose. Otherwise it follows the language.
  String? _chosen;
  bool _playing = false;
  bool _testing = false;
  Prefs? _result;
  String _problem = '';

  String get _clip {
    if (_chosen case final chosen?) return chosen;
    final languages = _desktop.localModel?['languages'];
    return widget.local && listEquals(languages as List?, const ['en'])
        ? 'en'
        : _desktop.t('en', 'zh');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _desktop = Desktop.of(context);
    if (_ended != null) return;
    _ended = Player.ended.listen((_) => _silent());
    _desktop.page.addListener(_stop);
  }

  @override
  void dispose() {
    _desktop.page.removeListener(_stop);
    unawaited(_ended?.cancel());
    if (_playing) unawaited(Player.stop());
    _playing = false;
    super.dispose();
  }

  void _silent() {
    _playing = false;
    if (mounted) setState(() {});
  }

  void _stop() {
    if (!_playing) return;
    _silent();
    unawaited(Player.stop());
  }

  Future<void> _play() async {
    if (_playing) return _stop();
    setState(() => _playing = true);
    try {
      final length = await Player.load('clip-$_clip');
      // Stopped while it was loading.
      if (!_playing) return;
      if (length != null && await Player.play()) return;
      _desktop.error(_desktop.t('This clip could not be played.', '无法播放这段音频。'));
    } catch (failure) {
      _desktop.error(failure);
    }
    _silent();
  }

  void _reset() {
    _stop();
    setState(() {
      _result = null;
      _problem = '';
    });
  }

  Future<void> _test() => widget.hold(() async {
    _reset();
    setState(() => _testing = true);
    final desktop = _desktop;
    final service = widget.local ? null : desktop.speechService;
    Prefs? result;
    String problem = '';
    try {
      result = Prefs(
        await desktop.core.call('test_service', {
          'kind': widget.local ? 'local' : 'asr',
          'profileId': ?service?['id'],
          'language': _clip,
        }) as Json,
      );
    } catch (failure) {
      problem = '$failure';
    }
    if (mounted) {
      setState(() {
        _testing = false;
        // It would say nothing about a service that has changed since.
        if (widget.local || mapEquals(service, desktop.speechService)) {
          _result = result;
          _problem = problem;
        }
      });
    }
    if (widget.local) await desktop.refreshHealth().catchError(desktop.error);
  });

  @override
  Widget build(BuildContext context) {
    final Desktop(:l, :t) = _desktop;
    final clip = _clip;
    final result = _result;
    return SettingSection(
      title: l('asrTest.title'),
      footer: clip == 'zh'
          ? l('asrTest.desc')
          : t(
              'Tests speed and accuracy with a built-in English clip. AI '
                  'cleanup is not included.',
              '使用内置的英文音频测试识别速度和准确度，不经过 AI 整理。',
            ),
      rows: [
        OptionsRow<String>(
          glyph: AppGlyphs.volume,
          title: t('Test clip', '测试音频'),
          options: [('zh', l('local.lang.zh')), ('en', l('local.lang.en'))],
          value: clip,
          onChanged: _testing
              ? null
              : (language) {
                  _reset();
                  setState(() => _chosen = language);
                },
        ),
        SettingRow(
          glyph: _playing ? AppGlyphs.pause : AppGlyphs.play,
          title: l(_playing ? 'asrTest.pause' : 'asrTest.play'),
          onTap: _play,
        ),
        SettingRow(
          glyph: AppGlyphs.mic,
          title: l(
            _testing
                ? 'asrTest.testing'
                : _problem.isEmpty
                ? 'asrTest.start'
                : 'common.retry',
          ),
          trailing: _testing ? const ActivityIndicator(size: 18) : null,
          onTap: widget.locked ? null : _test,
        ),
        if (_problem.isNotEmpty)
          WarningRow(l('asrTest.failed', {'message': _problem})),
        if (result != null)
          DecorationListItem(
            title: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: SelectableText(result.text('text', l('asrTest.noResult'))),
            ),
            subtitle: Text(
              [
                l(widget.local ? 'asrTest.modeLocal' : 'asrTest.modeCloudApi'),
                result.text('model'),
                l('asrTest.audioLen', {
                  'sec': clipSeconds[clip]!.toStringAsFixed(1),
                }),
                l('asrTest.elapsed', {'ms': result.number('elapsedMs', 0)}),
              ].join(' · '),
            ),
          ),
      ],
    );
  }
}
