import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../customize/sortable.dart';
import '../desktop.dart';
import '../rows.dart';
import '../window.dart';

/// Rows wider than this put a setting too far from its control.
const _column = 880.0;

/// The space beside the column of a page this [width] wide.
double _margin(double width) =>
    math.max(ListInsets.wide.margin, (width - _column) / 2);

/// A page: its title and actions above, and below them its [sections], all in
/// one column.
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

  /// [SortableSection]s, maybe in a [SliverReveal], or plain widgets. The first is
  /// always there; the ones that come and go have a key.
  final List<Widget> sections;

  @override
  Widget build(BuildContext context) => PageFrame(
    page: page,
    actions: actions,
    body: (margin) => _Sections(margin: margin, sections: sections),
  );
}

/// How high the title of a page and the actions beside it are.
const pageBarHeight = 72.0;

/// The title bar of a page over its body.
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
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => _build(context, _margin(box.maxWidth)),
  );

  Widget _build(BuildContext context, double margin) {
    final desktop = Desktop.of(context);
    final nested = page.parent != null;
    // The back button hangs out of the column when there is room beside it, so
    // that every title starts on the same line.
    const back = IconButton.minimumSize;
    final hangs = margin >= back + ListInsets.wide.margin;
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
                SizedBox(
                  width: !nested
                      ? margin + ListInsets.wide.leading
                      : hangs
                      ? margin - back
                      : 8,
                ),
                if (nested) ...[
                  IconButton(
                    tooltip: desktop.l(page.parent!.title),
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: GlyphIcon(Glyphs.backFor(defaultTargetPlatform)),
                  ),
                  SizedBox(width: hangs ? ListInsets.wide.leading : 4),
                ],
                Expanded(
                  child: _FreeSpace(
                    child: Text(
                      desktop.l(page.title),
                      style: AppTextStyle.pageTitle.of(context),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                ...actions,
                // The glyph of the last button ends where the rows end.
                SizedBox(width: margin + 10),
              ],
            ),
          ),
        ),
      ),
      body: body(margin),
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

/// Tells the native window which part of the bar is only its title, because a
/// double click there is for the window and anywhere else for a control.
class _FreeSpace extends StatelessWidget {
  const _FreeSpace({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, _) {
      // Both change when another page comes to the front.
      final front =
          TickerMode.valuesOf(context).enabled &&
          (ModalRoute.of(context)?.isCurrent ?? true);
      if (front) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!context.mounted) return;
          final box = context.findRenderObject()! as RenderBox;
          final start = box.localToGlobal(Offset.zero).dx;
          AppWindow.setTitleSpace(start, start + box.size.width);
        });
      }
      return SizedBox(width: double.infinity, child: child);
    },
  );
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

bool _isSliver(Widget section) =>
    section is SortableSection || section is SliverReveal;

/// Lets a [SortableSection] grow in and shrink away, as the plain sections do.
class SliverReveal extends StatefulWidget {
  const SliverReveal({super.key, required this.shown, required this.sliver});

  final bool shown;
  final Widget sliver;

  @override
  State<SliverReveal> createState() => _SliverRevealState();
}

class _SliverRevealState extends State<SliverReveal>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    value: widget.shown ? 1 : 0,
  );
  late final _curved = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  @override
  void didUpdateWidget(SliverReveal old) {
    super.didUpdateWidget(old);
    if (widget.shown == old.shown) return;
    if (context.disableAnimations) {
      _controller.value = widget.shown ? 1 : 0;
    } else if (widget.shown) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _curved,
    builder: (context, sliver) => _controller.isDismissed
        ? const SliverToBoxAdapter()
        : SliverIgnorePointer(
            ignoring: !widget.shown,
            sliver: SliverOpacity(
              opacity: _curved.value.clamp(0, 1),
              sliver: _Part(part: _curved.value.clamp(0, 1), child: sliver!),
            ),
          ),
    child: widget.sliver,
  );
}

/// Takes only [part] of the height that its sliver wants.
class _Part extends SingleChildRenderObjectWidget {
  const _Part({required this.part, required Widget super.child});

  final double part;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPart(part);

  @override
  void updateRenderObject(BuildContext context, _RenderPart render) =>
      render.part = part;
}

class _RenderPart extends RenderProxySliver {
  _RenderPart(this._part);

  double _part;
  set part(double part) {
    if (part == _part) return;
    _part = part;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    child!.layout(constraints, parentUsesSize: true);
    final full = child!.geometry!;
    if (_part == 1 || full.scrollOffsetCorrection != null) {
      geometry = full;
      return;
    }
    final height = full.scrollExtent * _part;
    final painted = (height - constraints.scrollOffset).clamp(
      0.0,
      full.paintExtent,
    );
    geometry = SliverGeometry(
      scrollExtent: height,
      paintExtent: painted,
      maxPaintExtent: math.max(painted, height),
      cacheExtent: math.min(math.max(painted, 0), full.cacheExtent),
      hasVisualOverflow: true,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!geometry!.visible) return;
    if (_part == 1) return super.paint(context, offset);
    context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & Size(constraints.crossAxisExtent, geometry!.paintExtent),
      super.paint,
    );
  }
}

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
