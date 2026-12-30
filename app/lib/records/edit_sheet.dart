import 'package:flutter/widgets.dart';

import '../desktop.dart';
import '../editor.dart';
import 'dictation.dart';
import '../shell/panel.dart';

Future<void> editDictation(BuildContext context, Dictation dictation) =>
    showPanel<void>(context, _EditCard(dictation: dictation));

/// The text of one dictation. It stays open when saving fails, so that nothing
/// typed is lost.
class _EditCard extends StatefulWidget {
  const _EditCard({required this.dictation});

  final Dictation dictation;

  @override
  State<_EditCard> createState() => _EditCardState();
}

class _EditCardState extends State<_EditCard> {
  late final _before = widget.dictation.entry;
  late final _text = TextEditingController(text: _before.editText);
  bool _saving = false;
  String _problem = '';

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save(Desktop desktop) async {
    if (_saving) return;
    if (_text.text == _before.words) return Navigator.of(context).pop();
    final current = widget.dictation.entry;
    if (current.words != _before.words ||
        current.editText != _before.editText) {
      setState(
        () => _problem = desktop.t(
          'This dictation has changed in the meantime. Copy your text before '
              'you close this.',
          '这条记录已发生变化。关闭前请先复制你修改的内容。',
        ),
      );
      return;
    }
    setState(() {
      _saving = true;
      _problem = '';
    });
    try {
      await desktop.core.call('edit_record', {
        'id': widget.dictation.entry.id,
        'patch': {'llmText': _text.text},
      });
      if (mounted) Navigator.of(context).pop();
    } catch (failure) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _problem = '$failure';
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _text,
    builder: (context, _) {
      final desktop = Desktop.of(context);
      return EditorPanel(
        title: desktop.l('record.editText'),
        dirty: _text.text != _before.editText,
        busy: _saving,
        status: _problem,
        failed: true,
        save: desktop.l('common.save'),
        onSave: () => _save(desktop),
        children: [NamedField(text: _text, autofocus: true, lines: 8)],
      );
    },
  );
}
