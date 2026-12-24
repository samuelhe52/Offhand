import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../editor.dart';
import '../fields.dart';
import '../files.dart';
import '../rows.dart';
import 'words.dart';

/// The words of one group. Each change is saved at once.
class WordEditor extends StatefulWidget {
  const WordEditor({super.key, required this.id, this.query = ''});

  /// The group's [WordGroup.key].
  final String id;

  /// What the page was searched for.
  final String query;

  @override
  State<WordEditor> createState() => _WordEditorState();
}

class _WordEditorState extends State<WordEditor> with SavesAndCloses {
  /// Thousands of words at once would take long to draw.
  static const _few = 30;

  final _new = TextEditingController();
  late final _search = TextEditingController(text: widget.query);
  bool _all = false;

  /// Stays while the editor closes after the group was deleted.
  late WordGroup _group;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final group = Desktop.of(context).wordGroup(widget.id);
    if (group != null) _group = group;
  }

  @override
  void dispose() {
    _new.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _add(Desktop desktop) async {
    final typed = _new.text;
    final words = parseWords(typed);
    if (words.isEmpty) return;
    final saved = await desktop.changeWords(
      widget.id,
      (old) => uniqueWords([...old, ...words]),
    );
    // More may have been typed in the meantime.
    if (mounted && saved && _new.text == typed) _new.clear();
  }

  KeyEventResult _key(Desktop desktop, KeyEvent event) {
    final enter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    // Return also ends a word of Chinese that is being composed.
    if (!enter ||
        HardwareKeyboard.instance.isShiftPressed ||
        (_new.value.isComposingRangeValid &&
            !_new.value.composing.isCollapsed)) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) _add(desktop);
    return KeyEventResult.handled;
  }

  Future<void> _reset(Desktop desktop, WordGroup group) async {
    final l = desktop.l;
    if (await confirm(
      context,
      title: group.name,
      message: l('dict.resetTip'),
      action: l('dict.resetConfirm'),
    )) {
      await desktop.changeWords(group.key, (_) => group.defaults!);
    }
  }

  Future<void> _delete(Desktop desktop, WordGroup group) async {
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
        ) &&
        mounted) {
      await saveAndClose(() => desktop.deleteGroup(group.id));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_new, _search]),
    builder: (context, _) {
      final desktop = Desktop.of(context);
      final l = desktop.l;
      final group = _group;
      final query = _search.text.trim().toLowerCase();
      final found = [
        for (final word in group.words)
          if (word.toLowerCase().contains(query)) word,
      ];
      final long = query.isEmpty && found.length > _few;
      return EditorCard(
        title: group.name,
        busy: busy,
        dirty: _new.text.trim().isNotEmpty,
        side: group.builtIn
            ? RestoreButton(
                onPressed: group.modified ? () => _reset(desktop, group) : null,
              )
            : DeleteButton(
                label: l('common.delete'),
                onPressed: () => _delete(desktop, group),
              ),
        children: [
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: Focus(
                  canRequestFocus: false,
                  onKeyEvent: (_, event) => _key(desktop, event),
                  child: TextField(
                    controller: _new,
                    autofocus: true,
                    minLines: 1,
                    maxLines: 6,
                    decoration: InputDecoration(
                      hintText: l('dict.addWordsPlaceholder'),
                      hintMaxLines: 1,
                    ),
                  ),
                ),
              ),
              FilledButton(
                onPressed: () => _add(desktop),
                child: Text(l('dict.add')),
              ),
            ],
          ),
          if (group.words.length > _few || query.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              // The card has other colors than the page this was built on.
              child: Builder(
                builder: (context) => SearchField(
                  controller: _search,
                  hintText: l('dict.searchPlaceholder'),
                  fill: context.raisedSurfaceLevel.colorOf(context.colorScheme),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final word in long && !_all ? found.take(_few) : found)
                    Semantics(
                      key: ValueKey(word),
                      label: l('dict.deleteWord', {'word': word}),
                      child: Chip(
                        label: word,
                        onDeleted: () => desktop.changeWords(
                          widget.id,
                          (words) => [
                            for (final old in words)
                              if (old != word) old,
                          ],
                        ),
                      ),
                    ),
                  if (found.isEmpty && query.isNotEmpty)
                    Text(l('dict.noMatch'), style: context.listCaptionStyle),
                ],
              ),
            ),
          ),
          if (long)
            TextButton(
              onPressed: () => setState(() => _all = !_all),
              child: Text(
                _all
                    ? l('dict.collapse')
                    : l('dict.expandAll', {'count': found.length}),
              ),
            ),
        ],
      );
    },
  );
}

const _files = ['txt'];

String _named(Desktop desktop, String name) => desktop.hasGroupNamed(name)
    ? desktop.t('There is a group with this name already', '已有同名分组')
    : '';

/// Asks for a new group's name and its first words.
class NewGroup extends StatefulWidget {
  const NewGroup({super.key});

  @override
  State<NewGroup> createState() => _NewGroupState();
}

