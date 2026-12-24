import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';

import '../desktop.dart';
import '../editor.dart';
import '../fields.dart';
import '../rows.dart';

/// Opens one of our prompts, which the person can change. Ours is saved as
/// nothing, so that it follows our updates.
class PromptRow extends StatelessWidget {
  const PromptRow({
    super.key,
    required this.name,
    required this.title,
    required this.ours,
    this.note,
  });

  /// The setting that holds the person's own version.
  final String name;
  final String title;
  final String ours;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final own = desktop.prefs.text(name).trim();
    return SettingRow(
      title: title,
      end: Glyphs.chevronForward,
      subtitle: own.isEmpty ? null : desktop.l('promptPreset.modified'),
      onTap: () => showCard<void>(
        context,
        _PromptCard(
          name: name,
          title: title,
          ours: ours,
          note: note,
          saved: own.isEmpty ? ours : own,
        ),
      ),
    );
  }
}

class _PromptCard extends StatefulWidget {
  const _PromptCard({
    required this.name,
    required this.title,
    required this.ours,
    required this.note,
    required this.saved,
  });

  final String name;
  final String title;
  final String ours;
  final String? note;
  final String saved;

  @override
  State<_PromptCard> createState() => _PromptCardState();
}

class _PromptCardState extends State<_PromptCard> with SavesAndCloses {
  late final _text = TextEditingController(text: widget.saved);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _text,
    builder: (context, _) {
      final desktop = Desktop.of(context);
      final text = _text.text.trim();
      final ours = widget.ours.trim();
      return EditorCard(
        title: widget.title,
        busy: busy,
        dirty: _text.text != widget.saved,
        side: RestoreButton(
          onPressed: text == ours ? null : () => _text.text = widget.ours,
        ),
        save: desktop.l('common.save'),
        onSave: text.isEmpty
            ? null
            : () => saveAndClose(
                () => desktop.save({widget.name: text == ours ? '' : text}),
              ),
        children: [
          NamedField(
            text: _text,
            footer: widget.note,
            autofocus: true,
            lines: 12,
          ),
        ],
      );
    },
  );
}
