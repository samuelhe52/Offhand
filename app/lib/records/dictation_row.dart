import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../fields.dart';
import '../glyphs.dart';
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

/// One dictation. A click copies its text, and the arrow opens the details.
class DictationRow extends StatelessWidget {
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
  Widget build(BuildContext context) {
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
        child: ListenableBuilder(
          listenable: dictation,
          builder: (context, _) => _row(context, desktop),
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
      onPressed: open || words.isEmpty ? null : () => desktop.copy(words),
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
                      : _Words(words, found: found, selectable: open),
                ),
              ),
              const SizedBox(width: 8),
              _tools(context, desktop),
            ],
          ),
          if (open)
            Padding(
              padding: const EdgeInsets.fromLTRB(_timeWidth, 4, 0, 6),
              child: _Details(
                dictation: dictation,
                player: player,
                found: found,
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
    return Row(
      children: [
        if (entry.words.isNotEmpty)
          IconButton(
            style: _small,
            tooltip: l('record.copyText'),
            onPressed: () => desktop.copy(entry.words),
            icon: const GlyphIcon(Glyphs.copy),
          )
        else if (!open && entry.hasAudio && entry.failed(desktop))
          IconButton(
            style: _small,
            tooltip: l('record.reprocess'),
            onPressed: _recognizeAgain(context, desktop, dictation),
            icon: dictation.busy == 'retry'
                ? const ActivityIndicator(size: 20)
                : const GlyphIcon(AppGlyphs.sync),
          ),
        IconButton(
          style: _small,
          tooltip: l(entry.favorite ? 'record.unfavorite' : 'record.favorite'),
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
        IconButton(
          style: _small,
          tooltip: l(open ? 'record.collapse' : 'record.expand'),
          onPressed: dictation.busy == 'retry' ? null : () => onToggle(context),
          icon: AnimatedRotation(
            turns: open ? 0.5 : 0,
            duration: context.motionDuration(midDuration),
            child: const GlyphIcon(Glyphs.chevronDown),
          ),
        ),
      ],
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
    final local = desktop.prefs.text('workMode', 'local') == 'local';
    // Nothing leaves the Mac and nothing the person wrote is lost.
    final harmless = local && !entry.edited;
    if (!harmless &&
        !await confirm(
          context,
          title: l('record.reprocess'),
          message: [
            t(
              'Transcribe again with the current voice engine? A successful '
                  'result replaces this text, including any edits.',
              '使用当前语音引擎重新识别？成功后会替换这条记录的文字，包括手动修改的内容。',
            ),
            if (!local)
              t(
                'The recording will be sent to the current voice service.',
                '录音将发送至当前语音服务。',
              ),
          ].join('\n\n'),
          action: l('record.reprocess'),
          destructive: false,
        )) {
      return;
    }
    await dictation.run(
      desktop,
      'retry',
      () => desktop.core.call('retry_record', {'id': entry.id}),
      explain: (reason) => l('record.reprocessFailed', {'reason': reason}),
    );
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
            DateFormat.jm(desktop.chinese ? 'zh_CN' : 'en').format(entry.time),
            style: context.listCaptionStyle,
          ),
          if (entry.edited)
            Tooltip(
              message: desktop.l('record.edited'),
              child: GlyphIcon(
                AppGlyphs.pencil,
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
      title: desktop.l('record.deleteRecord'),
      message: entry.hasAudio
          ? desktop.t(
              'Delete this record and its recording? This cannot be undone.',
              '确认删除这条记录及其录音？此操作无法撤销。',
            )
          : desktop.t(
              'Delete this record? This cannot be undone.',
              '确认删除这条记录？此操作无法撤销。',
            ),
      action: desktop.l('record.delete'),
    )) {
      return;
    }
    await dictation.run(desktop, 'remove', () async {
      await desktop.core.call('remove_record', {'id': entry.id});
      // Of all changes, the core does not announce this one.
      await desktop.refreshHistory().catchError(desktop.error);
    });
  }

  Future<void> _export(BuildContext context, Desktop desktop) => dictation.run(
    desktop,
    'export',
    () => exportRecords(
      context,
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
    final reason = entry.text('aiReason');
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
        if (entry.heard.isNotEmpty)
          _Words(
            entry.heard,
            label: l('record.asrLabel'),
            found: found,
            style: caption,
          ),
        SelectableText(entry.details(desktop), style: caption),
        if (reason.isNotEmpty && entry.text('aiStatus') != 'applied')
          SelectableText('AI: $reason', style: caption),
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
                          glyph: AppGlyphs.pencil,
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
                              ? () => _export(context, desktop)
                              : null,
                        ),
                        _Action(
                          glyph: AppGlyphs.sync,
                          label: l('record.reprocess'),
                          working: dictation.busy == 'retry',
                          onPressed: _recognizeAgain(
                            context,
                            desktop,
                            dictation,
                          ),
                        ),
                      ],
                      _Action(
                        glyph: AppGlyphs.trash,
                        label: l('record.deleteRecord'),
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
