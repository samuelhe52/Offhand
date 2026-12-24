import 'dart:async';

import 'package:flutter/widgets.dart';

import '../app_page.dart';
import '../desktop.dart';
import '../engines/languages.dart';
import '../engines/local_models.dart';
import '../engines/local_options.dart';
import '../engines/microphone.dart';
import '../engines/service_section.dart';
import '../engines/services.dart';
import '../rows.dart';
import '../shell/page.dart';

/// Everything between the person's voice and the recognized text.
class SpeechPage extends StatefulWidget {
  const SpeechPage({super.key});

  @override
  State<SpeechPage> createState() => _SpeechPageState();
}

class _SpeechPageState extends State<SpeechPage> {
  late Desktop _desktop;
  bool _opened = false;
  late final Timer _timer;
  late final AppLifecycleListener _lifecycle;
  bool _windowShown = true;

  /// The graphics cards found, or null while that is unknown.
  List<String>? _devices;

  /// A model is being loaded, or the models are being moved.
  bool _held = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _watchMemory());
    _lifecycle = AppLifecycleListener(
      onHide: () => _windowShown = false,
      onShow: () => _windowShown = true,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _desktop = Desktop.of(context);
    if (_opened) return;
    _opened = true;
    _desktop.page.addListener(_turned);
    _turned();
  }

  @override
  void dispose() {
    _timer.cancel();
    _lifecycle.dispose();
    _desktop.page.removeListener(_turned);
    super.dispose();
  }

  bool get _shown => _desktop.page.value == AppPage.speech;

  /// Model files can be put in place by hand, and microphones plugged in, so
  /// look again each time.
  void _turned() {
    if (!_shown) return;
    final desktop = _desktop;
    unawaited(
      Future.wait([
        desktop.weights(),
        desktop.refreshHealth(),
        desktop.devices(),
      ]).then<void>((_) {}).catchError(desktop.error),
    );
    if (_devices == null) unawaited(_findDevices());
  }

  Future<void> _findDevices() async {
    List<String>? devices;
    try {
      devices = (await _desktop.core.call('accelerators') as List?)
          ?.cast<String>();
    } catch (_) {
      // Then there is no choice of a graphics card.
    }
    if (mounted) setState(() => _devices = devices);
  }

  /// A model enters and leaves memory without telling, so ask while that can
  /// happen and be seen.
  void _watchMemory() {
    final desktop = _desktop;
    if (!_shown || !_windowShown || !_local) return;
    final idle = desktop.prefs['localAsr.unloadIdleSeconds'];
    final loaded = desktop.health.json['loaded'];
    final chosen = desktop.prefs.text('localAsr.modelId');
    final model = Fields(desktop.localModel ?? const {});
    final changes = loaded == null
        ? idle != 0 && model.flag('installed')
        : idle != null || loaded != chosen;
    if (changes) {
      unawaited(desktop.refreshHealth().catchError(desktop.error));
    }
  }

  bool get _local => _desktop.prefs.text('workMode') == 'local';

  Future<void> _hold(Future<void> Function() work) async {
    setState(() => _held = true);
    try {
      await work();
    } finally {
      if (mounted) setState(() => _held = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :health) = desktop;
    final local = _local;
    final locked = _held || desktop.busy;
    return AppPageView(
      AppPage.speech,
      sections: [
        SettingSection(
          rows: [
            SegmentsRow(
              title: l('workMode.title'),
              width: 320,
              segments: [
                ('local', l('mode.local${health.mac ? 'Mac' : ''}')),
                ('cloud_api', l('mode.cloudApi')),
              ],
              value: local ? 'local' : 'cloud_api',
              onChanged: (mode) => desktop.save({'workMode': mode}),
              blocked: desktop.busy
                  ? desktop.t('Finish the dictation first.', '请先结束当前的听写。')
                  : _held
                  ? desktop.t('A model is loading.', '正在加载模型。')
                  : '',
            ),
          ],
        ),
        if (local)
          LocalModels(
            key: const ValueKey('models'),
            locked: locked,
            hold: _hold,
          )
        else
          const ServiceSection(ServiceKind.asr, key: ValueKey('services')),
        const _Listening(key: ValueKey('listening')),
        if (local)
          LocalOptions(
            key: const ValueKey('advanced'),
            devices: _devices,
            locked: locked,
            hold: _hold,
          ),
      ],
    );
  }
}

/// The microphone, and what the engine is told to expect from it.
class _Listening extends StatelessWidget {
  const _Listening({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :prefs, speechService: service) = desktop;
    final local = prefs.text('workMode') == 'local';
    final name = local ? 'localAsr.language' : 'cloudAsr.language';
    final language = prefs.text(name);
    final languages = local
        ? (desktop.localModel?['languages'] as List?)?.cast<String>() ??
              const <String>[]
        : speechLanguages;
    final model = local || service == null
        ? null
        : desktop.recognitionModel(service);
    final ignored =
        !local &&
        language != 'auto' &&
        service != null &&
        model?['language'] != true;
    return SettingSection(
      title: l('mic.title'),
      rows: [
        const MicrophoneRow(),
        PrefToggle(
          'micNoiseSuppression',
          title: desktop.t('Reduce background noise', '降低背景噪声'),
        ),
        OptionsRow(
          title: l('cloudAsrLanguage.title'),
          subtitle: ignored ? l('cloudAsrLanguage.unsupported') : null,
          problem: ignored,
          options: [
            ('auto', l('common.auto')),
            for (final code in {...languages, if (language != 'auto') language})
              (code, languageName(desktop, code)),
          ],
          value: language,
          onChanged: (code) => desktop.save({name: code}),
        ),
        PrefToggle(
          'streamingDisplayEnabled',
          title: l('appearance.streaming'),
          // What they still need.
          subtitle: model?['live'] != true
              ? l('appearance.streamingDesc')
              : !prefs.flag('streamingDisplayEnabled')
              ? null
              : model!['provider'] == 'doubao'
              ? desktop.t(
                  'Turn on Streaming ASR 2.0 in the Doubao console',
                  '请在豆包控制台开通流式语音识别 2.0',
                )
              : model['workspace'] == true &&
                    Fields(service!).text('workspaceId').isEmpty
              ? desktop.t(
                  'This service needs its workspace ID',
                  '需要为该服务填写业务空间 ID',
                )
              : null,
        ),
      ],
    );
  }
}
