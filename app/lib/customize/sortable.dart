import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';

/// Puts [SettingSection]s and [SortableSection]s on one page.
class SliverPage extends StatelessWidget {
  const SliverPage({super.key, required this.sections});

  final List<Widget> sections;

  @override
  Widget build(BuildContext context) => CustomScrollView(
    slivers: [
      SliverSections(
        bottom: 16,
        slivers: [
          for (final section in sections)
            section is SortableSection
                ? section
                : SliverToBoxAdapter(child: section),
        ],
      ),
    ],
  );
}

/// A titled group of rows. A button in its header lets the person drag the
/// rows with [ids] into another order; those [before] and [after] them stay.
class SortableSection extends StatefulWidget {
  const SortableSection({
    super.key,
    required this.title,
    this.caption,
    this.actions = const [],
    this.header,
    this.before = const [],
    required this.ids,
    required this.row,
    required this.onSort,
    this.after = const [],
    this.footer,
  });

  final String title;
  final String? caption;
  final List<IconButtonData> actions;

  /// Between the title and the rows.
  final Widget? header;
  final List<Widget> before;
  final List<String> ids;
  final Widget Function(String id) row;

  /// Saves the new order. Null while the rows cannot be sorted.
  final Future<bool> Function(List<String> ids)? onSort;
  final List<Widget> after;
  final String? footer;

  @override
  State<SortableSection> createState() => _SortableSectionState();
}

class _SortableSectionState extends State<SortableSection> {
  bool _sorting = false;

  /// The order being saved. It shows at once, so that a row does not jump back
  /// while the core writes.
  List<String>? _order;

  /// Keeps the focus on a row's handle while the arrow keys move the row.
  final _keys = <String, GlobalKey>{};

  List<String> get _ids {
    final ids = {...widget.ids};
    return [
      for (final id in _order ?? const <String>[])
        if (ids.remove(id)) id,
      ...ids,
    ];
  }

  Future<void> _move(int from, int to) async {
    final order = _ids;
    order.insert(to, order.removeAt(from));
    setState(() => _order = order);
    await widget.onSort!(order);
    if (mounted && identical(order, _order)) setState(() => _order = null);
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:t) = desktop;
    final ids = _ids;
    _keys.removeWhere((id, _) => !ids.contains(id));
    final sortable = widget.onSort != null && ids.length > 1;
    final before = widget.before.length;
    final count = before + ids.length + widget.after.length;
    Widget placed(int index, Widget row, [Key? key]) => ItemPositionProvider(
      key: key,
      position: ItemPosition.get(index, count),
      child: row,
    );
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: ListHeader(
            title: widget.title,
            caption: widget.caption,
            actions: [
              if (sortable)
                IconButtonData(
                  glyph: Glyphs.sort,
                  tooltip: _sorting ? t('Done', '完成') : t('Reorder', '调整顺序'),
                  isSelected: _sorting,
                  onPressed: () => setState(() => _sorting = !_sorting),
                ),
              ...widget.actions,
            ],
          ),
        ),
        if (widget.header case final header?) SliverToBoxAdapter(child: header),
        DecoratedSliver(
          decoration: ShapeDecoration(
            color: context.raisedSurfaceLevel.colorOf(context.colorScheme),
            shape: AppShape.all(AppCorner.listGroup),
          ),
          sliver: SliverMainAxisGroup(
            slivers: [
              SliverList.list(
                children: [
                  for (final (index, row) in widget.before.indexed)
                    placed(index, row),
                ],
              ),
              SortModeScope(
                sorting: sortable && _sorting,
                child: SliverPrismReorderableList(
                  itemCount: ids.length,
                  onReorderItem: _move,
                  // The lifted row leaves the list, and its scope with it.
                  proxyDecorator: (row, index, animation) => SortModeScope(
                    sorting: true,
                    child: commonProxyDecorator(row, index, animation),
                  ),
                  itemBuilder: (_, index) => placed(
                    before + index,
                    SortableItem(index: index, child: widget.row(ids[index])),
                    _keys.putIfAbsent(ids[index], GlobalKey.new),
                  ),
                ),
              ),
              SliverList.list(
                children: [
                  for (final (index, row) in widget.after.indexed)
                    placed(before + ids.length + index, row),
                ],
              ),
            ],
          ),
        ),
        if (widget.footer case final footer? when footer.isNotEmpty)
          SliverToBoxAdapter(child: ListFooter(text: footer)),
      ],
    );
  }
}
