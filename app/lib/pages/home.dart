import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:prism_ui/shapes/shapes.dart';

import '../app_page.dart';
import '../core.dart';
import '../customize/prompts.dart';
import '../desktop.dart';
import '../engines/local_models.dart';
import '../engines/microphone.dart';
import '../engines/services.dart';
import '../glyphs.dart';
import '../permission_rows.dart';
import '../records/dictation.dart';
import '../records/figures.dart';
import '../records/word_chart.dart';
import '../rows.dart';
import '../shell/page.dart';
import '../shortcut_row.dart';
import '../shortcuts.dart';

const _gap = 12.0;

/// Whether dictation is ready, what the next one will use, and what the last
/// ones were.
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:health, :l, :t) = desktop;
    final blocked = health.mac && (!health.accessibility || !health.microphone);
    final recent = [
      for (final row in desktop.recent)
        if (Entry(row).words.trim().isNotEmpty) row,
    ];
    final warnings = [
      if (health.previousApp case final name when name.isNotEmpty)
        t('Quit $name. It answers the same shortcut.', '请退出 $name，它会响应同一个快捷键。'),
      if (!blocked && !health.keys && health.keyError.isNotEmpty)
        health.mac
            ? l('permissions.restartHint')
            : t('Shortcuts are not working: ', '快捷键无法使用：') + health.keyError,
    ];
    return AppPageView(
      AppPage.home,
      sections: [
        _Dashboard(blocked: blocked),
        if (blocked)
          PermissionSection(
            key: const ValueKey('permissions'),
            title: t('Offhand needs your permission', '请授予 Offhand 权限'),
          ),
        if (warnings.isNotEmpty || desktop.unsaved.isNotEmpty)
          SettingSection(
            key: const ValueKey('warnings'),
            rows: [
              if (desktop.unsaved.isNotEmpty)
                WarningRow(
                  key: const ValueKey('unsaved'),
                  desktop.unsaved,
                  onDismiss: desktop.dismissUnsaved,
                ),
              for (final warning in warnings)
                WarningRow(key: ValueKey(warning), warning),
            ],
          ),
        if (recent.isNotEmpty)
          SettingSection(
            key: const ValueKey('recent'),
            title: t('Recent', '最近'),
            rows: [
              for (final row in recent)
                _RecentRow(key: ValueKey(row['id']), row: row),
            ],
          ),
      ],
    );
  }
}

/// The cards, on one grid of two and of three columns.
class _Dashboard extends StatelessWidget {
  const _Dashboard({required this.blocked});

  final bool blocked;

  /// Two cards beside each other need this much, and so do three small ones.
  static const _wide = 520.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final status = _Status(blocked: blocked);
      const choices = [_Microphone(), _Speech(), _Cleanup()];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: _gap,
        children: [
          if (box.maxWidth < _wide) ...[
            status,
            const _Usage(),
            ...choices,
          ] else ...[
            // Only stretch Status. Usage needs a free height to move the
            // rest of the page on each frame as its chart changes.
            Table(
              columnWidths: const {1: FixedColumnWidth(_gap)},
              children: [
                TableRow(
                  children: [
                    TableCell(
                      verticalAlignment:
                          TableCellVerticalAlignment.intrinsicHeight,
                      child: status,
                    ),
                    const SizedBox.shrink(),
                    const _Usage(),
                  ],
                ),
              ],
            ),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: _gap,
                children: [for (final card in choices) Expanded(child: card)],
              ),
            ),
          ],
        ],
      );
    },
  );
}

/// Whether Offhand is listening, with a button that starts and ends a
/// dictation.
class _Status extends StatelessWidget {
  const _Status({required this.blocked});