class _NewGroupState extends State<NewGroup> with SavesAndCloses {
  final _name = TextEditingController();
  final _words = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _words.dispose();
    super.dispose();
  }

  Future<void> _create(Desktop desktop) => saveAndClose(
    () async =>
        await desktop.createGroup(_name.text, parseWords(_words.text)) != null,
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_name, _words]),
    builder: (context, _) {
      final desktop = Desktop.of(context);
      final l = desktop.l;
      final problem = busy ? '' : _named(desktop, _name.text);
      final create = _name.text.trim().isEmpty || problem.isNotEmpty
          ? null
          : () => _create(desktop);
      return EditorCard(
        title: desktop.t('New group', '新建分组'),
        width: 480,
        busy: busy,
        dirty: _name.text.isNotEmpty || _words.text.isNotEmpty,
        save: l('common.save'),
        onSave: create,
        children: [
          NamedField(
            name: l('promptPreset.name'),
            text: _name,
            hint: l('dict.newCategoryPlaceholder'),
            autofocus: true,
            onSubmitted: create,
            error: problem.isEmpty ? null : problem,
          ),
          NamedField(
            name: l('dict.words'),
            text: _words,
            hint: l('dict.addWordsPlaceholder'),
            lines: 5,
          ),
        ],
      );
    },
  );
}

/// Asks for a file, and then where its words go.
Future<void> importWords(BuildContext context) async {
  final desktop = Desktop.of(context);
  final Desktop(:core, :t) = desktop;
  try {
    final path = (await Files.open(
      title: t('Import words', '导入词语'),
      extensions: _files,
    )).firstOrNull;
    if (path == null) return;
    final words = parseWords(
      await core.call('read_words', {'path': path}) as String,
    );
    if (words.isEmpty) {
      return desktop.inform(t('There are no words in this file.', '文件中没有词语。'));
    }
    final name = path
        .split(RegExp(r'[\\/]'))
        .last
        .replaceFirst(RegExp(r'\.txt$', caseSensitive: false), '');
    if (context.mounted) {
      await showCard<void>(context, TransferEditor(name: name, words: words));
    }
  } catch (failure) {
    desktop.error(failure);
  }
}

/// Puts imported [words] into a group, or exports a group when there are none.
class TransferEditor extends StatefulWidget {
  const TransferEditor({super.key, this.name = '', this.words});

  final String name;
  final List<String>? words;

  @override
  State<TransferEditor> createState() => _TransferEditorState();
}

class _TransferEditorState extends State<TransferEditor> with SavesAndCloses {
  late final _name = TextEditingController(text: widget.name);

  /// The key of a group. Empty means a new one, or all active words.
  String? _chosen;
  String get _group => _chosen ?? '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A file named after a group belongs in it.
    _chosen ??= Desktop.of(context).ownGroups
        .where((group) => group.name == widget.name)
        .firstOrNull
        ?.key;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<bool> _import(Desktop desktop, List<String> words) async =>
      _group.isEmpty
      ? await desktop.createGroup(_name.text, words) != null
      : await desktop.changeWords(
          _group,
          (old) => uniqueWords([...old, ...words]),
        );

  Future<bool> _export(Desktop desktop, Iterable<String> words) async {
    try {
      final path = await Files.save(
        title: desktop.t('Export words', '导出词语'),
        name: 'offhand-hotwords.txt',
        extensions: _files,
      );
      if (path == null) return false;
      await desktop.core.call('write_words', {
        'path': path,
        'text': '${words.join('\n')}\n',
      });
      desktop.saved(path);
      return true;
    } catch (failure) {
      desktop.error(failure);
      return false;
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _name,
    builder: (context, _) {
      final desktop = Desktop.of(context);
      final Desktop(:l, :t, :ownGroups, :builtInGroups) = desktop;
      final imported = widget.words;
      final problem = busy ? '' : _named(desktop, _name.text);
      final exported =
          desktop.wordGroup(_group)?.words ?? desktop.activeWords.toList();
      final ready = imported == null
          ? exported.isNotEmpty
          : _group.isNotEmpty ||
                (_name.text.trim().isNotEmpty && problem.isEmpty);
      final action = imported == null
          ? t('Export words', '导出词语')
          : t('Import words', '导入词语');
      return EditorCard(
        title: action,
        width: 480,
        busy: busy,
        save: action,
        onSave: !ready
            ? null
            : () => saveAndClose(
                () => imported == null
                    ? _export(desktop, exported)
                    : _import(desktop, imported),
              ),
        children: [
          SettingSection(
            footer: imported == null
                ? null
                : t(
                    '${imported.length} words. Duplicates are skipped.',
                    '共 ${imported.length} 个词，自动跳过重复的。',
                  ),
            rows: [
              OptionsRow(
                title: t('Group', '分组'),
                options: [
                  (
                    '',
                    imported == null
                        ? t('All that are on', '所有已打开的')
                        : t('New group', '新建分组'),
                  ),
                  for (final group in [...ownGroups, ...builtInGroups])
                    (group.key, '${group.name} (${group.words.length})'),
                ],
                value: _group,
                onChanged: (group) => setState(() => _chosen = group),
              ),
            ],
          ),
          if (imported != null && _group.isEmpty)
            NamedField(
              text: _name,
              hint: l('dict.newCategoryPlaceholder'),
              error: problem.isEmpty ? null : problem,
            ),
        ],
      );
    },
  );
}
