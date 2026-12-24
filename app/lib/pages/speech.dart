import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../desktop.dart';
import '../engines/languages.dart';
import '../engines/local_models.dart';
import '../engines/local_options.dart';
import '../engines/service_section.dart';
import '../engines/services.dart';
import '../engines/speech_test.dart';
import '../glyphs.dart';
import '../rows.dart';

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
  bool _devicesFailed = false;

  /// A test, a model being loaded or a move of the models is under way.
  bool _held = false;
  bool _advanced = false;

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

  /// Model files can be put in place by hand, so look again each time.
  void _turned() {
    if (!_shown) return;
    final desktop = _desktop;
    unawaited(
      Future.wait([desktop.weights(), desktop.refreshHealth()])
          .then<void>((_) {})
          .catchError(desktop.error),
    );
    if (_devices == null) unawaited(_findDevices());
  }

  Future<void> _findDevices() async {
    List<String>? devices;
    try {
      devices = (await _desktop.core.call('accelerators') as List?)
          ?.cast<String>();
    } catch (_) {
      // The page says that the check failed.
    }
    if (!mounted) return;
    setState(() {
      _devices = devices;
      _devicesFailed = devices == null;
    });
  }

  /// A model enters and leaves memory without telling, so ask while that can
  /// happen and be seen.
  void _watchMemory() {
    final desktop = _desktop;
    if (!_shown || !_windowShown || !_local) return;
    final idle = desktop.prefs.json['localAsr.unloadIdleSeconds'];
    final loaded = desktop.health.json['loaded'];
    final chosen = desktop.prefs.text('localAsr.modelId');
    final changes = loaded == null
        ? idle != 0 && _installed
        : idle != null || loaded != chosen;
    if (changes) {
      unawaited(desktop.refreshHealth().catchError(desktop.error));
    }
  }

  bool get _local => _desktop.prefs.text('workMode', 'local') == 'local';
  bool get _installed =>
      Prefs(_desktop.localModel ?? const {}).flag('installed');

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
    final Desktop(:l) = desktop;
    final local = _local;
    final service = desktop.speechService;
    final problem = switch (service) {
      _ when local => _installed ? '' : l('modeStatus.modelNotDownloaded'),
      null => l('modeStatus.noAsrService'),
      final service => desktop.missing(service),
    };
    final locked = _held || desktop.busy;
    // One child, because a list forgets the state of what scrolls away.
    return SectionsView(
      children: [
        SectionColumn(
          children: [
            SettingSection(
              title: l('workMode.title'),
              footer: l('workMode.${local ? 'local' : 'cloudApi'}.privacy'),
              rows: [
                for (final (mode, key) in const [
                  ('local', 'local'),
                  ('cloud_api', 'cloudApi'),
                ])
                  SettingRow(
                    leading: SelectionCheck(visible: local == (key == 'local')),
                    title: l('mode.$key'),
                    subtitle: l('workMode.$key.desc'),
                    onTap: locked || local == (key == 'local')
                        ? null
                        : () => desktop.save({'workMode': mode}),
                  ),
                // The list of models says so itself.
                if (!local && problem.isNotEmpty)
                  WarningRow(l('workMode.hintBlocked', {'reason': problem})),
              ],
            ),
            if (local)
              LocalModels(devices: _devices, locked: locked, hold: _hold)
            else ...[
              const ServiceSection(ServiceKind.asr),
              const _CloudLanguage(),
            ],
            SpeechTest(
              key: ValueKey(local),
              local: local,
              locked: locked || problem.isNotEmpty,
              hold: _hold,
            ),
            if (local) ...[
              SettingSection(
                rows: [
                  SettingRow(
                    glyph: AppGlyphs.sliders,
                    title: l('voiceEngine.advanced'),
                    subtitle: l('voiceEngine.advancedDesc'),
                    trailing: RotatedBox(
                      quarterTurns: _advanced ? 2 : 0,
                      child: const GlyphIcon(Glyphs.chevronDown),
                    ),
                    onTap: () => setState(() => _advanced = !_advanced),
                  ),
                ],
              ),
              if (_advanced) ...[
                LocalOptions(
                  devices: _devices,
                  devicesFailed: _devicesFailed,
                  locked: locked,
                ),
                ModelStorage(locked: locked, hold: _hold),
              ],
            ],
          ],
        ),
      ],
    );
  }
}

/// The language that cloud services are told to expect.
class _CloudLanguage extends StatelessWidget {
  const _CloudLanguage();

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :prefs, speechService: service) = desktop;
    final language = prefs.text('cloudAsr.language', 'auto');
    return SettingSection(
      footer: l('cloudAsrLanguage.help'),
      rows: [
        OptionsRow(
          glyph: AppGlyphs.language,
          title: l('cloudAsrLanguage.title'),
          subtitle: l('cloudAsrLanguage.desc'),
          options: [
            ('auto', l('common.auto')),
            for (final code in speechLanguages)
              (code, languageName(desktop, code)),
          ],
          value: language,
          onChanged: (code) => desktop.save({'cloudAsr.language': code}),
        ),
        if (language != 'auto' &&
            service != null &&
            desktop.recognitionModel(service)?['language'] != true)
          WarningRow(
            l('cloudAsrLanguage.unsupported', {
              'name': desktop.titleOf(ServiceKind.asr, service),
            }),
          ),
      ],
    );
  }
}