  final bool blocked;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:t, :busy, :listening) = desktop;
    final unready = !blocked && speechProblem(desktop).isNotEmpty;
    final title = listening
        ? t('Listening', '正在听')
        : busy
        ? t('Writing', '正在书写')
        : blocked || unready
        ? t('Not ready yet', '尚未就绪')
        : t('Ready', '已就绪');
    return FigureCard(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 132),
        child: Row(
          spacing: 16,
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  SwapText(
                    title,
                    style: AppTextStyle.title1.of(context, emphasized: true),
                  ),
                  if (busy || !blocked && !unready) _HowTo(busy: busy),
                ],
              ),
            ),
            _DictateButton(
              label: busy ? t('Stop', '停止') : t('Start a dictation', '开始听写'),
              lively: listening,
              // Writing cannot be hurried.
              onTap: listening
                  // Unlike `toggle`, also ends one that a held key began.
                  ? () => desktop.command('stop')
                  : blocked || busy
                  ? null
                  : unready
                  ? () => desktop.open(AppPage.speech)
                  : () => desktop.command('toggle'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Which keys to press.
class _HowTo extends StatelessWidget {
  const _HowTo({required this.busy});

  /// A dictation is going on.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :t) = desktop;
    final free = prefs.text('shortcutHandsFree');
    final held = prefs.text('shortcutPTT');
    final shortcut = free.isEmpty ? held : free;
    if (shortcut.isEmpty && !busy) return const SizedBox.shrink();
    final text = busy
        ? t('Press {key} twice to cancel', '连按两次 {key} 取消')
        : free.isEmpty
        ? t('Hold {key} and speak', '按住 {key} 说话')
        : desktop.totals.all.words == 0
        ? desktop.l('home.newUserHint')
        : t('Press {key} and speak', '按 {key} 开始说话');
    final [before, ...after] = text.split('{key}');
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: before),
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                for (final key
                    in busy ? const ['Esc'] : shortcutKeys(desktop, shortcut))
                  KeyCap(key),
              ],
            ),
          ),
          TextSpan(text: after.join()),
        ],
      ),
      style: AppTextStyle.subheadline
          .of(context)
          .copyWith(color: context.colorScheme.onSurfaceVariant, height: 1.6),
    );
  }
}

/// A microphone on a round shape that opens into petals and turns while it is
/// [lively].
class _DictateButton extends StatefulWidget {
  const _DictateButton({
    required this.label,
    required this.lively,
    required this.onTap,
  });

  final String label;
  final bool lively;
  final VoidCallback? onTap;

  @override
  State<_DictateButton> createState() => _DictateButtonState();
}

class _DictateButtonState extends State<_DictateButton>
    with TickerProviderStateMixin {
  late final _opening = AnimationController(
    vsync: this,
    value: widget.lively ? 1 : 0,
  );
  late final _turning = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 12),
  );
  late final _open = CurvedAnimation(
    parent: _opening,
    curve: Curves.easeOutBack,
    reverseCurve: Curves.easeInCubic,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _opening.duration = context.motionDuration(
      const Duration(milliseconds: 420),
    );
    _turn();
  }

  @override
  void didUpdateWidget(_DictateButton old) {
    super.didUpdateWidget(old);
    if (widget.lively == old.lively) return;
    widget.lively ? _opening.forward() : _opening.reverse();
    _turn();
  }

  void _turn() {
    if (widget.lively && !context.disableAnimations) {
      if (!_turning.isAnimating) _turning.repeat();
    } else {
      _turning.stop();
    }
  }

  @override
  void dispose() {
    _open.dispose();
    _opening.dispose();
    _turning.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final enabled = widget.onTap != null;
    final fill = enabled || widget.lively
        ? colors.primary
        : colors.onSurface.withValues(alpha: 0.12);
    return Tooltip(
      message: widget.label,
      excludeFromSemantics: true,
      child: Semantics(
        // Keep the action separate from the status text in the same cell.
        container: true,
        button: true,
        enabled: enabled,
        label: widget.label,
        child: PressRegion(
          onTap: widget.onTap,
          shape: AppShape.circle,
          overlay: PressRegion.focusOverlay,
          child: SizedBox.square(
            dimension: 104,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(painter: _Petals(_open, _turning, fill)),
                  ),
                ),
                GlyphIcon(
                  AppGlyphs.mic,
                  size: 38,
                  fill: 1,
                  color: enabled || widget.lively
                      ? colors.onPrimary
                      : colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

final _petals = Morph(MaterialShapes.circle, MaterialShapes.cookie9Sided);

class _Petals extends CustomPainter {
  _Petals(this.open, this.turn, this.color)
    : super(repaint: Listenable.merge([open, turn]));

  final Animation<double> open;
  final Animation<double> turn;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    void shape(double scale, double angle, Color color) {
      canvas
        ..save()
        ..translate(size.width / 2, size.height / 2)
        ..rotate(angle)
        ..scale(size.width * scale)
        ..translate(-0.5, -0.5)
        ..drawPath(
          _petals.toPath(progress: open.value.clamp(0, 1)),
          Paint()..color = color,
        )
        ..restore();
    }

    final angle = turn.value * 2 * math.pi;
    shape(
      0.86 + 0.14 * open.value,
      -angle,
      color.withValues(alpha: color.a * 0.18),
    );
    shape(0.74 + 0.04 * open.value, angle, color);
  }

  @override
  bool shouldRepaint(_Petals old) => old.color != color;
}

/// The period chosen on Usage, with a shorter chart.
class _Usage extends StatelessWidget {
  const _Usage();

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :t, :prefs) = desktop;
    final period = UsagePeriod(desktop);
    final total = period.total;
    final saved = total.savedAt(prefs.number('typingSpeed'));
    return FigureCard(
      glyph: AppGlyphs.chart,
      title: switch (period.range) {
        '7d' => t('Last 7 days', '最近 7 天'),
        '30d' => t('Last 30 days', '最近 30 天'),
        _ => l('range.${period.range}'),
      },
      end: Glyphs.chevronForward,
      label: l('nav.usage'),
      onTap: () => desktop.open(AppPage.usage),
      child: Growing(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: 12,
              children: [
                Expanded(
                  child: Figure(
                    readableNumber(desktop, total.words),
                    unit: t(total.words == 1 ? 'word' : 'words', '字'),
                  ),
                ),
                // Less than a minute says nothing.
                if (saved >= 60)
                  Text(
                    t(
                      '${readableTime(desktop, saved)} saved',
                      '节省 ${readableTime(desktop, saved)}',
                    ),
                    style: context.listCaptionStyle,
                  ),
              ],
            ),
            WordChart(period, compact: true),
          ],
        ),
      ),
    );
  }
}

