import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../editor.dart';
import '../fields.dart';
import '../files.dart';
import '../rows.dart';
import '../shell/panel.dart';
import 'words.dart';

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

/// Saves the words chosen in the export menu, one per line.
Future<void> exportWords(Desktop desktop, Iterable<String> words) async {
  try {
    final path = await Files.save(
      title: desktop.t('Export words', '导出词语'),
      name: 'offhand-hotwords.txt',
      extensions: _files,
    );
    if (path == null) return;
    await desktop.core.call('write_words', {
      'path': path,
      'text': '${words.join('\n')}\n',
    });
    desktop.saved(path);
  } catch (failure) {
    desktop.error(failure);
  }
}

/// Asks for a file, and then where its words go.
Future<void> importWords(BuildContext context) async {
  final desktop = Desktop.of(context);
  final root = Navigator.of(context, rootNavigator: true).context;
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
    if (root.mounted) {
      await showFloatingDialog<void>(
        context: root,
        dismissible: false,
        child: _ImportDialog(name: name, words: words),
      );
    }
  } catch (failure) {
    desktop.error(failure);
  }
}

class _ImportDialog extends StatefulWidget {
  const _ImportDialog({required this.name, required this.words});

  final String name;
  final List<String> words;

  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> with SavesAndCloses {
  late final _name = TextEditingController(text: widget.name);

  /// A file named after one of the person's groups goes there by default.
  /// The empty key is a new group.
  String? _chosen;
  late List<(String, String)> _options;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final Desktop(:t, :ownGroups, :builtInGroups) = Desktop.of(context);
    _chosen ??=
        ownGroups
            .where((group) => group.name == widget.name)
            .firstOrNull
            ?.key ??
        '';
    _options = [
      ('', t('New group', '新建分组')),
      for (final group in ownGroups.followedBy(builtInGroups))
        (group.key, '${group.name} (${group.words.length})'),
    ];
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save(Desktop desktop, String group) => saveAndClose(
    () async => group.isEmpty
        ? await desktop.createGroup(_name.text, widget.words) != null
        : await desktop.changeWords(
            group,
            (old) => uniqueWords([...old, ...widget.words]),
          ),
  );

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:t, :l) = desktop;
    final group = _chosen!;
    final problem = group.isEmpty && !busy ? _named(desktop, _name.text) : '';
    final save =
        group.isEmpty && (_name.text.trim().isEmpty || problem.isNotEmpty)
        ? null
        : () => _save(desktop, group);
    void cancel() => Navigator.of(context).maybePop();

    final dialog = AlertDialog(
      title: t('Import words', '导入词语'),
      hasFields: true,
      actions: [
        TextButton(onPressed: cancel, child: Text(l('common.cancel'))),
        TextButton(onPressed: save, child: Text(t('Import', '导入'))),
      ],
      child: Column(
        spacing: 12,
        children: [
          Text(
            t(
              '${countedWords(desktop, widget.words.length)}. Duplicates are skipped.',
              '共 ${widget.words.length} 个词，自动跳过重复的。',
            ),
            textAlign: TextAlign.center,
          ),
          ItemPositionProvider(
            position: ItemPosition.startAndEnd,
            child: OptionsRow(
              title: t('Group', '分组'),
              options: _options,
              value: group,
              onChanged: (key) => setState(() => _chosen = key),
            ),
          ),
          if (group.isEmpty)
            Semantics(
              label: l('promptPreset.name'),
              child: TextField(
                controller: _name,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => save?.call(),
                decoration: InputDecoration(
                  hintText: l('dict.newCategoryPlaceholder'),
                  errorText: problem.isEmpty ? null : problem,
                  errorMaxLines: 3,
                ),
              ),
            ),
        ],
      ),
    );

    return PopScope(
      canPop: !busy && _name.text == widget.name,
      onPopInvokedWithResult: (popped, _) async {
        if (popped || busy) return;
        if (await confirmDiscard(context) && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): unlessComposing(
            cancel,
          ),
          if (save != null)
            for (final meta in const [true, false])
              SingleActivator(
                LogicalKeyboardKey.enter,
                meta: meta,
                control: !meta,
              ): unlessComposing(
                save,
              ),
        },
        child: FocusScope(
          autofocus: true,
          child: AbsorbPointer(
            absorbing: busy,
            child: ExcludeFocus(excluding: busy, child: dialog),
          ),
        ),
      ),
    );
  }
}
