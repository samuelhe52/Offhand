import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../fields.dart';

/// Opens an [EditorCard] over the window.
Future<void> showEditor(BuildContext context, Widget editor) =>
    showFloatingDialog<void>(context: context, child: editor);

/// A card for editing one thing, with [children] that scroll. While it is
/// [dirty], closing it asks first, so that a long text is not lost.
class EditorCard extends StatelessWidget {
  const EditorCard({
    super.key,
    required this.title,
    this.width = 640,
    this.dirty = false,
    this.busy = false,
    required this.children,
    this.side,
    this.note = '',
    this.save,
    this.onSave,
  });

  final String title;
  final double width;
  final bool dirty;

  /// While it saves, it stays open.
  final bool busy;
  final List<Widget> children;

  /// A button apart from the others, such as Delete.
  final Widget? side;

  /// Why it cannot be saved yet.
  final String note;

  /// The label of the save button. A card without one is only for reading, or
  /// saves as it goes.
  final String? save;
  final VoidCallback? onSave;

  Future<void> _ask(BuildContext context) async {
    final t = Desktop.of(context).t;
    final close = await confirm(
      context,
      title: t('Discard your changes?', '放弃更改？'),
      message: t('What you wrote here is not saved yet.', '你在这里写的内容还没有保存。'),
      action: t('Discard', '放弃'),
    );
    if (close && context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l = Desktop.of(context).l;
    void close() => Navigator.of(context).maybePop();
    return PopScope(
      canPop: !dirty && !busy,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !busy) _ask(context);
      },
      child: ElevatedSurfaceTheme(
        child: SurfaceScope(
          level: SurfaceLevel.page,
          child: Builder(
            builder: (context) => Padding(
              padding: const EdgeInsets.all(32),
              child: Align(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: width),
                  child: Surface(
                    color: SurfaceLevel.page.colorOf(context.colorScheme),
                    shape: AppShape.all(AppCorner.alert),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsetsDirectional.fromSTEB(
                            40,
                            18,
                            14,
                            10,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyle.headline.of(context),
                                ),
                              ),
                              IconButton(
                                tooltip: l('common.close'),
                                onPressed: close,
                                icon: const GlyphIcon(Glyphs.close),
                              ),
                            ],
                          ),
                        ),
                        Flexible(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                            child: FilledInputTheme(
                              borderRadius: AppRadius.all(AppCorner.listGroup),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 14,
                              ),
                              child: SectionColumn(children: children),
                            ),
                          ),
                        ),
                        if (save != null || side != null)
                          _buttons(context, l('common.cancel'), close),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buttons(BuildContext context, String cancel, VoidCallback close) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
        child: Row(
          spacing: 8,
          children: [
            ?side,
            Expanded(
              child: Text(
                note,
                textAlign: TextAlign.end,
                style: context.listCaptionStyle,
              ),
            ),
            if (save case final save?) ...[
              TextButton(onPressed: close, child: Text(cancel)),
              FilledButton(onPressed: onSave, child: Text(save)),
            ],
          ],
        ),
      );
}

/// For an editor that is saved as a whole.
mixin SavesAndCloses<T extends StatefulWidget> on State<T> {
  bool busy = false;

  /// Closes the editor when it was saved. Otherwise the text stays. The
  /// buttons look the same meanwhile, because prism_ui 0.2.0 fails when a press
  /// disables its own button.
  Future<void> saveAndClose(Future<bool> Function() save) async {
    if (busy) return;
    setState(() => busy = true);
    final saved = await save();
    if (!mounted) return;
    if (saved) return Navigator.of(context).pop();
    setState(() => busy = false);
  }
}

/// A text field under its name.
class NamedField extends StatelessWidget {
  const NamedField({
    super.key,
    this.name,
    required this.text,
    this.hint,
    this.footer,
    this.error,
    this.enabled = true,
    this.autofocus = false,
    this.lines = 1,
    this.onSubmitted,
  });

  final String? name;
  final TextEditingController text;
  final String? hint;
  final String? footer;
  final String? error;
  final bool enabled;
  final bool autofocus;

  /// More than one makes a box of this height that grows to twice that.
  final int lines;
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (name case final name?)
        ListHeader(title: name)
      else
        const ListSectionGap(),
      Semantics(
        label: name,
        child: TextField(
          controller: text,
          enabled: enabled,
          autofocus: autofocus,
          minLines: lines > 1 ? lines : null,
          maxLines: lines > 1 ? lines * 2 : 1,
          style: lines > 1 ? AppTextStyle.subheadline.of(context) : null,
          onSubmitted: lines > 1 ? null : (_) => onSubmitted?.call(),
          decoration: InputDecoration(
            hintText: hint,
            hintMaxLines: lines > 1 ? lines : 1,
            errorText: error,
            errorMaxLines: 3,
          ),
        ),
      ),
      if (footer case final footer?) ListFooter(text: footer),
    ],
  );
}

/// Deletes the thing an editor shows.
class DeleteButton extends StatelessWidget {
  const DeleteButton({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: ButtonStyle.from(foregroundColor: context.colorScheme.destructive),
    child: Text(label),
  );
}
