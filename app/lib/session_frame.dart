import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'core.dart';
import 'desktop.dart';
import 'engines/languages.dart';
import 'glyphs.dart';
import 'wave_preview.dart';

/// Shows the current dictation in the window on Windows, which has no recording
/// panel: a bar under the pages while it runs, and its result in a card above
/// them. On a Mac this is only [child], and `app/macos/Runner/Panel` shows it.
class SessionFrame extends StatefulWidget {
  const SessionFrame({super.key, required this.child});

  final Widget child;

  @override
  State<SessionFrame> createState() => _SessionFrameState();
}

class _SessionFrameState extends State<SessionFrame> {
  Desktop? _desktop;
  _View _view = const _View({});

  /// The latest microphone levels, oldest first.
  List<double> _samples = const [];

  /// Why the last button did nothing.
  String _issue = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final desktop = Desktop.of(context);
    if (desktop != _desktop && desktop.health.windows) {
      _desktop = desktop..session.addListener(_hear);
      _hear();
    }
  }

  @override
  void dispose() {
    _desktop?.session.removeListener(_hear);
    super.dispose();
  }

  void _hear() {
    final next = _View(_desktop!.session.value);
    setState(() {
      if (next.turn != _view.turn || next.phase != _view.phase) _issue = '';
      if (next.phase != 'recording') {
        _samples = const [];
      } else {
        final level = _tanh(next.level * 1.7);
        _samples = _samples.isEmpty
            ? List.filled(24, level)
            : [..._samples.skip(1), level];
      }
      _view = next;
    });
  }

  Future<void> _ask(String name, Json arguments, [String? problem]) async {
    setState(() => _issue = '');
    try {
      await _desktop!.core.call(name, arguments);
    } catch (failure) {
      if (mounted) setState(() => _issue = problem ?? '$failure');
    }
  }

  void _send(String action) =>
      unawaited(_ask('command', {'action': action, 'turn': _view.turn}));

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    if (!desktop.health.windows) return widget.child;
    final view = _view;
    return Overlay.wrap(
      child: Stack(
        children: [
          Column(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(size: constraints.biggest),
                    child: widget.child,
                  ),
                ),
              ),
              if (!view.hidden && !view.card)
                _Bar(
                  view: view,
                  samples: _samples,
                  issue: _issue,
                  onSend: _send,
                ),
            ],
          ),
          if (view.card)
            Positioned.fill(
              child: _Card(
                key: ValueKey((view.turn, view.phase)),
                view: view,
                issue: _issue,
                onClose: () => _send('dismiss'),
                onCopy: () => _ask('copy_result', {
                  'turn': view.turn,
                }, desktop.l('overlay.copyFailedHint')),
                onOpen: (link) => _ask('open_link', {
                  'url': link,
                }, desktop.l('overlay.linkFailed')),
              ),
            ),
        ],
      ),
    );
  }
}

double _tanh(double x) => 1 - 2 / (math.exp(2 * x) + 1);

/// `View` in `crates/app/src/view.rs`, with the colors of the waveform.
extension type const _View(Json json) {
  String get phase => json['phase'] as String? ?? 'idle';
  Object? get turn => json['turn'];
  String get action => json['action'] as String? ?? '';
  int get seconds => ((json['elapsedMs'] as num?) ?? 0) ~/ 1000;
  double get level => ((json['level'] as num?) ?? 0).toDouble();
  bool get cleanup => json['cleanup'] == true;
  String get detail => json['detail'] as String? ?? '';
  String get text => json['text'] as String? ?? '';
  String get caption => json['caption'] as String? ?? '';
  int get remaining => (json['remaining'] as num?)?.toInt() ?? 0;
  bool get showTime => json['showTime'] != false;
  List<String> get sources =>
      (json['sources'] as List?)?.cast<String>() ?? const [];

  /// Missing from the view that the window starts with.
  WavePalette? get palette => switch (json['palette']) {
    final Json colors => WavePalette.of(colors),
    _ => null,
  };

  bool get hidden => const {'idle', 'inserting'}.contains(phase);
  bool get failure => const {'error', 'timeout'}.contains(phase);

