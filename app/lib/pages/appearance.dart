import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../core.dart';
import '../desktop.dart';
import '../fields.dart';
import '../glyphs.dart';
import '../look.dart';
import '../rows.dart';
import '../scale.dart';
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
        const _Size(),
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

/// How large the window draws everything. It changes when the person lets go,
/// because the slider would otherwise move away under the pointer.
class _Size extends StatefulWidget {
  const _Size();

  @override
  State<_Size> createState() => _SizeState();
}

class _SizeState extends State<_Size> {
  static const _step = 0.05;

  /// Where the slider is while it is being dragged.
  double? _draft;

  /// While the button is down on it.
  bool _held = false;

  static String _percent(double scale) => '${(scale * 100).round()}%';

  static double _stepped(double scale, int steps) =>
      (scale + steps * _step).clamp(leastScale, mostScale);

  Future<void> _save(Desktop desktop, double scale) async {
    // Without what adding up steps leaves behind, such as 1.1500000000000001.
    await desktop.save({'interfaceScale': (scale * 100).round() / 100});
    if (mounted) setState(() => _draft = null);
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final t = desktop.t;
    final colors = context.colorScheme;
    final scale = _draft ?? interfaceScale;
    final percent = _percent(scale);
    Widget letter(AppTextStyle style) => ExcludeSemantics(
      child: Text(
        'A',
        style: style.of(context).copyWith(color: colors.onSurfaceVariant),
      ),
    );
    return SettingSection(
      title: t('Size', '大小'),
      actions: [
        if (interfaceScale != 1)
          IconButtonData(
            glyph: AppGlyphs.backupRestore,
            tooltip: t('Back to 100%', '恢复为 100%'),
            onPressed: () => _save(desktop, 1),
          ),
      ],
      rows: [
        DecorationListItem(
          title: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                Row(
                  spacing: 12,
                  children: [
                    letter(AppTextStyle.footnote),
                    Expanded(
                      // The slider would say how far along it is instead.
                      child: Semantics(
                        container: true,
                        slider: true,
                        label: t('Size', '大小'),
                        value: percent,
                        increasedValue: _percent(_stepped(scale, 1)),
                        decreasedValue: _percent(_stepped(scale, -1)),
                        onIncrease: () => _save(desktop, _stepped(scale, 1)),
                        onDecrease: () => _save(desktop, _stepped(scale, -1)),
                        excludeSemantics: true,
                        child: Listener(
                          onPointerDown: (_) => _held = true,
                          onPointerUp: (_) => _held = false,
                          onPointerCancel: (_) => _held = false,
                          child: Slider(
                            min: leastScale,
                            max: mostScale,
                            divisions: ((mostScale - leastScale) / _step)
                                .round(),
                            value: scale,
                            label: percent,
                            onChanged: (scale) =>
                                setState(() => _draft = scale),
                            // The slider of prism_ui 0.2.0 also says this when
                            // a press becomes a drag.
                            onChangeEnd: (scale) {
                              if (!_held) _save(desktop, scale);
                            },
                          ),
                        ),
                      ),
                    ),
                    letter(AppTextStyle.title2),
                    // As wide for every size, or the slider would move.
                    SizedBox(
                      width: 72,
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: insetColor(context),
                          shape: AppShape.full,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          child: Text(
                            percent,
                            maxLines: 1,
                            softWrap: false,
                            textAlign: TextAlign.center,
                            style: AppTextStyle.subheadline
                                .of(context, emphasized: true)
                                .copyWith(
                                  color: colors.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                // Below the slider, which it would push away as it grows.
                _sample(context, desktop, scale),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Text at the size it will have.
  Widget _sample(BuildContext context, Desktop desktop, double scale) =>
      AnimatedSize(
        duration: context.motionDuration(const Duration(milliseconds: 200)),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topLeft,
        child: MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale / interfaceScale)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Text('Aa', style: AppTextStyle.title3.of(context)),
              Text(
                desktop.t(
                  'Speak, and the words appear where you type.',
                  '开口说话，文字就会出现在光标处。',
                ),
                style: AppTextStyle.subheadline
                    .of(context)
                    .copyWith(color: context.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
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
              onSave: (text) async {
                final hex = text.trim().replaceFirst('#', '').toLowerCase();
                if (RegExp(r'^[a-f0-9]{6}$').hasMatch(hex)) {
                  await onChanged('#$hex');
                }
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
