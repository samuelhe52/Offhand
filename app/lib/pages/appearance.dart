import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../core.dart';
import '../desktop.dart';
import '../fields.dart';
import '../look.dart';
import '../rows.dart';
import '../shell/page.dart';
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

class AppearancePage extends StatelessWidget {
  const AppearancePage({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :l, :t) = desktop;
    final look = Look.of(prefs);
    return AppPageView(
      AppPage.appearance,
      sections: [
        SettingSection(
          title: l('appearance.appTheme'),
          rows: [
            SegmentsRow(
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
                  'accentColor': prefs.text('accentColor'),
              }),
            ),
            SettingRow(
              title: t('Color', '颜色'),
              trailingInset: _Swatches.ring,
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
          title: t('Recording panel', '录音浮窗'),
          rows: _panel(desktop),
        ),
      ],
    );
  }

  static List<Widget> _panel(Desktop desktop) {
    final Desktop(:prefs, :l, :core) = desktop;
    final wave = prefs.text('overlayWaveTheme');
    final width = prefs.text('overlayWidth');
    final custom = prefs.map('overlayWaveCustom');
    WavePalette palette(String wave) =>
        core.palette(wave: wave, width: width, custom: custom);
    return [
      DecorationListItem(
        title: Padding(
          padding: const EdgeInsets.symmetric(vertical: 28),
          child: Center(child: WavePreview(palette: palette(wave))),
        ),
      ),
      DecorationListItem(
        title: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            spacing: 10,
            children: [
              for (final (id, label) in _waves)
                Expanded(
                  child: _WaveTile(
                    palette: palette(id),
                    label: l('appearance.wave.$label'),
                    selected: wave == id,
                    onTap: () => desktop.save({'overlayWaveTheme': id}),
                  ),
                ),
            ],
          ),
        ),
      ),
      if (wave == 'custom') ..._customColors(desktop, custom),
      SegmentsRow(
        title: l('appearance.overlayWidth'),
        width: 260,
        segments: [
          for (final size in ['short', 'medium', 'long'])
            (size, l('appearance.width.$size')),
        ],
        value: width,
        onChanged: (width) => desktop.save({'overlayWidth': width}),
      ),
      PrefToggle('overlayShowDuration', title: l('appearance.showDuration')),
    ];
  }

  static List<Widget> _customColors(Desktop desktop, Json custom) {
    final l = desktop.l;
    final solid = custom['mode'] == 'solid';
    Future<bool> update(Json change) => desktop.save({
      'overlayWaveCustom': {...custom, ...change},
    });
    return [
      SegmentsRow(
        key: const ValueKey('custom'),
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
        key: const ValueKey('presets'),
        title: l('appearance.wave.presets'),
        trailingInset: _Swatches.ring,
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
    ];
  }
}

/// One of the waveforms to choose from.
class _WaveTile extends StatelessWidget {
  const _WaveTile({
    required this.palette,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final WavePalette palette;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    return Semantics(
      selected: selected,
      child: PressRegion(
        onTap: onTap,
        shape: AppShape.all(14),
        overlay: PressRegion.hoverOverlay,
        child: AnimatedContainer(
          duration: context.motionDuration(const Duration(milliseconds: 180)),
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              width: 2,
              color: selected
                  ? colors.primary
                  : colors.onSurface.withValues(alpha: 0.08),
            ),
          ),
          child: Column(
            spacing: 10,
            children: [
              WaveThumb(palette: palette),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.footnote.of(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A color as its hex code. Dark ones are brightened for the black panel, so
/// the swatch shows the result.
class _ColorRow extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final shown = desktop.core
        .palette(
          wave: 'custom',
          custom: {'mode': 'solid', 'from': value, 'to': value},
        )
        .bars
        .first;
    final chosen = parseHex(value);
    final brightened =
        (shown.computeLuminance() - chosen.computeLuminance()).abs() > 0.02;
    return SettingRow(
      title: title,
      roomy: true,
      subtitle: brightened ? desktop.l('appearance.wave.brightened') : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 10,
        children: [
          if (desktop.health.mac)
            _ColorWell(value: value, shown: shown, onChanged: onChanged),
          SizedBox(
            width: 110,
            child: SavedField(
              value: value,
              dense: true,
              onSave: (text) async {
                final hex = text.trim().replaceFirst('#', '').toLowerCase();
                return RegExp(r'^[a-f0-9]{6}$').hasMatch(hex) &&
                    await onChanged('#$hex');
              },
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

  /// The space for the ring around the chosen one.
  static const ring = 5.0;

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
                duration: context.motionDuration(
                  const Duration(milliseconds: 160),
                ),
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
