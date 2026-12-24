import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../glyphs.dart';
import '../look.dart';
import '../rows.dart';
import '../wave_preview.dart';
import '../window.dart';

const _waves = [
  ('black-white', 'blackWhite'),
  ('black-blue', 'blackBlue'),
  ('black-rainbow', 'blackRainbow'),
  ('custom', 'custom'),
];
const _solids = [
  '#f472b6', '#a78bfa', '#60a5fa', '#2dd4bf', //
  '#34d399', '#a3e635', '#fbbf24', '#f87171',
];
const _gradients = [
  ('#a78bfa', '#f472b6'),
  ('#60a5fa', '#c084fc'),
  ('#22d3ee', '#a3e635'),
  ('#2dd4bf', '#818cf8'),
  ('#fbbf24', '#f472b6'),
  ('#fb923c', '#f43f5e'),
];

class AppearancePage extends StatefulWidget {
  const AppearancePage({super.key});

  @override
  State<AppearancePage> createState() => _AppearancePageState();
}

class _AppearancePageState extends State<AppearancePage> {
  bool _help = false;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :l, :t, :core) = desktop;
    final look = Look.of(prefs);
    final wave = prefs.text('overlayWaveTheme', 'black-rainbow');
    final width = prefs.text('overlayWidth', 'short');
    final custom = <String, Object?>{
      'mode': 'gradient',
      'from': _gradients.first.$1,
      'to': _gradients.first.$2,
      ...?prefs.json['overlayWaveCustom'] as Json?,
    };
    WavePalette palette(String wave) =>
        core.palette(wave: wave, width: width, custom: custom);
    return SectionsView(
      children: [
        SettingSection(
          title: l('appearance.appTheme'),
          rows: [
            SegmentsRow(
              glyph: AppGlyphs.sun,
              title: t('Mode', '模式'),
              width: 260,
              segments: [
                (ThemeMode.system, l('theme.system')),
                (ThemeMode.light, l('theme.light')),
                (ThemeMode.dark, l('theme.dark')),
              ],
              value: look.mode,
              onChanged: (mode) => desktop.save({
                'theme': mode.name,
                // The old warm theme was also a color, which would be lost.
                if (prefs.text('theme') == 'claude')
                  'accentColor': prefs.text('accentColor', Look.warm),
              }),
            ),
            SettingRow(
              glyph: AppGlyphs.palette,
              title: t('Accent color', '强调色'),
              trailing: _Swatches(
                colors: [
                  for (final color in Look.accents) [color],
                ],
                selected: Look.accents.indexWhere(
                  (color) => parseHex(color) == look.accent,
                ),
                onSelected: (index) =>
                    desktop.save({'accentColor': Look.accents[index]}),
              ),
            ),
            OptionsRow(
              glyph: AppGlyphs.paintbrush,
              title: t('Color style', '配色风格'),
              options: [
                (ColorStyle.vivid, t('Vivid', '鲜明')),
                (ColorStyle.tinted, t('Tinted', '淡彩')),
                (ColorStyle.soft, t('Soft', '柔和')),
                (ColorStyle.monochrome, t('Monochrome', '单色')),
              ],
              value: look.style,
              onChanged: (style) => desktop.save({'colorStyle': style.name}),
            ),
          ],
        ),
        SettingSection(
          title: l('appearance.waveTheme'),
          rows: [
            for (final (id, label) in _waves)
              SettingRow(
                leading: WaveThumb(palette: palette(id)),
                title: l('appearance.wave.$label'),
                selected: wave == id,
                onTap: () => desktop.save({'overlayWaveTheme': id}),
                trailing: wave == id ? const SelectionCheck() : null,
              ),
          ],
        ),
        if (wave == 'custom') _customColors(desktop, custom),
        SettingSection(
          title: t('Recording panel', '录音浮窗'),
          footer: _help
              ? '${l('appearance.streamingHelp')}\n'
                    '${l('appearance.streamingSetupNote')}'
              : null,
          rows: [
            SegmentsRow(
              glyph: AppGlyphs.panel,
              title: l('appearance.overlayWidth'),
              width: 260,
              segments: [
                for (final size in ['short', 'medium', 'long'])
                  (size, l('appearance.width.$size')),
              ],
              value: width,
              onChanged: (width) => desktop.save({'overlayWidth': width}),
            ),
            PrefToggle(
              'overlayShowDuration',
              or: true,
              glyph: AppGlyphs.clock,
              title: l('appearance.showDuration'),
              subtitle: l('appearance.showDurationDesc'),
            ),
            SettingRow(
              glyph: AppGlyphs.textShort,
              title: l('appearance.streaming'),
              subtitle: t(
                'Shows your words while you are still speaking. Works with the '
                    'realtime services from Doubao, Qwen, OpenAI and Gemini.',
                '说话时实时显示文字。支持豆包、千问、OpenAI 和 Gemini 的实时服务。',
              ),
              trailingInset: Switch.edgeInset,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InfoButton(
                    label: l('settings.helpAria', {
                      'label': l('appearance.streaming'),
                    }),
                    open: _help,
                    onPressed: () => setState(() => _help = !_help),
                  ),
                  Switch(
                    value: prefs.flag('streamingDisplayEnabled'),
                    onChanged: (on) =>
                        desktop.save({'streamingDisplayEnabled': on}),
                  ),
                ],
              ),
              onTap: () => desktop.save({
                'streamingDisplayEnabled': !prefs.flag(
                  'streamingDisplayEnabled',
                ),
              }),
            ),
            if (prefs.flag('streamingDisplayEnabled'))
              SettingRow(
                glyph: AppGlyphs.openExternal,
                title: t('Turn on streaming for Doubao', '开通豆包的流式识别'),
                onTap: () => desktop.openLink(
                  'https://console.volcengine.com/speech/new/setting/activate'
                  '?projectName=default',
                ),
              ),
            DecorationListItem(
              title: Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Center(child: WavePreview(palette: palette(wave))),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _customColors(Desktop desktop, Json custom) {
    final l = desktop.l;
    final solid = custom['mode'] == 'solid';
    Future<bool> update(Json change) => desktop.save({
      'overlayWaveCustom': {...custom, ...change},
    });
    return SettingSection(
      title: l('appearance.wave.custom'),
      rows: [
        SegmentsRow(
          glyph: AppGlyphs.sliders,
          title: l('appearance.wave.customStyle'),
          width: 200,
          segments: [
            for (final mode in ['solid', 'gradient'])
              (mode, l('appearance.wave.$mode')),
          ],
          value: '${custom['mode']}',
          onChanged: (mode) => update({'mode': mode}),
        ),
        SettingRow(
          glyph: AppGlyphs.palette,
          title: l('appearance.wave.presets'),
          trailing: _Swatches(
            colors: solid
                ? [
                    for (final color in _solids) [color],
                  ]
                : [
                    for (final (from, to) in _gradients) [from, to],
                  ],
            selected: solid
                ? _solids.indexOf('${custom['from']}')
                : _gradients.indexOf(('${custom['from']}', '${custom['to']}')),
            onSelected: (index) => update(
              solid
                  ? {'from': _solids[index]}
                  : {'from': _gradients[index].$1, 'to': _gradients[index].$2},
            ),
          ),
        ),
        for (final side in solid ? ['from'] : ['from', 'to'])
          _ColorRow(
            key: ValueKey(side),
            title: l('appearance.wave.${solid ? 'color' : side}'),
            value: '${custom[side]}',
            onChanged: (color) => update({side: color}),
          ),
      ],
    );
  }
}

/// A color as its hex code. Dark ones are brightened for the black panel, so
/// the swatch shows the result.
class _ColorRow extends StatefulWidget {
  const _ColorRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String value;
  final Future<bool> Function(String color) onChanged;

  @override
  State<_ColorRow> createState() => _ColorRowState();
}

class _ColorRowState extends State<_ColorRow> {
  late final _text = TextEditingController(text: widget.value);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _save();
    });
  }

  @override
  void didUpdateWidget(_ColorRow old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _text.text = widget.value;
  }

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final hex = _text.text.trim().replaceFirst('#', '').toLowerCase();
    final valid = RegExp(r'^[a-f0-9]{6}$').hasMatch(hex);
    if (!valid || !await widget.onChanged('#$hex')) {
      if (mounted) _text.text = widget.value;
    }
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final shown = desktop.core
        .palette(
          wave: 'custom',
          custom: {'mode': 'solid', 'from': widget.value, 'to': widget.value},
        )
        .bars
        .first;
    final chosen = parseHex(widget.value);
    final brightened =
        (shown.computeLuminance() - chosen.computeLuminance()).abs() > 0.02;
    return SettingRow(
      glyph: AppGlyphs.eyedropper,
      title: widget.title,
      subtitle: brightened ? desktop.l('appearance.wave.brightened') : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 10,
        children: [
          _ColorWell(
            value: widget.value,
            shown: shown,
            onChanged: widget.onChanged,
          ),
          SizedBox(
            width: 110,
            child: TextField(
              controller: _text,
              focusNode: _focus,
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
              ),
              onSubmitted: (_) => _focus.unfocus(),
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens the system's color panel.
class _ColorWell extends StatefulWidget {
  const _ColorWell({
    required this.value,
    required this.shown,
    required this.onChanged,
  });

  final String value;
  final Color shown;
  final Future<bool> Function(String color) onChanged;

  @override
  State<_ColorWell> createState() => _ColorWellState();
}

class _ColorWellState extends State<_ColorWell> {
  String? _next;
  bool _saving = false;

  /// Colors arrive faster than they are saved, so only the newest one waits.
  Future<void> _changed(String color) async {
    _next = color;
    if (_saving) return;
    _saving = true;
    while (mounted && _next != null) {
      final color = _next!;
      _next = null;
      if (!await widget.onChanged(color)) _next = null;
    }
    _saving = false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled) AppWindow.endPicking(_changed);
  }

  @override
  void dispose() {
    AppWindow.endPicking(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final label = Desktop.of(context).t('Choose a color', '选择颜色');
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => AppWindow.pickColor(widget.value, _changed),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.shown,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Swatches extends StatelessWidget {
  const _Swatches({
    required this.colors,
    required this.selected,
    required this.onSelected,
  });

  /// One hex color, or the two ends of a gradient.
  final List<List<String>> colors;
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 8,
    children: [
      for (final (index, pair) in colors.indexed)
        Semantics(
          button: true,
          selected: index == selected,
          label: pair.join(' → '),
          child: GestureDetector(
            onTap: () => onSelected(index),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 26,
                height: 26,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    width: 2,
                    color: index == selected
                        ? context.colorScheme.primary
                        : Colors.transparent,
                  ),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      colors: [parseHex(pair.first), parseHex(pair.last)],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
