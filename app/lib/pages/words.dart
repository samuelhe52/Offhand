import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../core.dart';
import '../customize/active_model.dart';
import '../customize/sortable.dart';
import '../customize/text.dart';
import '../customize/word_editor.dart';
import '../customize/word_group.dart';
import '../customize/words.dart';
import '../desktop.dart';
import '../glyphs.dart';
import '../rows.dart';
import '../shell/page.dart';
import '../shell/panel.dart';

/// Names and terms that Offhand should write correctly, and what it writes
/// instead of something else.
class WordsPage extends StatefulWidget {
  const WordsPage({super.key});

  @override
  State<WordsPage> createState() => _WordsPageState();
}

class _WordsPageState extends State<WordsPage> {
  String _query = '';

  @override
  Widget build(BuildContext context) => AppPageView(
    AppPage.words,
    sections: [_groups(context), const _UsedBy(), replacementsSection(context)],
  );

  SortableSection _groups(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :t, :activeWords, :ownGroups, :builtInGroups) = desktop;
    final query = _query.trim().toLowerCase();
    // A handful of words is quicker to read than to search.
    final groups = [...ownGroups, ...builtInGroups];
    final many =
        _query.isNotEmpty ||
        groups.fold(0, (sum, group) => sum + group.words.length) > 60;
    bool named(WordGroup group) => group.name.toLowerCase().contains(query);
    bool shown(WordGroup group) =>
        named(group) ||
        group.words.any((word) => word.toLowerCase().contains(query));
    final own = {for (final group in ownGroups.where(shown)) group.id: group};
    final ours = builtInGroups.where(shown);
    Widget row(WordGroup group) => WordGroupRow(
      group,
      key: ValueKey(group.key),
      query: named(group) ? '' : query,
    );

    return SortableSection(
      title: l('dict.title'),
      caption: activeWords.length <= wordLimit
          ? null
          : t('Spelling uses up to $wordLimit words', '拼写校正最多使用 $wordLimit 个词'),
      actions: [
        IconButtonData(
          glyph: AppGlyphs.importFile,
          tooltip: t('Import words', '导入词语'),
          onPressed: () => importWords(context),
        ),
        IconButtonData(
          glyph: AppGlyphs.exportFile,
          tooltip: t('Export words', '导出词语'),
          onPressed: null,
          menuItems: !groups.any((group) => group.words.isNotEmpty)
              ? null
              : () => [
                  PopupMenuItem(
                    label: t('All active words', '所有已启用的词语'),
                    detail: '${activeWords.length}',
                    onPressed: activeWords.isEmpty
                        ? null
                        : () => exportWords(desktop, activeWords),
                  ),
                  for (final group in groups)
                    if (group.words.isNotEmpty)
                      PopupMenuItem(
                        label: group.name,
                        detail: '${group.words.length}',
                        onPressed: () => exportWords(desktop, group.words),
                      ),
                ],
        ),
        IconButtonData(
          glyph: AppGlyphs.add,
          tooltip: t('New group', '新建分组'),
          onPressed: () => showPanel<void>(context, const NewGroup()),
        ),
      ],
      header: !many
          ? null
          : Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: SearchField(
                hintText: l('dict.searchPlaceholder'),
                fill: context.raisedSurfaceLevel.colorOf(context.colorScheme),
                onChanged: (text) => setState(() => _query = text),
              ),
            ),
      ids: own.keys.toList(),
      row: (id) => row(own[id]!),
      onSort: query.isEmpty ? desktop.sortGroups : null,
      after: [
        for (final group in ours) row(group),
        if (own.isEmpty && ours.isEmpty) SettingRow(title: l('dict.noMatch')),
      ],
    );
  }
}

/// Who else is told about the words, and what keeps them from being used.
class _UsedBy extends StatefulWidget {
  const _UsedBy();

  @override
  State<_UsedBy> createState() => _UsedByState();
}

class _UsedByState extends State<_UsedBy> {
  bool _showHints = false;

  /// Services with a word list take this many in one request.
  static const _cap = 100;

  /// With more words than this, recognition gets worse rather than better.
  static const _many = 200;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :l, :t) = desktop;
    final cloud = prefs.text('workMode') == 'cloud_api';
    final count = desktop.activeWords.length;
    return ActiveModel(
      builder: (model, {required known}) {
        final hints = model?['hints'] as List?;
        final path = _path(model, live: prefs.flag('streamingDisplayEnabled'));
        final status = !known || hints != null || cloud && model == null
            ? ''
            : path == null || path == 'none'
            ? 'notSent'
            : path == 'vocabulary' && count > _cap
            ? 'cap'
            : count > _many
            ? 'many'
            : '';
        return SettingSection(
          rows: [
            if (hints != null && hints.length < count) ...[
              SettingRow(
                key: const ValueKey('hints'),
                title: t(
                  'Recognition hints: ${hints.length} of $count words',
                  '识别提示词：${hints.length} / $count',
                ),
                subtitle: model!['asciiOnly'] == true
                    ? t(
                        'Up to ${model['limit']} ASCII words, yours first.',
                        '最多使用 ${model['limit']} 个 ASCII 词语，优先使用你添加的词。',
                      )
                    : t(
                        'Up to ${model['limit']} words, yours first.',
                        '最多使用 ${model['limit']} 个词，优先使用你添加的词。',
                      ),
                end: hints.isEmpty ? null : Glyphs.chevronDown,
                turned: _showHints,
                onTap: hints.isEmpty
                    ? null
                    : () => setState(() => _showHints = !_showHints),
              ),
              if (_showHints && hints.isNotEmpty)
                ExplanationRow(
                  hints.join(t(', ', '、')),
                  key: const ValueKey('hintWords'),
                ),
            ],
            if (status.isNotEmpty)
              WarningRow(
                key: ValueKey(status),
                l('dict.usedBy.$status', {'cap': _cap}),
              ),
            NeedsCleanup('injectHotwordsToPrompt', title: l('dict.inPrompt')),
          ],
        );
      },
    );
  }

  /// How [model] takes words, with live captions or without.
  static Object? _path(Json? model, {required bool live}) =>
      model?[live && model['live'] == true ? 'liveKeywords' : 'fileKeywords'];
}
