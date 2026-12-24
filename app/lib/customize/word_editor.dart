import 'package:flutter/widgets.dart';

import '../desktop.dart';
import '../editor.dart';
import '../files.dart';
import '../rows.dart';
import 'words.dart';
import '../shell/panel.dart';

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
      return EditorPanel(
        title: desktop.t('New group', '新建分组'),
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
      await showPanel<void>(
        context,
        TransferEditor(name: name, words: words),
        stays: true,
      );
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
      return EditorPanel(
        title: action,
        busy: busy,
        dirty: imported != null && _name.text != widget.name,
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
