import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';

/// A form in a card over the window. A click beside it does nothing, so that
/// no typed text is lost to one.
class FormFrame extends StatefulWidget {
  const FormFrame({
    super.key,
    required this.title,
    this.busy = false,
    this.error = '',
    this.actions = const [],
    required this.children,
  });

  final String title;

  /// Nothing can be changed or closed for now.
  final bool busy;

  /// What is wrong, above the buttons.
  final String error;

  /// The buttons below the form.
  final List<Widget> actions;
  final List<Widget> children;

  @override
  State<FormFrame> createState() => _FormFrameState();
}

class _FormFrameState extends State<FormFrame> {
  static final _idle = ValueNotifier(false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    SheetDismissScope.of(context)?.value = () => SynchronousFuture(null);
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    return PopGuard(
      onPop: widget.busy ? (_) => false : null,
      child: PrismScaffold(
        bar: ScaffoldBar(
          isCompact: true,
          listenable: _idle,
          loading: _idle,
          builder: (context) => AppBar(
            title: Text(widget.title),
            actions: [
              IconButton(
                tooltip: desktop.l('common.close'),
                onPressed: widget.busy ? null : Navigator.of(context).pop,
                icon: const GlyphIcon(Glyphs.close),
              ),
            ],
          ),
        ),
        footActions: widget.actions.isEmpty
            ? null
            : Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: context.listInsets.margin,
                  vertical: 12,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    if (widget.error.isNotEmpty)
                      Text(
                        widget.error,
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(color: context.colorScheme.error),
                      ),
                    Row(
                      // prism_ui 0.2.0 fails an assertion when a click turns
                      // off the button that took it, so make new ones.
                      key: ValueKey(widget.busy),
                      mainAxisAlignment: MainAxisAlignment.end,
                      spacing: 8,
                      children: widget.actions,
                    ),
                  ],
                ),
              ),
        body: ExcludeFocus(
          excluding: widget.busy,
          child: AbsorbPointer(
            absorbing: widget.busy,
            child: SectionsView(
              shrinkWrap: true,
              children: [SectionColumn(children: widget.children)],
            ),
          ),
        ),
      ),
    );
  }
}

/// A row that is all one field, with its name above it and notes below.
class FieldRow extends StatelessWidget {
  const FieldRow({
    super.key,
    required this.label,
    required this.field,
    this.hint = '',
    this.warnings = const [],
    this.links = const [],
    this.onTap,
  });

  final String label;
  final Widget field;
  final String hint;

  /// Each may be empty.
  final List<String> warnings;
  final List<Widget> links;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final small = AppTextStyle.footnote.of(context);
    return DecorationListItem(
      onPressed: onTap,
      title: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            Text(label, style: small),
            field,
            for (final warning in warnings)
              if (warning.isNotEmpty)
                Text(
                  warning,
                  style: small.copyWith(color: colors.onWarningContainer),
                ),
            if (hint.isNotEmpty)
              Text(hint, style: small.copyWith(color: colors.onSurfaceVariant)),
            if (links.isNotEmpty) Wrap(spacing: 4, children: links),
          ],
        ),
      ),
    );
  }
}

/// A choice from a menu, laid out like [FieldRow] because names of models are
/// long and a form is narrow.
class ChoiceRow<T> extends StatelessWidget {
  const ChoiceRow({
    super.key,
    required this.label,
    this.hint = '',
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String hint;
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
      onTap: () => openMenu?.call(),
      field: Row(
        spacing: 8,
        children: [
          Expanded(child: Text(chosen?.$2 ?? '')),
          PopupAnchor(
            targetBuilder: (open) {
              openMenu = open;
              return GlyphIcon(
                Glyphs.picker,
                size: 20,
                color: context.colorScheme.onSurfaceVariant,
              );
            },
            popupBuilder: (_) => PopupMenu(
              items: [
                for (final (option, label) in options)
                  PopupMenuItem(
                    label: label,
                    checked: option == value,
                    // A click on the ticked one only closes the menu. Taken
                    // as a change, it could reset the form around it.
                    onPressed: () {
                      if (option != value) onChanged(option);
                    },
                  ),
              ],
            ),
          ),
        ],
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
  });

  final TextEditingController controller;
  final FocusNode? focusNode;

  /// Shown when no key is saved.
  final String? hint;

  /// Clears the saved key. Null when there is none.
  final VoidCallback? onClear;
  final ValueChanged<String>? onChanged;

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
          decoration: InputDecoration(
            hintText: widget.onClear == null
                ? widget.hint
                : desktop.t('Key saved. Type to replace', '密钥已保存，输入新密钥即可替换'),
            suffixIcon: empty && widget.onClear != null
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
