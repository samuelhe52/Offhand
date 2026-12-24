import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'desktop.dart';
import 'fields.dart';

/// A card over the window for changing or reading one thing. [children]
/// scroll between its title and its buttons. While it is [dirty], closing it
/// asks first, so that a long text is not lost.
class EditorCard extends StatelessWidget {
  const EditorCard({
    super.key,
    required this.title,
    this.description = '',
    this.width = 600,
    this.dirty = false,
    this.busy = false,
    required this.children,
    this.side,
    this.status = '',
    this.failed = false,
    this.actions = const [],
    this.phase,
    this.save,
    this.onSave,
  });

  final String title;

  /// One sentence about the whole card.
  final String description;
  final double width;
  final bool dirty;

  /// While it works, it stays open and as it is.
  final bool busy;
  final List<Widget> children;

  /// A button apart from the others, such as Delete.
  final Widget? side;

  /// Why it cannot be saved yet, or how it went.
  final String status;

  /// [status] says what went wrong.
  final bool failed;

  /// The buttons, unless [save] is the only one.
  final List<Widget> actions;

  /// Changes when a button starts something. The buttons are then new ones,
  /// because prism_ui 0.2.0 fails when a press disables its own button.
  final Object? phase;

  /// The label of the button that saves the card.
  final String? save;
  final VoidCallback? onSave;

  Future<void> _ask(BuildContext context) async {
    if (await confirmDiscard(context) && context.mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final buttons = [
      ...actions,
      if (save case final save?)
        FilledButton(onPressed: onSave, child: Text(save)),
    ];
    return PopScope(
      canPop: !dirty && !busy,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !busy) _ask(context);
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _typed(
            () => Navigator.of(context).maybePop(),
          ),
          if (onSave case final onSave?)
            for (final meta in const [true, false])
              SingleActivator(
                LogicalKeyboardKey.enter,
                meta: meta,
                control: !meta,
              ): _typed(
                onSave,
              ),
        },
        // Keeps the keys in the card, also when it has no field or none in use.
        child: FocusScope(
          autofocus: true,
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
                            _head(context),
                            Flexible(
                              child: ExcludeFocus(
                                excluding: busy,
                                child: AbsorbPointer(
                                  absorbing: busy,
                                  child: _content(context),
                                ),
                              ),
                            ),
                            if (buttons.isNotEmpty ||
                                side != null ||
                                status.isNotEmpty)
                              _foot(context, buttons),
                          ],
                        ),
                      ),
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

  /// Leaves the keys to an input method while it is composing.
  static VoidCallback _typed(VoidCallback action) => () {
    final field = FocusManager.instance.primaryFocus?.context
        ?.findAncestorStateOfType<EditableTextState>();
    final composing = field?.textEditingValue.composing;
    if (composing == null || composing.isCollapsed) action();
  };

  Widget _head(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(40, 18, 14, 10),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.headline.of(context),
              ),
              if (description.isNotEmpty)
                Text(description, style: context.listCaptionStyle),
            ],
          ),
        ),
        IconButton(
          tooltip: Desktop.of(context).l('common.close'),
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const GlyphIcon(Glyphs.close),
        ),
      ],
    ),
  );

  Widget _content(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
    child: FilledInputTheme(
      borderRadius: AppRadius.all(AppCorner.listGroup),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: SectionColumn(children: children),
    ),
  );

  Widget _foot(BuildContext context, List<Widget> buttons) => Padding(
    // The words of a button apart start where those of the rows do.
    padding: EdgeInsetsDirectional.fromSTEB(side == null ? 20 : 28, 12, 20, 18),
    child: Row(
      key: ValueKey(phase),
      spacing: 8,
      children: [
        ?side,
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Padding(
              padding: EdgeInsetsDirectional.only(start: side == null ? 20 : 0),
              child: AnimatedSize(
                duration: context.motionDuration(
                  const Duration(milliseconds: 180),
                ),
                alignment: AlignmentDirectional.centerStart,
                child: SelectableText(
                  status,
                  textAlign: side == null ? TextAlign.start : TextAlign.end,
                  style: context.listCaptionStyle.copyWith(
                    color: failed
                        ? context.colorScheme.onWarningContainer
                        : null,
                  ),
                ),
              ),
            ),
          ),
        ),
        ...buttons,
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
    this.maxLength,
    this.onChanged,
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
  final int? maxLength;
  final VoidCallback? onChanged;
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
          maxLength: maxLength,
          buildCounter: (
            _, {
            required currentLength,
            required maxLength,
            required isFocused,
          }) => null,
          onChanged: (_) => onChanged?.call(),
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

/// Puts back what an editor held before the person changed it.
class RestoreButton extends StatelessWidget {
  const RestoreButton({super.key, required this.onPressed});

  /// Null while there is nothing to put back.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    // A new button when it turns off, because a press may not turn off its own.
    key: ValueKey(onPressed == null),
    onPressed: onPressed,
    child: Text(Desktop.of(context).l('promptPreset.restoreDefault')),
  );
}