/// What is chosen for the next dictation. A click opens a menu of the others,
/// or what has to be set up first.
class _Choice<T> extends StatelessWidget {
  const _Choice({
    required this.glyph,
    required this.title,
    required this.text,
    this.problem = false,
    this.options = const [],
    this.value,
    this.onChanged,
    this.onTap,
  });

  final Glyph glyph;
  final String title;

  /// What is chosen, or what is wrong.
  final String text;
  final bool problem;
  final List<(T, String)> options;
  final T? value;
  final ValueChanged<T>? onChanged;

  /// Instead of a menu.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final onChanged = this.onChanged;
    Widget card(VoidCallback? onTap, Glyph? end) => FigureCard(
      glyph: glyph,
      title: title,
      end: end,
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(20, 16, 16, 16),
      child: SwapText(
        // What is missing is written for the end of a line.
        problem ? toBeginningOfSentenceCase(text) : text,
        maxLines: 1,
        style: AppTextStyle.subheadline
            .of(context, emphasized: true)
            .copyWith(color: problem ? colors.onWarningContainer : null),
      ),
    );
    if (onChanged == null) {
      return card(onTap, onTap == null ? null : Glyphs.chevronForward);
    }
    return PopupAnchor(
      targetBuilder: (open) => card(open, Glyphs.picker),
      popupBuilder: (_) =>
          optionsMenu<T?>(options, value, (choice) => onChanged(choice as T)),
    );
  }
}

class _Microphone extends StatelessWidget {
  const _Microphone();

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final (:options, :gone) = microphones(desktop);
    final chosen = desktop.prefs.text('selectedMic');
    final system = desktop.mics
        .where((mic) => mic['default'] == true)
        .firstOrNull;
    return _Choice(
      glyph: AppGlyphs.mic,
      title: desktop.l('mic.select'),
      // The card has no room to say that it is also the default.
      text: chosen.isEmpty && system != null
          ? '${system['name']}'
          : options.where((option) => option.$1 == chosen).first.$2,
      problem: gone,
      options: options,
      value: chosen,
      onChanged: (mic) => desktop.save({'selectedMic': mic}),
    );
  }
}

/// Why speech cannot be recognized, or nothing.
String speechProblem(Desktop desktop) {
  final Desktop(:l, :prefs, :localModel, speechService: service) = desktop;
  return prefs.text('workMode') == 'local'
      ? (localModel?['installed'] == true
            ? ''
            : l('modeStatus.modelNotDownloaded'))
      : service == null
      ? l('modeStatus.noAsrService')
      : desktop.missing(service);
}

