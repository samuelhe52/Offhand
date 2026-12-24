import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../fields.dart';
import '../glyphs.dart';
import '../rows.dart';
import 'words.dart';

const _height = 32.0;
const _space = 8.0;

/// A group of words with the words themselves, which are added and deleted in
/// place. Each change is saved at once.
class WordGroupRow extends StatefulWidget {
  const WordGroupRow(this.group, {super.key, this.query = ''});

  final WordGroup group;

  /// In lower case. Only words with it are shown, unless it is empty.
  final String query;

  @override
  State<WordGroupRow> createState() => _WordGroupRowState();
}

class _WordGroupRowState extends State<WordGroupRow> {
  static const _rows = 3;

  bool _all = false;

  Future<void> _reset(Desktop desktop) async {
    final group = widget.group;
    if (await confirm(
      context,
      title: group.name,
      message: desktop.l('dict.resetTip'),
      action: desktop.l('dict.resetConfirm'),
    )) {
      await desktop.changeWords(group.key, (_) => group.defaults!);
    }
  }

  Future<void> _delete(Desktop desktop) async {
    final group = widget.group;
    if (await confirm(
      context,
      title: desktop.t('Delete “${group.name}”?', '删除「${group.name}」？'),
      message: group.words.isEmpty
          ? null
          : desktop.t(
              'Its ${group.words.length} words are deleted too.',
              '其中的 ${group.words.length} 个词也会删除。',
            ),
      action: desktop.l('common.delete'),
    )) {
      await desktop.deleteGroup(group.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final l = desktop.l;
    final WordGroupRow(:group, :query) = widget;
    final sorting = SortableItem.isSorting(context);
    final position = ItemPositionProvider.of(context)?.position;
    final last =
        position == ItemPosition.end || position == ItemPosition.startAndEnd;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The line belongs below the words.
        ItemPositionProvider(
          position:
              position == ItemPosition.start ||
                  position == ItemPosition.startAndEnd
              ? ItemPosition.startAndEnd
              : ItemPosition.end,
          child: SettingRow(
            title: group.name,
            subtitle: countedWords(desktop, group.words.length),
            trailingInset: Switch.edgeInset,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!group.builtIn)
                  IconButton(
                    tooltip: l('common.delete'),
                    onPressed: () => _delete(desktop),
                    icon: const GlyphIcon(AppGlyphs.delete),
                  )
                else if (group.modified)
                  IconButton(
                    tooltip: l('promptPreset.restoreDefault'),
                    onPressed: () => _reset(desktop),
                    icon: const GlyphIcon(AppGlyphs.backupRestore),
                  ),
                Switch(
                  value: group.active,
                  semanticLabel: group.name,
                  onChanged: group.words.isEmpty
                      ? null
                      : (on) => desktop.enableGroup(group.key, on),
                ),
              ],
            ),
          ),
        ),
        Growing(
          child: sorting
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: EdgeInsets.fromLTRB(
                    context.listInsets.leading,
                    2,
                    context.listInsets.leading,
                    16,
                  ),
                  child: LayoutBuilder(
                    builder: (context, box) =>
                        _words(context, desktop, group, query, box.maxWidth),
                  ),
                ),
        ),
        if (!last)
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: context.listInsets.leading,
            ),
            child: const Divider(height: 1),
          ),
      ],
    );
  }

  Widget _words(
    BuildContext context,
    Desktop desktop,
    WordGroup group,
    String query,
    double width,
  ) {
    final l = desktop.l;
    final found = [
      // What was added last is where the person looks for it.
      for (final word in group.words.reversed)
        if (word.toLowerCase().contains(query)) word,
    ];
    final fits = _fitting(context, found, width);
    final short = found.length > fits && !_all;
    return Wrap(
      spacing: _space,
      runSpacing: _space,
      children: [
        if (query.isEmpty) _Adder(group.key),
        for (final word in short ? found.take(fits) : found)
          _Word(
            word,
            key: ValueKey(word),
            faint: !group.active,
            onDeleted: () => desktop.changeWords(
              group.key,
              (words) => [
                for (final old in words)
                  if (old != word) old,
              ],
            ),
          ),
        if (found.length > fits)
          SizedBox(
            height: _height,
            child: TextButton(
              onPressed: () => setState(() => _all = !_all),
              child: Text(
                _all
                    ? l('dict.collapse')
                    : l('dict.expandAll', {'count': found.length}),
              ),
            ),
          ),
      ],
    );
  }

  /// How many of [words] the first rows hold beside the field and the button
  /// that shows the rest.
  int _fitting(BuildContext context, List<String> words, double width) {
    const button = 140.0;
    var row = 1;
    var end = widget.query.isEmpty ? _Adder.width : -_space;
    for (final (index, word) in words.indexed) {
      final next = _Word.widthOf(context, word, width);
      if (end + _space + next > width) {
        row++;
        end = -_space;
      }
      end += _space + next;
      final last = index == words.length - 1;
      if (row > _rows ||
          row == _rows && !last && end + _space + button > width) {
        return index;
      }
    }
    return words.length;
  }
}

