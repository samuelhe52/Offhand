import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'desktop.dart';

/// Text that saves when the person leaves the field or presses Return. When it
/// is refused, the saved text comes back.
class SavedField extends StatefulWidget {
  const SavedField({
    super.key,
    required this.value,
    required this.onSave,
    this.hint,
    this.secret = false,
    this.enabled = true,
    this.lines = 1,
    this.dense = false,
  });

  final String value;

  /// Answers false to refuse the text.
  final Future<bool> Function(String text) onSave;
  final String? hint;

  /// Hides the text, with a button that shows it.
  final bool secret;
  final bool enabled;

  /// More than one makes a box that grows to this many lines. Return then
  /// starts a new line.
  final int lines;

  /// For a field at the end of a settings row.
  final bool dense;

  @override
  State<SavedField> createState() => _SavedFieldState();
}

class _SavedFieldState extends State<SavedField> {
  late final _text = TextEditingController(text: widget.value);
  final _focus = FocusNode();
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _save();
    });
  }

  @override
  void didUpdateWidget(SavedField old) {
    super.didUpdateWidget(old);
    // Something else changed the setting. Text being typed is not lost to it.
    if (old.value != widget.value &&
        (!_focus.hasFocus || _text.text == old.value)) {
      _text.text = widget.value;
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final text = _text.text;
    if (text == widget.value) return;
    final saved = await widget.onSave(text);
    // A long text is too much to lose to a refusal. Anything else goes back to
    // what is saved, which can also be a shorter form of what was typed. A value
    // that did change arrives with the next build.
    if (!saved && widget.lines > 1) return;
    if (mounted && !_focus.hasFocus) _text.text = widget.value;
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    return TextField(
      controller: _text,
      focusNode: _focus,
      enabled: widget.enabled,
      obscureText: widget.secret && !_shown,
      autocorrect: false,
      enableSuggestions: !widget.secret,
      minLines: widget.lines > 1 ? 3 : null,
      maxLines: widget.lines,
      onSubmitted: widget.lines > 1 ? null : (_) => _focus.unfocus(),
      decoration: InputDecoration(
        hintText: widget.hint,
        contentPadding: widget.dense
            ? const EdgeInsets.symmetric(horizontal: 12, vertical: 6)
            : null,
        suffixIcon: widget.secret
            ? IconButton(
                tooltip: _shown
                    ? desktop.t('Hide', '隐藏')
                    : desktop.t('Show', '显示'),
                isSelected: _shown,
                onPressed: () => setState(() => _shown = !_shown),
                icon: const GlyphIcon(Glyphs.eye),
              )
            : null,
      ),
    );
  }
}

/// Asks before something that cannot be undone. True when the person agrees.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  String? message,
  required String action,
  bool destructive = true,
}) async {
  final cancel = Desktop.of(context).l('common.cancel');
  final agreed = await showFloatingDialog<bool>(
    context: context,
    child: Builder(
      builder: (context) => AlertDialog(
        title: title,
        destructive: destructive,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(action),
          ),
        ],
        child: message == null ? null : Text(message),
      ),
    ),
  );
  return agreed ?? false;
}
