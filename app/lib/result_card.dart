import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'core.dart';
import 'desktop.dart';
import 'window.dart';

/// Shows results in a card above the pages on Windows: an answer, or text that
/// could not be typed or translated. On a Mac this is only [child], and the
/// recording panel in `app/macos/Runner/Panel` shows them.
class ResultCard extends StatefulWidget {
  const ResultCard({super.key, required this.child});

  final Widget child;

  @override
  State<ResultCard> createState() => _ResultCardState();
}

class _ResultCardState extends State<ResultCard> {
  /// The turn whose button did nothing, and why.
  (Object?, String) _issue = (null, '');

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    if (!desktop.health.windows) return widget.child;
    return Overlay.wrap(
      child: Stack(
        children: [
          Positioned.fill(
            // Hears no click on the card, which lies above it.
            child: Listener(
              onPointerDown: (_) {
                if (_View(desktop.session.value).card) AppWindow.keep();
              },
              child: widget.child,
            ),
          ),
          ValueListenableBuilder(
            valueListenable: desktop.session,
            builder: (context, json, _) {
              final view = _View(json);
              return Positioned.fill(
                child: view.card
                    ? _card(desktop, view)
                    : const SizedBox.shrink(),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _card(Desktop desktop, _View view) {
    final turn = view.turn;
    Future<void> ask(String name, Json arguments, [String? problem]) async {
      setState(() => _issue = (turn, ''));
      try {
        await desktop.core.call(name, arguments);
      } catch (failure) {
        if (mounted) setState(() => _issue = (turn, problem ?? '$failure'));
      }
    }

    return _Card(
      key: ValueKey((turn, view.phase)),
      view: view,
      issue: _issue.$1 == turn ? _issue.$2 : '',
      onClose: () => ask('command', {'action': 'dismiss', 'turn': turn}),
      onCopy: () => ask('copy_result', {
        'turn': turn,
      }, desktop.l('overlay.copyFailedHint')),
      onOpen: (link) =>
          ask('open_link', {'url': link}, desktop.l('overlay.linkFailed')),
    );
  }
}

/// `View` in `crates/app/src/view.rs`.
extension type const _View(Json json) {
  String get phase => json['phase'] as String? ?? '';
  Object? get turn => json['turn'];
  String get detail => json['detail'] as String? ?? '';
  String get text => json['text'] as String? ?? '';
  List<String> get sources =>
      (json['sources'] as List?)?.cast<String>() ?? const [];

  /// `window.cpp` opens the window for it.
  bool get card => json['kind'] == 'result';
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
                  children: _contents(context, desktop),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Why the text is in a card and not in the document.
  String _hint() => switch (widget.view.detail) {
    _ when widget.view.phase == 'translation_error' =>
      widget.view.detail == 'translate_no_ai'
          ? 'overlay.translateNoAiHint'
          : 'overlay.translateFailedHint',
    'selection_error' => 'overlay.selectionHint',
    'copy_failed' => 'overlay.copyFailedHint',
    'blocked' => 'overlay.blockedHint',
    _ => 'overlay.pasteHint',
  };

  List<Widget> _contents(BuildContext context, Desktop desktop) {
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
          IconButton(
            tooltip: l('window.close'),
            onPressed: widget.onClose,
            icon: const GlyphIcon(Glyphs.close),
          ),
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
      if (issue.isNotEmpty)
        Text(issue, style: small.copyWith(color: context.colorScheme.error)),
    ];
  }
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
