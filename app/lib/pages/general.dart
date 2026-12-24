import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../engines/voice_action.dart';
import '../glyphs.dart';
import '../permission_rows.dart';
import '../rows.dart';
import '../shortcut_row.dart';

class GeneralPage extends StatelessWidget {
  const GeneralPage({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :health, :l, :t) = desktop;
    final mac = health.mac;
    final paste = prefs.text('pasteMethod', 'standard');
    return SectionsView(
      children: [
        SettingSection(
          title: l('settings.app.title'),
          rows: [
            OptionsRow(
              glyph: AppGlyphs.language,
              title: l('settings.general.language.title'),
              subtitle: l('settings.general.language.hint'),
              options: [
                ('system', l('language.auto')),
                ('zh-CN', l('language.zhCN')),
                ('en', l('language.en')),
              ],
              value: prefs.text('ui.language', 'system'),
              onChanged: (language) => desktop.save({'ui.language': language}),
            ),
            PrefToggle(
              'launchAtLogin',
              glyph: AppGlyphs.power,
              title: l('settings.app.autoLaunch${mac ? 'Mac' : ''}'),
              subtitle: l('settings.app.autoLaunchDesc${mac ? 'Mac' : ''}'),
            ),
            PrefToggle(
              'startHidden',
              glyph: AppGlyphs.dashboard,
              title: t('Start in the background', '启动时隐藏主窗口'),
              subtitle: t(
                'Open Offhand from the menu bar or system tray.',
                '可从菜单栏或系统托盘打开 Offhand。',
              ),
            ),
          ],
        ),
        if (mac) PermissionSection(title: l('settings.macPermissions.title')),
        const _Shortcuts(),
        const _Microphone(),
        SettingSection(
          title: l('settings.prefs.title'),
          rows: [
            PrefToggle(
              'readySoundEnabled',
              glyph: AppGlyphs.volume,
              title: l('settings.prefs.readySound'),
              subtitle: l('settings.prefs.readySoundDesc'),
            ),
            PrefToggle(
              'muteSystemAudioWhileRecording',
              glyph: AppGlyphs.block,
              title: l('settings.prefs.muteSystemAudio'),
              subtitle: l('settings.prefs.muteSystemAudioDesc'),
            ),
          ],
        ),
        SettingSection(
          title: l('settings.prefs.insertion'),
          footer: mac
              ? l('settings.prefs.insertionDesc')
              : t(
                  'Keep the original text field focused. Offhand copies the '
                      'transcript before it tries to paste.',
                  '请保持原输入框的焦点。Offhand 会先复制转写结果，再尝试粘贴。',
                ),
          rows: [
            if (mac)
              OptionsRow(
                glyph: AppGlyphs.paste,
                title: l('settings.prefs.pasteMethod'),
                subtitle: l('settings.prefs.pasteMethod.${paste}Desc'),
                options: [
                  for (final method in [
                    'standard',
                    'appleScript',
                    'directTyping',
                    'remoteTyping',
                  ])
                    (method, l('settings.prefs.pasteMethod.$method')),
                ],
                value: paste,
                onChanged: (method) => desktop.save({'pasteMethod': method}),
              ),
            PrefToggle(
              'protectClipboard',
              glyph: AppGlyphs.backupRestore,
              title: l('settings.prefs.protectClipboard'),
              subtitle: l('settings.prefs.protectClipboardDesc'),
            ),
            PrefToggle(
              'showTranscriptOnFailure',
              glyph: AppGlyphs.panel,
              title: l('settings.prefs.showTranscriptOnFailure'),
              subtitle: l('settings.prefs.showTranscriptOnFailureDesc'),
            ),
          ],
        ),
        const _Kept(),
      ],
    );
  }
}

class _Shortcuts extends StatefulWidget {
  const _Shortcuts();

  @override
  State<_Shortcuts> createState() => _ShortcutsState();
}

class _ShortcutsState extends State<_Shortcuts> {
  String _help = '';

  @override
  Widget build(BuildContext context) {
    final Desktop(:l, :health, :prefs) = Desktop.of(context);
    return SettingSection(
      title: l('settings.shortcuts.title'),
      footer: l('settings.shortcuts.escHint'),
      rows: [
        for (final (id, name, glyph) in [
          ('handsFree', 'shortcutHandsFree', AppGlyphs.keyboard),
          ('ptt', 'shortcutPTT', AppGlyphs.target),
        ]) ...[
          ShortcutRow(
            name: name,
            glyph: glyph,
            title: l('settings.shortcuts.$id'),
            subtitle: l('settings.shortcuts.${id}Desc'),
            info: InfoButton(
              label: l('settings.helpAria', {
                'label': l('settings.shortcuts.$id'),
              }),
              open: _help == id,
              onPressed: () => setState(() => _help = _help == id ? '' : id),
            ),
          ),
          if (_help == id)
            ExplanationRow(
              l('settings.shortcuts.${id}Help${health.mac ? 'Mac' : ''}'),
            ),
        ],
        for (final (action, name, glyph) in const [
          ('translate', 'shortcutTranslate', AppGlyphs.swap),
          ('ask', 'shortcutAsk', AppGlyphs.sparkle),
        ]) ...[
          ShortcutRow(
            name: name,
            glyph: glyph,
            title: l('voiceActions.$action.title'),
            subtitle: l('voiceActions.$action.desc'),
          ),
          if (prefs.text(name).isNotEmpty) ...[
            if (prefs.list('cloudAi.profiles').isEmpty)
              WarningRow(l('voiceActions.noAi')),
            VoiceActionRow(action),
          ],
        ],
      ],
    );
  }
}

