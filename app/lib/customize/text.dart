import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../glyphs.dart';
import '../rows.dart';
import 'editor.dart';
import 'lists.dart';
import 'parts.dart';
import 'sortable.dart';

/// Simple rules for the text when AI does not edit it.
class FormattingSection extends StatefulWidget {
  const FormattingSection({super.key});

  @override
  State<FormattingSection> createState() => _FormattingSectionState();
}

class _FormattingSectionState extends State<FormattingSection> {
  static const _defaults = {
    'autoSegment': true,
    'normalizeNumbers': true,
    'stripTrailingPunctuation': false,
    'punctuationToSpace': false,
  };

  String _help = '';

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :l) = desktop;
    final ai = prefs.flag('aiEnabled');
    Json options(Prefs prefs) => {
      ..._defaults,
      ...?prefs.json['textPostProcess'] as Json?,
    };
    return SettingSection(
      title: l('textFormat.title'),
      footer: l('textFormat.desc${ai ? 'AiOn' : ''}'),
      rows: [
        for (final (key, text) in const [
          ('autoSegment', 'autoSegment'),
          ('normalizeNumbers', 'normalizeNumbers'),
          ('stripTrailingPunctuation', 'stripTrailing'),
          ('punctuationToSpace', 'punctuationToSpace'),
        ])
          ...HelpedToggle(
            title: l('textFormat.$text.title'),
            subtitle: l(ai ? 'textFormat.inertByAi' : 'textFormat.$text.hint'),
            help:
                l('textFormat.$text.help') + (ai ? '' : l('textFormat.aiNote')),
            value: options(prefs)[key] == true,
            onChanged: ai
                ? null
                : (on) => desktop.edit(
                    (prefs) => {
                      'textPostProcess': {...options(prefs), key: on},
                    },
                  ),
          ).rows(
            desktop,
            open: _help == key,
            onHelp: () => setState(() => _help = _help == key ? '' : key),
          ),
      ],
    );
  }
}

List<Json> _replacements(Prefs prefs) =>
    identified(prefs.list('textReplacements'), 'replace');

String _text(Json rule, String key) => '${rule[key] ?? ''}';

bool _on(Json rule) => rule['enabled'] != false;

extension on Desktop {
  Future<bool> _editReplacements(
    Iterable<Json> Function(List<Json> rules) change,
  ) => edit(
    (prefs) => {'textReplacements': change(_replacements(prefs)).toList()},
  );
}

/// Pairs of texts, the first of which becomes the second in every dictation.
SortableSection replacementsSection(BuildContext context) {
  final desktop = Desktop.of(context);
  final Desktop(:prefs, :l) = desktop;
  final list = _replacements(prefs);
  final rules = {for (final rule in list) '${rule['id']}': rule};
  return SortableSection(
    title: l('textReplace.title'),
    // The text was written to follow another one.
    caption: list.isEmpty
        ? null
        : l('textReplace.counts', {
            'total': list.length,
            'enabled': list.where(_on).length,
          }).replaceFirst(RegExp(r'^[\s·]+'), ''),
    footer: '${l('textReplace.desc')}\n${l('textReplace.orderHint')}',
    actions: [
      IconButtonData(
        glyph: AppGlyphs.importFile,
        tooltip: l('textReplace.batch'),
        onPressed: () => showEditor(context, const BulkEditor()),
      ),
      IconButtonData(
        glyph: AppGlyphs.add,
        tooltip: l('textReplace.add'),
        onPressed: () => showEditor(context, const ReplacementEditor()),
      ),
    ],
    before: [
      if (list.isEmpty)
        NoteRow(desktop.t('No rules yet. Add one above.', '还没有规则，在上方添加一条。')),
    ],
    ids: rules.keys.toList(),
    row: (id) {
      final rule = rules[id]!;
      final to = _text(rule, 'to');
      return SettingRow(
        title: _text(rule, 'from'),
        subtitle: '→ ${to.isEmpty ? l('textReplace.deleteMark') : to}',
        trailingInset: Switch.edgeInset,
        trailing: Switch(
          value: _on(rule),
          semanticLabel: _text(rule, 'from'),
          onChanged: (on) => desktop._editReplacements(
            (rules) => [
              for (final rule in rules)
                rule['id'] == id ? {...rule, 'enabled': on} : rule,
            ],
          ),
        ),
        onTap: () => showEditor(context, ReplacementEditor(rule: rule)),
      );
    },
    onSort: (ids) => desktop._editReplacements((rules) => inOrder(rules, ids)),
  );
}

/// Adds a replacement, or changes [rule].
class ReplacementEditor extends StatefulWidget {
  const ReplacementEditor({super.key, this.rule});

  final Json? rule;

  @override
  State<ReplacementEditor> createState() => _ReplacementEditorState();
}

