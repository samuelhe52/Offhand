import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../customize/delivery.dart';
import '../customize/editor.dart';
import '../customize/parts.dart';
import '../customize/sortable.dart';
import '../customize/word_editor.dart';
import '../customize/words.dart';
import '../desktop.dart';
import '../glyphs.dart';
import '../rows.dart';

/// Names and terms that speech recognition should know, in groups.
class HotwordsPage extends StatefulWidget {
  const HotwordsPage({super.key});

  @override
  State<HotwordsPage> createState() => _HotwordsPageState();
}

class _HotwordsPageState extends State<HotwordsPage> {
  /// With more words than this, recognition gets worse rather than better.
  static const _many = 200;

  String _query = '';
  bool _dismissed = false;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :t, :activeWords, :ownGroups, :builtInGroups) = desktop;
    final count = activeWords.length;
    final query = _query.trim().toLowerCase();
    bool found(String text) => text.toLowerCase().contains(query);
    bool shown(WordGroup group) => found(group.name) || group.words.any(found);
    final own = {for (final group in ownGroups.where(shown)) group.id: group};
    final ours = builtInGroups.where(shown);

    Widget row(WordGroup group) {
      final counts = {
        'active': group.active
            ? group.words.where(activeWords.contains).length
            : 0,
        'total': group.words.length,
      };
      return SettingRow(
        title: group.name,
        subtitle: [
          group.builtIn
              ? l('dict.builtinCount', {
                  ...counts,
                  'desc': group.id == 'ai' ? l('dict.aiSetDesc') : group.name,
                })
              : l('dict.customCount', counts),
          if (query.isNotEmpty && group.words.any(found))
            group.words.where(found).take(8).join(' · '),
        ].join('\n'),
        trailingInset: Switch.edgeInset,
        trailing: Switch(
          value: group.active,
          semanticLabel: group.name,
          onChanged: group.words.isEmpty
              ? null
              : (on) => desktop.enableGroup(group.key, on),
        ),
        onTap: () =>
            showEditor(context, WordEditor(id: group.key, query: query)),
      );
    }

    return SliverPage(
      sections: [
        DeliverySection(count: count),
        if (count > _many && !_dismissed)
          SettingSection(
            rows: [
              NoteRow(
                l('dict.countHint', {'count': count}),
                warning: true,
                trailing: IconButton(
                  tooltip: l('dict.dismissHint'),
                  onPressed: () => setState(() => _dismissed = true),
                  icon: const GlyphIcon(Glyphs.close),
                ),
              ),
            ],
          ),
        SortableSection(
          title: t('Categories', '分类'),
          caption: '$count / $wordLimit',
          actions: [
            IconButtonData(
              glyph: AppGlyphs.importFile,
              tooltip: t('Import hotwords', '导入热词'),
              onPressed: () => importWords(context),
            ),
            IconButtonData(
              glyph: AppGlyphs.exportFile,
              tooltip: t('Export hotwords', '导出热词'),
              onPressed: () => showEditor(context, const TransferEditor()),
            ),
            IconButtonData(
              glyph: AppGlyphs.add,
              tooltip: t('New category', '新建分类'),
              onPressed: () => showEditor(context, const NewGroup()),
            ),
          ],
          header: Padding(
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
            if (own.isEmpty && ours.isEmpty) NoteRow(l('dict.noMatch')),
          ],
          footer: [
            if (query.isEmpty && count == 0) l('dict.emptyWithCategories'),
            if (query.isEmpty && own.length > 1) l('dict.orderHint'),
          ].join('\n'),
        ),
      ],
    );
  }
}
