import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../editor.dart';

/// One of our prompts, which the person can change in place. It saves by
/// itself. Ours is saved as nothing, so that it follows our updates.
class PromptField extends StatefulWidget {
  const PromptField({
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
  State<PromptField> createState() => _PromptFieldState();
}

class _PromptFieldState extends State<PromptField> {
  late Desktop _desktop;
  final _focus = FocusNode();
  TextEditingController? _text;
  Timer? _typing;

  /// The prompt in use when this last looked. Another text in the field was
  /// typed.
  late String _known;

  /// The prompt in use.
  String get _saved {
    final own = _desktop.prefs.text(widget.name).trim();
    return own.isEmpty ? widget.ours.trim() : own;
  }

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (_focus.hasFocus) return;
      unawaited(_save());
      // Without any text, ours is in use again.
      if (_text!.text.trim().isEmpty) _text!.text = widget.ours.trim();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _desktop = Desktop.of(context);
    if (_text != null) return _follow();
    _text = TextEditingController(text: _known = _saved);
  }

  /// An import or another language can change the prompt in use while this is
  /// open. What the person typed stays.
  void _follow() {
    final typing = _typing?.isActive ?? false;
    final untouched = !typing && _text!.text.trim() == _known;
    _known = _saved;
    if (untouched && _text!.text.trim() != _known) _text!.text = _known;
  }

  @override
  void didUpdateWidget(PromptField old) {
    super.didUpdateWidget(old);
    _follow();
  }

  @override
  void dispose() {
    unawaited(_save());
    _focus.dispose();
    _text!.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    _typing?.cancel();
    final text = _text!.text.trim();
    if (text == _saved || text.isEmpty && _saved == widget.ours.trim()) return;
    await _desktop.save({widget.name: text == widget.ours.trim() ? '' : text});
  }

  void _typed() {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 600), _save);
  }

  void _restore() {
    _text!.text = widget.ours.trim();
    unawaited(_save());
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ListenableBuilder(
        listenable: _text!,
        builder: (context, _) => Stack(
          alignment: AlignmentDirectional.bottomEnd,
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: ListHeader(title: widget.title),
            ),
            AnimatedOpacity(
              duration: context.motionDuration(
                const Duration(milliseconds: 180),
              ),
              opacity: _text!.text.trim() == widget.ours.trim() ? 0 : 1,
              child: RestoreButton(
                onPressed: _text!.text.trim() == widget.ours.trim()
                    ? null
                    : _restore,
              ),
            ),
          ],
        ),
      ),
      CardFields(
        child: Semantics(
          label: widget.title,
          child: TextField(
            controller: _text,
            focusNode: _focus,
            minLines: 6,
            maxLines: 18,
            style: AppTextStyle.subheadline.of(context),
            onChanged: (_) => _typed(),
          ),
        ),
      ),
      if (widget.note case final note?) ListFooter(text: note),
    ],
  );
}