/// A word, and a button that deletes it.
class _Word extends StatelessWidget {
  const _Word(
    this.word, {
    super.key,
    required this.faint,
    required this.onDeleted,
  });

  final String word;

  /// Its group is off.
  final bool faint;
  final VoidCallback onDeleted;

  static const _start = 12.0;
  static const _button = 28.0;

  static TextStyle _style(BuildContext context) =>
      AppTextStyle.subheadline.of(context);

  static double widthOf(BuildContext context, String word, double most) {
    final painter = TextPainter(
      text: TextSpan(text: word, style: _style(context)),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width.ceilToDouble() + _start + _button;
    painter.dispose();
    return math.min(width, most);
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final colors = context.colorScheme;
    final label = desktop.l('dict.deleteWord', {'word': word});
    return Container(
      height: _height,
      decoration: ShapeDecoration(
        color: insetColor(context),
        shape: AppShape.full,
      ),
      padding: const EdgeInsetsDirectional.only(start: _start),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            // Or the words would all be part of the field's name.
            child: Semantics(
              container: true,
              child: Text(
                word,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _style(context)
                    .copyWith(color: faint ? colors.onSurfaceVariant : null),
              ),
            ),
          ),
          Semantics(
            container: true,
            button: true,
            label: label,
            child: PressRegion(
              onTap: onDeleted,
              shape: AppShape.circle,
              overlay: PressRegion.hoverOverlay,
              child: SizedBox.square(
                dimension: _button,
                child: Center(
                  child: GlyphIcon(
                    Glyphs.close,
                    size: 13,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Where new words are typed. It keeps the keyboard, for the next one.
class _Adder extends StatefulWidget {
  const _Adder(this.group);

  /// The [WordGroup.key].
  final String group;

  static const width = 190.0;

  @override
  State<_Adder> createState() => _AdderState();
}

class _AdderState extends State<_Adder> with AutomaticKeepAliveClientMixin {
  late final _text = TextEditingController()..addListener(updateKeepAlive);

  /// Scrolling away must not lose what was typed.
  @override
  bool get wantKeepAlive => _text.text.isNotEmpty;

  /// The person is still choosing the characters.
  bool get _composing =>
      _text.value.isComposingRangeValid && !_text.value.composing.isCollapsed;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _add(Desktop desktop) async {
    final typed = _text.text;
    final words = parseWords(typed);
    if (words.isEmpty) return;
    final saved = await desktop.changeWords(
      widget.group,
      (old) => uniqueWords([...old, ...words]),
    );
    // More may have been typed in the meantime.
    if (mounted && saved && _text.text == typed) _text.clear();
  }

  KeyEventResult _key(Desktop desktop, KeyEvent event) {
    final enter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    // These keys also choose among characters.
    if (_composing) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.tab && event is KeyDownEvent) {
      _add(desktop);
    }
    if (!enter || HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) _add(desktop);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final desktop = Desktop.of(context);
    return SizedBox(
      width: _Adder.width,
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) => _key(desktop, event),
        // Several lines, because a list of words can be pasted.
        child: FilledInputTheme(
          borderRadius: BorderRadius.circular(_height / 2),
          fillColor: insetColor(context),
          contentPadding: const EdgeInsetsDirectional.only(
            end: 12,
            top: 6,
            bottom: 6,
          ),
          child: TextField(
            controller: _text,
            minLines: 1,
            maxLines: 6,
            // Clicking away must not lose what was typed.
            onTapOutside: (_) {
              // Letters of pinyin are not a word yet.
              if (!_composing) _add(desktop);
              FocusManager.instance.primaryFocus?.unfocus();
            },
            style: AppTextStyle.subheadline.of(context),
            decoration: InputDecoration(
              isCollapsed: true,
              hintText: desktop.t('Add words', '添加词语'),
              hintMaxLines: 1,
              prefixIcon: const GlyphIcon(AppGlyphs.add, size: 16),
              prefixIconConstraints: const BoxConstraints.tightFor(
                width: 32,
                height: _height,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
