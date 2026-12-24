import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../desktop.dart';
import '../window.dart';

/// The places of the app, with Settings by itself at the foot. Collapsed, only
/// their icons are left, which stay where they are.
class Sidebar extends StatelessWidget {
  const Sidebar({
    super.key,
    required this.current,
    required this.top,
    this.windowButtons = 0,
    required this.collapsed,
    required this.onToggle,
    required this.onSelected,
  });

  static const width = 216.0;

  final AppPage current;

  /// Where the first button starts, below the window's own.
  final double top;

  /// How far the window's own buttons reach, which it is never narrower than.
  final double windowButtons;
  final bool collapsed;

  /// Null where the window is too narrow for anything but the icons.
  final VoidCallback? onToggle;
  final ValueChanged<AppPage> onSelected;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder(
    tween: Tween(end: collapsed ? 0.0 : 1.0),
    duration: context.motionDuration(const Duration(milliseconds: 250)),
    curve: Easing.standard,
    builder: (context, open, _) => _Pane(sidebar: this, open: open),
  );
}

class _Pane extends StatefulWidget {
  const _Pane({required this.sidebar, required this.open});

  final Sidebar sidebar;

  /// From 0, collapsed, to 1.
  final double open;

  @override
  State<_Pane> createState() => _PaneState();
}

class _PaneState extends State<_Pane> {
  static const _inset = 12.0;
  static const _stride = _Item.height + 4;
  static final _places = [...AppPage.places]..remove(AppPage.general);

  /// Where the highlight is, or was when it left for Settings.
  int _index = 0;

  late double _iconInset;

  @override
  Widget build(BuildContext context) {
    final _Pane(:sidebar, :open) = widget;
    final desktop = Desktop.of(context);
    final index = _places.indexOf(sidebar.current);
    if (index >= 0) _index = index;
    final narrow = math.max(_Item.height + 2 * _inset, sidebar.windowButtons);
    _iconInset = (narrow - 2 * _inset - _Item.iconSize) / 2;
    final width = lerpDouble(narrow, Sidebar.width, open)!;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => AppWindow.setFreeSpace(sidebar: width),
    );
    return SizedBox(
      width: width,
      child: Padding(
        padding: EdgeInsets.fromLTRB(_inset, sidebar.top, _inset, _inset),
        child: FocusTraversalGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (sidebar.onToggle case final onToggle?) ...[
                SizedBox(
                  width: narrow - 2 * _inset,
                  child: _Item(
                    icon: GlyphIcon(Glyphs.sidebar(open)),
                    iconInset: _iconInset,
                    label: sidebar.collapsed
                        ? desktop.t('Expand the sidebar', '展开侧边栏')
                        : desktop.t('Collapse the sidebar', '收起侧边栏'),
                    open: 0,
                    onTap: onToggle,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              Stack(
                children: [
                  // One highlight that moves, so the eye follows it.
                  AnimatedPositioned(
                    duration: context.motionDuration(_Item.duration),
                    curve: Curves.easeOutCubic,
                    left: 0,
                    right: 0,
                    top: _index * _stride,
                    height: _Item.height,
                    child: _Highlight(shown: index >= 0),
                  ),
                  Column(
                    spacing: _stride - _Item.height,
                    children: [for (final place in _places) _place(place)],
                  ),
                ],
              ),
              const Spacer(),
              Stack(
                children: [
                  Positioned.fill(child: _Highlight(shown: index < 0)),
                  _place(AppPage.general),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _place(AppPage place) {
    final _Pane(:sidebar, :open) = widget;
    final selected = place == sidebar.current;
    return _Item(
      icon: AnimatedGlyph(glyph: place.glyph, filled: selected),
      iconInset: _iconInset,
      label: Desktop.of(context).l(place.title),
      open: open,
      selected: selected,
      onTap: () => sidebar.onSelected(place),
    );
  }
}

class _Highlight extends StatelessWidget {
  const _Highlight({required this.shown});

  final bool shown;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    duration: context.motionDuration(_Item.duration),
    opacity: shown ? 1 : 0,
    child: DecoratedBox(
      decoration: ShapeDecoration(
        color: context.colorScheme.onSurface.withValues(alpha: 0.09),
        shape: _Item.shape,
      ),
    ),
  );
}

class _Item extends StatelessWidget {
  const _Item({
    required this.icon,
    required this.iconInset,
    required this.label,
    required this.open,
    this.selected,
    required this.onTap,
  });

  static const duration = Duration(milliseconds: 220);
  static const height = 40.0;
  static const iconSize = 22.0;
  static final shape = AppShape.all(10);

  final Widget icon;
  final double iconInset;
  final String label;

  /// How much of the label there is, from 0 to 1. Without it, a tooltip has it.
  final double open;
  final bool? selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final chosen = selected ?? false;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: label,
      child: FocusRing(
        shape: shape,
        child: PressRegion(
          onTap: onTap,
          shape: shape,
          mouseCursor: SystemMouseCursors.basic,
          child: Tooltip(
            message: open == 0 ? label : '',
            excludeFromSemantics: true,
            child: ExcludeSemantics(
              child: SizedBox(
                height: height,
                child: ClipRect(
                  // As wide as when it is open, so that the label is covered
                  // and does not move or wrap.
                  child: OverflowBox(
                    alignment: AlignmentDirectional.centerStart,
                    minWidth: Sidebar.width - 24,
                    maxWidth: Sidebar.width - 24,
                    child: Row(
                      children: [
                        SizedBox(width: iconInset),
                        IconTheme.merge(
                          data: IconThemeData(
                            size: iconSize,
                            color: chosen
                                ? colors.primary
                                : colors.onSurfaceVariant,
                          ),
                          child: icon,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Opacity(
                            opacity: ((open - 0.4) / 0.6).clamp(0, 1),
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.callout
                                  .of(context, emphasized: chosen)
                                  .copyWith(color: colors.onSurface),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
