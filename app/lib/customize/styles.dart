import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../fields.dart';
import '../glyphs.dart';
import '../rows.dart';
import '../shortcut_row.dart';
import '../shortcuts.dart';
import '../editor.dart';
import 'lists.dart';
import 'prompts.dart';
import 'sortable.dart';
import '../shell/panel.dart';

/// The cleanup styles, with the one in use marked.
SortableSection stylesSection(BuildContext context) {
  final desktop = Desktop.of(context);
  final Desktop(:prefs, :l, :styles) = desktop;
  final shortcuts = styleShortcuts(prefs);
  final active = styles
      .firstWhere(
        (style) => style.id == prefs.text('activePresetId'),
        orElse: () => styles.firstWhere((style) => style.id == defaultStyle),
      )
      .id;
  final own = {
    for (final style in styles)
      if (!style.builtIn) style.id: style,
  };
  Widget row(Style style) => SettingRow(
    title: style.name,
    leading: RowCheck(shown: style.id == active),
    subtitle: [
      if (style.builtIn) l('promptPreset.builtinDesc.${style.id}'),
      if (shortcuts[style.id] case final shortcut?)
        shortcutName(desktop, shortcut),
    ].join(' · '),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        if (style.modified)
          Flexible(
            child: TonalChip(
              label: l(
                'promptPreset.${style.outdated ? 'updateAvailable' : 'modified'}',
              ),
              color: context.colorScheme.warningContainer,
              foregroundColor: context.colorScheme.onWarningContainer,
            ),
          ),
        IconButton(
          tooltip: '${l('common.edit')} ${style.name}',
          onPressed: () => showPanel<void>(context, StyleEditor(style: style)),
          icon: const GlyphIcon(AppGlyphs.edit),
        ),
      ],
    ),
    trailingInset: blankAfterButton(context, AppGlyphs.edit),
    onTap: style.id == active
        ? null
        : () => desktop.save({'activePresetId': style.id}),
  );
  return SortableSection(
    title: l('promptPreset.title'),
    actions: [
      IconButtonData(
        glyph: AppGlyphs.add,
        tooltip: l('promptPreset.createTitle'),
        onPressed: () => showPanel<void>(context, const StyleEditor()),
      ),
    ],
    before: [
      for (final style in styles)
        if (style.builtIn) row(style),
    ],
    ids: own.keys.toList(),
    row: (id) => row(own[id]!),
    onSort: desktop.sortStyles,
  );
}

/// What the person wants from AI in every style.
class EveryStyleRow extends StatelessWidget {
  const EveryStyleRow({super.key});

  @override
  Widget build(BuildContext context) {
    final Desktop(:prefs, :l) = Desktop.of(context);
    return SettingRow(
      title: l('promptPreset.always'),
      subtitle: prefs
          .text('aiPromptAppend')
          .trim()
          .replaceAll(RegExp(r'\s+'), ' '),
      subtitleLines: 1,
      trailing: IconButton(
        tooltip: '${l('common.edit')} ${l('promptPreset.always')}',
        onPressed: () => _open(context),
        icon: const GlyphIcon(AppGlyphs.edit),
      ),
      trailingInset: blankAfterButton(context, AppGlyphs.edit),
      onTap: () => _open(context),
    );
  }

  void _open(BuildContext context) =>
      showPanel<void>(context, const EveryStyleEditor());
}

class EveryStyleEditor extends StatefulWidget {
  const EveryStyleEditor({super.key});

  @override
  State<EveryStyleEditor> createState() => _EveryStyleEditorState();
}

class _EveryStyleEditorState extends State<EveryStyleEditor>
    with SavesAndCloses {
  late final Desktop _desktop;
  late final String _start;
  late final TextEditingController _text;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _desktop = Desktop.of(context);
    _start = _desktop.prefs.text('aiPromptAppend');
    _text = TextEditingController(text: _start);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _text,
    builder: (context, _) {
      final l = Desktop.of(context).l;
      return EditorPanel(
        title: l('promptPreset.always'),
        busy: busy,
        dirty: _text.text != _start,
        save: l('common.save'),
        onSave: () => saveAndClose(
          () => _desktop.save({'aiPromptAppend': _text.text.trim()}),
        ),
        children: [
          NamedField(
            name: l('promptPreset.alwaysField'),
            text: _text,
            hint: l('promptPreset.alwaysPlaceholder'),
            autofocus: true,
            lines: 8,
          ),
        ],
      );
    },
  );
}

