import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../fields.dart';
import 'dictation.dart';

Future<void> editDictation(BuildContext context, Dictation dictation) =>
    showFormSheet<void>(
      context: context,
      builder: (_) => _EditSheet(dictation: dictation),
    );

/// The text of one dictation. It stays open when saving fails, so that nothing
/// typed is lost.
class _EditSheet extends StatefulWidget {
  const _EditSheet({required this.dictation});

  final Dictation dictation;

  @override
  State<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends State<_EditSheet> {
  late final _before = widget.dictation.entry.words;
  late final _text = TextEditingController(text: _before);
  bool _saving = false;
  String _problem = '';

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _close() => Navigator.of(context).pop();

  Future<void> _cancel() async {
    if (_saving) return;
    if (_text.text != _before && !await confirmDiscard(context)) return;
    if (mounted) _close();
  }

  Future<void> _save(Desktop desktop) async {
    if (_saving) return;
    if (_text.text == _before) return _close();
    if (widget.dictation.entry.words != _before) {
      setState(
        () => _problem = desktop.t(
          'This record changed. Copy your edits before canceling.',
          '这条记录已发生变化。取消前请先复制修改的内容。',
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
      if (mounted) _close();
    } catch (failure) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _problem = '$failure';
      });
    }
  }

  /// Keys that belong to an input method while it is composing.
  VoidCallback _typed(VoidCallback action) => () {
    if (_text.value.composing.isCollapsed) action();
  };

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final l = desktop.l;
    return PopScope(
      // Only the buttons close it, not a click beside it.
      canPop: false,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _typed(_cancel),
          for (final meta in [true, false])
            SingleActivator(
              LogicalKeyboardKey.enter,
              meta: meta,
              control: !meta,
            ): _typed(
              () => _save(desktop),
            ),
        },
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16,
            children: [
              Text(
                l('record.editText'),
                style: AppTextStyle.headline.of(context),
              ),
              Flexible(
                child: TextField(
                  controller: _text,
                  autofocus: true,
                  readOnly: _saving,
                  minLines: 4,
                  maxLines: 16,
                ),
              ),
              if (_problem.isNotEmpty)
                SelectableText(
                  _problem,
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: context.colorScheme.error),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: _cancel,
                    child: Text(l('common.cancel')),
                  ),
                  FilledButton(
                    onPressed: () => _save(desktop),
                    child: Text(l(_saving ? 'common.saving' : 'common.save')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