class _Microphone extends StatefulWidget {
  const _Microphone();

  @override
  State<_Microphone> createState() => _MicrophoneState();
}

class _MicrophoneState extends State<_Microphone> {
  bool _testing = false;
  double? _peak;
  String _problem = '';

  Future<void> _test(Desktop desktop) async {
    setState(() {
      _testing = true;
      _peak = null;
      _problem = '';
    });
    try {
      final peak = await desktop.core.call('test_microphone') as num;
      _peak = peak.toDouble();
    } catch (failure) {
      _problem = '$failure';
    }
    if (mounted) setState(() => _testing = false);
    try {
      await desktop.refreshHealth();
    } catch (failure) {
      desktop.error(failure);
    }
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :mics, :l, :t) = desktop;
    final chosen = prefs.text('selectedMic');
    final system = mics.where((mic) => mic['default'] == true).firstOrNull;
    return SettingSection(
      title: l('mic.title'),
      rows: [
        OptionsRow(
          glyph: AppGlyphs.mic,
          title: l('mic.select'),
          options: [
            (
              '',
              system == null
                  ? l('mic.systemDefault')
                  : l('mic.systemDefaultWith', {'device': system['name']!}),
            ),
            if (chosen.isNotEmpty && !mics.any((mic) => mic['id'] == chosen))
              (chosen, l('mic.unavailable')),
            for (final mic in mics)
              (
                mic['id']! as String,
                mic['name'] == ''
                    ? l('mic.unnamed', {
                        'id': '${mic['id']}'.padRight(8).substring(0, 8),
                      })
                    : '${mic['name']}',
              ),
          ],
          value: chosen,
          onChanged: _testing
              ? null
              : (mic) {
                  setState(() {
                    _peak = null;
                    _problem = '';
                  });
                  desktop.save({'selectedMic': mic});
                },
        ),
        SettingRow(
          glyph: AppGlyphs.volume,
          title: l(_testing ? 'mic.testing' : 'mic.test'),
          subtitle: _problem,
          trailing: _testing || _peak != null
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 10,
                  children: [
                    SizedBox(
                      width: 160,
                      child: LinearProgressIndicator(value: _peak),
                    ),
                    if (_peak case final peak?)
                      Text('${(peak * 100).round()}%'),
                  ],
                )
              : null,
          onTap: _testing || desktop.busy ? null : () => _test(desktop),
        ),
        SettingRow(
          glyph: AppGlyphs.sync,
          title: t('Look for microphones again', '重新查找麦克风'),
          onTap: _testing
              ? null
              : () => desktop.devices().catchError(desktop.error),
        ),
        PrefToggle(
          'micNoiseSuppression',
          glyph: AppGlyphs.sliders,
          title: t('Reduce background noise', '降低背景噪声'),
        ),
      ],
    );
  }
}

/// How long transcripts, recordings and logs stay on this computer.
class _Kept extends StatelessWidget {
  const _Kept();

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :l, :t) = desktop;
    final history = prefs.flag('historyEnabled');
    final days = prefs.number('audioRetentionDays', 30);
    List<(int, String)> lengths(List<(int, String)> known, int current) => [
      for (final (days, label) in known) (days, l('settings.retention.$label')),
      if (!known.any((choice) => choice.$1 == current))
        (current, '$current ${t('days', '天')}'),
    ];
    return SettingSection(
      title: l('settings.history.title'),
      rows: [
        PrefToggle(
          'historyEnabled',
          glyph: AppGlyphs.logs,
          title: l('settings.history.title'),
          subtitle: l('settings.history.desc'),
        ),
        PrefToggle(
          'audioRetentionEnabled',
          enabled: history,
          glyph: AppGlyphs.mic,
          title: l('settings.audio.title'),
          subtitle: l('settings.audio.desc'),
        ),
        if (prefs.flag('audioRetentionEnabled'))
          OptionsRow(
            glyph: AppGlyphs.clock,
            title: l('settings.audio.retentionLabel'),
            options: lengths(const [
              (7, '7d'),
              (30, '1m'),
              (90, '3m'),
              (-1, 'forever'),
            ], days),
            value: days,
            onChanged: history
                ? (days) => desktop.save({'audioRetentionDays': days})
                : null,
          ),
        OptionsRow(
          glyph: AppGlyphs.info,
          title: l('settings.log.title'),
          subtitle: l('settings.log.desc'),
          options: lengths(const [
            (7, '7d'),
            (15, '15d'),
            (30, '1m'),
            (90, '3m'),
          ], prefs.number('logRetentionDays', 30)),
          value: prefs.number('logRetentionDays', 30),
          onChanged: (days) => desktop.save({'logRetentionDays': days}),
        ),
      ],
    );
  }
}