  /// `window.cpp` opens the window for the same ones.
  bool get card =>
      failure || const {'answer', 'paste', 'translation_error'}.contains(phase);
  bool get working => const {'processing', 'grace'}.contains(phase);
  bool get noAi => const {'translate_no_ai', 'ask_no_ai'}.contains(detail);
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.view,
    required this.samples,
    required this.issue,
    required this.onSend,
  });

  final _View view;
  final List<double> samples;
  final String issue;
  final ValueChanged<String> onSend;

  String _status(Desktop desktop) {
    final l = desktop.l;
    return switch (view.phase) {
      'preparing' => l('overlay.preparing'),
      'recording' => l('overlay.listening'),
      'processing' => l(switch (view.action) {
        'ask' => 'overlay.asking',
        'translate' => 'overlay.translating',
        _ when view.detail == 'ai' => 'overlay.processingAi',
        _ => 'overlay.processing',
      }),
      'grace' => [
        l('overlay.awaitingLateResult'),
        if (view.remaining > 0)
          l('recording.remainingSeconds', {'seconds': view.remaining}),
      ].join(' · '),
      'muted' => l('overlay.warnMicMuted'),
      'empty' => l('overlay.toastNoText'),
      'interrupted' => l('overlay.interrupted'),
      _ => '',
    };
  }

  String? _mode(Desktop desktop) => switch (view.action) {
    'ask' => desktop.l('overlay.modeAsk'),
    // Only a recording says which language it is for.
    'translate' when view.phase == 'recording' => desktop.l(
      'overlay.modeTranslate',
      {'language': languageName(desktop, view.detail)},
    ),
    'translate' => desktop.l('voiceActions.translate.title'),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final colors = context.colorScheme;
    final recording = view.phase == 'recording';
    final running = recording || view.working || view.phase == 'preparing';
    final warning = const {'muted', 'interrupted'}.contains(view.phase);
    final small = AppTextStyle.footnote.of(context);
    final quiet = small.copyWith(color: colors.onSurfaceVariant);
    return Surface(
      color: colors.chromeSurface,
      shape: Border(top: Divider.createBorderSide(context)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: SizedBox(
          height: 40,
          child: Row(
            spacing: 12,
            children: [
              if (recording)
                _wave(desktop)
              else if (running)
                const ActivityIndicator(size: 18),
              if (recording && view.cleanup)
                Tooltip(
                  message: desktop.l('titleBar.aiCleanup'),
                  child: GlyphIcon(
                    AppGlyphs.sparkle,
                    size: 18,
                    color: colors.primary,
                  ),
                ),
              Text(
                _status(desktop),
                style: warning ? small.copyWith(color: colors.error) : small,
              ),
              if (running)
                if (_mode(desktop) case final mode?) Text(mode, style: quiet),
              Expanded(
                child: issue.isNotEmpty
                    ? Text(
                        issue,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: small.copyWith(color: colors.error),
                      )
                    : recording && view.caption.isNotEmpty
                    // Reversed, so the newest words stay in sight.
                    ? SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        reverse: true,
                        child: Text(
                          view.caption.replaceAll('\n', ' '),
                          softWrap: false,
                          style: quiet,
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              if (running)
                TextButton(
                  onPressed: () => onSend('cancel'),
                  child: Text(desktop.l('common.cancel')),
                )
              else
                IconButton(
                  tooltip: desktop.l('window.close'),
                  onPressed: () => onSend('dismiss'),
                  icon: const GlyphIcon(Glyphs.close),
                ),
              if (recording)
                FilledButton(
                  onPressed: () => onSend('stop'),
                  child: Text(desktop.l('overlay.stop')),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _wave(Desktop desktop) {
    final palette = view.palette;
    // A recording stops by itself after five minutes.
    final left = math.max(0, 300 - view.seconds);
    return WavePill(
      bars: palette?.bars ?? const [],
      samples: samples,
      time: !view.showTime
          ? ''
          : left > 60
          ? '${view.seconds}s'
          : desktop.l('recording.remainingSeconds', {'seconds': left}),
      timeColor: left > 60
          ? palette?.timer ?? const Color(0xFFFFFFFF)
          : left > 10
          ? const Color(0xFFFBBF24)
          : const Color(0xFFFB923C),
    );
  }
}

class _Card extends StatefulWidget {
  const _Card({
    super.key,
    required this.view,
    required this.issue,
    required this.onClose,
    required this.onCopy,
    required this.onOpen,
  });

  final _View view;
  final String issue;
  final VoidCallback onClose;
  final VoidCallback onCopy;
  final ValueChanged<String> onOpen;

  @override
  State<_Card> createState() => _CardState();
}

class _CardState extends State<_Card> {
  bool _copied = false;

  /// The core closes the card a moment after it copied the text.
  void _copy() {
    widget.onCopy();
    setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final colors = context.colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) => Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 640,
              maxHeight: constraints.maxHeight * 0.6,
            ),
            child: Surface(
              color: SurfaceLevel.floatingOf(colors).colorOf(colors),
              shape: AppShape.xl,
              elevation: 8,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 12, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: widget.view.failure
                      ? _failure(context, desktop)
                      : _result(context, desktop),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _close(Desktop desktop) => IconButton(
    tooltip: desktop.l('window.close'),
    onPressed: widget.onClose,
    icon: const GlyphIcon(Glyphs.close),
  );

  List<Widget> _failure(BuildContext context, Desktop desktop) {
    final _Card(:view, :issue) = widget;
    final l = desktop.l;
    final colors = context.colorScheme;
    final title = l(switch (view.action) {
      _ when view.phase == 'timeout' => 'recorder.processingTimeoutTitle',
      'ask' when view.noAi => 'recorder.askNoAiTitle',
      'ask' => 'recorder.askFailedTitle',
      _ => 'recorder.recognitionFailedTitle',
    });
    final detail = view.phase == 'timeout'
        ? l('recorder.processingTimeoutDetail')
        : view.noAi
        ? l('recorder.askNoAiDetail')
        : view.detail;
    return [
      Row(
        spacing: 10,
        children: [
          GlyphIcon(AppGlyphs.error, color: colors.error),
          Expanded(
            child: Text(
              title,
              style: AppTextStyle.subheadline.of(context, emphasized: true),
            ),
          ),
          _close(desktop),
        ],
      ),
      if (detail.isNotEmpty)
        Flexible(
          child: SingleChildScrollView(
            child: SelectableText(
              detail,
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: colors.onSurfaceVariant),
            ),
          ),
        ),
      if (issue.isNotEmpty) _problem(context, issue),
    ];
  }

  /// Why the text is in a card and not in the document.
  String _hint() => switch (widget.view.detail) {
    _ when widget.view.phase == 'translation_error' =>
      'overlay.${widget.view.noAi ? 'translateNoAiHint' : 'translateFailedHint'}',
    'selection_error' => 'overlay.selectionHint',
    'copy_failed' => 'overlay.copyFailedHint',
    'blocked' => 'overlay.blockedHint',
    _ => 'overlay.pasteHint',
  };

  List<Widget> _result(BuildContext context, Desktop desktop) {
    final _Card(:view, :issue) = widget;
    final l = desktop.l;
    final answer = view.phase == 'answer';
    final small = AppTextStyle.footnote.of(context);
    final quiet = small.copyWith(color: context.colorScheme.onSurfaceVariant);
    final copied = _copied && issue.isEmpty;
    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    l(
                      answer ? 'overlay.answerTitle' : 'overlay.recognizedText',
                    ),
                    style: AppTextStyle.subheadline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                  if (!answer) Text(l(_hint()), style: quiet),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: l(
              copied
                  ? 'overlay.copied'
                  : answer
                  ? 'overlay.copyAnswer'
                  : 'overlay.copyText',
            ),
            onPressed: view.text.isEmpty ? null : _copy,
            icon: GlyphIcon(copied ? Glyphs.check : Glyphs.copy),
          ),
          _close(desktop),
        ],
      ),
      if (answer && view.detail.isNotEmpty)
        Text(
          l('overlay.answerQuestion', {'question': view.detail}),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: quiet,
        ),
      Flexible(
        child: SingleChildScrollView(
          child: SelectableText(
            view.text.isEmpty ? l('overlay.noText') : view.text,
          ),
        ),
      ),
      if (answer && view.sources.isNotEmpty) ...[
        Text(l('overlay.answerSources'), style: quiet),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 60),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 2,
              children: [
                for (final (index, source) in view.sources.indexed)
                  _Source(
                    text: '${index + 1}. $source',
                    onTap: source.toLowerCase().startsWith('https://')
                        ? () => widget.onOpen(source)
                        : null,
                  ),
              ],
            ),
          ),
        ),
      ],
      if (issue.isNotEmpty) _problem(context, issue),
    ];
  }

  Widget _problem(BuildContext context, String text) => Text(
    text,
    style: AppTextStyle.footnote
        .of(context)
        .copyWith(color: context.colorScheme.error),
  );
}

class _Source extends StatelessWidget {
  const _Source({required this.text, required this.onTap});

  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final line = Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyle.footnote
          .of(context)
          .copyWith(
            color: onTap == null ? colors.onSurfaceVariant : colors.primary,
          ),
    );
    if (onTap == null) return line;
    return Semantics(
      link: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(onTap: onTap, child: line),
      ),
    );
  }
}
