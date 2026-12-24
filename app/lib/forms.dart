import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'desktop.dart';
import 'rows.dart';

/// One field of a form: its name in front, and what to know about it below.
/// The names are equally wide, so that all fields start on one line.
class FieldRow extends StatelessWidget {
  const FieldRow({
    super.key,
    required this.label,
    required this.field,
    this.hint = '',
    this.note = '',
    this.warnings = const [],
    this.links = const [],
    this.onTap,
  });

  final String label;
  final Widget field;

  /// What the name cannot say by itself, shown when the pointer rests on it.
  final String hint;

  /// What everyone who fills this in has to know.
  final String note;

  /// Each may be empty.
  final List<String> warnings;
  final List<Widget> links;
  final VoidCallback? onTap;

  static const _names = 150.0;

  /// The height of a line of the form, and the space before what a field says.
  static const _line = 38.0;
  static const _inset = 12.0;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final small = AppTextStyle.footnote.of(context);
    Widget below(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: _inset),
      child: child,
    );
    return DecorationListItem(
      onPressed: onTap,
      minVerticalPadding: 6,
      title: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: _names,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: _line),
              child: Row(
                spacing: 6,
                children: [
                  Flexible(child: Text(label)),
                  if (hint.isNotEmpty) Hint(hint),
                ],
              ),
            ),
          ),
          Expanded(
            child: AnimatedSize(
              duration: context.motionDuration(
                const Duration(milliseconds: 180),
              ),
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 6,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: _line),
                    child: _InsetFields(child: field),
                  ),
                  for (final warning in warnings)
                    if (warning.isNotEmpty)
                      below(
                        Text(
                          warning,
                          style: small.copyWith(
                            color: colors.onWarningContainer,
                          ),
                        ),
                      ),
                  if (note.isNotEmpty)
                    below(
                      Text(
                        note,
                        style: small.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ),
                  if (links.isNotEmpty)
                    below(Wrap(spacing: 12, children: links)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// How a field in a [FieldRow] is drawn: as high as the shortcut in one.
InputDecoration inRow({String? hint, Widget? suffix}) => InputDecoration(
  isCollapsed: true,
  hintText: hint,
  suffixIcon: suffix,
  suffixIconConstraints: const BoxConstraints.tightFor(
    width: FieldRow._line,
    height: FieldRow._line,
  ),
);

/// Fields that stand in a row look like the shortcut in one: a quiet box.
class _InsetFields extends StatelessWidget {
  const _InsetFields({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => FilledInputTheme(
    borderRadius: BorderRadius.circular(10),
    fillColor: insetColor(context),
    contentPadding: const EdgeInsets.symmetric(
      horizontal: FieldRow._inset,
      vertical: 8,
    ),
    child: child,
  );
}

/// A choice from a menu among the fields of a form.
class ChoiceRow<T> extends StatelessWidget {
  const ChoiceRow({
    super.key,
    required this.label,
    this.hint = '',
    this.note = '',
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String hint;
  final String note;
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    PopupOpen? openMenu;
    final chosen = options.where((option) => option.$1 == value).firstOrNull;
    return FieldRow(
      label: label,
      hint: hint,
      note: note,
      onTap: () => openMenu?.call(),
      field: Padding(
        padding: const EdgeInsetsDirectional.only(start: FieldRow._inset),
        child: Row(
          spacing: 8,
          children: [
            Expanded(child: SwapText(chosen?.$2 ?? '')),
            PopupAnchor(
              targetBuilder: (open) {
                openMenu = open;
                return GlyphIcon(
                  Glyphs.picker,
                  size: 20,
                  color: context.colorScheme.onSurfaceVariant,
                );
              },
              popupBuilder: (_) => optionsMenu(options, value, onChanged),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens a web page.
class LinkButton extends StatelessWidget {
  const LinkButton(this.label, this.url, {super.key});

  final String label;
  final String url;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => Desktop.of(context).openLink(url),
    style: ButtonStyle.from(
      padding: EdgeInsets.zero,
      textStyle: AppTextStyle.footnote.of(context),
    ),
    child: Text(label),
  );
}

/// A field for a password or key. The app never gets to see a saved one, so
/// the field stays empty for it and offers to clear it.
class SecretField extends StatefulWidget {
  const SecretField({
    super.key,
    required this.controller,
    this.focusNode,
    this.hint,
    this.onClear,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;

  /// Shown when no key is saved.
  final String? hint;

  /// Clears the saved key. Null when there is none.
  final VoidCallback? onClear;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSubmitted;

  @override
  State<SecretField> createState() => _SecretFieldState();
}

class _SecretFieldState extends State<SecretField> {
  bool _shown = false;
  bool _wasEmpty = true;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final empty = widget.controller.text.isEmpty;
        // The next key starts hidden.
        if (empty && !_wasEmpty) _shown = false;
        _wasEmpty = empty;
        return TextField(
          controller: widget.controller,
          focusNode: widget.focusNode,
          obscureText: !_shown,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: widget.onChanged,
          onSubmitted: (_) => widget.onSubmitted?.call(),
          decoration: inRow(
            hint: widget.onClear == null
                ? widget.hint
                : desktop.t('Key saved. Type to replace', '密钥已保存，输入新密钥即可替换'),
            suffix: empty && widget.onClear == null
                ? null
                : empty
                ? IconButton(
                    tooltip: desktop.t('Clear saved key', '清除已保存的密钥'),
                    onPressed: widget.onClear,
                    icon: const GlyphIcon(Glyphs.close),
                  )
                : IconButton(
                    tooltip: _shown
                        ? desktop.t('Hide', '隐藏')
                        : desktop.t('Show', '显示'),
                    isSelected: _shown,
                    onPressed: () => setState(() => _shown = !_shown),
                    icon: const GlyphIcon(Glyphs.eye),
                  ),
          ),
        );
      },
    );
  }
}