/// Which model or service recognizes speech, on this computer or not.
class _Speech extends StatelessWidget {
  const _Speech();

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :prefs, :localModel, speechService: service) = desktop;
    final problem = speechProblem(desktop);
    if (problem.isNotEmpty) {
      return _Choice<void>(
        glyph: AppGlyphs.volume,
        title: l('nav.speech'),
        text: problem,
        problem: true,
        onTap: () => desktop.open(AppPage.speech),
      );
    }
    final local = prefs.text('workMode') == 'local';
    final titles = [
      for (final row in desktop.services(ServiceKind.asr))
        desktop.titleOf(ServiceKind.asr, row),
    ];
    // Several of one provider are told apart by their models.
    String name(Json row) {
      final title = desktop.titleOf(ServiceKind.asr, row);
      return titles.where((other) => other == title).length > 1
          ? desktop.nameOf(ServiceKind.asr, row)
          : title;
    }

    return _Choice<(String, Object?)>(
      glyph: AppGlyphs.volume,
      title: l('nav.speech'),
      text: local ? modelName(desktop, localModel!) : name(service!),
      options: [
        for (final model in desktop.models)
          if (model['installed'] == true)
            (('local', model['id']), modelName(desktop, model)),
        for (final row in desktop.services(ServiceKind.asr))
          if (desktop.missing(row).isEmpty)
            (('cloud_api', row['id']), name(row)),
      ],
      value: local
          ? ('local', localModel!['id'])
          : ('cloud_api', service!['id']),
      onChanged: desktop.busy
          ? null
          : (choice) => desktop.save({
              'workMode': choice.$1,
              if (choice.$1 == 'cloud_api')
                ServiceKind.asr.active: choice.$2
              else if (choice.$2 != prefs.text('localAsr.modelId')) ...{
                'localAsr.modelId': choice.$2,
                'localAsr.language': 'auto',
              },
            }),
    );
  }
}

/// How AI edits the next dictation. The title bar has the switch for it.
class _Cleanup extends StatelessWidget {
  const _Cleanup();

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :t, :prefs, :styles, aiService: service) = desktop;
    final on = prefs.flag('aiEnabled');
    Widget fixed(String text, AppPage page, {bool problem = false}) =>
        _Choice<void>(
          glyph: AppGlyphs.sparkle,
          title: l('titleBar.aiCleanup'),
          text: text,
          problem: problem,
          onTap: () => desktop.open(page),
        );
    if (on && desktop.speechCleansUp) {
      return fixed(t('By the speech service', '由语音服务完成'), AppPage.speech);
    }
    final problem = service == null
        ? t('No AI service', '没有 AI 服务')
        : desktop.missing(service);
    if (on && problem.isNotEmpty) {
      return fixed(problem, AppPage.ai, problem: true);
    }
    final saved = prefs.text('activePresetId');
    final chosen =
        styles.where((style) => style.id == saved).firstOrNull ??
        styles.firstWhere((style) => style.id == defaultStyle);
    return _Choice<String>(
      glyph: AppGlyphs.sparkle,
      title: l('titleBar.aiCleanup'),
      text: on ? chosen.name : t('Off', '已关闭'),
      options: [for (final style in styles) (style.id, style.name)],
      // Off, no style is in use, and choosing one turns it on.
      value: on ? chosen.id : null,
      onChanged: (style) =>
          desktop.save({'activePresetId': style, if (!on) 'aiEnabled': true}),
    );
  }
}

class _RecentRow extends StatelessWidget {
  const _RecentRow({super.key, required this.row});

  final Json row;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final entry = Entry(row);
    final time = entry.time;
    String day(DateTime time) => DateFormat('yyyyMMdd').format(time);
    final today = day(time) == day(DateTime.now());
    return DecorationListItem(
      title: Text(entry.words, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          Text(
            (today
                    ? DateFormat.jm(desktop.locale)
                    : DateFormat.MMMd(desktop.locale).add_jm())
                .format(time),
            style: context.listCaptionStyle,
          ),
          CopyButton(() => entry.words),
        ],
      ),
      contentPadding: EdgeInsetsDirectional.only(
        start: context.listInsets.leading,
        end: math.max(
          0,
          context.listInsets.leading - blankAfterButton(context, Glyphs.copy),
        ),
      ),
    );
  }
}
