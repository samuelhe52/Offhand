import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../fields.dart';
import '../glyphs.dart';
import '../rows.dart';
import 'dictation.dart';
import 'edit_sheet.dart';
import 'export.dart';
import 'playback.dart';

const _timeWidth = 66.0;
const _small = ButtonStyle(
  minimumSize: Size.square(32),
  padding: EdgeInsets.all(6),
  iconSize: 20,
  tapTargetSize: TapTargetSize.shrinkWrap,
);

/// One dictation. A click opens its details. Its buttons show while the pointer
/// or the keyboard is on the row.
class DictationRow extends StatefulWidget {
  const DictationRow({
    super.key,
    required this.dictation,
    required this.position,
    required this.player,
    required this.found,
    required this.onToggle,
  });

  final Dictation dictation;
  final ItemPosition position;
  final Playback player;

  /// The searched words, to mark them in the text.
  final RegExp? found;

  /// Opens or closes the row that has this context.
  final void Function(BuildContext row) onToggle;

  @override
  State<DictationRow> createState() => _DictationRowState();
}

class _DictationRowState extends State<DictationRow> {
  bool _pointed = false;
  bool _focused = false;

  Dictation get dictation => widget.dictation;

  @override
  Widget build(BuildContext context) {
    final position = widget.position;
    final desktop = Desktop.of(context);
    final card = context.raisedSurfaceLevel.colorOf(context.colorScheme);
    final last =
        position == ItemPosition.end || position == ItemPosition.startAndEnd;
    return ItemPositionProvider(
      position: position,
      // Closes the gap where two rows meet, as `SettingSection` does.
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: card,
          shape: AppShape.of(listItemRadiusOf(position)),
          shadows: [
            if (!last) BoxShadow(color: card, offset: const Offset(0, 1)),
          ],
        ),
        child: MouseRegion(
          onEnter: (_) => setState(() => _pointed = true),
          onExit: (_) => setState(() => _pointed = false),
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: (focused) => setState(() => _focused = focused),
            child: ListenableBuilder(
              listenable: dictation,
              builder: (context, _) => _row(context, desktop),
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, Desktop desktop) {
    final entry = dictation.entry;
    final words = entry.words;
    final open = dictation.open;
    return DecorationListItem(
      minVerticalPadding: 8,
      // A minimum would centre a closed row, and its text would jump on opening.
      minHeight: 0,
      onPressed: open || dictation.busy == 'retry'
          ? null
          : () => widget.onToggle(context),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: _timeWidth,
                child: _Time(entry: entry),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: words.isEmpty
                      ? _NoWords(entry: entry)
                      : _Words(words, found: widget.found, selectable: open),
                ),
              ),
              const SizedBox(width: 8),
              _tools(context, desktop),
            ],
          ),
          Growing(
            child: !open
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(_timeWidth, 4, 0, 6),
                    child: _Details(
                      dictation: dictation,
                      player: widget.player,
                      found: widget.found,
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _tools(BuildContext context, Desktop desktop) {
    final l = desktop.l;
    final entry = dictation.entry;
    final open = dictation.open;
    // What is not needed yet keeps its place, so that the text never moves.
    Widget quiet(Widget button, {bool always = false}) => AnimatedOpacity(
      opacity: always || open || _pointed || _focused ? 1 : 0,
      // A screen reader does not point at the row first.
      alwaysIncludeSemantics: true,
      duration: context.motionDuration(const Duration(milliseconds: 120)),
      child: button,
    );
    final again = !open && entry.words.isEmpty && entry.hasAudio;
    // Ends where the line under the row does, as other rows do.
    return Transform.translate(
      offset: const Offset(6, 0),
      child: Row(
        children: [
          if (entry.words.isNotEmpty)
            quiet(CopyButton(() => entry.words, style: _small)),
          if (again && (entry.canceled || entry.failed(desktop)))
            IconButton(
              style: _small,
              tooltip: l(
                entry.canceled ? 'history.recover' : 'record.reprocess',
              ),
              onPressed: _recognizeAgain(context, desktop, dictation),
              icon: dictation.busy == 'retry'
                  ? const ActivityIndicator(size: 20)
                  : const GlyphIcon(AppGlyphs.sync),
            )
          else if (!entry.canceled)
            quiet(
              always: entry.favorite,
              IconButton(
                style: _small,
                tooltip: l(
                  entry.favorite ? 'record.unfavorite' : 'record.favorite',
                ),
                onPressed: dictation.may('star')
                    ? () => dictation.run(
                        desktop,
                        'star',
                        () => desktop.core.call('edit_record', {
                          'id': entry.id,
                          'patch': {'favorite': !entry.favorite},
                        }),
                      )
                    : null,
                icon: entry.favorite
                    ? const GlyphIcon(
                        AppGlyphs.star,
                        fill: 1,
                        color: Color(0xFFF59E0B),
                      )
                    : const GlyphIcon(AppGlyphs.star),
              ),
            ),
          IconButton(
            style: _small,
            tooltip: l(open ? 'record.collapse' : 'record.expand'),
            onPressed: dictation.busy == 'retry'
                ? null
                : () => widget.onToggle(context),
            icon: Turning(
              turned: open,
              child: GlyphIcon(
                Glyphs.chevronDown,
                color: context.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Null while this cannot be done.
VoidCallback? _recognizeAgain(
  BuildContext context,
  Desktop desktop,
  Dictation dictation,
) {
  final entry = dictation.entry;
  if (!dictation.may('retry') || entry.pending || desktop.busy) return null;
  return () async {
    if (dictation.busy.isNotEmpty) return;
    final Desktop(:l, :t) = desktop;
    final label = l(entry.canceled ? 'history.recover' : 'record.reprocess');
    // What was said to this computer alone would now leave it.
    final leaves =
        desktop.prefs.text('workMode') != 'local' &&
        entry.text('workMode') == 'local';
    if ((leaves || entry.edited) &&
        !await confirm(
          context,
          title: label,
          message: [
            if (entry.edited) t('Your edits are replaced.', '你修改的内容会被替换。'),
            if (leaves)
              t('The recording goes to your cloud service.', '录音会发给你的云端服务。'),
          ].join(' '),
          action: label,
          destructive: entry.edited,
        )) {
      return;
    }
    await dictation.run(desktop, 'retry', () async {
      await desktop.core.call('retry_record', {'id': entry.id});
      if (entry.canceled) desktop.inform(l('history.recovered'));
    }, explain: (reason) => l('record.reprocessFailed', {'reason': reason}));
  };
}

class _Time extends StatelessWidget {
  const _Time({required this.entry});

  final Entry entry;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            DateFormat.jm(desktop.locale).format(entry.time),
            style: context.listCaptionStyle,
          ),
          if (entry.edited)
            Tooltip(
              message: desktop.l('record.edited'),
              child: GlyphIcon(
                AppGlyphs.edit,
                size: footnoteGlyphSize,
                color: context.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

class _Words extends StatelessWidget {
  const _Words(
    this.text, {
    required this.found,
    this.label,
    this.selectable = true,
    this.style,
  });

  final String text;
  final RegExp? found;
  final String? label;
  final bool selectable;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final spans = TextSpan(
      children: [
        if (label case final label?)
          TextSpan(text: '$label ', style: AppTextStyle.emphasis),
        ..._marked(),
      ],
    );
    final style = this.style ?? AppTextStyle.subheadline.of(context);
    return selectable
        ? SelectableText.rich(spans, style: style)
        : Text.rich(spans, style: style);
  }

  Iterable<TextSpan> _marked() sync* {
    var from = 0;
    for (final match in found?.allMatches(text) ?? const <RegExpMatch>[]) {
      yield TextSpan(text: text.substring(from, match.start));
      yield TextSpan(
        text: match[0],
        style: const TextStyle(backgroundColor: Color(0x61FBBF24)),
      );
      from = match.end;
    }
    yield TextSpan(text: text.substring(from));
  }
}

/// Why there is nothing to read.
class _NoWords extends StatelessWidget {
  const _NoWords({required this.entry});

  final Entry entry;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final l = desktop.l;
    final colors = context.colorScheme;
    final failed = entry.failed(desktop);
    final color = failed && !entry.pending
        ? colors.onWarningContainer
        : colors.onSurfaceVariant;
    return Row(
      spacing: 8,
      children: [
        if (entry.pending)
          const ActivityIndicator(size: 18)
        else
          GlyphIcon(
            failed ? AppGlyphs.error : AppGlyphs.volume,
            size: 18,
            color: color,
          ),
        Expanded(
          child: Text(
            entry.pending
                ? l('common.processing')
                : entry.canceled
                ? entry.details(desktop)
                : !failed && entry.heard.isNotEmpty
                ? desktop.t('No text to insert', '没有可插入的文字')
                : !failed
                ? l('record.noSpeech')
                : entry.timedOut
                ? l('recorder.processingTimeoutTitle')
                : entry.text('status') == 'interrupted'
                ? entry.problem(desktop)
                : l('recorder.recognitionFailedTitle'),
            style: AppTextStyle.subheadline.of(context).copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

class _Details extends StatelessWidget {
  const _Details({
    required this.dictation,
    required this.player,
    required this.found,
  });

  final Dictation dictation;
  final Playback player;
  final RegExp? found;

  Future<void> _remove(BuildContext context, Desktop desktop) async {
    final entry = dictation.entry;
    if (!await confirm(
      context,
      title: entry.canceled
          ? desktop.l('history.deleteCanceled')
          : desktop.t('Delete this dictation?', '删除这条听写？'),
      message: desktop.t('This cannot be undone.', '此操作无法撤销。'),
      action: desktop.l('record.delete'),
    )) {
      return;
    }
    await dictation.run(desktop, 'remove', () async {
      await desktop.core.call('remove_record', {'id': entry.id});
    });
  }

  Future<void> _export(Desktop desktop) => dictation.run(
    desktop,
    'export',
    () => exportRecords(
      desktop,
      title: desktop.l('record.downloadAudio'),
      name:
          'offhand_'
          '${DateFormat('yyyyMMdd_HHmmss').format(dictation.entry.time)}',
      format: 'wav',
      which: {'id': dictation.entry.id},
    ),
    explain: (reason) => desktop.l('record.downloadFailed', {'path': reason}),
  );

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final l = desktop.l;
    final entry = dictation.entry;
    final caption = context.listCaptionStyle;
    final problem = entry.problem(desktop);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        if (problem.isNotEmpty)
          _Words(
            problem,
            label: l('record.reasonLabel'),
            found: null,
            style: caption,
          ),
        if (entry.heard.isNotEmpty && entry.heard != entry.words)
          _Words(
            entry.heard,
            label: l('record.asrLabel'),
            found: found,
            style: caption,
          ),
        SelectableText(
          entry.canceled ? l('history.recoverHint') : entry.details(desktop),
          style: caption,
        ),
        if (dictation.error.isNotEmpty) _Problem(dictation.error),
        ListenableBuilder(
          listenable: player,
          builder: (context, _) {
            final mine = player.id == entry.id;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Lines the icons up with the text above.
                Transform.translate(
                  offset: const Offset(-8, 0),
                  child: Wrap(
                    children: [
                      if (entry.hasAudio)
                        _Action(
                          glyph: mine && player.playing
                              ? AppGlyphs.pause
                              : AppGlyphs.play,
                          label: l(
                            mine && player.playing
                                ? 'record.pause'
                                : 'record.play',
                          ),
                          working: mine && player.loading,
                          onPressed: () => player.toggle(entry.id, desktop),
                        ),
                      if (entry.words.isNotEmpty)
                        _Action(
                          glyph: AppGlyphs.edit,
                          label: l('record.editText'),
                          onPressed: dictation.busy.isEmpty && !entry.pending
                              ? () => editDictation(context, dictation)
                              : null,
                        ),
                      if (entry.hasAudio) ...[
                        _Action(
                          glyph: AppGlyphs.download,
                          label: l('record.downloadAudio'),
                          working: dictation.busy == 'export',
                          onPressed: dictation.may('export')
                              ? () => _export(desktop)
                              : null,
                        ),
                        _Action(
                          glyph: AppGlyphs.sync,
                          label: l(
                            entry.canceled
                                ? 'history.recover'
                                : 'record.reprocess',
                          ),
                          working: dictation.busy == 'retry',
                          onPressed: _recognizeAgain(
                            context,
                            desktop,
                            dictation,
                          ),
                        ),
                      ],
                      _Action(
                        glyph: AppGlyphs.delete,
                        label: l('record.delete'),
                        color: context.colorScheme.error,
                        onPressed: dictation.may('remove')
                            ? () => _remove(context, desktop)
                            : null,
                      ),
                    ],
                  ),
                ),
                if (mine && player.error.isNotEmpty) _Problem(player.error),
                if (mine)
                  if (player.length case final length?)
                    PlaybackBar(player: player, length: length),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _Problem extends StatelessWidget {
  const _Problem(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => SelectableText(
    text,
    style: AppTextStyle.footnote
        .of(context)
        .copyWith(color: context.colorScheme.error),
  );
}

class _Action extends StatelessWidget {
  const _Action({
    required this.glyph,
    required this.label,
    required this.onPressed,
    this.working = false,
    this.color,
  });

  final Glyph glyph;
  final String label;
  final VoidCallback? onPressed;

  /// Turns the icon into a spinner.
  final bool working;
  final Color? color;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: onPressed,
    style: ButtonStyle.from(
      foregroundColor: color,
      textStyle: AppTextStyle.footnote.of(context, emphasized: true),
      padding: const EdgeInsetsDirectional.fromSTEB(8, 6, 12, 6),
      minimumSize: const Size(0, 32),
      tapTargetSize: TapTargetSize.shrinkWrap,
    ),
    icon: working
        ? const ActivityIndicator(size: 18)
        : GlyphIcon(glyph, size: 18),
    label: Text(label),
  );
}