/// Writes a new style, or changes [style].
class StyleEditor extends StatefulWidget {
  const StyleEditor({super.key, this.style});

  final Style? style;

  @override
  State<StyleEditor> createState() => _StyleEditorState();
}

class _StyleEditorState extends State<StyleEditor> with SavesAndCloses {
  late final _name = TextEditingController(text: widget.style?.name);
  late final _prompt = TextEditingController(text: widget.style?.prompt);
  late final Desktop _desktop;

  /// The language this prompt is in, whatever is chosen later.
  late final String _language;
  late final String _savedShortcut;
  late String _shortcut;
  String _template = '';

  /// The prompt before the person changed it.
  late String _start = widget.style?.prompt ?? '';
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _desktop = Desktop.of(context);
    _language = promptLanguage(_desktop.prefs);
    _shortcut = _savedShortcut =
        styleShortcuts(_desktop.prefs)[widget.style?.id] ?? '';
  }

  @override
  void dispose() {
    _name.dispose();
    _prompt.dispose();
    super.dispose();
  }

  Future<void> _useTemplate(String id) async {
    final source = _desktop.styles.where((style) => style.id == id).firstOrNull;
    if (source != null && _prompt.text != _start) {
      final Desktop(:t) = _desktop;
      final replace = await confirm(
        context,
        title: t('Replace what you wrote?', '替换你写的内容？'),
        message: _desktop.l('promptPreset.templateHint'),
        action: t('Replace', '替换'),
      );
      if (!replace || !mounted) return;
    }
    setState(() => _template = id);
    if (source != null) _prompt.text = _start = source.prompt;
  }

  Future<void> _delete(Style style) async {
    final l = _desktop.l;
    if (await confirm(
          context,
          title: _desktop.t('Delete “${style.name}”?', '删除「${style.name}」？'),
          action: l('common.delete'),
        ) &&
        mounted) {
      await saveAndClose(() => _desktop.deleteStyle(style.id));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_name, _prompt]),
    builder: (context, _) {
      final Desktop(:l, :styles) = Desktop.of(context);
      final style = widget.style;
      final named = _name.text.trim().isNotEmpty;
      final written = _prompt.text.trim().isNotEmpty;
      return EditorPanel(
        title: style == null
            ? l('promptPreset.createTitle')
            : l('promptPreset.editTitle', {'name': style.name}),
        busy: busy,
        dirty:
            _prompt.text != _start ||
            _name.text != (style?.name ?? '') ||
            _shortcut != _savedShortcut,
        side: style == null
            ? null
            : style.original == null
            ? DeleteButton(
                label: l('common.delete'),
                onPressed: () => _delete(style),
              )
            : RestoreButton(
                onPressed: _prompt.text == style.original
                    ? null
                    : () => _prompt.text = style.original!,
              ),
        save: l('common.save'),
        onSave: !named || !written
            ? null
            : () => saveAndClose(
                () => _desktop.saveStyle(
                  Style(
                    id: style?.id ?? newId(),
                    name: _name.text.trim(),
                    prompt: _prompt.text,
                    original: style?.original,
                  ),
                  language: _language,
                  shortcut: _shortcut,
                ),
              ),
        children: [
          if (style == null || !style.builtIn)
            NamedField(
              name: l('promptPreset.name'),
              text: _name,
              hint: l('promptPreset.namePlaceholder'),
              autofocus: style == null,
            ),
          if (style == null)
            SettingSection(
              rows: [
                OptionsRow(
                  title: l('promptPreset.template'),
                  options: [
                    ('', l('promptPreset.noTemplate')),
                    for (final style in styles)
                      (
                        style.id,
                        style.builtIn
                            ? l('promptPreset.builtinSuffix', {
                                'name': style.name,
                              })
                            : style.name,
                      ),
                  ],
                  value: _template,
                  onChanged: _useTemplate,
                ),
              ],
            ),
          NamedField(
            name: l('promptPreset.systemPrompt'),
            text: _prompt,
            hint: l('promptPreset.systemPromptPlaceholder'),
            autofocus: style != null,
            lines: 8,
          ),
          SettingSection(
            rows: [
              ShortcutRow(
                name: 'presetShortcuts.${style?.id}',
                title: l('promptPreset.shortcut'),
                value: _shortcut,
                onChanged: (shortcut) => setState(() => _shortcut = shortcut),
              ),
            ],
          ),
        ],
      );
    },
  );
}
