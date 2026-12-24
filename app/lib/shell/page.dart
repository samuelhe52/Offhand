import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../customize/sortable.dart';
import '../desktop.dart';
import '../glyphs.dart';
import '../rows.dart';
import 'free_space.dart';
import 'panel.dart';

export 'panel.dart' show pageBarHeight;

/// A page this wide has room for names beside the icons in its title bar.
const _roomForNames = 720.0;

/// Rows wider than this put a setting too far from its control.
const _column = 880.0;

/// The space beside the column of a page this [width] wide.
double _margin(double width) =>
    math.max(ListInsets.wide.margin, (width - _column) / 2);

/// A place or one of its panels: its title and actions above, and below them
/// its [sections], all in one column. A tab has the title of its place.
class AppPageView extends StatelessWidget {
  const AppPageView(
    this.page, {
    super.key,
    this.actions = const [],
    required this.sections,
  });

  final AppPage page;

  /// What can be done with the whole page, at the end of its title.
  final List<Widget> actions;

  /// [SortableSection]s or plain widgets. The first is always there; the ones
  /// that come and go have a key.
  final List<Widget> sections;

  @override
  Widget build(BuildContext context) => page.isTab
      ? LayoutBuilder(
          builder: (_, box) =>
              _Sections(margin: _margin(box.maxWidth), sections: sections),
        )
      : page.parent == null
      ? PageFrame(
          page: page,
          actions: actions,
          body: (margin) => _Sections(margin: margin, sections: sections),
        )
      : Panel(
          title: Desktop.of(context).l(page.title),
          actions: actions,
          body: _Sections(margin: ListInsets.wide.margin, sections: sections),
        );
}

/// The title bar of a place over its body.
class PageFrame extends StatelessWidget {
  const PageFrame({
    super.key,
    required this.page,
    this.actions = const [],
    required this.body,
  });

  final AppPage page;
  final List<Widget> actions;

  /// What is below the title, given the space to leave on both sides.
  final Widget Function(double margin) body;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, box) => _build(context, box));

  Widget _build(BuildContext context, BoxConstraints box) {
    final margin = _margin(box.maxWidth);
    return PrismScaffold(
      bar: ScaffoldBar(
        isCompact: false,
        listenable: _still,
        loading: _still,
        builder: (_) => _Cover(
          child: AppBar(
            titleSpacing: 0,
            title: Row(
              children: [
                // The title and the switch end where the cards below them do.
                SizedBox(width: margin),
                Expanded(
                  child: FreeSpace(
                    child: Text(
                      Desktop.of(context).l(page.title),
                      style: AppTextStyle.pageTitle.of(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                ...actions,
                const SizedBox(width: 12),
                CleanupSwitch(named: box.maxWidth >= _roomForNames),
                SizedBox(width: margin - Switch.edgeInset),
              ],
            ),
          ),
        ),
      ),
      body: body(margin),
    );
  }
}

/// Turns AI cleanup on and off from wherever the person is.
class CleanupSwitch extends StatelessWidget {
  const CleanupSwitch({super.key, required this.named});

  /// Whether there is room for its name.
  final bool named;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final colors = context.colorScheme;
    final on = desktop.prefs.flag('aiEnabled');
    void toggle() => unawaited(desktop.command('toggle-default-ai'));
    return Tooltip(
      message: desktop.l('titleBar.aiCleanupToggle'),
      child: MergeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: toggle,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              GlyphIcon(
                AppGlyphs.sparkle,
                size: 18,
                color: on ? colors.primary : colors.onSurfaceVariant,
              ),
              if (named) ...[
                const SizedBox(width: 8),
                Text(
                  desktop.l('titleBar.aiCleanup'),
                  style: AppTextStyle.subheadline.of(context),
                ),
              ],
              const SizedBox(width: 12 - Switch.edgeInset),
              Switch(
                value: on,
                semanticLabel: named ? null : desktop.l('titleBar.aiCleanup'),
                onChanged: (_) => toggle(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Hides what scrolls behind the title, and lets it fade out just below. The
/// kit's own bar fades from the top, where a title would stand on other text.
class _Cover extends StatelessWidget {
  const _Cover({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final color = SurfaceLevel.page.colorOf(context.colorScheme);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.72, 1],
          colors: [color, color.withValues(alpha: 0)],
        ),
      ),
      child: child,
    );
  }
}

/// The scrolling column of a page.
class _Sections extends StatelessWidget {
  const _Sections({required this.margin, required this.sections});

  final double margin;
  final List<Widget> sections;

  @override
  Widget build(BuildContext context) => CustomScrollView(
    slivers: [
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: margin),
        sliver: SliverSections(
          padded: false,
          bottom: 24,
          slivers: [
            for (final (index, group) in _groups.indexed)
              switch (group) {
                [final sliver] when _isSliver(sliver) => sliver,
                // The kit leaves out the space above the first section only.
                _ when index == 0 => SliverToBoxAdapter(
                  child: SectionColumn(
                    children: [
                      group.first,
                      if (group.length > 1)
                        AnimatedSections(children: group.sublist(1)),
                    ],
                  ),
                ),
                _ => SliverToBoxAdapter(
                  child: AnimatedSections(children: group),
                ),
              },
          ],
        ),
      ),
    ],
  );

  /// Neighbors that are not slivers share one, because a list forgets the
  /// state of what scrolls away, such as a test that is running.
  List<List<Widget>> get _groups {
    final groups = <List<Widget>>[];
    for (final section in sections) {
      final alone = _isSliver(section);
      if (alone || groups.isEmpty || _isSliver(groups.last.first)) {
        groups.add([section]);
      } else {
        groups.last.add(section);
      }
    }
    return groups;
  }
}

bool _isSliver(Widget section) => section is SortableSection;

const _still = _Still();

/// The bar listens for a loading line and for scrolling, which no page has.
class _Still extends ValueListenable<bool> {
  const _Still();

  @override
  bool get value => false;
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}
