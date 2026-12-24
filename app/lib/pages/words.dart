import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../core.dart';
import '../customize/active_model.dart';
import '../customize/sortable.dart';
import '../customize/text.dart';
import '../customize/word_editor.dart';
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
    // A handful of groups is quicker to read than to search.
    final many =
        ownGroups.length + builtInGroups.length > 5 || _query.isNotEmpty;
    bool found(String text) => text.toLowerCase().contains(query);
    bool shown(WordGroup group) => found(group.name) || group.words.any(found);
    final own = {for (final group in ownGroups.where(shown)) group.id: group};
    final ours = builtInGroups.where(shown);

    Widget row(WordGroup group) => SettingRow(
      title: group.name,
      subtitle: query.isNotEmpty && group.words.any(found)
          ? group.words.where(found).take(8).join(' · ')
          : countedWords(desktop, group.words.length),
      trailingInset: Switch.edgeInset,
      trailing: Switch(
        value: group.active,
        semanticLabel: group.name,
        onChanged: group.words.isEmpty
            ? null
            : (on) => desktop.enableGroup(group.key, on),
      ),
      onTap: () =>
          showPanel<void>(context, WordEditor(id: group.key, query: query)),
    );

    return SortableSection(
      title: l('dict.title'),
      caption: '${activeWords.length} / $wordLimit',
      actions: [
        IconButtonData(
          glyph: AppGlyphs.importFile,
          tooltip: t('Import words', '导入词语'),
          onPressed: () => importWords(context),
        ),
        IconButtonData(
          glyph: AppGlyphs.exportFile,
          tooltip: t('Export words', '导出词语'),
          onPressed: () => showPanel<void>(context, const TransferEditor()),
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
class _UsedBy extends StatelessWidget {
  const _UsedBy();

  /// Services with a word list take this many in one request.
  static const _cap = 100;

  /// With more words than this, recognition gets worse rather than better.
  static const _many = 200;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :l) = desktop;
    final cloud = prefs.text('workMode') == 'cloud_api';
    final count = desktop.activeWords.length;
    return ActiveModel(
      builder: (model, {required known}) {
        final path = _path(model, live: prefs.flag('streamingDisplayEnabled'));
        final status = !known || cloud && model == null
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