class _ReplacementEditorState extends State<ReplacementEditor>
    with SavesAndCloses {
  late final Json _rule = widget.rule ?? const {};
  late final _from = TextEditingController(text: _text(_rule, 'from'));
  late final _to = TextEditingController(text: _text(_rule, 'to'));

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  Future<void> _save(Desktop desktop) {
    final Json rule = {
      'id': newId(),
      'enabled': true,
      ..._rule,
      'from': _from.text.trim(),
      'to': _to.text.trim(),
    };
    return saveAndClose(
      () => desktop._editReplacements(
        (rules) => [
          for (final old in rules) old['id'] == rule['id'] ? rule : old,
          if (!rules.any((old) => old['id'] == rule['id'])) rule,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_from, _to]),
    builder: (context, _) {
      final desktop = Desktop.of(context);
      final Desktop(:prefs, :l, :t) = desktop;
      final from = _from.text.trim();
      final duplicate =
          !busy &&
          from.isNotEmpty &&
          _replacements(prefs).any(
            (rule) => rule['id'] != _rule['id'] && _text(rule, 'from') == from,
          );
      final save = from.isEmpty || duplicate ? null : () => _save(desktop);
      return EditorCard(
        title: l('textReplace.title'),
        width: 440,
        busy: busy,
        dirty:
            _from.text != _text(_rule, 'from') ||
            _to.text != _text(_rule, 'to'),
        side: widget.rule == null
            ? null
            : DeleteButton(
                label: l('common.delete'),
                onPressed: () => saveAndClose(
                  () => desktop._editReplacements(
                    (rules) => rules.where((rule) => rule['id'] != _rule['id']),
                  ),
                ),
              ),
        save: l(widget.rule == null ? 'textReplace.add' : 'common.save'),
        onSave: save,
        children: [
          NamedField(
            name: l('textReplace.from'),
            text: _from,
            autofocus: true,
            onSubmitted: save,
            error: duplicate
                ? t(
                    'This text already has a replacement. Edit the existing '
                        'rule instead.',
                    '已有相同原文，请编辑已有规则。',
                  )
                : null,
          ),
          NamedField(
            name: l('textReplace.toShort'),
            hint: l('textReplace.to'),
            text: _to,
            onSubmitted: save,
          ),
        ],
      );
    },
  );
}

/// Adds many replacements at once, one on each line.
class BulkEditor extends StatefulWidget {
  const BulkEditor({super.key});

  @override
  State<BulkEditor> createState() => _BulkEditorState();
}

class _BulkEditorState extends State<BulkEditor> with SavesAndCloses {
  static final _separator = RegExp('\t|=>|->|，|,');

  final _lines = TextEditingController();
  String _problem = '';

  @override
  void dispose() {
    _lines.dispose();
    super.dispose();
  }

  Future<void> _import(Desktop desktop) async {
    final changes = <String, String>{};
    for (final line in _lines.text.split('\n')) {
      // Only the first separator counts: the new text may contain commas.
      final split = _separator.firstMatch(line);
      final from = line.substring(0, split?.start).trim();
      if (from.isEmpty) continue;
      changes[from] = split == null ? '' : line.substring(split.end).trim();
    }
    final l = desktop.l;
    if (changes.isEmpty) {
      setState(() => _problem = l('textReplace.importNothing'));
      return;
    }
    var updated = 0;
    Json changed(Json rule) {
      final to = changes.remove(rule['from']);
      if (to == null || to == _text(rule, 'to')) return rule;
      updated++;
      return {...rule, 'to': to};
    }

    await saveAndClose(() async {
      final saved = await desktop._editReplacements(
        (rules) => [
          for (final rule in rules) changed(rule),
          for (final MapEntry(:key, :value) in changes.entries)
            {'id': newId(), 'from': key, 'to': value, 'enabled': true},
        ],
      );
      if (saved) {
        desktop.inform(
          l('textReplace.imported${updated > 0 ? 'WithUpdates' : ''}', {
            'added': changes.length,
            'updated': updated,
          }),
        );
      }
      return saved;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _lines,
    builder: (context, _) {
      final desktop = Desktop.of(context);
      final l = desktop.l;
      final empty = _lines.text.trim().isEmpty;
      return EditorCard(
        title: l('textReplace.batch'),
        busy: busy,
        dirty: !empty,
        note: _problem,
        save: l('textReplace.import'),
        onSave: empty ? null : () => _import(desktop),
        children: [
          NamedField(
            text: _lines,
            hint: l('textReplace.batchPlaceholder'),
            autofocus: true,
            lines: 6,
            footer:
                '${l('textReplace.batchHelp', {'arrow': '=>'})}\n'
                '${l('textReplace.batchExample')}\n'
                'Cloud Code => Claude Code\n'
                '${l('textReplace.batchDeleteHint')}',
          ),
        ],
      );
    },
  );
}
