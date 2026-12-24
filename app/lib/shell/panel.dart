import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../fields.dart';
import 'free_space.dart';

/// How high the title of a page or panel and the actions beside it are.
const pageBarHeight = 72.0;

/// Opens [panel] from the right, over the page or panel that [context] is in.
/// The sidebar stays in use. A click beside the panel or on its place closes
/// it, unless it [stays].
Future<T?> showPanel<T>(
  BuildContext context,
  Widget panel, {
  bool stays = false,
}) => Navigator.of(context).push<T>(
  PanelRoute(
    context,
    builder: (_) => panel,
    stays: stays,
    // One layer of shade is enough.
    shaded: ModalRoute.of(context) is! PanelRoute,
  ),
);

/// Every detail of the app opens this way: the parts of a place that have a
/// name of their own, and whatever is edited. It is not a [PopupRoute], which
/// closes when the person goes to another place.
class PanelRoute<T> extends ModalRoute<T> {
  PanelRoute(
    BuildContext context, {
    super.settings,
    required this.builder,
    this.stays = false,
    this.shaded = true,
  }) : _still = context.disableAnimations,
       _shade = context.colorScheme.modalScrim,
       barrierLabel = Desktop.of(context).l('common.close');

  static const _width = 520.0;

  /// What stays in sight of the page behind it, to click on.
  static const _beside = 40.0;

  final WidgetBuilder builder;
  final bool stays;
  final bool shaded;
  final bool _still;
  final Color _shade;

  @override
  final String barrierLabel;

  @override
  bool get barrierDismissible => !stays;

  @override
  Color? get barrierColor => shaded ? _shade : null;

  @override
  bool get opaque => false;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration =>
      _still ? Duration.zero : const Duration(milliseconds: 300);

  @override
  Duration get reverseTransitionDuration =>
      _still ? Duration.zero : const Duration(milliseconds: 200);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => LayoutBuilder(
    builder: (context, box) => Align(
      alignment: Alignment.centerRight,
      child: SizedBox(
        width: math.min(_width, box.maxWidth - _beside),
        child: SlideTransition(
          position: animation.drive(
            Tween(
              begin: const Offset(1, 0),
              end: Offset.zero,
            ).chain(CurveTween(curve: Easing.standardDecelerate)),
          ),
          child: ElevatedSurfaceTheme(
            child: SurfaceScope(
              level: SurfaceLevel.page,
              child: Builder(
                builder: (context) => Surface(
                  color: SurfaceLevel.page.colorOf(context.colorScheme),
                  shape: BorderDirectional(
                    start: Divider.createBorderSide(context),
                  ),
                  child: builder(context),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Runs [action] unless the keys belong to an input method that is composing.
VoidCallback unlessComposing(VoidCallback action) => () {
  final field = FocusManager.instance.primaryFocus?.context
      ?.findAncestorStateOfType<EditableTextState>();
  final composing = field?.textEditingValue.composing;
  if (composing == null || composing.isCollapsed) action();
};

/// The frame of what [showPanel] opens. While it is [dirty], closing it asks
/// first, so that a long text is not lost.
class Panel extends StatefulWidget {
  const Panel({
    super.key,
    required this.title,
    this.description = '',
    this.actions = const [],
    this.dirty = false,
    this.busy = false,
    this.onSave,
    required this.body,
  });

  final String title;

  /// One sentence about the whole panel.
  final String description;
  final List<Widget> actions;
  final bool dirty;

  /// While it works, it stays open.
  final bool busy;

  /// What Command-Return does.
  final VoidCallback? onSave;
  final Widget body;

  @override
  State<Panel> createState() => _PanelState();
}

class _PanelState extends State<Panel> {
  bool _asking = false;

  Future<void> _ask() async {
    // The menu can ask for another page while the question is open.
    if (_asking) return;
    _asking = true;
    final discard = await confirmDiscard(context);
    _asking = false;
    if (discard && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !widget.dirty && !widget.busy,
    onPopInvokedWithResult: (popped, _) {
      if (!popped && !widget.busy) _ask();
    },
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): unlessComposing(
          () => Navigator.of(context).maybePop(),
        ),
        if (widget.onSave case final onSave?)
          for (final meta in const [true, false])
            SingleActivator(
              LogicalKeyboardKey.enter,
              meta: meta,
              control: !meta,
            ): unlessComposing(
              onSave,
            ),
      },
      // Keeps the keys here, also when no field is in use.
      child: FocusScope(
        autofocus: true,
        child: Column(
          children: [
            _bar(context),
            Expanded(
              // The kit would leave room for the title bar of a place.
              child: TopInsetScope(
                inset: FadedTop.height,
                child: FadedTop(child: widget.body),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _bar(BuildContext context) {
    final insets = context.listInsets;
    final route = ModalRoute.of(context);
    final over = route is PanelRoute && !route.shaded;
    final glyph = over ? Glyphs.backFor(defaultTargetPlatform) : Glyphs.close;
    final blank = IconButton.edgeInsetOf(context, glyphSize: 20);
    return SizedBox(
      height: pageBarHeight,
      child: Row(
        children: [
          // What the button draws starts where the text of the rows does.
          SizedBox(width: insets.margin + insets.leading - blank - 4),
          IconButton(
            tooltip: Desktop.of(context)
                .l(over ? 'common.back' : 'common.close'),
            onPressed: () => Navigator.of(context).maybePop(),
            icon: GlyphIcon(glyph),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: FreeSpace(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.headline.of(context),
                  ),
                  if (widget.description.isNotEmpty)
                    Text(
                      widget.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.listCaptionStyle,
                    ),
                ],
              ),
            ),
          ),
          ...widget.actions,
          SizedBox(width: insets.margin),
        ],
      ),
    );
  }
}

/// Lets what scrolls fade out below the title instead of ending at an edge.
class FadedTop extends StatelessWidget {
  const FadedTop({super.key, required this.child});

  /// What is at the top starts below it.
  static const height = 10.0;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final color = SurfaceLevel.page.colorOf(context.colorScheme);
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: height,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [color, color.withValues(alpha: 0)],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
